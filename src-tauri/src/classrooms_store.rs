use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use tauri::{AppHandle, Manager};
use tempfile::NamedTempFile;

use crate::error::{ServiceError, ServiceResult};
use crate::models::{ClassroomsCacheResponse, CLASSROOMS_CACHE_VERSION};
use crate::scoped_cache;

const CLASSROOMS_FILE_NAME: &str = "classrooms.json";

pub const PUBLIC_SCOPE: &str = "public-classrooms-v1";
const PUBLIC_FILE_NAME: &str = "classrooms-public.json";

fn classrooms_path(app: &AppHandle, scope: &str) -> ServiceResult<PathBuf> {
    let directory = app
        .path()
        .app_config_dir()
        .map_err(|error| ServiceError::new(format!("无法定位本地空教室目录：{error}")))?;
    Ok(directory.join(if scope == PUBLIC_SCOPE {
        PUBLIC_FILE_NAME
    } else {
        CLASSROOMS_FILE_NAME
    }))
}

const MAX_CLASSROOMS_CACHE_BYTES: u64 = 8 * 1024 * 1024;

fn read_limited_cache_bytes(
    path: &Path,
    description: &str,
    max_bytes: u64,
) -> ServiceResult<Vec<u8>> {
    let metadata = fs::metadata(path)
        .map_err(|error| ServiceError::new(format!("无法读取{description}：{error}")))?;
    if metadata.len() > max_bytes {
        return Err(ServiceError::new(format!("{description}缓存过大。")));
    }
    fs::read(path).map_err(|error| ServiceError::new(format!("无法读取{description}：{error}")))
}

pub fn load(
    app: &AppHandle,
    account_scope: &str,
) -> ServiceResult<Option<ClassroomsCacheResponse>> {
    load_from_path(&classrooms_path(app, account_scope)?, account_scope)
}

fn load_from_path(
    path: &Path,
    account_scope: &str,
) -> ServiceResult<Option<ClassroomsCacheResponse>> {
    if !path.exists() {
        return Ok(None);
    }

    let bytes = read_limited_cache_bytes(path, "本地空教室信息", MAX_CLASSROOMS_CACHE_BYTES)?;
    if bytes.is_empty() {
        return Ok(None);
    }

    let classrooms: ClassroomsCacheResponse = if account_scope == PUBLIC_SCOPE {
        serde_json::from_slice(&bytes)
            .map_err(|_| ServiceError::new("本地空教室信息格式不正确。"))?
    } else {
        let Some(snapshot) = scoped_cache::decode(&bytes, account_scope, "本地空教室信息")?
        else {
            return Ok(None);
        };
        snapshot
    };
    if classrooms.cache_version < CLASSROOMS_CACHE_VERSION {
        return Ok(None);
    }
    Ok(Some(classrooms))
}

/// The caller holds the local-data generation lock for this whole operation.
/// Read only the matching scope; a corrupt old snapshot must not block a fresh result.
pub fn merge_and_save(
    app: &AppHandle,
    account_scope: &str,
    fetched: ClassroomsCacheResponse,
) -> ServiceResult<ClassroomsCacheResponse> {
    let path = classrooms_path(app, account_scope)?;
    merge_at_path(
        &path,
        account_scope,
        fetched,
        &crate::config::today_in_app_tz().to_string(),
    )
}

fn merge_at_path(
    path: &Path,
    scope: &str,
    fetched: ClassroomsCacheResponse,
    day: &str,
) -> ServiceResult<ClassroomsCacheResponse> {
    if fetched.target_date != day {
        return Err(ServiceError::new("日期已变化，请重新查询。"));
    }
    let previous = load_from_path(path, scope).ok().flatten();
    let merged = crate::classrooms::merge_classroom_snapshots(previous.as_ref(), fetched);
    if merged.campuses.is_empty() {
        return Err(ServiceError::new("当天空教室数据缺少校区。"));
    }
    save_to_path(path, scope, &merged)?;
    Ok(merged)
}

fn save_to_path(
    path: &Path,
    account_scope: &str,
    classrooms: &ClassroomsCacheResponse,
) -> ServiceResult<()> {
    let bytes = if account_scope == PUBLIC_SCOPE {
        serde_json::to_vec(classrooms).map_err(|_| ServiceError::new("无法序列化空教室信息。"))?
    } else {
        scoped_cache::encode(account_scope, classrooms, "本地空教室信息")?
    };
    if bytes.len() as u64 > MAX_CLASSROOMS_CACHE_BYTES {
        return Err(ServiceError::new("本地空教室信息缓存过大。"));
    }
    write_cache_bytes_to_path(path, &bytes)
}

fn write_cache_bytes_to_path(path: &Path, bytes: &[u8]) -> ServiceResult<()> {
    write_cache_bytes_to_path_with(path, bytes, |temporary, bytes| {
        temporary.write_all(bytes)?;
        temporary.flush()?;
        temporary.as_file().sync_all()
    })
}

fn write_cache_bytes_to_path_with<W>(
    path: &Path,
    bytes: &[u8],
    write_temporary: W,
) -> ServiceResult<()>
where
    W: FnOnce(&mut NamedTempFile, &[u8]) -> io::Result<()>,
{
    let parent = path
        .parent()
        .ok_or_else(|| ServiceError::new("本地空教室路径没有父目录。"))?;
    fs::create_dir_all(parent)
        .map_err(|error| ServiceError::new(format!("无法创建本地空教室目录：{error}")))?;
    let mut temporary = NamedTempFile::new_in(parent)
        .map_err(|error| ServiceError::new(format!("无法创建临时空教室文件：{error}")))?;
    write_temporary(&mut temporary, bytes)
        .map_err(|error| ServiceError::new(format!("无法写入临时空教室文件：{error}")))?;
    temporary.persist(path).map_err(|error| {
        ServiceError::new(format!("无法原子替换本地空教室信息：{}", error.error))
    })?;
    Ok(())
}

pub fn clear(app: &AppHandle) -> ServiceResult<()> {
    let clear_file = |scope: &str| {
        let path = classrooms_path(app, scope)?;
        match fs::remove_file(&path) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(error) => Err(ServiceError::new(format!(
                "无法清除本地空教室信息：{error}"
            ))),
        }
    };
    clear_file("").and(clear_file(PUBLIC_SCOPE))
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIXTURE_SCOPE: &str =
        "opaque-v1:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    fn fixture_classrooms() -> ClassroomsCacheResponse {
        serde_json::from_str(include_str!("../../contracts/v1/fixtures/classrooms.json"))
            .expect("valid classrooms fixture")
    }

    #[test]
    fn failed_temporary_classrooms_write_preserves_existing_cache() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let path = directory.path().join(CLASSROOMS_FILE_NAME);
        let old_cache = b"existing classrooms cache";
        fs::write(&path, old_cache).expect("write existing classrooms cache");

        let error = write_cache_bytes_to_path_with(&path, b"replacement", |temporary, bytes| {
            temporary.write_all(&bytes[..1])?;
            Err(io::Error::other("injected classrooms write failure"))
        })
        .expect_err("temporary write must fail");

        assert!(error.message.contains("injected classrooms write failure"));
        assert_eq!(fs::read(&path).unwrap(), old_cache);
    }

    #[test]
    fn successful_classrooms_save_atomically_replaces_existing_cache() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let path = directory.path().join(CLASSROOMS_FILE_NAME);
        fs::write(&path, b"existing classrooms cache").expect("write existing classrooms cache");
        let expected = fixture_classrooms();

        save_to_path(&path, FIXTURE_SCOPE, &expected).expect("replace classrooms cache");

        let bytes = fs::read(&path).expect("read replaced classrooms cache");
        let actual = scoped_cache::decode::<ClassroomsCacheResponse>(
            &bytes,
            FIXTURE_SCOPE,
            "本地空教室信息",
        )
        .expect("decode replaced classrooms cache")
        .expect("matching classrooms cache");
        assert_eq!(
            serde_json::to_value(actual).unwrap(),
            serde_json::to_value(expected).unwrap()
        );
    }

    #[test]
    fn guest_cache_is_separate_and_never_decodes_the_saved_accounts_envelope() {
        let directory = tempfile::tempdir().unwrap();
        let guest = directory.path().join(PUBLIC_FILE_NAME);
        let account = directory.path().join(CLASSROOMS_FILE_NAME);
        let snapshot = fixture_classrooms();
        save_to_path(&account, FIXTURE_SCOPE, &snapshot).unwrap();
        save_to_path(&guest, PUBLIC_SCOPE, &snapshot).unwrap();
        assert_eq!(
            load_from_path(&guest, PUBLIC_SCOPE)
                .unwrap()
                .unwrap()
                .target_date,
            snapshot.target_date
        );
        assert!(load_from_path(&account, PUBLIC_SCOPE).is_err());
        assert!(load_from_path(&guest, FIXTURE_SCOPE).unwrap().is_none());
        assert!(!fs::read_to_string(guest).unwrap().contains("account_scope"));
    }

    #[test]
    fn oversized_classrooms_cache_is_rejected_before_reading() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let path = directory.path().join(CLASSROOMS_FILE_NAME);
        fs::write(&path, vec![b' '; MAX_CLASSROOMS_CACHE_BYTES as usize + 1])
            .expect("write oversized classrooms cache");
        let error = read_limited_cache_bytes(&path, "本地空教室信息", MAX_CLASSROOMS_CACHE_BYTES)
            .expect_err("oversized classrooms cache must be rejected");
        assert_eq!(error.message, "本地空教室信息缓存过大。");
    }

    #[test]
    fn partial_writes_preserve_only_current_day_and_account() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join(CLASSROOMS_FILE_NAME);
        let all = fixture_classrooms();
        let day = all.target_date.as_str();
        let mut east = all.clone();
        east.campuses.truncate(1);
        let mut west = all.clone();
        west.campuses.remove(0);
        let first = merge_at_path(&path, FIXTURE_SCOPE, west.clone(), day).unwrap();
        assert_eq!(first.campuses.len(), 1);
        assert_eq!(first.campuses[0].campus_id, "04");
        let updated = merge_at_path(&path, FIXTURE_SCOPE, east.clone(), day).unwrap();
        assert_eq!(updated.campuses.len(), 2);
        let bytes = fs::read(&path).unwrap();
        assert!(merge_at_path(&path, FIXTURE_SCOPE, west.clone(), "2026-08-04").is_err());
        assert_eq!(fs::read(&path).unwrap(), bytes);
        let other_scope = crate::scoped_cache::new_account_scope().unwrap();
        let current = merge_at_path(&path, &other_scope, east, day).unwrap();
        assert_eq!(current.campuses.len(), 1);
        assert_eq!(current.campuses[0].campus_id, "01");
        assert!(load_from_path(&path, FIXTURE_SCOPE).unwrap().is_none());
        fs::write(&path, b"damaged").unwrap();
        let repaired = merge_at_path(&path, &other_scope, west, day).unwrap();
        assert_eq!(repaired.campuses.len(), 1);
        assert_eq!(repaired.campuses[0].campus_id, "04");
    }
}
