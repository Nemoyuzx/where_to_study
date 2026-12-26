use crate::error::{ServiceError, ServiceResult};
use crate::terminal_data::{check_private_file, config_root, lock_private_file, write_atomically};
use chrono::{Datelike, NaiveDate, NaiveTime};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs::{self, File};
use std::io::{self, BufReader};
use std::path::PathBuf;

#[derive(Clone, Debug, Default, PartialEq, Eq, Deserialize, Serialize)]
pub struct ActivityFields {
    pub title: String,
    pub date: String,
    pub start: Option<String>,
    pub end: Option<String>,
    pub location: Option<String>,
    pub notes: Option<String>,
}

impl ActivityFields {
    pub fn validate(self) -> ServiceResult<Self> {
        let title = field(&self.title, "活动名称", 80, false)?
            .ok_or_else(|| ServiceError::new("请输入活动名称。"))?;
        let date = parse_date(&self.date)?.to_string();
        let start = optional_text(self.start.as_deref());
        let end = optional_text(self.end.as_deref());
        match (&start, &end) {
            (None, None) => {}
            (Some(start), Some(end)) => {
                if parse_time(start)? >= parse_time(end)? {
                    return Err(ServiceError::new("结束时间必须晚于开始时间。"));
                }
            }
            _ => return Err(ServiceError::new("开始和结束时间须同时填写或同时留空。")),
        }
        Ok(Self {
            title,
            date,
            start,
            end,
            location: field(
                self.location.as_deref().unwrap_or_default(),
                "地点",
                120,
                false,
            )?,
            notes: field(self.notes.as_deref().unwrap_or_default(), "备注", 500, true)?,
        })
    }

    pub fn time_label(&self) -> String {
        match (&self.start, &self.end) {
            (Some(start), Some(end)) => format!("{start}–{end}"),
            _ => "全天".into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Deserialize, Serialize)]
pub struct PersonalActivity {
    pub id: String,
    #[serde(flatten)]
    pub fields: ActivityFields,
}

pub fn parse_date(value: &str) -> ServiceResult<NaiveDate> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .ok()
        .filter(|date| (2000..=2099).contains(&date.year()) && date.to_string() == value)
        .ok_or_else(|| ServiceError::new("请输入 2000–2099 年内有效的 YYYY-MM-DD 日期。"))
}

fn parse_time(value: &str) -> ServiceResult<NaiveTime> {
    NaiveTime::parse_from_str(value, "%H:%M")
        .ok()
        .filter(|time| time.format("%H:%M").to_string() == value)
        .ok_or_else(|| ServiceError::new("请输入 HH:mm 格式的北京时间。"))
}

fn optional_text(value: Option<&str>) -> Option<String> {
    value
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
}

fn field(value: &str, label: &str, limit: usize, multiline: bool) -> ServiceResult<Option<String>> {
    let normalized = if multiline {
        value.replace("\r\n", "\n").replace('\r', "\n")
    } else {
        value.to_owned()
    };
    let value = normalized.trim();
    if value.chars().count() > limit {
        return Err(ServiceError::new(format!(
            "{label}最多可输入 {limit} 个字符。"
        )));
    }
    if value.chars().any(|ch| {
        let unsafe_text =
            ch.is_control() || matches!(ch, '\u{2028}'..='\u{202e}' | '\u{2066}'..='\u{2069}');
        unsafe_text && !(multiline && matches!(ch, '\n' | '\t'))
    }) {
        return Err(ServiceError::new(format!("{label}含有无法显示的字符。")));
    }
    Ok(optional_text(Some(value)))
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct ActivityFile {
    version: u8,
    activities: Vec<PersonalActivity>,
}

pub struct PersonalActivityStore {
    path: PathBuf,
}

struct ActivityLock(File);

impl Drop for ActivityLock {
    fn drop(&mut self) {
        // Release the lock when the write finishes even if a concurrent child spawn
        // temporarily inherited the open file description.
        let _ = self.0.unlock();
    }
}

impl PersonalActivityStore {
    pub fn open() -> ServiceResult<Self> {
        let root = config_root().ok_or_else(|| ServiceError::new("无法确定个人活动目录。"))?;
        Ok(Self::at(
            root.join("where-to-study")
                .join("personal-activities-v1.json"),
        ))
    }

    pub fn at(path: PathBuf) -> Self {
        Self { path }
    }

    pub fn load(&self) -> ServiceResult<Vec<PersonalActivity>> {
        if !check_private_file(&self.path).map_err(io_error)? {
            return Ok(Vec::new());
        }
        let file = match File::open(&self.path) {
            Ok(file) => file,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
            Err(error) => return Err(io_error(error)),
        };
        let stored: ActivityFile = serde_json::from_reader(BufReader::new(file))
            .map_err(|_| ServiceError::new("本地个人活动文件格式不正确。"))?;
        if stored.version != 1 {
            return Err(ServiceError::new("本地个人活动文件版本不受支持。"));
        }
        let mut activities = stored.activities;
        let mut ids = HashSet::new();
        for entry in &mut activities {
            if entry.id.len() != 32
                || !entry
                    .id
                    .bytes()
                    .all(|ch| ch.is_ascii_hexdigit() && !ch.is_ascii_uppercase())
                || !ids.insert(&entry.id)
            {
                return Err(ServiceError::new("本地个人活动文件包含无效的活动编号。"));
            }
            entry.fields = std::mem::take(&mut entry.fields).validate()?;
        }
        sort_activities(&mut activities);
        Ok(activities)
    }

    pub fn add(
        &self,
        fields: ActivityFields,
    ) -> ServiceResult<(PersonalActivity, Vec<PersonalActivity>)> {
        let fields = fields.validate()?;
        let _lock = self.lock()?;
        let mut activities = self.load()?;
        let mut bytes = [0_u8; 16];
        getrandom::fill(&mut bytes).map_err(|_| ServiceError::new("无法生成个人活动编号。"))?;
        let id = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
        let entry = PersonalActivity { id, fields };
        if activities.iter().any(|activity| activity.id == entry.id) {
            return Err(ServiceError::new("活动编号重复，请重试。"));
        }
        activities.push(entry.clone());
        Ok((entry, self.save(activities)?))
    }

    pub fn edit_confirmed(
        &self,
        expected: &PersonalActivity,
        fields: ActivityFields,
    ) -> ServiceResult<(PersonalActivity, Vec<PersonalActivity>)> {
        let fields = fields.validate()?;
        let _lock = self.lock()?;
        let mut activities = self.load()?;
        let index = current_index(&activities, expected)?;
        activities[index].fields = fields;
        Ok((activities[index].clone(), self.save(activities)?))
    }

    pub fn remove_confirmed(
        &self,
        expected: &PersonalActivity,
    ) -> ServiceResult<Vec<PersonalActivity>> {
        let _lock = self.lock()?;
        let mut activities = self.load()?;
        let index = current_index(&activities, expected)?;
        activities.remove(index);
        self.save(activities)
    }

    pub fn clear_confirmed(&self, expected: &[PersonalActivity]) -> ServiceResult<()> {
        let _lock = self.lock()?;
        if self.load()? != expected {
            return Err(changed());
        }
        self.remove_file()
    }

    pub fn clear_unreadable_confirmed(&self) -> ServiceResult<()> {
        let _lock = self.lock()?;
        if self.load().is_ok() {
            return Err(changed());
        }
        self.remove_file()
    }

    fn lock(&self) -> ServiceResult<ActivityLock> {
        lock_private_file(&self.path.with_extension("lock"))
            .map(ActivityLock)
            .map_err(io_error)
    }

    fn save(&self, mut activities: Vec<PersonalActivity>) -> ServiceResult<Vec<PersonalActivity>> {
        if activities.is_empty() {
            self.remove_file()?;
            return Ok(activities);
        }
        sort_activities(&mut activities);
        let stored = ActivityFile {
            version: 1,
            activities,
        };
        let payload =
            serde_json::to_vec(&stored).map_err(|_| ServiceError::new("无法序列化个人活动。"))?;
        write_atomically(&self.path, &payload).map_err(io_error)?;
        Ok(stored.activities)
    }

    fn remove_file(&self) -> ServiceResult<()> {
        if check_private_file(&self.path).map_err(io_error)? {
            fs::remove_file(&self.path).map_err(io_error)?;
        }
        Ok(())
    }
}

fn sort_activities(activities: &mut [PersonalActivity]) {
    fn key(item: &PersonalActivity) -> (&str, Option<&str>, Option<&str>, &str, &str) {
        // None sorts first, so all-day entries appear before timed entries.
        (
            &item.fields.date,
            item.fields.start.as_deref(),
            item.fields.end.as_deref(),
            &item.fields.title,
            &item.id,
        )
    }
    activities.sort_by(|left, right| key(left).cmp(&key(right)));
}

fn current_index(
    activities: &[PersonalActivity],
    expected: &PersonalActivity,
) -> ServiceResult<usize> {
    activities
        .iter()
        .position(|entry| entry == expected)
        .ok_or_else(changed)
}

fn changed() -> ServiceError {
    ServiceError::new("个人活动已在其他终端变更，请重新查看后再试。")
}

fn io_error(error: io::Error) -> ServiceError {
    if error.kind() == io::ErrorKind::WouldBlock {
        ServiceError::new("个人活动正在其他终端更新，请稍后重试。")
    } else {
        ServiceError::new(format!("无法访问本地个人活动：{error}"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn draft(title: &str) -> ActivityFields {
        ActivityFields {
            title: title.into(),
            date: "2028-02-29".into(),
            ..ActivityFields::default()
        }
    }

    #[test]
    fn fields_use_strict_local_dates_and_times_and_unicode_limits() {
        for date in [
            "1999-12-31",
            "2100-01-01",
            "2028-2-29",
            "2026-02-29",
            "2026-12-32",
        ] {
            assert!(parse_date(date).is_err(), "{date}");
        }
        for date in ["2000-01-01", "2099-12-31", "2028-02-29"] {
            assert_eq!(parse_date(date).unwrap().to_string(), date);
        }
        let mut fields = draft(&"📚".repeat(80));
        fields.location = Some("学".repeat(120));
        fields.notes = Some("语".repeat(500));
        assert_eq!(fields.clone().validate().unwrap(), fields);
        for attribute in [
            &mut fields.title,
            fields.location.as_mut().unwrap(),
            fields.notes.as_mut().unwrap(),
        ] {
            attribute.push('多');
        }
        assert!(fields.validate().is_err());
        assert!(draft("  ").validate().is_err());
        assert!(draft("\u{001b}[34m控制字符").validate().is_err());
        assert!(draft("反向字符\u{202e}123").validate().is_err());
        for (start, end) in [
            (Some("09:00"), None),
            (None, Some("10:00")),
            (Some("9:00"), Some("10:00")),
            (Some("23:00"), Some("00:00")),
            (Some("07:30"), Some("07:30")),
            (Some("22:00"), Some("24:00")),
        ] {
            let mut fields = draft("合成活动");
            fields.start = start.map(str::to_owned);
            fields.end = end.map(str::to_owned);
            assert!(fields.validate().is_err(), "{start:?} {end:?}");
        }
        let mut fields = draft("  合成活动  ");
        fields.start = Some("00:00".into());
        fields.end = Some("23:59".into());
        fields.location = Some("    ".into());
        fields.notes = Some("备注一\r\n备注二".into());
        let fields = fields.validate().unwrap();
        assert_eq!(fields.title, "合成活动");
        assert_eq!(fields.time_label(), "00:00–23:59");
        assert_eq!(fields.location, None);
        assert_eq!(fields.notes.as_deref(), Some("备注一\n备注二"));
    }

    #[test]
    fn mutations_are_local_and_confirmations_require_current_records() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("personal.json");
        let other = temp.path().join("unrelated.json");
        fs::write(&other, "unchanged").unwrap();
        let store = PersonalActivityStore::at(path.clone());
        assert!(store.load().unwrap().is_empty());
        assert!(!path.exists());

        let mut timed = draft("限时活动");
        timed.start = Some("10:00".into());
        timed.end = Some("10:30".into());
        let (first, initial) = store.add(timed).unwrap();
        let (second, entries) = store.add(draft("全天活动")).unwrap();
        assert_eq!(entries, [second.clone(), first.clone()]);
        assert!(store.clear_confirmed(&initial).is_err());

        let held = store.lock().unwrap();
        let inherited = held.0.try_clone().unwrap();
        assert!(store.add(draft("并发写入")).is_err());
        drop(held);
        let (changed, _) = store.edit_confirmed(&first, draft("改成全天")).unwrap();
        drop(inherited);
        assert_eq!(changed.id, first.id);
        assert!(store.remove_confirmed(&first).is_err());
        assert!(store.edit_confirmed(&first, draft("旧版本")).is_err());
        assert!(store.clear_unreadable_confirmed().is_err());
        let remaining = store.remove_confirmed(&changed).unwrap();
        assert_eq!(remaining, [second]);
        assert_eq!(
            PersonalActivityStore::at(path.clone()).load().unwrap(),
            remaining
        );
        store.clear_confirmed(&remaining).unwrap();
        assert!(!path.exists());
        assert_eq!(fs::read_to_string(other).unwrap(), "unchanged");
    }

    #[test]
    fn a_damaged_file_can_be_cleared_after_explicit_confirmation() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("personal.json");
        write_atomically(&path, b"invalid json").unwrap();
        let store = PersonalActivityStore::at(path.clone());
        assert!(store.load().is_err());
        assert!(store.add(draft("新活动")).is_err());
        assert_eq!(fs::read(&path).unwrap(), b"invalid json");
        store.clear_unreadable_confirmed().unwrap();
        assert!(store.load().unwrap().is_empty());
        assert!(!path.exists());
    }
}
