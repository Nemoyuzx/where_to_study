//! Atomic read-modify-write operations for the CLI and TUI's account-scoped course edits.
use crate::course_deletions::{self, CourseDeletion};
use crate::error::{ServiceError, ServiceResult};
use crate::schedule_share::read_text;
use crate::scoped_cache;
use crate::terminal_data::lock_private_file;
use std::fs::{self, File};
use std::io;
use std::path::Path;

pub fn add(path: &Path, scope: &str, rule: CourseDeletion) -> ServiceResult<Vec<CourseDeletion>> {
    update(path, scope, |records| {
        if !records.iter().any(|existing| existing.id == rule.id) {
            records.push(rule);
        }
        Ok(())
    })
}

pub fn remove(path: &Path, scope: &str, id: &str) -> ServiceResult<Vec<CourseDeletion>> {
    update(path, scope, |records| {
        let Some(index) = records.iter().position(|record| record.id == id) else {
            return Err(ServiceError::new("当前账号中没有该课程删除记录。"));
        };
        records.remove(index);
        Ok(())
    })
}

fn update(
    path: &Path,
    scope: &str,
    operation: impl FnOnce(&mut Vec<CourseDeletion>) -> ServiceResult<()>,
) -> ServiceResult<Vec<CourseDeletion>> {
    if !scoped_cache::is_valid_account_scope(scope) {
        return Err(ServiceError::new(
            "请先保存账号，以启用隔离的课程删除记录。",
        ));
    }
    let lock_path = path.with_extension("lock");
    let _lock = lock_private_file(&lock_path).map_err(|error| {
        if error.kind() == io::ErrorKind::WouldBlock {
            ServiceError::new("另一终端正在更新课程删除记录，请稍后重试。")
        } else {
            ServiceError::new(format!("无法锁定课程删除记录：{error}"))
        }
    })?;
    // Existing readers treat an unknown account scope as an empty cache. A writer must not
    // replace another account's file, even when accidentally given its path.
    let exists = match fs::symlink_metadata(path) {
        Ok(metadata) if metadata.is_file() => true,
        Ok(_) => return Err(ServiceError::new("课程删除记录必须为普通文件。")),
        Err(error) if error.kind() == io::ErrorKind::NotFound => false,
        Err(error) => return Err(ServiceError::new(format!("无法读取课程删除记录：{error}"))),
    };
    let mut records = course_deletions::load(path, scope)?;
    if exists && records.is_empty() {
        let file = File::open(path)
            .map_err(|error| ServiceError::new(format!("无法读取课程删除记录：{error}")))?;
        let text = read_text(file, 1024 * 1024)?;
        if scoped_cache::decode::<Vec<CourseDeletion>>(text.as_bytes(), scope, "课程删除记录")?
            .is_none()
        {
            return Err(ServiceError::new(
                "课程删除记录的账号或版本不匹配，无法修改。",
            ));
        }
    }
    operation(&mut records)?;
    course_deletions::save(path, scope, &records)?;
    Ok(records)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(id: &str, term: &str) -> CourseDeletion {
        CourseDeletion {
            id: id.into(),
            term_id: term.into(),
            source_course_id: "synthetic".into(),
            name: "合成课程".into(),
            teacher: String::new(),
            date: None,
            start_slot: 0,
            end_slot: 0,
        }
    }

    #[test]
    fn edits_keep_other_terms_and_accounts_and_can_retry_after_a_lock() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("first.json");
        let other_path = temp.path().join("second.json");
        let scope = scoped_cache::new_account_scope().unwrap();
        let other = scoped_cache::new_account_scope().unwrap();
        let first = rule("first", "old-term");
        let later = rule("later", "new-term");
        let unrelated = rule("unrelated", "other-account");
        assert_eq!(
            add(&path, &scope, first.clone()).unwrap(),
            std::slice::from_ref(&first)
        );
        let held = lock_private_file(&path.with_extension("lock")).unwrap();
        assert!(add(&path, &scope, later.clone()).is_err());
        assert_eq!(
            add(&other_path, &other, unrelated.clone()).unwrap(),
            std::slice::from_ref(&unrelated)
        );
        drop(held);
        assert_eq!(
            add(&path, &scope, later.clone()).unwrap(),
            [first.clone(), later.clone()]
        );
        assert_eq!(
            add(&path, &scope, later.clone()).unwrap(),
            [first.clone(), later.clone()]
        );
        assert!(add(&path, &other, unrelated.clone()).is_err());
        assert_eq!(
            remove(&path, &scope, &first.id).unwrap(),
            std::slice::from_ref(&later)
        );
        assert!(remove(&path, &scope, &first.id).is_err());
        assert_eq!(course_deletions::load(&path, &scope).unwrap(), [later]);
        assert_eq!(
            course_deletions::load(&other_path, &other).unwrap(),
            [unrelated]
        );
    }
}
