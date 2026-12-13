use crate::config::SLOT_TIMES;
use crate::error::{ServiceError, ServiceResult};
use crate::models::{Course, ScheduleResponse};
use chrono::{Datelike, NaiveDate, Weekday};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::io::{Read, Write};
use std::path::Path;

pub const MAX_SHARE_BYTES: usize = 128 * 1024;
const MAX_COURSES: usize = 512;
const MAX_WEEKS: usize = 53;
const PREFIX: &str = "WTS1:";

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
        // Allow a transport LF/CRLF from files or a shell pipeline beyond the wire size limit.
        let text = read_text(reader, MAX_SHARE_BYTES + 2)?;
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
            .map(|course| {
                let convert = |number| {
                    u8::try_from(number)
                        .map_err(|_| ServiceError::new("个人课表的星期或周次无效。"))
                };
                let slot = |number| {
                    u8::try_from(number).map_err(|_| ServiceError::new("个人课表的节次无效。"))
                };
                Ok(SharedCourse {
                    name: course.name.clone(),
                    teacher: course.teacher.clone(),
                    room: course.room.clone(),
                    weekday: convert(course.weekday)?,
                    start_slot: slot(course.start_slot)?,
                    end_slot: slot(course.end_slot)?,
                    weeks: course
                        .week_numbers
                        .iter()
                        .copied()
                        .map(convert)
                        .collect::<ServiceResult<_>>()?,
                })
            })
            .collect::<ServiceResult<_>>()?;
        Self::validated(&schedule.term_start_date, courses)
    }

    fn validated(start: &str, courses: Vec<SharedCourse>) -> ServiceResult<Self> {
        let start = NaiveDate::parse_from_str(start, "%Y-%m-%d")
            .ok()
            .filter(|date| {
                date.to_string() == start
                    && date.weekday() == Weekday::Mon
                    && (2000..=2099).contains(&date.year())
            })
            .ok_or_else(|| ServiceError::new("共享课表的第一周周一不符合 WTS1。"))?;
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
        let parent = path
            .parent()
            .filter(|parent| !parent.as_os_str().is_empty())
            .unwrap_or(Path::new("."));
        let text = self.encode()?;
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

fn export_error(error: std::io::Error) -> ServiceError {
    ServiceError::new(format!("无法创建共享课表文件：{error}"))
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

fn is_shareable(course: &Course) -> bool {
    course.event_date.as_deref().unwrap_or_default().is_empty()
        && matches!(course.event_kind.as_deref(), None | Some("" | "course"))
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

    const FIXTURE: &str = include_str!("../../contracts/v1/fixtures/schedule-share-v1.txt");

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
