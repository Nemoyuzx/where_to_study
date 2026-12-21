use crate::error::{ServiceError, ServiceResult};
use crate::schedule_share::{
    read_text, valid_field, SharedCourse, SharedTimetable, MAX_SHARE_BYTES,
};
use crate::terminal_data::{
    check_private_file as check_regular_file, config_root, lock_private_file, write_atomically,
};
use chrono::NaiveDate;
use serde::{Deserialize, Serialize};
use std::fs::{self, File};
use std::io;
use std::path::PathBuf;

const MAX_RECORDS: usize = 16;
const MAX_STORAGE_BYTES: usize = MAX_RECORDS * (MAX_SHARE_BYTES * 2 + 1024) + 64;

#[derive(Clone, Debug)]
pub struct SharedSchedule {
    pub name: String,
    pub enabled: bool,
    pub timetable: SharedTimetable,
}

pub enum ConfirmedDeletion {
    Applied(Vec<SharedSchedule>),
    Changed(Vec<SharedSchedule>),
}

fn same_entry(left: &SharedSchedule, right: &SharedSchedule) -> bool {
    left.name == right.name
        && left.enabled == right.enabled
        && left.timetable.matches(&right.timetable)
}

#[derive(Debug, Serialize)]
pub struct SharedOccurrence<'a> {
    pub source: &'a str,
    pub course: &'a SharedCourse,
}

pub fn courses_on(entries: &[SharedSchedule], date: NaiveDate) -> Vec<SharedOccurrence<'_>> {
    let mut rows: Vec<_> = entries
        .iter()
        .filter(|entry| entry.enabled)
        .flat_map(|entry| {
            entry
                .timetable
                .courses_on(date)
                .map(|course| SharedOccurrence {
                    source: &entry.name,
                    course,
                })
        })
        .collect();
    rows.sort_by_key(|row| {
        (
            row.course.start_slot,
            row.course.end_slot,
            row.source,
            row.course.name.as_str(),
        )
    });
    rows
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct FileRecord {
    name: String,
    enabled: bool,
    text: String,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct LibraryFile {
    version: u8,
    entries: Vec<FileRecord>,
}

pub struct SharedTimetableStore {
    path: PathBuf,
}

impl SharedTimetableStore {
    pub fn open() -> ServiceResult<Self> {
        let root = config_root().ok_or_else(|| ServiceError::new("无法确定好友课表目录。"))?;
        Ok(Self {
            path: root
                .join("where-to-study")
                .join("shared-timetables-v1.json"),
        })
    }

    pub fn load(&self) -> ServiceResult<Vec<SharedSchedule>> {
        if !check_regular_file(&self.path).map_err(io_error)? {
            return Ok(Vec::new());
        }
        let file = match File::open(&self.path) {
            Ok(file) => file,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
            Err(error) => return Err(io_error(error)),
        };
        let text = read_text(file, MAX_STORAGE_BYTES)?;
        let stored: LibraryFile = serde_json::from_str(&text)
            .map_err(|_| ServiceError::new("本地好友课表文件格式不正确。"))?;
        if stored.version != 1 || stored.entries.len() > MAX_RECORDS {
            return Err(ServiceError::new("本地好友课表版本或数量不受支持。"));
        }
        let mut records: Vec<SharedSchedule> = Vec::new();
        for entry in stored.entries {
            let name = normalize_name(&entry.name)?.to_string();
            if records.iter().any(|item| item.name == name) {
                return Err(ServiceError::new("本地好友课表包含重复备注。"));
            }
            records.push(SharedSchedule {
                name,
                enabled: entry.enabled,
                timetable: SharedTimetable::decode_plain(&entry.text)?,
            });
        }
        Ok(records)
    }

    pub fn add(
        &self,
        name: &str,
        timetable: SharedTimetable,
    ) -> ServiceResult<Vec<SharedSchedule>> {
        let name = normalize_name(name)?.to_string();
        self.update(|entries| {
            if entries.len() >= MAX_RECORDS {
                return Err(ServiceError::new("好友课表最多保存 16 份。"));
            }
            if entries.iter().any(|entry| entry.name == name) {
                return Err(ServiceError::new("此备注已被其他好友课表使用。"));
            }
            if entries
                .iter()
                .any(|entry| entry.timetable.matches(&timetable))
            {
                return Err(ServiceError::new("内容相同的好友课表已导入。"));
            }
            entries.push(SharedSchedule {
                name,
                enabled: false,
                timetable,
            });
            Ok(())
        })
    }

    pub fn set_enabled(&self, name: &str, enabled: bool) -> ServiceResult<Vec<SharedSchedule>> {
        self.update(|entries| {
            let entry = entries
                .iter_mut()
                .find(|entry| entry.name == name)
                .ok_or_else(|| ServiceError::new("没有找到此备注的好友课表。"))?;
            entry.enabled = enabled;
            Ok(())
        })
    }

    /// Toggle the entry the interactive list displayed, even if another terminal has written since.
    pub fn toggle_if_current(
        &self,
        expected: &SharedSchedule,
    ) -> ServiceResult<(Vec<SharedSchedule>, bool)> {
        let _lock = self.lock()?;
        let mut entries = self.load()?;
        let Some(entry) = entries.iter_mut().find(|entry| same_entry(entry, expected)) else {
            return Ok((entries, false));
        };
        entry.enabled = !entry.enabled;
        Ok((self.persist(entries)?, true))
    }

    pub fn remove(&self, name: &str) -> ServiceResult<Vec<SharedSchedule>> {
        self.update(|entries| {
            let index = entries
                .iter()
                .position(|entry| entry.name == name)
                .ok_or_else(|| ServiceError::new("没有找到此备注的好友课表。"))?;
            entries.remove(index);
            Ok(())
        })
    }

    pub fn clear(&self) -> ServiceResult<()> {
        let _lock = self.lock()?;
        if check_regular_file(&self.path).map_err(io_error)? {
            fs::remove_file(&self.path).map_err(io_error)?;
        }
        Ok(())
    }

    /// Recover an unreadable local library without clearing a valid replacement.
    pub fn clear_unreadable_confirmed(&self) -> ServiceResult<bool> {
        let _lock = self.lock()?;
        if self.load().is_ok() {
            return Ok(false);
        }
        if check_regular_file(&self.path).map_err(io_error)? {
            fs::remove_file(&self.path).map_err(io_error)?;
            return Ok(true);
        }
        Ok(false)
    }

    /// Remove the same entry the interactive preview presented, under the write lock.
    pub fn remove_confirmed(&self, expected: &SharedSchedule) -> ServiceResult<ConfirmedDeletion> {
        self.delete_if_current(|entries| {
            let Some(index) = entries.iter().position(|entry| same_entry(entry, expected)) else {
                return false;
            };
            entries.remove(index);
            true
        })
    }

    /// Clear only if the full previewed set still matches the saved entries.
    pub fn clear_confirmed(&self, expected: &[SharedSchedule]) -> ServiceResult<ConfirmedDeletion> {
        self.delete_if_current(|entries| {
            if entries.len() != expected.len()
                || !entries
                    .iter()
                    .all(|entry| expected.iter().any(|before| same_entry(entry, before)))
            {
                return false;
            }
            entries.clear();
            true
        })
    }

    fn delete_if_current(
        &self,
        confirm: impl FnOnce(&mut Vec<SharedSchedule>) -> bool,
    ) -> ServiceResult<ConfirmedDeletion> {
        let _lock = self.lock()?;
        let mut entries = self.load()?;
        if confirm(&mut entries) {
            self.persist(entries).map(ConfirmedDeletion::Applied)
        } else {
            Ok(ConfirmedDeletion::Changed(entries))
        }
    }

    fn lock(&self) -> ServiceResult<File> {
        let path = self.path.with_extension("lock");
        lock_private_file(&path).map_err(|error| match error.kind() {
            io::ErrorKind::WouldBlock => {
                ServiceError::new("另一终端正在更新好友课表，请稍后重试。")
            }
            _ => io_error(error),
        })
    }

    fn update(
        &self,
        operation: impl FnOnce(&mut Vec<SharedSchedule>) -> ServiceResult<()>,
    ) -> ServiceResult<Vec<SharedSchedule>> {
        let _lock = self.lock()?;
        let mut entries = self.load()?;
        operation(&mut entries)?;
        self.persist(entries)
    }

    fn persist(&self, entries: Vec<SharedSchedule>) -> ServiceResult<Vec<SharedSchedule>> {
        if entries.is_empty() {
            if check_regular_file(&self.path).map_err(io_error)? {
                fs::remove_file(&self.path).map_err(io_error)?;
            }
            return Ok(entries);
        }
        let stored = LibraryFile {
            version: 1,
            entries: entries
                .iter()
                .map(|entry| {
                    Ok(FileRecord {
                        name: entry.name.clone(),
                        enabled: entry.enabled,
                        text: entry.timetable.encode()?,
                    })
                })
                .collect::<ServiceResult<_>>()?,
        };
        let payload =
            serde_json::to_vec(&stored).map_err(|_| ServiceError::new("无法保存好友课表。"))?;
        if payload.len() > MAX_STORAGE_BYTES {
            return Err(ServiceError::new("好友课表文件已达大小上限。"));
        }
        write_atomically(&self.path, &payload).map_err(io_error)?;
        Ok(entries)
    }
}

pub fn normalize_name(value: &str) -> ServiceResult<&str> {
    let name = value.trim();
    if name.is_empty() || !valid_field(name) {
        return Err(ServiceError::new(
            "请输入 1–128 个 UTF-16 码元且无控制字符的本地好友备注。",
        ));
    }
    Ok(name)
}

fn io_error(error: io::Error) -> ServiceError {
    ServiceError::new(format!("无法访问本地好友课表：{error}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIXTURE: &str = include_str!("../../contracts/v1/fixtures/schedule-share-v1.txt");

    #[test]
    fn compressed_import_persists_plain_text_and_matches_existing_shares() {
        let compressed = include_str!("../../contracts/v1/fixtures/schedule-share-z1.txt");
        let temp = tempfile::tempdir().unwrap();
        let store = SharedTimetableStore {
            path: temp.path().join("friends.json"),
        };
        let timetable = SharedTimetable::decode(compressed).unwrap();
        store.add("二维码导入", timetable.clone()).unwrap();
        let stored: LibraryFile = serde_json::from_slice(&fs::read(&store.path).unwrap()).unwrap();
        assert_eq!(stored.entries[0].text, FIXTURE.trim());
        assert_eq!(store.load().unwrap()[0].timetable, timetable);
        assert!(store
            .add("原始文本导入", SharedTimetable::decode(FIXTURE).unwrap())
            .is_err());
        let compact = include_str!("../../contracts/v1/fixtures/schedule-share-z2.txt");
        assert!(store
            .add("紧凑码导入", SharedTimetable::decode(compact).unwrap())
            .is_err());
        store.clear().unwrap();
        store
            .add("紧凑码导入", SharedTimetable::decode(compact).unwrap())
            .unwrap();
        let stored: LibraryFile = serde_json::from_slice(&fs::read(&store.path).unwrap()).unwrap();
        assert_eq!(stored.entries[0].text, FIXTURE.trim());
        assert_eq!(store.load().unwrap()[0].timetable, timetable);
    }

    #[test]
    fn import_toggle_remove_and_clear_are_independent_and_transactional() {
        let temp = tempfile::tempdir().unwrap();
        let store = SharedTimetableStore {
            path: temp.path().join("friends.json"),
        };
        let september = SharedTimetable::decode(FIXTURE).unwrap();
        let later = SharedTimetable::decode(&FIXTURE.replace("2026-09-07", "2026-09-21")).unwrap();
        store.add("小林", september.clone()).unwrap();
        let saved = store.add("小张", later).unwrap();
        assert!(store.add("重复导入", september).is_err());
        assert!(store.add("小林", saved[1].timetable.clone()).is_err());

        let date = NaiveDate::from_ymd_opt(2026, 9, 21).unwrap();
        assert!(saved.iter().all(|entry| !entry.enabled));
        let reread = store.load().unwrap();
        assert!(reread.iter().all(|entry| !entry.enabled));
        assert!(courses_on(&reread, date).is_empty());
        store.set_enabled("小林", true).unwrap();
        let reread = store.load().unwrap();
        assert!(reread[0].enabled);
        assert_eq!(courses_on(&reread, date)[0].source, "小林");
        let saved = store.set_enabled("小张", true).unwrap();
        assert_eq!(
            courses_on(&saved, date)
                .iter()
                .map(|row| row.source)
                .collect::<Vec<_>>(),
            ["小张", "小林"]
        );
        let saved = store.set_enabled("小林", false).unwrap();
        let visible = courses_on(&saved, date);
        assert_eq!(visible.len(), 1);
        assert_eq!(visible[0].source, "小张");
        assert!(!store.load().unwrap()[0].enabled);

        let lock = store.lock().unwrap();
        assert!(store.remove("小张").is_err());
        drop(lock);
        assert_eq!(store.remove("小张").unwrap().len(), 1);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(
                fs::metadata(&store.path).unwrap().permissions().mode() & 0o777,
                0o600
            );
        }
        store.clear().unwrap();
        assert!(store.load().unwrap().is_empty());
        assert!(!store.path.exists());
    }

    #[test]
    fn confirmed_deletions_do_not_remove_new_entries_or_same_name_replacements() {
        let temp = tempfile::tempdir().unwrap();
        let store = SharedTimetableStore {
            path: temp.path().join("friends.json"),
        };
        let timetable =
            |date: &str| SharedTimetable::decode(&FIXTURE.replace("2026-09-07", date)).unwrap();
        let preview = store.add("小林", timetable("2026-09-07")).unwrap();
        store.add("小张", timetable("2026-09-14")).unwrap();

        let ConfirmedDeletion::Changed(actual) = store.clear_confirmed(&preview).unwrap() else {
            panic!("the new entry was not in the clear preview");
        };
        assert_eq!(actual.len(), 2);
        assert_eq!(store.load().unwrap().len(), 2);

        store.remove("小林").unwrap();
        let actual = store.add("小林", timetable("2026-09-21")).unwrap();
        assert!(matches!(
            store.remove_confirmed(&preview[0]).unwrap(),
            ConfirmedDeletion::Changed(ref current) if current.len() == 2,
        ));
        let replacement = actual.iter().find(|entry| entry.name == "小林").unwrap();
        let held = store.lock().unwrap();
        assert!(store.remove_confirmed(replacement).is_err());
        drop(held);
        assert!(matches!(
            store.remove_confirmed(replacement).unwrap(),
            ConfirmedDeletion::Applied(ref entries) if entries.len() == 1,
        ));
        let latest = store.load().unwrap();
        assert!(matches!(
            store.clear_confirmed(&latest).unwrap(),
            ConfirmedDeletion::Applied(ref entries) if entries.is_empty(),
        ));
        assert!(store.load().unwrap().is_empty());
    }

    #[test]
    fn stale_interactive_toggle_never_enables_a_same_name_replacement() {
        let temp = tempfile::tempdir().unwrap();
        let store = SharedTimetableStore {
            path: temp.path().join("friends.json"),
        };
        let original = SharedTimetable::decode(FIXTURE).unwrap();
        let shown = store.add("同名好友", original.clone()).unwrap();
        store.remove("同名好友").unwrap();
        let replacement = SharedTimetable::decode(&FIXTURE.replace("数学", "替换课程")).unwrap();
        store.add("同名好友", replacement.clone()).unwrap();
        let (entries, applied) = store.toggle_if_current(&shown[0]).unwrap();
        assert!(!applied);
        assert_eq!(entries[0].timetable, replacement);
        assert!(!entries[0].enabled);
        let (entries, applied) = store.toggle_if_current(&entries[0]).unwrap();
        assert!(applied && entries[0].enabled);
    }

    #[test]
    fn unreadable_library_clear_does_not_delete_a_valid_replacement() {
        let temp = tempfile::tempdir().unwrap();
        let store = SharedTimetableStore {
            path: temp.path().join("friends.json"),
        };
        write_atomically(&store.path, b"bad json").unwrap();
        assert!(store.load().is_err());
        assert!(store.clear_unreadable_confirmed().unwrap());
        let timetable = SharedTimetable::decode(FIXTURE).unwrap();
        store.add("新好友", timetable).unwrap();
        assert!(!store.clear_unreadable_confirmed().unwrap());
        assert_eq!(store.load().unwrap().len(), 1);
    }

    #[cfg(unix)]
    #[test]
    fn a_link_cannot_replace_the_private_library_or_be_cleared_as_data() {
        let temp = tempfile::tempdir().unwrap();
        let store = SharedTimetableStore {
            path: temp.path().join("friends.json"),
        };
        let unrelated = temp.path().join("untouched.txt");
        fs::write(&unrelated, "independent data").unwrap();
        std::os::unix::fs::symlink(&unrelated, &store.path).unwrap();
        assert!(store.load().is_err());
        assert!(store.clear().is_err());
        assert_eq!(fs::read_to_string(unrelated).unwrap(), "independent data");
    }
}
