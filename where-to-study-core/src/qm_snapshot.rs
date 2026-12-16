use std::collections::HashSet;
use std::fs::{self, OpenOptions};
use std::io::Read;
use std::path::Path;

use chrono::{DateTime, FixedOffset, SecondsFormat};
use chrono_tz::Asia::Shanghai;
use serde::{Deserialize, Serialize};

use crate::error::{ServiceError, ServiceResult};

pub const SNAPSHOT_ENV: &str = "WTS_QMPLUS_SNAPSHOT";
const MAX_BYTES: usize = 512 * 1024;
const ORIGIN: &str = "https://qmplus.qmul.ac.uk";

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum TermStatus {
    Current,
    Unknown,
    Other,
}

impl TermStatus {
    pub fn label(self) -> &'static str {
        match self {
            Self::Current => "本学期",
            Self::Unknown => "学期未确认",
            Self::Other => "其它学期",
        }
    }
}

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ActivityKind {
    Assignment,
    Quiz,
}

impl ActivityKind {
    pub fn label(self) -> &'static str {
        match self {
            Self::Assignment => "作业",
            Self::Quiz => "测验",
        }
    }
}

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DetailStatus {
    Available,
    Restricted,
    Unavailable,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct QmCourse {
    pub id: String,
    pub name: String,
    short_name: Option<String>,
    url: String,
    start_at: Option<String>,
    end_at: Option<String>,
    pub current_term_status: TermStatus,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct QmActivity {
    id: String,
    pub course_id: String,
    pub title: String,
    pub kind: ActivityKind,
    url: String,
    due_at: Option<String>,
    opens_at: Option<String>,
    closes_at: Option<String>,
    cutoff_at: Option<String>,
    time_limit_seconds: Option<u32>,
    #[serde(skip_serializing)]
    status: Option<String>,
    detail_status: DetailStatus,
    #[serde(skip_serializing)]
    raw_time_text: Option<String>,
}

impl QmActivity {
    pub fn timing_label(&self) -> String {
        let mut parts = vec![self.due_at.as_deref().map_or_else(
            || "截止未公布".into(),
            |time| format!("截止 {}", beijing_label(time)),
        )];
        for (label, time) in [
            ("开放", &self.opens_at),
            ("关闭", &self.closes_at),
            ("停止接收", &self.cutoff_at),
        ] {
            if let Some(time) = time {
                parts.push(format!("{label} {}", beijing_label(time)));
            }
        }
        if let Some(seconds) = self.time_limit_seconds.filter(|seconds| *seconds > 0) {
            parts.push(format!("限时 {seconds} 秒"));
        }
        if let Some(status) = match self.detail_status {
            DetailStatus::Restricted => Some("详情受限"),
            DetailStatus::Unavailable => Some("详情不可用"),
            DetailStatus::Available => None,
        } {
            parts.push(status.into());
        }
        parts.join(" · ")
    }
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct QmSnapshot {
    schema_version: u8,
    source: String,
    fetched_at: String,
    ok: bool,
    pub partial: bool,
    courses: Vec<QmCourse>,
    activities: Vec<QmActivity>,
    warnings: Vec<String>,
    error_code: Option<String>,
}

#[derive(Serialize)]
pub struct QmSnapshotView<'a> {
    schema_version: u8,
    source: &'a str,
    offline: bool,
    fetched_at: &'a str,
    pub fetched_at_beijing: String,
    partial: bool,
    pub courses: Vec<&'a QmCourse>,
    pub activities: Vec<&'a QmActivity>,
    warnings: &'a [String],
}

impl QmSnapshot {
    pub fn view(&self, include_other: bool) -> QmSnapshotView<'_> {
        let mut courses: Vec<_> = self
            .courses
            .iter()
            .filter(|course| include_other || course.current_term_status != TermStatus::Other)
            .collect();
        courses.sort_by_key(|course| match course.current_term_status {
            TermStatus::Current => 0,
            TermStatus::Unknown => 1,
            TermStatus::Other => 2,
        });
        let ids: HashSet<_> = courses.iter().map(|course| course.id.as_str()).collect();
        QmSnapshotView {
            schema_version: self.schema_version,
            source: &self.source,
            offline: true,
            fetched_at: &self.fetched_at,
            fetched_at_beijing: beijing_label(&self.fetched_at),
            partial: self.partial,
            courses,
            activities: self
                .activities
                .iter()
                .filter(|activity| ids.contains(activity.course_id.as_str()))
                .collect(),
            warnings: &self.warnings,
        }
    }
}

pub fn load() -> ServiceResult<QmSnapshot> {
    let path = std::env::var_os(SNAPSHOT_ENV)
        .filter(|value| !value.is_empty())
        .ok_or_else(|| {
            ServiceError::new("请在启动前设置 WTS_QMPLUS_SNAPSHOT，指向本地 QMplus JSON 快照。")
        })?;
    read(Path::new(&path))
}

fn read(path: &Path) -> ServiceResult<QmSnapshot> {
    let invalid_file =
        || ServiceError::new("无法读取 QMplus 快照。请选择不超过 512 KiB 的本地普通文件。");
    let metadata = fs::symlink_metadata(path).map_err(|_| invalid_file())?;
    if !metadata.is_file() || metadata.len() > MAX_BYTES as u64 {
        return Err(invalid_file());
    }
    let mut options = OpenOptions::new();
    options.read(true);
    // Prevent a replacement with a link or pipe between metadata and open.
    #[cfg(any(
        target_os = "macos",
        all(
            target_os = "linux",
            any(target_arch = "x86_64", target_arch = "aarch64")
        )
    ))]
    {
        use std::os::unix::fs::OpenOptionsExt;
        #[cfg(target_os = "macos")]
        options.custom_flags(0x100 | 0x4); // O_NOFOLLOW | O_NONBLOCK
        #[cfg(target_os = "linux")]
        options.custom_flags(0x20_000 | 0x800); // O_NOFOLLOW | O_NONBLOCK
    }
    let file = options.open(path).map_err(|_| invalid_file())?;
    if !file.metadata().map_err(|_| invalid_file())?.is_file() {
        return Err(invalid_file());
    }
    let mut data = Vec::new();
    file.take(MAX_BYTES as u64 + 1)
        .read_to_end(&mut data)
        .map_err(|_| invalid_file())?;
    decode(&data)
}

fn decode(data: &[u8]) -> ServiceResult<QmSnapshot> {
    let invalid = || ServiceError::new("QMplus 快照不符合只读业务数据格式。");
    if data.len() > MAX_BYTES {
        return Err(ServiceError::new("QMplus 快照超过 512 KiB。"));
    }
    let mut snapshot: QmSnapshot = serde_json::from_slice(data).map_err(|_| invalid())?;
    if snapshot.schema_version != 1
        || snapshot.source != "qmplus"
        || !snapshot.ok
        || snapshot.error_code.is_some()
        || utc_date(&snapshot.fetched_at).is_none()
        || snapshot.courses.len() > 100
        || snapshot.activities.len() > 500
        || snapshot.warnings.len() > 40
        || !snapshot.warnings.iter().all(|warning| {
            matches!(
                warning.as_str(),
                "QM_COURSE_PARTIAL"
                    | "QM_COURSE_LIMIT"
                    | "QM_MODULE_PARTIAL"
                    | "QM_ACTIVITY_LIMIT"
                    | "QM_DETAIL_PARTIAL"
                    | "QM_SYNC_TIMEOUT_PARTIAL"
                    | "QM_SNAPSHOT_LIMIT"
            )
        })
    {
        return Err(invalid());
    }
    // Treat any warnings as partial, even if the envelope flag was omitted by the producer logic.
    snapshot.partial |= !snapshot.warnings.is_empty();

    let mut course_ids = HashSet::new();
    for course in &snapshot.courses {
        if !valid_id(&course.id)
            || !course_ids.insert(course.id.as_str())
            || !valid_text(&course.name, 512)
            || course.name.trim().is_empty()
            || !optional_text(&course.short_name, 512)
            || !business_link(&course.url, "/course/view.php", &course.id)
            || !optional_utc_date(&course.start_at)
            || !optional_utc_date(&course.end_at)
        {
            return Err(invalid());
        }
    }
    let mut activity_ids = HashSet::new();
    for activity in &mut snapshot.activities {
        let path = match activity.kind {
            ActivityKind::Assignment => "/mod/assign/view.php",
            ActivityKind::Quiz => "/mod/quiz/view.php",
        };
        if !valid_id(&activity.id)
            || !activity_ids.insert(activity.id.as_str())
            || !course_ids.contains(activity.course_id.as_str())
            || !valid_text(&activity.title, 512)
            || activity.title.trim().is_empty()
            || !optional_text(&activity.status, 512)
            || !optional_text(&activity.raw_time_text, 1000)
            || !business_link(&activity.url, path, &activity.id)
        {
            return Err(invalid());
        }
        for text in [
            &mut activity.due_at,
            &mut activity.opens_at,
            &mut activity.closes_at,
            &mut activity.cutoff_at,
        ]
        .into_iter()
        .flatten()
        {
            let date = utc_date(text).ok_or_else(invalid)?;
            *text = date
                .with_timezone(&Shanghai)
                .to_rfc3339_opts(SecondsFormat::AutoSi, false);
        }
        // An offline snapshot cannot verify anyone's current submission state.
        activity.status = None;
        activity.raw_time_text = None;
    }

    snapshot.courses.retain(|course| {
        let name = course.name.trim();
        name.starts_with("EBU") || name.starts_with("BBC")
    });
    let visible_course_ids: HashSet<_> = snapshot
        .courses
        .iter()
        .map(|course| course.id.as_str())
        .collect();
    snapshot.activities.retain(|activity| {
        visible_course_ids.contains(activity.course_id.as_str()) && is_assessment(activity)
    });
    Ok(snapshot)
}

fn business_link(url: &str, path: &str, id: &str) -> bool {
    // The official bridge emits only this canonical URL (no redirects or implicit normalization).
    url == format!("{ORIGIN}{path}?id={id}")
}

fn valid_id(id: &str) -> bool {
    id.len() <= 16
        && id
            .as_bytes()
            .first()
            .is_some_and(|digit| matches!(digit, b'1'..=b'9'))
        && id.bytes().all(|digit| digit.is_ascii_digit())
}

fn valid_text(text: &str, limit: usize) -> bool {
    text.encode_utf16().count() <= limit
        && !text.chars().any(|character| character.is_control()
            || matches!(character, '\u{2028}' | '\u{2029}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}'))
}

fn optional_text(text: &Option<String>, limit: usize) -> bool {
    text.as_deref().is_none_or(|value| valid_text(value, limit))
}

fn optional_utc_date(time: &Option<String>) -> bool {
    time.as_deref()
        .is_none_or(|value| utc_date(value).is_some())
}

fn utc_date(time: &str) -> Option<DateTime<FixedOffset>> {
    if !time.ends_with('Z') || time.len() > 30 || time.as_bytes().get(10) != Some(&b'T') {
        return None;
    }
    DateTime::parse_from_rfc3339(time).ok()
}

fn beijing_label(value: &str) -> String {
    DateTime::parse_from_rfc3339(value)
        .map(|date| {
            date.with_timezone(&Shanghai)
                .format("%Y-%m-%d %H:%M:%S")
                .to_string()
        })
        .unwrap_or_default()
}

fn is_assessment(activity: &QmActivity) -> bool {
    if activity.kind != ActivityKind::Assignment {
        return true;
    }
    // Some Moodle assign modules are administrative forms, not assessments.
    let normalized: String = activity
        .title
        .chars()
        .map(|mut character| {
            if ('\u{ff01}'..='\u{ff5e}').contains(&character) {
                character = char::from_u32(u32::from(character) - 0xfee0).unwrap_or(character);
            }
            if character.is_whitespace()
                || matches!(
                    character,
                    '_' | '-' | '/' | ':' | '\u{2010}'..='\u{2015}' | '\u{2212}' | '\u{feff}'
                )
            {
                ' '
            } else {
                character.to_ascii_uppercase()
            }
        })
        .collect();
    let title = normalized.split_whitespace().collect::<Vec<_>>().join(" ");
    title != "COURSEWORK MARK REVIEW REQUEST" && title != "COURSEWORK MARK REVIEW REQUEST FORM"
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    fn course(id: &str, name: &str, term: &str) -> Value {
        json!({
            "id": id, "name": name, "short_name": "", "url": format!("{ORIGIN}/course/view.php?id={id}"),
            "start_at": null, "end_at": null, "current_term_status": term
        })
    }

    fn activity(id: &str, course_id: &str, title: &str, kind: &str) -> Value {
        let module = if kind == "quiz" { "quiz" } else { "assign" };
        json!({
            "id": id, "course_id": course_id, "title": title, "kind": kind,
            "url": format!("{ORIGIN}/mod/{module}/view.php?id={id}"),
            "due_at": "2026-12-15T20:00:00Z", "opens_at": null, "closes_at": null, "cutoff_at": null,
            "time_limit_seconds": null, "status": "Submitted for grading",
            "detail_status": "available", "raw_time_text": "December 15 20:00"
        })
    }

    fn fixture() -> Value {
        json!({
            "schema_version": 1, "source": "qmplus", "fetched_at": "2026-12-15T16:00:00.123Z",
            "ok": true, "partial": false, "warnings": ["QM_DETAIL_PARTIAL"],
            "courses": [
                course("13", "CS non-eligible", "current"),
                course("12", "  BBC archived class", "other"),
                course("11", "BBC uncertain class", "unknown"),
                course("10", "EBU current class", "current")
            ],
            "activities": [
                activity("20", "10", "Lab project", "assignment"),
                activity("21", "11", "Practice quiz", "quiz"),
                activity("22", "12", "Historical lab", "assignment"),
                activity("23", "13", "Other programme", "assignment"),
                activity("24", "10", "ＣＯＵＲＳＥＷＯＲＫ／ＭＡＲＫ REVIEW REQUEST FORM", "assignment")
            ]
        })
    }

    fn parse(value: &Value) -> ServiceResult<QmSnapshot> {
        decode(&serde_json::to_vec(value).unwrap())
    }

    #[test]
    fn offline_view_has_filtered_terms_beijing_times_and_no_submission_data() {
        let mut value = fixture();
        value["activities"][1]["due_at"] = Value::Null;
        value["activities"][1]["opens_at"] = json!("2026-12-15T21:00:00Z");
        let snapshot = parse(&value).unwrap();
        let view = snapshot.view(false);
        assert!(snapshot.partial);
        assert_eq!(view.fetched_at_beijing, "2026-12-16 00:00:00");
        assert_eq!(
            view.courses
                .iter()
                .map(|course| course.id.as_str())
                .collect::<Vec<_>>(),
            ["10", "11"]
        );
        assert_eq!(view.activities.len(), 2);
        assert!(view.activities[1]
            .timing_label()
            .contains("截止未公布 · 开放 2026-12-16 05:00:00"));
        let broader = snapshot.view(true);
        assert_eq!(broader.courses.len(), 3);
        assert_eq!(broader.activities.len(), 3);
        let json = serde_json::to_value(&broader).unwrap();
        assert_eq!(json["fetched_at"], "2026-12-15T16:00:00.123Z");
        assert_eq!(json["offline"], true);
        assert_eq!(json["activities"][0]["due_at"], "2026-12-16T04:00:00+08:00");
        for item in json["activities"].as_array().unwrap() {
            assert!(item.get("status").is_none());
            assert!(item.get("raw_time_text").is_none());
        }
    }

    #[test]
    fn rejects_private_fields_untrusted_urls_and_bad_records_before_filtering() {
        for pointer in ["/courses/0", "/activities/3", ""] {
            let mut value = fixture();
            value.pointer_mut(pointer).unwrap()["session_cookie"] = json!("not-a-cookie");
            assert!(parse(&value).is_err());
        }
        for unsafe_link in [
            "https://qmplus.qmul.ac.uk.evil.test/course/view.php?id=13",
            "https://qmplus.qmul.ac.uk/course/view.php?id=13&sesskey=test",
            "https://qmplus.qmul.ac.uk/course/view.php?id=13#fragment",
            "https://qmplus.qmul.ac.uk/course/view.php?id=14",
            "https://name@qmplus.qmul.ac.uk/course/view.php?id=13",
            "https://qmplus.qmul.ac.uk/mod/quiz/view.php?id=13",
        ] {
            let mut value = fixture();
            value["courses"][0]["url"] = json!(unsafe_link);
            assert!(parse(&value).is_err());
        }
        let mut value = fixture();
        value["activities"][0]["course_id"] = json!("999");
        assert!(parse(&value).is_err());
        value = fixture();
        value["activities"][1]["id"] = json!("20");
        assert!(parse(&value).is_err());
        value = fixture();
        value["activities"][0]["title"] = json!("Attempt\u{1b}[2J");
        assert!(parse(&value).is_err());
        value = fixture();
        value["activities"][0]["due_at"] = json!("2026-12-15T20:00:00+08:00");
        assert!(parse(&value).is_err());
        value = fixture();
        value["ok"] = json!(false);
        value["error_code"] = json!("QM_LOGIN_REQUIRED");
        assert!(parse(&value).is_err());
    }

    #[test]
    fn local_reader_rejects_non_regular_or_oversized_files() {
        let directory = tempfile::tempdir().unwrap();
        let snapshot = directory.path().join("explicit.json");
        fs::write(&snapshot, serde_json::to_vec(&fixture()).unwrap()).unwrap();
        assert!(read(&snapshot).is_ok());
        assert!(read(directory.path()).is_err());
        #[cfg(unix)]
        {
            let link = directory.path().join("symlink.json");
            std::os::unix::fs::symlink(&snapshot, &link).unwrap();
            assert!(read(&link).is_err());
        }
        fs::write(&snapshot, vec![b' '; MAX_BYTES + 1]).unwrap();
        assert!(read(&snapshot).is_err());
        assert!(decode(&[0xff]).is_err());
    }
}
