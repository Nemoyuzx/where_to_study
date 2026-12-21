use crate::config::SLOT_TIMES;
use crate::error::{ServiceError, ServiceResult};
use crate::models::{Course, ScheduleResponse};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use chrono::{Datelike, NaiveDate, Weekday};
use flate2::{Decompress, FlushDecompress, Status};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};
use std::io::{Read, Write};
use std::path::Path;

mod compact;

pub const MAX_SHARE_BYTES: usize = 128 * 1024;
const MAX_COMPRESSED_SHARE_BYTES: usize = 2950;
const MAX_COURSES: usize = 512;
const MAX_WEEKS: usize = 53;
const PREFIX: &str = "WTS1:";
const COMPRESSED_PREFIX: &str = "WTSZ1:";
const COMPACT_PREFIX: &str = "WTSZ2:";

#[derive(Clone, Debug, Eq, Ord, PartialEq, PartialOrd, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SharedCourse {
    #[serde(rename = "n")]
    pub name: String,
    #[serde(rename = "t")]
    pub teacher: String,
    #[serde(rename = "r")]
    pub room: String,
    #[serde(rename = "d")]
    pub weekday: u8,
    #[serde(rename = "s")]
    pub start_slot: u8,
    #[serde(rename = "e")]
    pub end_slot: u8,
    #[serde(rename = "w")]
    weeks: Vec<u8>,
}

impl SharedCourse {
    pub fn weeks(&self) -> &[u8] {
        &self.weeks
    }

    pub fn time_range(&self) -> (&'static str, &'static str) {
        (
            SLOT_TIMES[usize::from(self.start_slot)].0,
            SLOT_TIMES[usize::from(self.end_slot)].1,
        )
    }

    fn from_course(course: &Course, weeks: impl IntoIterator<Item = i64>) -> ServiceResult<Self> {
        let convert = |number| {
            u8::try_from(number).map_err(|_| ServiceError::new("个人课表的星期或周次无效。"))
        };
        let slot =
            |number| u8::try_from(number).map_err(|_| ServiceError::new("个人课表的节次无效。"));
        Ok(Self {
            name: course.name.clone(),
            teacher: course.teacher.clone(),
            room: course.room.clone(),
            weekday: convert(course.weekday)?,
            start_slot: slot(course.start_slot)?,
            end_slot: slot(course.end_slot)?,
            weeks: weeks
                .into_iter()
                .map(convert)
                .collect::<ServiceResult<_>>()?,
        })
    }

    fn normalized(mut self) -> ServiceResult<Self> {
        if self.name.trim().is_empty()
            || [&self.name, &self.teacher, &self.room]
                .into_iter()
                .any(|value| !valid_field(value))
            || !(1..=7).contains(&self.weekday)
            || self.end_slot as usize >= SLOT_TIMES.len()
            || self.start_slot > self.end_slot
            || !(1..=MAX_WEEKS).contains(&self.weeks.len())
            || self.weeks.iter().any(|&week| !(1..=53).contains(&week))
        {
            return Err(ServiceError::new("共享课程的名称、时间或周次不符合 WTS1。"));
        }
        self.weeks.sort_unstable();
        self.weeks.dedup();
        Ok(self)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SharedTimetable {
    start: NaiveDate,
    courses: Vec<SharedCourse>,
}

/// A particular meeting of a personal course. The course ID is never exported.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct CourseOccurrence {
    pub date: NaiveDate,
    pub course_id: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ImportTimetable {
    v: u8,
    start: String,
    courses: Vec<SharedCourse>,
}

#[derive(Serialize)]
struct ExportTimetable<'a> {
    v: u8,
    start: String,
    courses: &'a [SharedCourse],
}

impl SharedTimetable {
    pub fn decode(text: &str) -> ServiceResult<Self> {
        if text.len() > MAX_SHARE_BYTES {
            return Err(ServiceError::new("共享文本超过 128 KiB。"));
        }
        let text = text.trim();
        if let Some(encoded) = text.strip_prefix(COMPRESSED_PREFIX) {
            let bytes = decompress_share(encoded, COMPRESSED_PREFIX)?;
            return Self::decode_plain(&decode_compressed_text(bytes)?);
        }
        if let Some(encoded) = text.strip_prefix(COMPACT_PREFIX) {
            return compact::decode(&decompress_share(encoded, COMPACT_PREFIX)?);
        }
        if !text.starts_with(PREFIX) {
            return Err(ServiceError::new(
                "请输入一行以 WTS1:、WTSZ1: 或 WTSZ2: 开头的课表。",
            ));
        }
        Self::decode_plain(text)
    }

    pub(crate) fn decode_plain(text: &str) -> ServiceResult<Self> {
        if text.len() > MAX_SHARE_BYTES {
            return Err(ServiceError::new("共享文本超过 128 KiB。"));
        }
        let payload = text
            .trim()
            .strip_prefix(PREFIX)
            .filter(|payload| !payload.contains(['\r', '\n', '\u{2028}', '\u{2029}']))
            .ok_or_else(|| ServiceError::new("请输入一行以 WTS1: 开头的课表。"))?;
        let wire: ImportTimetable = serde_json::from_str(payload)
            .map_err(|_| ServiceError::new("共享文本不符合 WTS1 格式。"))?;
        if wire.v != 1 {
            return Err(ServiceError::new("共享课表版本不受支持。"));
        }
        Self::validated(&wire.start, wire.courses)
    }

    pub fn read(reader: impl Read) -> ServiceResult<Self> {
        // WTS1 allows a transport LF/CRLF beyond its wire size limit.
        let text = read_text(reader, MAX_SHARE_BYTES + 2)?;
        if text.trim_start().starts_with(COMPRESSED_PREFIX)
            || text.trim_start().starts_with(COMPACT_PREFIX)
        {
            return Self::decode(&text);
        }
        Self::decode(
            text.strip_suffix("\r\n")
                .or_else(|| text.strip_suffix('\n'))
                .unwrap_or(&text),
        )
    }

    /// Use a snapshot of the user's effective personal schedule. An empty selection exports all lessons.
    pub fn from_schedule(schedule: &ScheduleResponse, names: &[String]) -> ServiceResult<Self> {
        let ordinary = schedule
            .courses
            .iter()
            .filter(|course| is_shareable(course));
        for name in names {
            if !ordinary.clone().any(|course| &course.name == name) {
                return Err(ServiceError::new(format!(
                    "个人课表中没有可分享的课程：{name:?}"
                )));
            }
        }
        let courses = ordinary
            .filter(|course| names.is_empty() || names.contains(&course.name))
            .map(|course| SharedCourse::from_course(course, course.week_numbers.iter().copied()))
            .collect::<ServiceResult<_>>()?;
        Self::validated(&schedule.term_start_date, courses)
    }

    /// Share only the chosen dated meetings from the effective personal schedule.
    pub fn from_occurrences(
        schedule: &ScheduleResponse,
        occurrences: &[CourseOccurrence],
    ) -> ServiceResult<Self> {
        if occurrences.is_empty() {
            return Err(ServiceError::new("请选择至少一次本人课程。"));
        }
        let start = parse_share_start(&schedule.term_start_date)?;
        let mut by_id: BTreeMap<&str, Vec<(usize, &Course)>> = BTreeMap::new();
        for (index, course) in schedule
            .courses
            .iter()
            .enumerate()
            .filter(|(_, course)| is_shareable(course))
        {
            if !course.id.trim().is_empty() {
                by_id
                    .entry(course.id.as_str())
                    .or_default()
                    .push((index, course));
            }
        }
        // Keep distinct schedule rows separate, while collecting the chosen weeks of each row.
        let mut selected: BTreeMap<usize, BTreeSet<i64>> = BTreeMap::new();
        for occurrence in occurrences {
            let week = (occurrence.date - start).num_days().div_euclid(7) + 1;
            let mut matching = by_id
                .get(occurrence.course_id.as_str())
                .into_iter()
                .flatten()
                .filter(|(_, course)| crate::academic::occurs_on(course, occurrence.date, start));
            let Some((index, _)) = matching.next() else {
                return Err(ServiceError::new(format!(
                    "{} 未找到选中的本人课程，请重新选择。",
                    occurrence.date
                )));
            };
            if matching.next().is_some() || !(1..=MAX_WEEKS as i64).contains(&week) {
                return Err(ServiceError::new(format!(
                    "{} 的课程无法唯一确定或超出分享范围，请重新选择。",
                    occurrence.date
                )));
            }
            selected.entry(*index).or_default().insert(week);
        }
        let courses = selected
            .into_iter()
            .map(|(index, weeks)| SharedCourse::from_course(&schedule.courses[index], weeks))
            .collect::<ServiceResult<_>>()?;
        Self::validated(&schedule.term_start_date, courses)
    }

    fn validated(start: &str, courses: Vec<SharedCourse>) -> ServiceResult<Self> {
        let start = parse_share_start(start)?;
        if !(1..=MAX_COURSES).contains(&courses.len()) {
            return Err(ServiceError::new("共享课表须包含 1–512 条普通排课。"));
        }
        let timetable = Self {
            start,
            courses: courses
                .into_iter()
                .map(SharedCourse::normalized)
                .collect::<ServiceResult<_>>()?,
        };
        timetable.encode()?;
        Ok(timetable)
    }

    pub fn encode(&self) -> ServiceResult<String> {
        let payload = serde_json::to_string(&ExportTimetable {
            v: 1,
            start: self.start.to_string(),
            courses: &self.courses,
        })
        .map_err(|_| ServiceError::new("无法生成共享课表。"))?;
        if PREFIX.len() + payload.len() > MAX_SHARE_BYTES {
            return Err(ServiceError::new("共享文本超过 128 KiB，请选择部分课程。"));
        }
        Ok(format!("{PREFIX}{payload}"))
    }

    pub fn write_new(&self, path: &Path) -> ServiceResult<()> {
        write_share_text_new(path, &self.encode()?)
    }

    pub fn start(&self) -> NaiveDate {
        self.start
    }

    pub fn courses(&self) -> &[SharedCourse] {
        &self.courses
    }

    pub fn courses_on(&self, date: NaiveDate) -> impl Iterator<Item = &SharedCourse> {
        let offset = (date - self.start).num_days();
        let week = u8::try_from(offset.div_euclid(7) + 1).unwrap_or(0);
        let weekday = date.weekday().number_from_monday() as u8;
        self.courses
            .iter()
            .filter(move |course| course.weekday == weekday && course.weeks.contains(&week))
    }

    pub(crate) fn matches(&self, other: &Self) -> bool {
        if self.start != other.start || self.courses.len() != other.courses.len() {
            return false;
        }
        let mut left: Vec<_> = self.courses.iter().collect();
        let mut right: Vec<_> = other.courses.iter().collect();
        left.sort_unstable();
        right.sort_unstable();
        left == right
    }
}

fn decompress_share(encoded: &str, prefix: &str) -> ServiceResult<Vec<u8>> {
    let format = prefix.trim_end_matches(':');
    if prefix.len() + encoded.len() > MAX_COMPRESSED_SHARE_BYTES {
        return Err(ServiceError::new(format!(
            "{format} 二维码文本超过 2950 字节。"
        )));
    }
    if encoded.is_empty()
        || !encoded
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
    {
        return Err(ServiceError::new(format!(
            "{format} 二维码文本编码不正确。"
        )));
    }
    let compressed = URL_SAFE_NO_PAD
        .decode(encoded)
        .map_err(|_| ServiceError::new(format!("{format} 二维码文本编码不正确。")))?;
    if URL_SAFE_NO_PAD.encode(&compressed) != encoded {
        return Err(ServiceError::new(format!(
            "{format} 二维码文本编码不正确。"
        )));
    }

    // One extra output byte distinguishes an oversized stream at the limit.
    let mut output = vec![0; MAX_SHARE_BYTES + 1];
    let mut decoder = Decompress::new(true);
    let status = decoder.decompress(&compressed, &mut output, FlushDecompress::Finish);
    if decoder.total_out() > MAX_SHARE_BYTES as u64 {
        return Err(ServiceError::new(format!(
            "{format} 解压后的共享文本超过 128 KiB。"
        )));
    }
    if !matches!(status, Ok(Status::StreamEnd)) || decoder.total_in() != compressed.len() as u64 {
        return Err(ServiceError::new(format!(
            "{format} 压缩数据损坏、不完整或包含多余数据。"
        )));
    }
    output.truncate(decoder.total_out() as usize);
    Ok(output)
}

fn decode_compressed_text(output: Vec<u8>) -> ServiceResult<String> {
    let text = String::from_utf8(output)
        .map_err(|_| ServiceError::new("WTSZ1 解压后的课表文本必须使用 UTF-8。"))?;
    if !text.starts_with(PREFIX)
        || text.trim() != text
        || text.contains(['\r', '\n', '\u{2028}', '\u{2029}'])
    {
        return Err(ServiceError::new(
            "WTSZ1 解压后必须是一行完整的 WTS1: 课表。",
        ));
    }
    Ok(text)
}

fn export_error(error: std::io::Error) -> ServiceError {
    ServiceError::new(format!("无法创建共享课表文件：{error}"))
}

/// Save an export as a new UTF-8 file without overwriting an existing path.
pub fn write_share_text_new(path: &Path, text: &str) -> ServiceResult<()> {
    let parent = path
        .parent()
        .filter(|parent| !parent.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    let mut temporary = tempfile::NamedTempFile::new_in(parent).map_err(export_error)?;
    temporary
        .write_all(text.as_bytes())
        .and_then(|_| temporary.write_all(b"\n"))
        .and_then(|_| temporary.as_file().sync_all())
        .map_err(export_error)?;
    temporary
        .persist_noclobber(path)
        .map_err(|error| export_error(error.error))?;
    Ok(())
}

pub fn selectable_names(schedule: &ScheduleResponse) -> Vec<String> {
    schedule
        .courses
        .iter()
        .filter(|course| is_shareable(course))
        .map(|course| course.name.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect()
}

pub fn is_shareable(course: &Course) -> bool {
    course.event_date.as_deref().unwrap_or_default().is_empty()
        && matches!(course.event_kind.as_deref(), None | Some("" | "course"))
}

fn parse_share_start(start: &str) -> ServiceResult<NaiveDate> {
    NaiveDate::parse_from_str(start, "%Y-%m-%d")
        .ok()
        .filter(|date| {
            date.to_string() == start
                && date.weekday() == Weekday::Mon
                && (2000..=2099).contains(&date.year())
        })
        .ok_or_else(|| ServiceError::new("共享课表的第一周周一不符合 WTS1。"))
}

pub(crate) fn valid_field(value: &str) -> bool {
    value.encode_utf16().count() <= 128
        && !value
            .chars()
            .any(|character| character.is_control() || matches!(character, '\u{2028}' | '\u{2029}'))
}

pub fn read_text(reader: impl Read, max_bytes: usize) -> ServiceResult<String> {
    let mut bytes = Vec::new();
    reader
        .take(max_bytes as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| ServiceError::new(format!("无法读取课表文本：{error}")))?;
    if bytes.len() > max_bytes {
        return Err(ServiceError::new("课表文本超过允许的大小。"));
    }
    String::from_utf8(bytes).map_err(|_| ServiceError::new("课表文本必须使用 UTF-8。"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::{write::ZlibEncoder, Compression};

    const FIXTURE: &str = include_str!("../../contracts/v1/fixtures/schedule-share-v1.txt");
    const COMPRESSED_FIXTURE: &str =
        include_str!("../../contracts/v1/fixtures/schedule-share-z1.txt");

    fn zlib(content: &[u8]) -> Vec<u8> {
        let mut output = ZlibEncoder::new(Vec::new(), Compression::best());
        output.write_all(content).unwrap();
        output.finish().unwrap()
    }

    fn compressed_code(bytes: &[u8]) -> String {
        format!("{COMPRESSED_PREFIX}{}", URL_SAFE_NO_PAD.encode(bytes))
    }

    #[test]
    fn compressed_fixture_imports_as_the_same_plain_timetable() {
        let plain = SharedTimetable::decode(FIXTURE).unwrap();
        let compressed = SharedTimetable::decode(COMPRESSED_FIXTURE).unwrap();
        assert_eq!(plain, compressed);
        assert_eq!(compressed.encode().unwrap(), FIXTURE.trim());
        let padded = format!(" \t{}\r\n", COMPRESSED_FIXTURE.trim());
        assert_eq!(SharedTimetable::read(padded.as_bytes()).unwrap(), plain);
        assert!(SharedTimetable::decode_plain(COMPRESSED_FIXTURE).is_err());
    }

    #[test]
    fn compact_shared_fixtures_import_as_the_same_plain_timetables() {
        for (plain, compact) in [
            (
                FIXTURE,
                include_str!("../../contracts/v1/fixtures/schedule-share-z2.txt"),
            ),
            (
                include_str!("../../contracts/v1/fixtures/schedule-share-v1-multi.txt"),
                include_str!("../../contracts/v1/fixtures/schedule-share-z2-multi.txt"),
            ),
        ] {
            let expected = SharedTimetable::decode(plain).unwrap();
            let actual = SharedTimetable::decode(compact).unwrap();
            assert_eq!(actual, expected);
            assert_eq!(actual.encode().unwrap(), expected.encode().unwrap());
            let padded = format!(" \t{}\r\n", compact.trim());
            assert_eq!(SharedTimetable::read(padded.as_bytes()).unwrap(), expected);
            assert!(SharedTimetable::decode_plain(compact).is_err());
        }
    }

    #[test]
    fn compact_envelope_rejects_noncanonical_incomplete_or_extra_data_and_limits() {
        let compact = include_str!("../../contracts/v1/fixtures/schedule-share-z2.txt").trim();
        let encoded = compact.strip_prefix(COMPACT_PREFIX).unwrap();
        let stream = URL_SAFE_NO_PAD.decode(encoded).unwrap();
        let code = |bytes: &[u8]| format!("{COMPACT_PREFIX}{}", URL_SAFE_NO_PAD.encode(bytes));
        let mut invalid_checksum = stream.clone();
        *invalid_checksum.last_mut().unwrap() ^= 1;
        let mut extra = stream.clone();
        extra.push(0);
        let mut concatenated = stream.clone();
        concatenated.extend_from_slice(&stream);
        for malformed in [
            format!("{compact}="),
            format!("{compact}+"),
            format!("{compact}/"),
            format!("WTSZ2: {encoded}"),
            code(&stream[..stream.len() - 1]),
            code(&invalid_checksum),
            code(&extra),
            code(&concatenated),
            code(&zlib(FIXTURE.trim().as_bytes())),
        ] {
            assert!(SharedTimetable::decode(&malformed).is_err(), "{malformed}");
        }
        let raw_over_limit = code(&zlib(&vec![0; MAX_SHARE_BYTES + 1]));
        assert!(raw_over_limit.len() <= MAX_COMPRESSED_SHARE_BYTES);
        assert!(SharedTimetable::decode(&raw_over_limit)
            .unwrap_err()
            .message
            .contains("128 KiB"));
        let outer_over_limit =
            format!("{COMPACT_PREFIX}{}", "A".repeat(MAX_COMPRESSED_SHARE_BYTES));
        assert!(SharedTimetable::decode(&outer_over_limit)
            .unwrap_err()
            .message
            .contains("2950"));
        let transport = format!("{}{compact}\n", " ".repeat(MAX_SHARE_BYTES - compact.len()));
        assert!(SharedTimetable::read(transport.as_bytes()).is_err());
    }

    #[test]
    fn compressed_decoder_rejects_invalid_encoding_and_incomplete_or_extra_streams() {
        let stream = zlib(FIXTURE.trim().as_bytes());
        let code = compressed_code(&stream);
        let mut invalid_checksum = stream.clone();
        *invalid_checksum.last_mut().unwrap() ^= 1;
        let mut extra = stream.clone();
        extra.push(0);
        let mut concatenated = stream.clone();
        concatenated.extend_from_slice(&stream);
        let mut gzip = flate2::write::GzEncoder::new(Vec::new(), Compression::best());
        gzip.write_all(FIXTURE.trim().as_bytes()).unwrap();
        let mut raw = flate2::write::DeflateEncoder::new(Vec::new(), Compression::best());
        raw.write_all(FIXTURE.trim().as_bytes()).unwrap();
        let fixture = COMPRESSED_FIXTURE.trim();
        let alphabet = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        let last = alphabet
            .iter()
            .position(|byte| Some(byte) == fixture.as_bytes().last())
            .unwrap();
        assert_ne!((fixture.len() - COMPRESSED_PREFIX.len()) % 4, 0);
        let noncanonical = format!(
            "{}{}",
            &fixture[..fixture.len() - 1],
            char::from(alphabet[last | 1])
        );
        assert!(SharedTimetable::decode(&noncanonical)
            .unwrap_err()
            .message
            .contains("编码不正确"));
        for malformed in [
            "WTSZ1:".to_string(),
            "WTSZ1:a".to_string(),
            "WTSZ1:AB".to_string(), // nonzero unused base64 bits
            format!("{code}="),
            format!("{code}+"),
            format!("{code}/"),
            format!("{code}中文"),
            format!("WTSZ1: {}", &code[COMPRESSED_PREFIX.len()..]),
            compressed_code(&stream[..stream.len() - 1]),
            compressed_code(&invalid_checksum),
            compressed_code(&extra),
            compressed_code(&concatenated),
            compressed_code(&gzip.finish().unwrap()),
            compressed_code(&raw.finish().unwrap()),
        ] {
            assert!(SharedTimetable::decode(&malformed).is_err(), "{malformed}");
        }
    }

    #[test]
    fn compressed_decoder_enforces_outer_and_inflated_limits_and_inner_contract() {
        let fixture = FIXTURE.trim();
        let expanded = |size| {
            format!(
                "{}{}{}",
                &fixture[..fixture.len() - 1],
                " ".repeat(size - fixture.len()),
                "}"
            )
        };
        let exact = compressed_code(&zlib(expanded(MAX_SHARE_BYTES).as_bytes()));
        assert_eq!(
            SharedTimetable::decode(&exact).unwrap().encode().unwrap(),
            fixture
        );
        for size in [MAX_SHARE_BYTES + 1, MAX_SHARE_BYTES * 4] {
            let oversized = compressed_code(&zlib(expanded(size).as_bytes()));
            assert!(oversized.len() <= MAX_COMPRESSED_SHARE_BYTES);
            assert!(SharedTimetable::decode(&oversized)
                .unwrap_err()
                .message
                .contains("128 KiB"));
        }
        let oversized = format!(
            "{COMPRESSED_PREFIX}{}",
            "A".repeat(MAX_COMPRESSED_SHARE_BYTES)
        );
        assert!(SharedTimetable::decode(&oversized)
            .unwrap_err()
            .message
            .contains("2950"));
        let oversized_transport = format!("{}{}", " ".repeat(MAX_SHARE_BYTES), exact);
        assert!(SharedTimetable::decode(&oversized_transport).is_err());
        let transport_at_limit = format!(
            "{}{exact}\r\n",
            " ".repeat(MAX_SHARE_BYTES - exact.len() - 2)
        );
        assert!(SharedTimetable::read(transport_at_limit.as_bytes()).is_ok());
        let transport_over_limit = format!(" {transport_at_limit}");
        assert!(SharedTimetable::read(transport_over_limit.as_bytes()).is_err());
        for inner in [
            fixture.replace("2026-09-07", "2026-09-08"),
            fixture.replace("\"v\":1", "\"v\":2"),
            fixture.replace("\"v\":1", "\"v\":1,\"password\":\"no\""),
            format!(" {fixture}"),
            format!("{fixture} "),
            format!("{fixture}\n"),
            fixture.replace("\"start\"", "\n\"start\""),
            fixture.replace("\"start\"", "\u{2028}\"start\""),
            fixture.strip_prefix(PREFIX).unwrap().to_string(),
            COMPRESSED_FIXTURE.trim().to_string(),
        ] {
            assert!(SharedTimetable::decode(&compressed_code(&zlib(inner.as_bytes()))).is_err());
        }
        assert!(
            SharedTimetable::decode(&compressed_code(&zlib(b"WTS1:\xff")))
                .unwrap_err()
                .message
                .contains("UTF-8")
        );
    }

    #[test]
    fn shared_fixture_round_trips_with_absolute_dates() {
        let timetable = SharedTimetable::read(FIXTURE.as_bytes()).unwrap();
        assert_eq!(timetable.encode().unwrap(), FIXTURE.trim());
        for (year, month, day, count) in [
            (2026, 9, 6, 0),
            (2026, 9, 7, 1),
            (2026, 9, 14, 0),
            (2026, 9, 21, 1),
        ] {
            let date = NaiveDate::from_ymd_opt(year, month, day).unwrap();
            assert_eq!(timetable.courses_on(date).count(), count);
        }
        let reordered = FIXTURE.replace("[1,3]", "[3,1,3]");
        assert_eq!(
            SharedTimetable::read(reordered.as_bytes())
                .unwrap()
                .courses()[0]
                .weeks(),
            [1, 3]
        );
    }

    #[test]
    fn export_whitelists_fields_and_preserves_every_selected_arrangement() {
        let arrangement = |name: &str, slot| Course {
            id: "private-id".into(),
            source_course_id: "registry-id".into(),
            name: name.into(),
            room: "教1".into(),
            weekday: 1,
            start_slot: slot,
            end_slot: slot,
            week_numbers: vec![1],
            ..Default::default()
        };
        let schedule = ScheduleResponse {
            term_start_date: "2026-09-07".into(),
            courses: vec![
                arrangement("数学", 0),
                arrangement("数学", 1),
                arrangement("历史", 2),
                Course {
                    event_kind: Some("exam".into()),
                    ..arrangement("期末", 3)
                },
                Course {
                    event_kind: Some("shared-course".into()),
                    ..arrangement("好友课程", 4)
                },
            ],
            ..Default::default()
        };
        let partial = SharedTimetable::from_schedule(&schedule, &["数学".into()]).unwrap();
        assert_eq!(partial.courses().len(), 2);
        let all = SharedTimetable::from_schedule(&schedule, &[]).unwrap();
        assert_eq!(all.courses().len(), 3);
        let text = all.encode().unwrap();
        for forbidden in [
            "private-id",
            "registry-id",
            "期末",
            "好友课程",
            "password",
            "exam",
        ] {
            assert!(!text.contains(forbidden), "{forbidden}");
        }
        assert!(SharedTimetable::from_schedule(&schedule, &["期末".into()]).is_err());
    }

    #[test]
    fn dated_export_only_keeps_selected_meetings_and_never_expands_same_names() {
        let row = |id: &str, name: &str, weekday, slot| Course {
            id: id.into(),
            name: name.into(),
            teacher: "老师".into(),
            room: "教1".into(),
            weekday,
            start_slot: slot,
            end_slot: slot,
            week_numbers: vec![1, 2, 3],
            ..Default::default()
        };
        let mut schedule = ScheduleResponse {
            term_start_date: "2026-09-07".into(),
            courses: vec![
                row("math-first", "数学", 1, 0),
                row("math-other", "数学", 1, 2),
                row("physics", "物理", 2, 4),
                Course {
                    event_kind: Some("exam".into()),
                    ..row("exam", "考试", 1, 0)
                },
                Course {
                    event_kind: Some("shared-course".into()),
                    ..row("friend", "好友课", 1, 0)
                },
            ],
            ..Default::default()
        };
        let picked = |date: &str, id: &str| CourseOccurrence {
            date: NaiveDate::parse_from_str(date, "%Y-%m-%d").unwrap(),
            course_id: id.into(),
        };
        let choices = [
            picked("2026-09-07", "math-first"),
            picked("2026-09-21", "math-first"),
            picked("2026-09-15", "physics"),
            picked("2026-09-07", "math-first"),
        ];
        let result = SharedTimetable::from_occurrences(&schedule, &choices).unwrap();
        assert_eq!(result.courses().len(), 2);
        assert_eq!(result.courses()[0].weeks(), [1, 3]);
        assert_eq!(result.courses()[0].start_slot, 0);
        assert_eq!(result.courses()[1].weeks(), [2]);
        assert_eq!(result.courses_on(picked("2026-09-14", "").date).count(), 0);
        let wire = result.encode().unwrap();
        assert!(!wire.contains("math-first") && !wire.contains("好友课") && !wire.contains("考试"));
        assert_eq!(SharedTimetable::decode(&wire).unwrap(), result);
        for selection in [
            picked("2026-09-08", "math-first"),
            picked("2026-09-07", "exam"),
            picked("2026-09-07", "friend"),
            picked("2026-08-31", "math-first"),
            picked("2026-09-07", "数学"),
        ] {
            assert!(SharedTimetable::from_occurrences(&schedule, &[selection]).is_err());
        }
        assert!(SharedTimetable::from_occurrences(&schedule, &[]).is_err());
        schedule.courses.push(row("math-first", "重名ID", 1, 3));
        assert!(SharedTimetable::from_occurrences(&schedule, &choices).is_err());
    }

    #[test]
    fn decoder_rejects_invalid_bounds_unknown_fields_and_terminal_control() {
        for malformed in [
            FIXTURE.replace("2026-09-07", "2026-09-08"),
            FIXTURE.replace("2026-09-07", "1999-09-06"),
            FIXTURE.replace("\"e\":1", "\"e\":14"),
            FIXTURE.replace("\"d\":1", "\"d\":8"),
            FIXTURE.replace("[1,3]", "[0]"),
            FIXTURE.replace("数学", "\\u001b[2J"),
            FIXTURE.replace("数学", &"学".repeat(129)),
            FIXTURE.replace("数学", &"📚".repeat(65)),
            FIXTURE.replace("\"v\":1", "\"v\":1,\"password\":\"no\""),
            FIXTURE.replace("\"n\":\"数学\"", "\"n\":\"数学\",\"id\":1"),
            format!("{FIXTURE}second line"),
        ] {
            assert!(SharedTimetable::read(malformed.as_bytes()).is_err());
        }
        assert!(SharedTimetable::read(vec![b'x'; MAX_SHARE_BYTES + 3].as_slice()).is_err());
    }

    #[test]
    fn export_path_never_overwrites_an_existing_file() {
        let timetable = SharedTimetable::decode(FIXTURE.trim()).unwrap();
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("math.txt");
        timetable.write_new(&path).unwrap();
        assert_eq!(std::fs::read_to_string(&path).unwrap(), FIXTURE);
        assert!(timetable.write_new(&path).is_err());
    }
}
