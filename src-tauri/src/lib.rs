pub mod academic;
mod assignment_seen;
pub mod assignments;
pub mod auth;
mod calendar_export;
pub mod campus_info;
pub mod classrooms;
mod classrooms_store;
pub mod config;
mod course_cache_store;
pub mod course_deletions;
#[cfg(not(mobile))]
mod course_reminders;
pub mod credential_store;
pub mod daily_info;
pub mod deadlines;
#[cfg(not(mobile))]
mod desktop_notifications;
mod desktop_update;
pub mod error;
pub mod holidays;
pub mod models;
pub mod qmplus;
pub mod qmplus_feature;
#[cfg(target_os = "linux")]
mod qmplus_linux_ipc;
pub mod qmplus_login;
pub mod qmplus_profile;
#[cfg(not(mobile))]
mod recommender;
pub mod schedule;
mod schedule_store;
pub mod scoped_cache;
pub mod session_cache;
mod settings_store;
pub mod shuttle;

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Mutex;

#[cfg(not(mobile))]
use std::fs;
#[cfg(not(mobile))]
use std::io::Write;
#[cfg(not(mobile))]
use std::path::PathBuf;
#[cfg(not(mobile))]
use std::time::Duration;
#[cfg(not(mobile))]
use tempfile::NamedTempFile;

#[cfg(not(mobile))]
use chrono::{Datelike, Duration as ChronoDuration, NaiveDate, NaiveDateTime, NaiveTime};
#[cfg(not(mobile))]
use tauri::image::Image;
#[cfg(not(mobile))]
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
#[cfg(not(mobile))]
use tauri::tray::TrayIconBuilder;
use tauri::{Emitter, Manager};

use crate::models::{
    AlmanacRequest, AlmanacResponse, AssignmentCalendarResponse, AssignmentDeadlineItem,
    AssignmentsRequest, AssignmentsResponse, CalendarRangeRequest, ClassroomsCacheResponse,
    ClassroomsRequest, CustomDeadlineCalendarRequest, DeadlineCalendarResponse, DeadlineItem,
    DeadlinesRequest, DeadlinesResponse, HolidaysRequest, HolidaysResponse,
    ImportantEventsResponse, MetadataResponse, SaveSettingsRequest, SavedSettings, ScheduleRequest,
    ScheduleResponse, ShuttleBusResponse, WeatherRequest, WeatherResponse,
};

const STALE_LOCAL_DATA_MESSAGE: &str = "本地数据已清除，本次后台结果未保存。";
const ACCOUNT_SCOPE_CLEARED_EVENT: &str = "account-scope:cleared";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct LocalDataGeneration(u64);

#[derive(Debug, PartialEq, Eq)]
enum LocalDataAccessError {
    Stale,
    AccountAccessRevoked,
    Operation(String),
}

impl LocalDataAccessError {
    fn message(self) -> String {
        match self {
            Self::Stale => STALE_LOCAL_DATA_MESSAGE.to_string(),
            Self::AccountAccessRevoked => {
                "本地账号访问已撤销，请先在设置中重新保存账号。".to_string()
            }
            Self::Operation(message) => message,
        }
    }
}

fn finish_remote_holiday_fetch(
    response: HolidaysResponse,
    cache_attempt: Result<(), LocalDataAccessError>,
) -> Result<HolidaysResponse, String> {
    match cache_attempt {
        Ok(()) | Err(LocalDataAccessError::Operation(_)) => Ok(response),
        Err(error) => Err(error.message()),
    }
}

#[derive(Debug, PartialEq, Eq, serde::Serialize)]
struct AccountScopeUpdateError {
    message: String,
    account_scope_cleared: bool,
}

#[derive(Debug, serde::Deserialize)]
struct AccountScopeRequest {
    account_scope: String,
}

#[derive(Clone, serde::Serialize)]
struct ScheduleUpdatedEvent {
    account_scope: String,
}

#[derive(Clone, serde::Serialize)]
struct ClassroomsUpdatedEvent {
    account_scope: String,
}

impl AccountScopeUpdateError {
    fn new(message: String, account_scope_cleared: bool) -> Self {
        Self {
            message,
            account_scope_cleared,
        }
    }
}

struct LocalDataCoordinator {
    generation: AtomicU64,
    account_access_revoked: AtomicBool,
    io_lock: Mutex<()>,
}

impl LocalDataCoordinator {
    const fn new() -> Self {
        Self {
            generation: AtomicU64::new(0),
            account_access_revoked: AtomicBool::new(false),
            io_lock: Mutex::new(()),
        }
    }

    fn begin(&self) -> LocalDataGeneration {
        LocalDataGeneration(self.generation.load(Ordering::Acquire))
    }

    fn with_current<T>(
        &self,
        expected: LocalDataGeneration,
        operation: impl FnOnce() -> Result<T, String>,
    ) -> Result<T, LocalDataAccessError> {
        let _guard = self
            .io_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if self.generation.load(Ordering::Acquire) != expected.0 {
            return Err(LocalDataAccessError::Stale);
        }
        operation().map_err(LocalDataAccessError::Operation)
    }

    fn with_current_account<T>(
        &self,
        expected: LocalDataGeneration,
        operation: impl FnOnce() -> Result<T, String>,
    ) -> Result<T, LocalDataAccessError> {
        let _guard = self
            .io_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if self.generation.load(Ordering::Acquire) != expected.0 {
            return Err(LocalDataAccessError::Stale);
        }
        if self.account_access_revoked.load(Ordering::Acquire) {
            return Err(LocalDataAccessError::AccountAccessRevoked);
        }
        operation().map_err(LocalDataAccessError::Operation)
    }

    fn revoke_and_clear<T>(
        &self,
        persist_revocation: impl FnOnce() -> Result<(), String>,
        operation: impl FnOnce() -> Result<T, String>,
    ) -> Result<T, AccountScopeUpdateError> {
        let _guard = self
            .io_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        persist_revocation().map_err(|message| {
            AccountScopeUpdateError::new(
                message,
                self.account_access_revoked.load(Ordering::Acquire),
            )
        })?;
        self.generation.fetch_add(1, Ordering::AcqRel);
        self.account_access_revoked.store(true, Ordering::Release);
        operation().map_err(|message| AccountScopeUpdateError::new(message, true))
    }

    fn set_account_access_revoked(&self, revoked: bool) {
        let _guard = self
            .io_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        self.account_access_revoked
            .store(revoked, Ordering::Release);
    }

    fn account_access_revoked(&self) -> bool {
        self.account_access_revoked.load(Ordering::Acquire)
    }

    #[cfg(test)]
    fn update_account_scope<P, T>(
        &self,
        prepare: impl FnOnce() -> Result<P, String>,
        scope_changed: impl FnOnce(&P) -> bool,
        persist_revocation: impl FnOnce() -> Result<(), String>,
        revoke_existing_account: impl FnOnce() -> Result<(), String>,
        clear_account_scope: impl FnOnce() -> Result<(), String>,
        commit: impl FnOnce(P) -> Result<T, String>,
    ) -> Result<(T, bool), AccountScopeUpdateError> {
        self.update_account_scope_at(
            self.begin(),
            prepare,
            scope_changed,
            persist_revocation,
            revoke_existing_account,
            clear_account_scope,
            commit,
        )
    }

    #[allow(clippy::too_many_arguments)]
    fn update_account_scope_at<P, T>(
        &self,
        expected: LocalDataGeneration,
        prepare: impl FnOnce() -> Result<P, String>,
        scope_changed: impl FnOnce(&P) -> bool,
        persist_revocation: impl FnOnce() -> Result<(), String>,
        revoke_existing_account: impl FnOnce() -> Result<(), String>,
        clear_account_scope: impl FnOnce() -> Result<(), String>,
        commit: impl FnOnce(P) -> Result<T, String>,
    ) -> Result<(T, bool), AccountScopeUpdateError> {
        let _guard = self
            .io_lock
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if self.generation.load(Ordering::Acquire) != expected.0 {
            return Err(AccountScopeUpdateError::new(
                STALE_LOCAL_DATA_MESSAGE.to_string(),
                true,
            ));
        }
        let plan = prepare().map_err(|message| AccountScopeUpdateError::new(message, false))?;
        let changed = scope_changed(&plan);
        if changed {
            persist_revocation().map_err(|message| AccountScopeUpdateError::new(message, false))?;
            self.generation.fetch_add(1, Ordering::AcqRel);
            self.account_access_revoked.store(true, Ordering::Release);
            revoke_existing_account()
                .map_err(|message| AccountScopeUpdateError::new(message, true))?;
            clear_account_scope().map_err(|message| AccountScopeUpdateError::new(message, true))?;
        }
        match commit(plan) {
            Ok(result) => {
                // Successful commits clear the durable revocation marker,
                // including saves of anonymous settings without credentials.
                self.account_access_revoked.store(false, Ordering::Release);
                Ok((result, changed))
            }
            Err(message) => Err(AccountScopeUpdateError::new(
                message,
                changed || self.account_access_revoked.load(Ordering::Acquire),
            )),
        }
    }
}

fn finalize_account_scope_update<T>(
    update: Result<(T, bool), AccountScopeUpdateError>,
    on_account_scope_cleared: impl FnOnce(),
) -> Result<T, AccountScopeUpdateError> {
    let account_scope_cleared = match &update {
        Ok((_, changed)) => *changed,
        Err(error) => error.account_scope_cleared,
    };
    if account_scope_cleared {
        on_account_scope_cleared();
    }
    update.map(|(result, _)| result)
}

fn finalize_local_data_clear<T>(
    result: Result<T, AccountScopeUpdateError>,
    on_account_data_cleared: impl FnOnce(),
) -> Result<T, AccountScopeUpdateError> {
    if result
        .as_ref()
        .err()
        .is_none_or(|error| error.account_scope_cleared)
    {
        on_account_data_cleared();
    }
    result
}

#[cfg(not(mobile))]
fn reset_account_scope_surfaces<EmitError, TrayError>(
    emit_clear: impl FnOnce() -> Result<(), EmitError>,
    reset_tray: impl FnOnce() -> Result<(), TrayError>,
    hide_tray: impl FnOnce(),
) {
    let _ = emit_clear();
    if reset_tray().is_err() {
        hide_tray();
    }
}

fn notify_account_scope_cleared(app: &tauri::AppHandle) {
    #[cfg(not(mobile))]
    reset_account_scope_surfaces(
        || app.emit(ACCOUNT_SCOPE_CLEARED_EVENT, ()),
        || {
            set_tray_menu(
                app,
                TrayCourseContent::Message("暂无本地课表，请先获取/刷新个人课表。".to_string()),
            )
        },
        || {
            if let Some(tray) = app.tray_by_id("where-to-study-tray") {
                let _ = tray.set_visible(false);
            }
        },
    );

    #[cfg(mobile)]
    let _ = app.emit(ACCOUNT_SCOPE_CLEARED_EVENT, ());
}

static LOCAL_DATA: LocalDataCoordinator = LocalDataCoordinator::new();
static ACADEMIC_CREDENTIAL_REVISION: AtomicU64 = AtomicU64::new(0);

fn academic_credential_revision() -> u64 {
    ACADEMIC_CREDENTIAL_REVISION.load(Ordering::Acquire)
}

fn ensure_academic_credential_revision(expected: u64) -> Result<(), String> {
    if academic_credential_revision() == expected {
        Ok(())
    } else {
        Err("教务凭据已变化，请重新查询。".into())
    }
}
static COURSE_EDITS_REVISION: AtomicU64 = AtomicU64::new(0);
static SCHEDULE_OPTIONS_REVISION: AtomicU64 = AtomicU64::new(0);

fn schedule_options_changed(before: &SavedSettings, after: &SavedSettings) -> bool {
    before.automatic_term_detection_enabled != after.automatic_term_detection_enabled
        || before.term_id != after.term_id
        || before.term_start_date != after.term_start_date
}

fn ensure_schedule_options_revision(expected: u64) -> Result<(), String> {
    if SCHEDULE_OPTIONS_REVISION.load(Ordering::Acquire) == expected {
        Ok(())
    } else {
        Err("学期设置已更改，请重新刷新课表。".into())
    }
}

#[cfg(test)]
#[test]
fn pending_schedule_refresh_is_sensitive_only_to_saved_term_options() {
    let before = SavedSettings::with_defaults();
    let mut after = before.clone();
    after.daily_course_notifications_enabled = !before.daily_course_notifications_enabled;
    assert!(!schedule_options_changed(&before, &after));
    for changed in [
        SavedSettings {
            automatic_term_detection_enabled: !before.automatic_term_detection_enabled,
            ..before.clone()
        },
        SavedSettings {
            term_id: "2026-2027-1".into(),
            ..before.clone()
        },
        SavedSettings {
            term_start_date: "2026-09-14".into(),
            ..before.clone()
        },
    ] {
        assert!(schedule_options_changed(&before, &changed));
    }
}

// Call while holding LOCAL_DATA's account gate: edits advance this revision in
// that same gate, so checking and publishing cannot straddle a successful edit.
fn publish_current_course_content<T>(
    revision: &AtomicU64,
    expected: u64,
    publish: impl FnOnce() -> Result<T, String>,
) -> Result<Option<T>, String> {
    if revision.load(Ordering::SeqCst) != expected {
        return Ok(None);
    }
    publish().map(Some)
}
#[cfg(not(mobile))]
static DESKTOP_SCHEDULER_THREAD: Mutex<Option<std::thread::Thread>> = Mutex::new(None);
#[cfg(not(mobile))]
static DESKTOP_NOTIFICATION_PREFERENCES: Mutex<DesktopNotificationPreferences> =
    Mutex::new(DesktopNotificationPreferences {
        enabled: false,
        minutes: 450,
    });

#[cfg(not(mobile))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct DesktopNotificationPreferences {
    enabled: bool,
    minutes: u16,
}

#[cfg(not(mobile))]
fn desktop_notification_preferences() -> DesktopNotificationPreferences {
    *DESKTOP_NOTIFICATION_PREFERENCES
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

#[cfg(not(mobile))]
fn set_desktop_notification_preferences(
    app: &tauri::AppHandle,
    enabled: bool,
    minutes: u16,
) -> bool {
    let mut current = DESKTOP_NOTIFICATION_PREFERENCES
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let next = DesktopNotificationPreferences {
        enabled,
        minutes: if minutes < 1440 {
            minutes
        } else {
            models::DEFAULT_DAILY_COURSE_NOTIFICATION_MINUTES
        },
    };
    let became_enabled = enabled && !current.enabled;
    if *current != next {
        *current = next;
        if let Err(error) = desktop_notifications::clear_daily(&app.config().identifier) {
            let _ = app.emit(
                "schedule:daily-notification-error",
                format!("旧课程通知清理失败：{error}"),
            );
        }
    }
    wake_desktop_scheduler();
    became_enabled
}

#[cfg(test)]
mod local_data_coordination_tests {
    fn temporary_password() -> String {
        let mut bytes = [0_u8; 16];
        getrandom::fill(&mut bytes).expect("generate random test password");
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }
    use super::*;
    use std::fs;
    use std::sync::atomic::AtomicUsize;
    use std::sync::{mpsc, Arc};
    use std::thread;

    #[tokio::test]
    async fn password_change_after_credential_capture_rejects_before_login() {
        let coordinator = LocalDataCoordinator::new();
        let sessions = session_cache::SessionCache::<usize>::new();
        let generation = coordinator.begin();
        let (account, password, epoch) = coordinator
            .with_current_account(generation, || {
                Ok(("synthetic-account", temporary_password(), sessions.epoch()))
            })
            .unwrap();
        // A same-account password change does not change LOCAL_DATA generation.
        // The independently captured session epoch must still invalidate it.
        coordinator
            .with_current_account(generation, || {
                sessions.clear();
                Ok(())
            })
            .unwrap();
        assert_eq!(coordinator.begin(), generation);
        let stale = sessions
            .run_at(
                epoch,
                account,
                &password,
                || async { panic!("old credentials must not be sent after settings save") },
                |token| async move { Ok(token) },
            )
            .await;
        assert!(stale.is_err());
        let replacement_epoch = coordinator
            .with_current_account(generation, || Ok(sessions.epoch()))
            .unwrap();
        assert_eq!(
            sessions
                .run_at(
                    replacement_epoch,
                    account,
                    &temporary_password(),
                    || async { Ok((42, std::time::Duration::from_secs(60))) },
                    |token| async move { Ok(token) }
                )
                .await
                .unwrap(),
            42
        );
    }

    #[tokio::test]
    async fn account_clear_invalidates_the_epoch_captured_under_account_gate() {
        let coordinator = LocalDataCoordinator::new();
        let sessions = session_cache::SessionCache::<usize>::new();
        let generation = coordinator.begin();
        let epoch = coordinator
            .with_current_account(generation, || Ok(sessions.epoch()))
            .unwrap();
        coordinator
            .revoke_and_clear(
                || Ok(()),
                || {
                    sessions.clear();
                    Ok(())
                },
            )
            .unwrap();
        assert_eq!(
            coordinator.with_current_account(coordinator.begin(), || Ok(sessions.epoch())),
            Err(LocalDataAccessError::AccountAccessRevoked)
        );
        assert!(sessions
            .run_at(
                epoch,
                "old",
                &temporary_password(),
                || async { panic!("cleared account must not restore its session") },
                |token| async move { Ok(token) }
            )
            .await
            .is_err());
    }

    #[test]
    fn edited_courses_reject_an_already_prepared_notification() {
        let revision = AtomicU64::new(1);
        let prepared = revision.load(Ordering::SeqCst);
        revision.fetch_add(1, Ordering::SeqCst);
        let result =
            publish_current_course_content(&revision, prepared, || -> Result<(), String> {
                panic!("a pre-edit notification must not be published")
            })
            .unwrap();
        assert!(result.is_none());
        assert_eq!(
            publish_current_course_content(&revision, 2, || Ok("fresh")).unwrap(),
            Some("fresh")
        );
    }

    #[test]
    fn queued_settings_save_cannot_restore_credentials_after_clear() {
        let coordinator = LocalDataCoordinator::new();
        let queued_generation = coordinator.begin();
        coordinator.revoke_and_clear(|| Ok(()), || Ok(())).unwrap();
        let result: Result<((), bool), AccountScopeUpdateError> = coordinator
            .update_account_scope_at(
                queued_generation,
                || -> Result<(), String> { panic!("stale save read or wrote credentials") },
                |_| false,
                || Ok(()),
                || Ok(()),
                || Ok(()),
                |_| Ok(()),
            );
        assert!(result.unwrap_err().account_scope_cleared);
        assert!(coordinator.account_access_revoked());
    }

    fn write_account_caches(
        directory: &std::path::Path,
    ) -> (std::path::PathBuf, std::path::PathBuf) {
        let schedule = directory.join("schedule.json");
        let classrooms = directory.join("classrooms.json");
        fs::write(&schedule, b"account-a schedule").expect("write schedule cache");
        fs::write(&classrooms, b"account-a classrooms").expect("write classrooms cache");
        (schedule, classrooms)
    }

    fn clear_cache_paths(paths: &[&std::path::Path]) -> Result<(), String> {
        for path in paths {
            if let Err(error) = fs::remove_file(path) {
                if error.kind() != std::io::ErrorKind::NotFound {
                    return Err(error.to_string());
                }
            }
        }
        Ok(())
    }

    fn sample_holiday_response() -> HolidaysResponse {
        HolidaysResponse {
            year: 2026,
            source: "remote".to_string(),
            fetched_at: "2026-01-01T00:00:00+08:00".to_string(),
            items: Vec::new(),
        }
    }

    #[test]
    fn remote_holiday_result_survives_cache_write_failure() {
        let response = sample_holiday_response();
        let result = finish_remote_holiday_fetch(
            response.clone(),
            Err(LocalDataAccessError::Operation(
                "cache unavailable".to_string(),
            )),
        );

        assert_eq!(result.expect("return valid remote response"), response);
    }

    #[test]
    fn stale_remote_holiday_result_is_still_rejected() {
        let result = finish_remote_holiday_fetch(
            sample_holiday_response(),
            Err(LocalDataAccessError::Stale),
        );

        assert_eq!(
            result.expect_err("reject stale response"),
            STALE_LOCAL_DATA_MESSAGE
        );
    }

    #[test]
    fn clear_after_write_removes_disk_and_memory_results() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let path = directory.path().join("cache.json");
        let coordinator = Arc::new(LocalDataCoordinator::new());
        let memory_value = Arc::new(AtomicUsize::new(0));
        let generation = coordinator.begin();
        let (write_started_tx, write_started_rx) = mpsc::channel();
        let (release_write_tx, release_write_rx) = mpsc::channel();

        let writer = {
            let coordinator = Arc::clone(&coordinator);
            let path = path.clone();
            let memory_value = Arc::clone(&memory_value);
            thread::spawn(move || {
                coordinator.with_current(generation, || {
                    fs::write(&path, b"old result").map_err(|error| error.to_string())?;
                    memory_value.store(1, Ordering::Release);
                    write_started_tx.send(()).expect("signal write start");
                    release_write_rx.recv().expect("release write");
                    Ok(())
                })
            })
        };

        write_started_rx.recv().expect("wait for active write");
        let clearer = {
            let coordinator = Arc::clone(&coordinator);
            let path = path.clone();
            let memory_value = Arc::clone(&memory_value);
            thread::spawn(move || {
                coordinator.revoke_and_clear(
                    || Ok(()),
                    || {
                        if path.exists() {
                            fs::remove_file(&path).map_err(|error| error.to_string())?;
                        }
                        memory_value.store(0, Ordering::Release);
                        Ok(())
                    },
                )
            })
        };

        release_write_tx.send(()).expect("finish write");
        assert_eq!(writer.join().expect("join writer"), Ok(()));
        assert_eq!(clearer.join().expect("join clearer"), Ok(()));
        assert!(!path.exists());
        assert_eq!(memory_value.load(Ordering::Acquire), 0);
    }

    #[test]
    fn native_tray_work_can_finish_while_an_async_ipc_command_waits_for_local_data() {
        let coordinator = Arc::new(LocalDataCoordinator::new());
        let generation = coordinator.begin();
        let timeout = std::time::Duration::from_secs(2);
        let (tray_requested, tray_pending) = mpsc::channel();
        let (tray_applied, tray_finished) = mpsc::channel();
        let worker_coordinator = Arc::clone(&coordinator);
        let tray = thread::spawn(move || {
            worker_coordinator.with_current_account(generation, || {
                tray_requested.send(()).unwrap();
                tray_finished
                    .recv_timeout(timeout)
                    .map_err(|e| e.to_string())
            })
        });
        tray_pending.recv_timeout(timeout).unwrap();

        // Match the execution mode used by #[tauri::command(async)]. The
        // simulated native event loop can service a tray callback while the
        // IPC command waits for the same account gate on the runtime worker.
        let (ipc_started, started) = mpsc::channel();
        let (ipc_result, result) = mpsc::channel();
        tauri::async_runtime::spawn(async move {
            ipc_started.send(()).unwrap();
            ipc_result
                .send(coordinator.with_current_account(generation, || Ok(())))
                .unwrap();
        });
        started.recv_timeout(timeout).unwrap();
        assert_eq!(result.try_recv(), Err(mpsc::TryRecvError::Empty));
        tray_applied.send(()).unwrap();
        assert_eq!(result.recv_timeout(timeout).unwrap(), Ok(()));
        assert_eq!(tray.join().unwrap(), Ok(()));
    }

    #[test]
    fn clear_before_write_rejects_stale_disk_and_memory_results() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let path = directory.path().join("cache.json");
        let coordinator = LocalDataCoordinator::new();
        let memory_value = AtomicUsize::new(0);
        let generation = coordinator.begin();

        coordinator
            .revoke_and_clear(
                || Ok(()),
                || {
                    memory_value.store(0, Ordering::Release);
                    Ok(())
                },
            )
            .expect("clear local data");
        let result = coordinator.with_current(generation, || {
            fs::write(&path, b"stale result").map_err(|error| error.to_string())?;
            memory_value.store(1, Ordering::Release);
            Ok(())
        });

        assert_eq!(result, Err(LocalDataAccessError::Stale));
        assert!(!path.exists());
        assert_eq!(memory_value.load(Ordering::Acquire), 0);
    }

    #[test]
    fn clear_before_remote_holiday_result_rejects_cache_save() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let path = directory.path().join("holidays_2026.json");
        let coordinator = LocalDataCoordinator::new();
        let generation = coordinator.begin();
        let response = HolidaysResponse {
            year: 2026,
            source: "https://example.invalid/holidays".to_string(),
            fetched_at: "2026-08-04T08:00:00+08:00".to_string(),
            items: Vec::new(),
        };

        coordinator
            .revoke_and_clear(|| Ok(()), || Ok(()))
            .expect("clear local data");
        let result = coordinator.with_current(generation, || {
            holidays::save_cache_to_path(&path, &response).map_err(|error| error.message)
        });

        assert_eq!(result, Err(LocalDataAccessError::Stale));
        assert!(!path.exists());
    }

    #[test]
    fn account_a_to_b_clears_caches_and_invalidates_old_generation() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let (schedule, classrooms) = write_account_caches(directory.path());
        let coordinator = LocalDataCoordinator::new();
        let account_a_request = coordinator.begin();

        let (saved_account, changed) = coordinator
            .update_account_scope(
                || Ok(("account-a", "account-b")),
                |(old, new)| old != new,
                || Ok(()),
                || Ok(()),
                || clear_cache_paths(&[&schedule, &classrooms]),
                |(_, new)| Ok(new),
            )
            .expect("switch account");

        assert_eq!(saved_account, "account-b");
        assert!(changed);
        assert!(!schedule.exists());
        assert!(!classrooms.exists());
        assert_eq!(
            coordinator.with_current(account_a_request, || Ok(())),
            Err(LocalDataAccessError::Stale)
        );
    }

    #[test]
    fn account_a_to_empty_clears_caches_and_invalidates_old_generation() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let (schedule, classrooms) = write_account_caches(directory.path());
        let coordinator = LocalDataCoordinator::new();
        let account_a_request = coordinator.begin();

        let (saved_account, changed) = coordinator
            .update_account_scope(
                || Ok(("account-a", "")),
                |(old, new)| old != new,
                || Ok(()),
                || Ok(()),
                || clear_cache_paths(&[&schedule, &classrooms]),
                |(_, new)| Ok(new),
            )
            .expect("clear account");

        assert_eq!(saved_account, "");
        assert!(changed);
        assert!(!schedule.exists());
        assert!(!classrooms.exists());
        assert_eq!(
            coordinator.with_current(account_a_request, || Ok(())),
            Err(LocalDataAccessError::Stale)
        );
        assert!(!coordinator.account_access_revoked());
    }

    #[test]
    fn guest_preference_save_does_not_revoke_access_to_saved_preferences() {
        let coordinator = LocalDataCoordinator::new();
        let (_, changed) = coordinator
            .update_account_scope(
                || Ok("guest preferences"),
                |_| false,
                || panic!("saving guest preferences must not revoke an account"),
                || panic!("there are no credentials to delete"),
                || panic!("there is no account scope to clear"),
                Ok,
            )
            .unwrap();
        assert!(!changed);
        assert!(!coordinator.account_access_revoked());
    }

    #[test]
    fn same_account_password_change_preserves_caches_and_generation() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let (schedule, classrooms) = write_account_caches(directory.path());
        let coordinator = LocalDataCoordinator::new();
        let account_a_request = coordinator.begin();
        let clear_called = AtomicUsize::new(0);

        let (_, changed) = coordinator
            .update_account_scope(
                || Ok(("account-a", "account-a")),
                |(old, new)| old != new,
                || Ok(()),
                || Ok(()),
                || {
                    clear_called.fetch_add(1, Ordering::Relaxed);
                    Ok(())
                },
                |_| Ok(()),
            )
            .expect("change password for same account");

        assert!(!changed);
        assert_eq!(clear_called.load(Ordering::Relaxed), 0);
        assert!(schedule.exists());
        assert!(classrooms.exists());
        assert_eq!(
            coordinator.with_current(account_a_request, || Ok("current")),
            Ok("current")
        );
    }

    #[test]
    fn in_flight_account_a_result_cannot_write_after_account_switch() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let stale_path = directory.path().join("schedule.json");
        let coordinator = Arc::new(LocalDataCoordinator::new());
        let account_a_request = coordinator.begin();
        let (remote_started_tx, remote_started_rx) = mpsc::channel();
        let (release_remote_tx, release_remote_rx) = mpsc::channel();

        let writer = {
            let coordinator = Arc::clone(&coordinator);
            let stale_path = stale_path.clone();
            thread::spawn(move || {
                remote_started_tx.send(()).expect("signal remote request");
                release_remote_rx.recv().expect("release remote response");
                coordinator.with_current(account_a_request, || {
                    fs::write(&stale_path, b"stale account-a response")
                        .map_err(|error| error.to_string())
                })
            })
        };

        remote_started_rx.recv().expect("wait for remote request");
        coordinator
            .update_account_scope(
                || Ok(true),
                |changed| *changed,
                || Ok(()),
                || Ok(()),
                || Ok(()),
                |_| Ok(()),
            )
            .expect("switch account while request is active");
        release_remote_tx.send(()).expect("release stale response");

        assert_eq!(
            writer.join().expect("join stale writer"),
            Err(LocalDataAccessError::Stale)
        );
        assert!(!stale_path.exists());
    }

    #[test]
    fn failed_changed_account_commit_remains_fail_closed() {
        let directory = tempfile::tempdir().expect("create temporary directory");
        let (schedule, classrooms) = write_account_caches(directory.path());
        let coordinator = LocalDataCoordinator::new();
        let account_a_request = coordinator.begin();
        let clear_notifications = AtomicUsize::new(0);

        let update = coordinator.update_account_scope(
            || Ok(true),
            |changed| *changed,
            || Ok(()),
            || Ok(()),
            || clear_cache_paths(&[&schedule, &classrooms]),
            |_| Err::<(), _>("credential store unavailable".to_string()),
        );
        let error = finalize_account_scope_update(update, || {
            clear_notifications.fetch_add(1, Ordering::Relaxed);
        })
        .expect_err("changed account commit must fail");

        assert_eq!(error.message, "credential store unavailable");
        assert!(error.account_scope_cleared);
        assert_eq!(clear_notifications.load(Ordering::Relaxed), 1);
        assert!(!schedule.exists());
        assert!(!classrooms.exists());
        assert_eq!(
            coordinator.with_current_account(coordinator.begin(), || Ok(())),
            Err(LocalDataAccessError::AccountAccessRevoked)
        );
        assert_eq!(
            coordinator.with_current(account_a_request, || Ok(())),
            Err(LocalDataAccessError::Stale)
        );
    }

    #[test]
    fn partial_cache_clear_failure_revokes_old_account_until_a_save_succeeds() {
        let coordinator = LocalDataCoordinator::new();
        let revoked_credentials = AtomicBool::new(false);

        let error = coordinator
            .update_account_scope(
                || Ok(true),
                |changed| *changed,
                || Ok(()),
                || {
                    revoked_credentials.store(true, Ordering::Release);
                    Ok(())
                },
                || Err("无法删除旧课表缓存".to_string()),
                |_| Ok(()),
            )
            .expect_err("partial cache clear must fail");

        assert!(error.account_scope_cleared);
        assert!(revoked_credentials.load(Ordering::Acquire));
        assert_eq!(
            coordinator.with_current_account(coordinator.begin(), || Ok("old account data")),
            Err(LocalDataAccessError::AccountAccessRevoked)
        );
    }

    #[test]
    fn failed_local_clear_disables_all_future_account_operations() {
        let coordinator = LocalDataCoordinator::new();

        let error = coordinator
            .revoke_and_clear(
                || Ok(()),
                || Err::<(), _>("credential deletion failed".to_string()),
            )
            .expect_err("clear operation must report the storage failure");

        assert_eq!(error.message, "credential deletion failed");
        assert!(error.account_scope_cleared);
        assert_eq!(
            coordinator.with_current_account(coordinator.begin(), || Ok(())),
            Err(LocalDataAccessError::AccountAccessRevoked)
        );
    }

    #[test]
    fn failed_local_clear_still_notifies_all_account_surfaces() {
        let notifications = AtomicUsize::new(0);

        let error = finalize_local_data_clear(
            Err::<(), _>(AccountScopeUpdateError::new(
                "partial storage failure".into(),
                true,
            )),
            || {
                notifications.fetch_add(1, Ordering::Relaxed);
            },
        )
        .expect_err("partial clear must remain visible to the caller");

        assert_eq!(error.message, "partial storage failure");
        assert_eq!(notifications.load(Ordering::Relaxed), 1);
    }

    #[test]
    fn local_clear_that_cannot_persist_the_revocation_preserves_the_existing_scope() {
        let coordinator = LocalDataCoordinator::new();
        let generation = coordinator.begin();
        let result = coordinator.revoke_and_clear(
            || Err("revocation marker unavailable".into()),
            || -> Result<(), String> {
                panic!("cleanup must not start without a revocation marker")
            },
        );
        let error =
            finalize_local_data_clear(result, || panic!("must not publish an account clear"))
                .expect_err("should surface the revocation write failure");
        assert_eq!(
            coordinator.with_current_account(generation, || Ok(())),
            Ok(())
        );
        assert_eq!(
            serde_json::to_value(error).unwrap(),
            serde_json::json!({
                "message": "revocation marker unavailable",
                "account_scope_cleared": false,
            })
        );
    }

    #[test]
    fn persistent_revocation_failure_keeps_the_existing_account_active() {
        let coordinator = LocalDataCoordinator::new();
        let generation = coordinator.begin();

        let error = coordinator
            .update_account_scope(
                || Ok(true),
                |changed| *changed,
                || Err("revocation marker unavailable".to_string()),
                || panic!("credential deletion must not run"),
                || panic!("cache clear must not run"),
                |_| -> Result<(), String> { panic!("commit must not run") },
            )
            .expect_err("revocation must fail before the transition starts");

        assert!(!error.account_scope_cleared);
        assert_eq!(
            coordinator.with_current_account(generation, || Ok("account-a")),
            Ok("account-a")
        );
    }

    #[test]
    fn successful_saved_account_reenables_access_after_a_local_clear() {
        let coordinator = LocalDataCoordinator::new();
        coordinator
            .revoke_and_clear(|| Ok(()), || Ok(()))
            .expect("clear local data");
        assert!(coordinator.account_access_revoked());

        coordinator
            .update_account_scope(
                || Ok("account-a"),
                |_| false,
                || panic!("same account recovery does not revoke twice"),
                || panic!("same account recovery does not delete credentials"),
                || panic!("same account recovery does not clear twice"),
                |_| Ok(()),
            )
            .expect("save account after local clear");

        assert_eq!(
            coordinator.with_current_account(coordinator.begin(), || Ok("available")),
            Ok("available")
        );
    }

    #[test]
    fn account_scope_validation_rejects_unsaved_accounts_and_event_is_scope_only() {
        let saved_scope = scoped_cache::new_account_scope().expect("saved scope");
        let other_scope = scoped_cache::new_account_scope().expect("other scope");

        assert!(validate_account_scope_match(&saved_scope, &saved_scope).is_ok());
        assert!(validate_account_scope_match(&other_scope, &saved_scope).is_err());

        let event = serde_json::to_value(ScheduleUpdatedEvent {
            account_scope: saved_scope.clone(),
        })
        .expect("serialize schedule event");
        assert_eq!(event["account_scope"], saved_scope);
        assert!(event.get("schedule").is_none());
        assert!(event.get("courses").is_none());

        let classrooms_event = serde_json::to_value(ClassroomsUpdatedEvent {
            account_scope: saved_scope,
        })
        .expect("serialize classrooms event");
        assert!(classrooms_event.get("classrooms").is_none());
        assert!(classrooms_event.get("campuses").is_none());
    }

    #[cfg(not(mobile))]
    #[test]
    fn account_scope_surface_failures_hide_stale_tray_content() {
        let tray_hides = AtomicUsize::new(0);

        reset_account_scope_surfaces(
            || Err::<(), _>("event unavailable"),
            || Err::<(), _>("tray menu unavailable"),
            || {
                tray_hides.fetch_add(1, Ordering::Relaxed);
            },
        );

        assert_eq!(tray_hides.load(Ordering::Relaxed), 1);
    }

    #[cfg(not(mobile))]
    #[test]
    fn successful_clear_event_resets_the_tray_without_hiding_it() {
        reset_account_scope_surfaces(
            || Ok::<(), ()>(()),
            || Ok::<(), ()>(()),
            || panic!("successful tray reset must not hide the tray"),
        );
    }
}

#[tauri::command]
fn get_metadata() -> MetadataResponse {
    let (default_term_id, default_term_start_date) = config::default_term();
    MetadataResponse {
        campuses: config::campuses_payload(),
        slots: config::slot_payload(),
        default_term_id,
        default_term_start_date,
        supports_calendar_import: calendar_export::is_supported(),
        desktop_update_platform: desktop_update::platform().map(str::to_owned),
        desktop_automatic_updates: desktop_update::supports_automatic_checks(),
        app_version: env!("CARGO_PKG_VERSION").to_owned(),
    }
}

#[tauri::command]
async fn load_saved_settings(app: tauri::AppHandle) -> Result<SavedSettings, String> {
    let generation = LOCAL_DATA.begin();
    tauri::async_runtime::spawn_blocking(move || load_saved_settings_sync(app, generation))
        .await
        .map_err(|e| e.to_string())?
}

fn load_saved_settings_sync(
    app: tauri::AppHandle,
    generation: LocalDataGeneration,
) -> Result<SavedSettings, String> {
    LOCAL_DATA
        .with_current(generation, || {
            if LOCAL_DATA.account_access_revoked()
                || settings_store::account_access_revoked(&app).map_err(|error| error.message)?
            {
                // QMplus has an independent feature preference and account.
                // Academic revocation only suppresses the ordinary settings.
                let mut settings = SavedSettings::with_defaults();
                settings.qmplus_enabled = qmplus_feature::enabled(&app).unwrap_or(false);
                return Ok(settings);
            }
            settings_store::load(&app).map_err(|error| error.message)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn save_saved_settings(
    app: tauri::AppHandle,
    payload: SaveSettingsRequest,
) -> Result<SavedSettings, AccountScopeUpdateError> {
    let generation = LOCAL_DATA.begin();
    tauri::async_runtime::spawn_blocking(move || save_saved_settings_sync(app, payload, generation))
        .await
        .map_err(|e| AccountScopeUpdateError::new(e.to_string(), false))?
}

fn save_saved_settings_sync(
    app: tauri::AppHandle,
    payload: SaveSettingsRequest,
    generation: LocalDataGeneration,
) -> Result<SavedSettings, AccountScopeUpdateError> {
    let update = LOCAL_DATA.update_account_scope_at(
        generation,
        || settings_store::prepare_save(payload).map_err(|error| error.message),
        |plan| plan.account_changed(),
        || settings_store::mark_account_access_revoked(&app).map_err(|error| error.message),
        || {
            classrooms::clear_session();
            credential_store::save(&credential_store::Credentials::default())
                .map_err(|error| error.message)
        },
        || clear_account_scoped_caches(&app),
        |plan| {
            if plan.academic_credentials_changed() {
                classrooms::clear_session();
                ACADEMIC_CREDENTIAL_REVISION.fetch_add(1, Ordering::AcqRel);
            }
            let assignment_credentials_changed = plan.assignment_credentials_changed();
            if assignment_credentials_changed {
                assignments::clear_cache();
                course_cache_store::rotate_cloud_owner(&app)?;
            }
            // Invalidate before attempting the secure-store transaction: a
            // failed settings write followed by a failed rollback is uncertain.
            let previous_settings = settings_store::load_preferences(&app).ok();
            let saved = settings_store::commit_save(&app, plan).map_err(|error| error.message)?;
            if previous_settings
                .as_ref()
                .is_none_or(|old| schedule_options_changed(old, &saved))
            {
                SCHEDULE_OPTIONS_REVISION.fetch_add(1, Ordering::AcqRel);
            }
            settings_store::clear_account_access_revoked(&app).map_err(|error| error.message)?;
            Ok(saved)
        },
    );

    let result = finalize_account_scope_update(update, || notify_account_scope_cleared(&app));
    #[cfg(not(mobile))]
    match &result {
        Ok(settings) => {
            course_reminders::configure(&app, settings);
            if set_desktop_notification_preferences(
                &app,
                settings.daily_course_notifications_enabled,
                settings.daily_course_notification_minutes,
            ) {
                desktop_notifications::request_permission();
            }
        }
        Err(error) if error.account_scope_cleared => {
            course_reminders::configure(&app, &SavedSettings::with_defaults());
            set_desktop_notification_preferences(
                &app,
                false,
                models::DEFAULT_DAILY_COURSE_NOTIFICATION_MINUTES,
            );
        }
        Err(_) => {}
    }
    result
}

fn clear_account_scoped_caches(app: &tauri::AppHandle) -> Result<(), String> {
    classrooms::clear_session();
    ACADEMIC_CREDENTIAL_REVISION.fetch_add(1, Ordering::AcqRel);
    let mut errors = Vec::new();
    #[cfg(not(mobile))]
    if let Err(error) = desktop_notifications::clear(&app.config().identifier) {
        errors.push(format!("课程通知清理失败：{error}"));
    }
    assignments::clear_cache();
    if let Err(error) = course_cache_store::rotate_cloud_owner(app) {
        errors.push(error);
    }
    if let Err(error) = schedule_store::clear(app) {
        errors.push(error.message);
    }
    if let Err(error) = classrooms_store::clear(app) {
        errors.push(error.message);
    }
    if let Err(error) = calendar_export::clear(app) {
        errors.push(error.message);
    }
    #[cfg(not(mobile))]
    if let Err(error) = clear_desktop_task_state(app) {
        errors.push(error);
    }
    #[cfg(not(mobile))]
    if let Err(error) = course_reminders::clear(app) {
        errors.push(error);
    }
    if errors.is_empty() {
        Ok(())
    } else {
        Err(errors.join("；"))
    }
}

#[tauri::command]
async fn clear_local_data(
    app: tauri::AppHandle,
) -> Result<LocalDataClearResult, AccountScopeUpdateError> {
    qmplus_feature::set(&app, false)
        .map_err(|message| AccountScopeUpdateError::new(message, false))?;
    let restart_required =
        qmplus_clear_restart_required(qmplus::disconnect_qmplus(app.clone()).await)
            .map_err(|message| AccountScopeUpdateError::new(message, false))?;
    tauri::async_runtime::spawn_blocking(move || clear_local_data_sync(app))
        .await
        .map_err(|error| {
            AccountScopeUpdateError::new(error.to_string(), LOCAL_DATA.account_access_revoked())
        })??;
    Ok(LocalDataClearResult {
        cleared: true,
        restart_required,
    })
}

#[derive(serde::Serialize)]
struct LocalDataClearResult {
    cleared: bool,
    restart_required: bool,
}

fn qmplus_clear_restart_required(clearing: Result<(), String>) -> Result<bool, String> {
    match clearing {
        Ok(_) => Ok(false),
        Err(error) if error == qmplus_profile::RESTART_REQUIRED => Ok(true),
        Err(error) => Err(error),
    }
}

#[cfg(test)]
#[test]
fn local_data_clear_exposes_the_qmplus_restart_gate_without_swallowing_other_errors() {
    assert_eq!(qmplus_clear_restart_required(Ok(())), Ok(false));
    assert_eq!(
        qmplus_clear_restart_required(Err(qmplus_profile::RESTART_REQUIRED.into())),
        Ok(true)
    );
    assert_eq!(
        qmplus_clear_restart_required(Err("not authorized".into())),
        Err("not authorized".into())
    );
    let result = LocalDataClearResult {
        cleared: true,
        restart_required: true,
    };
    assert_eq!(
        serde_json::to_value(result).unwrap(),
        serde_json::json!({
            "cleared": true, "restart_required": true,
        })
    );
}

fn clear_local_data_sync(app: tauri::AppHandle) -> Result<(), AccountScopeUpdateError> {
    let result = LOCAL_DATA.revoke_and_clear(
        || settings_store::mark_account_access_revoked(&app).map_err(|error| error.message),
        || {
            // Invalidate inside the same account gate used to capture request
            // credentials and epochs. Otherwise a request can start between
            // clear_session() and account revocation with the cleared epoch.
            classrooms::clear_session();
            ACADEMIC_CREDENTIAL_REVISION.fetch_add(1, Ordering::AcqRel);
            let mut errors = Vec::new();
            if let Err(error) = qmplus_login::clear(&app) {
                errors.push(error);
            }
            #[cfg(not(mobile))]
            if let Err(error) = desktop_notifications::clear(&app.config().identifier) {
                errors.push(format!("课程通知清理失败：{error}"));
            }
            assignments::clear_cache();
            if let Err(error) = course_cache_store::rotate_cloud_owner(&app) {
                errors.push(error);
            }
            if let Err(error) = credential_store::save(&credential_store::Credentials::default()) {
                errors.push(error.message);
            }
            if let Err(error) = calendar_export::clear(&app) {
                errors.push(error.message);
            }
            #[cfg(not(mobile))]
            if let Err(error) = clear_desktop_task_state(&app) {
                errors.push(error);
            }
            #[cfg(not(mobile))]
            if let Err(error) = course_reminders::clear(&app) {
                errors.push(error);
            }
            if let Err(error) = settings_store::clear_local_files_preserving_revocation(&app) {
                errors.push(error.message);
            }

            if errors.is_empty() {
                Ok(())
            } else {
                Err(errors.join("；"))
            }
        },
    );
    finalize_local_data_clear(result, || {
        notify_account_scope_cleared(&app);
        #[cfg(not(mobile))]
        {
            course_reminders::configure(&app, &SavedSettings::with_defaults());
            set_desktop_notification_preferences(
                &app,
                false,
                models::DEFAULT_DAILY_COURSE_NOTIFICATION_MINUTES,
            );
        }
    })
}

#[derive(serde::Deserialize)]
struct CampusServiceHoursRequest {
    campus: String,
    date: Option<String>,
    time: Option<String>,
    #[serde(default)]
    refresh: bool,
}

#[tauri::command]
async fn get_campus_service_hours(
    payload: CampusServiceHoursRequest,
) -> Result<campus_info::CampusServiceHours, String> {
    let date = payload.date.as_deref();
    let time = payload.time.as_deref();
    if payload.refresh {
        campus_info::refresh_campus_service_hours(&payload.campus, date, time).await
    } else {
        campus_info::fetch_campus_service_hours(&payload.campus, date, time).await
    }
}

#[derive(serde::Deserialize)]
struct ClassroomForecastRequest {
    campus: String,
    date: Option<String>,
}

#[tauri::command]
async fn get_classroom_forecast(
    payload: ClassroomForecastRequest,
) -> Result<campus_info::ClassroomForecast, String> {
    campus_info::fetch_classroom_forecast(&payload.campus, payload.date.as_deref()).await
}

#[tauri::command]
async fn load_saved_schedule(app: tauri::AppHandle) -> Result<Option<ScheduleResponse>, String> {
    let generation = LOCAL_DATA.begin();
    tauri::async_runtime::spawn_blocking(move || load_saved_schedule_sync(app, generation))
        .await
        .map_err(|e| e.to_string())?
}

fn load_saved_schedule_sync(
    app: tauri::AppHandle,
    generation: LocalDataGeneration,
) -> Result<Option<ScheduleResponse>, String> {
    LOCAL_DATA
        .with_current_account(generation, || load_current_schedule(&app))
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn load_saved_schedule_for_scope(
    app: tauri::AppHandle,
    payload: AccountScopeRequest,
) -> Result<Option<ScheduleResponse>, String> {
    let generation = LOCAL_DATA.begin();
    tauri::async_runtime::spawn_blocking(move || {
        load_saved_schedule_for_scope_sync(app, payload, generation)
    })
    .await
    .map_err(|e| e.to_string())?
}

fn load_saved_schedule_for_scope_sync(
    app: tauri::AppHandle,
    payload: AccountScopeRequest,
    generation: LocalDataGeneration,
) -> Result<Option<ScheduleResponse>, String> {
    LOCAL_DATA
        .with_current_account(generation, || {
            let current_scope = require_saved_account_scope()?;
            validate_account_scope_match(&payload.account_scope, &current_scope)?;
            load_schedule_for_scope(&app, &current_scope)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn load_saved_classrooms(
    app: tauri::AppHandle,
) -> Result<Option<ClassroomsCacheResponse>, String> {
    let generation = LOCAL_DATA.begin();
    tauri::async_runtime::spawn_blocking(move || load_saved_classrooms_sync(app, generation))
        .await
        .map_err(|e| e.to_string())?
}

fn load_saved_classrooms_sync(
    app: tauri::AppHandle,
    generation: LocalDataGeneration,
) -> Result<Option<ClassroomsCacheResponse>, String> {
    LOCAL_DATA
        .with_current(generation, || load_current_classrooms(&app, None))
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn load_saved_classrooms_for_scope(
    app: tauri::AppHandle,
    payload: AccountScopeRequest,
) -> Result<Option<ClassroomsCacheResponse>, String> {
    let generation = LOCAL_DATA.begin();
    tauri::async_runtime::spawn_blocking(move || {
        load_saved_classrooms_for_scope_sync(app, payload, generation)
    })
    .await
    .map_err(|e| e.to_string())?
}

fn load_saved_classrooms_for_scope_sync(
    app: tauri::AppHandle,
    payload: AccountScopeRequest,
    generation: LocalDataGeneration,
) -> Result<Option<ClassroomsCacheResponse>, String> {
    LOCAL_DATA
        .with_current(generation, || {
            load_current_classrooms(&app, Some(&payload.account_scope))
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn fetch_schedule(
    app: tauri::AppHandle,
    mut payload: ScheduleRequest,
) -> Result<ScheduleResponse, String> {
    let generation = LOCAL_DATA.begin();
    let (account_scope, credential_revision, schedule_options_revision, session_epoch) = LOCAL_DATA
        .with_current_account(generation, || {
            settings_store::apply_saved_credentials(&mut payload.account, &mut payload.password)
                .map_err(|error| error.message)?;
            let request_scope = request_account_scope(&payload.account)?;
            let saved_scope = require_saved_account_scope()?;
            validate_account_scope_match(&request_scope, &saved_scope)?;
            Ok((
                request_scope,
                academic_credential_revision(),
                SCHEDULE_OPTIONS_REVISION.load(Ordering::Acquire),
                classrooms::session_epoch(),
            ))
        })
        .map_err(LocalDataAccessError::message)?;
    let mut schedule = schedule::fetch_schedule_at(session_epoch, &payload)
        .await
        .map_err(|error| error.message)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            ensure_academic_credential_revision(credential_revision)?;
            ensure_schedule_options_revision(schedule_options_revision)?;
            let previous =
                schedule_store::load_raw(&app, &account_scope).map_err(|error| error.message)?;
            academic::merge_exam_fallback(&mut schedule, previous.as_ref());
            schedule_store::save(&app, &account_scope, &schedule).map_err(|error| error.message)?;
            COURSE_EDITS_REVISION.fetch_add(1, Ordering::SeqCst);
            #[cfg(not(mobile))]
            wake_desktop_scheduler();
            #[cfg(not(mobile))]
            let _ = app.emit(
                "schedule:updated",
                ScheduleUpdatedEvent {
                    account_scope: account_scope.clone(),
                },
            );
            Ok(())
        })
        .map_err(LocalDataAccessError::message)?;
    let rules = LOCAL_DATA
        .with_current_account(generation, || {
            ensure_academic_credential_revision(credential_revision)?;
            ensure_schedule_options_revision(schedule_options_revision)?;
            let path = schedule_store::deletion_path(&app).map_err(|error| error.message)?;
            course_deletions::load(&path, &account_scope).map_err(|error| error.message)
        })
        .map_err(LocalDataAccessError::message)?;
    #[cfg(not(mobile))]
    refresh_tray_courses(app.clone(), true);
    Ok(course_deletions::apply(&schedule, &rules))
}

#[derive(serde::Deserialize)]
struct CourseEditRequest {
    account: String,
    term_id: String,
    course_id: String,
    date: Option<String>,
}

#[derive(serde::Serialize)]
struct CourseEditsResponse {
    schedule: Option<ScheduleResponse>,
    deletions: Vec<course_deletions::CourseDeletion>,
}

fn course_edits_response(
    app: &tauri::AppHandle,
    scope: &str,
) -> Result<CourseEditsResponse, String> {
    let path = schedule_store::deletion_path(app).map_err(|error| error.message)?;
    let deletions = course_deletions::load(&path, scope).map_err(|error| error.message)?;
    // Retain the normal active-term visibility checks as well as edit filters.
    Ok(CourseEditsResponse {
        schedule: load_schedule_for_scope(app, scope)?,
        deletions,
    })
}

// The tray worker publishes under LOCAL_DATA and waits for the native UI
// thread. Commands acquiring that gate also need to run off the UI thread.
#[tauri::command(async)]
fn load_course_deletions(app: tauri::AppHandle) -> Result<CourseEditsResponse, String> {
    let generation = LOCAL_DATA.begin();
    LOCAL_DATA
        .with_current_account(generation, || {
            let Some(scope) = saved_account_scope()? else {
                return Ok(CourseEditsResponse {
                    schedule: None,
                    deletions: vec![],
                });
            };
            course_edits_response(&app, &scope)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command(async)]
fn delete_schedule_course(
    app: tauri::AppHandle,
    payload: CourseEditRequest,
) -> Result<CourseEditsResponse, String> {
    let generation = LOCAL_DATA.begin();
    let response = LOCAL_DATA
        .with_current_account(generation, || {
            let scope = request_account_scope(&Some(payload.account.clone()))?;
            let raw = schedule_store::load_raw(&app, &scope)
                .map_err(|error| error.message)?
                .ok_or_else(|| "请先获取个人课表。".to_string())?;
            if raw.term_id != payload.term_id {
                return Err("学期已变化，请重新选择课程。".into());
            }
            let rule = course_deletions::CourseDeletion::create(
                &raw,
                &payload.course_id,
                payload.date.as_deref(),
            )
            .map_err(|error| error.message)?;
            let path = schedule_store::deletion_path(&app).map_err(|error| error.message)?;
            let mut rules = course_deletions::load(&path, &scope).map_err(|error| error.message)?;
            if !rules.iter().any(|saved| saved.id == rule.id) {
                rules.push(rule);
            }
            course_deletions::save(&path, &scope, &rules).map_err(|error| error.message)?;
            COURSE_EDITS_REVISION.fetch_add(1, Ordering::SeqCst);
            let _ = app.emit(
                "schedule:updated",
                ScheduleUpdatedEvent {
                    account_scope: scope.clone(),
                },
            );
            course_edits_response(&app, &scope)
        })
        .map_err(LocalDataAccessError::message)?;
    refresh_after_course_edit(&app);
    Ok(response)
}

#[tauri::command(async)]
fn restore_schedule_course(
    app: tauri::AppHandle,
    payload: CourseEditRequest,
) -> Result<CourseEditsResponse, String> {
    let generation = LOCAL_DATA.begin();
    let response = LOCAL_DATA
        .with_current_account(generation, || {
            let scope = request_account_scope(&Some(payload.account.clone()))?;
            let path = schedule_store::deletion_path(&app).map_err(|error| error.message)?;
            let mut rules = course_deletions::load(&path, &scope).map_err(|error| error.message)?;
            rules.retain(|rule| !(rule.id == payload.course_id && rule.term_id == payload.term_id));
            course_deletions::save(&path, &scope, &rules).map_err(|error| error.message)?;
            COURSE_EDITS_REVISION.fetch_add(1, Ordering::SeqCst);
            let _ = app.emit(
                "schedule:updated",
                ScheduleUpdatedEvent {
                    account_scope: scope.clone(),
                },
            );
            course_edits_response(&app, &scope)
        })
        .map_err(LocalDataAccessError::message)?;
    refresh_after_course_edit(&app);
    Ok(response)
}

fn refresh_after_course_edit(app: &tauri::AppHandle) {
    #[cfg(not(mobile))]
    {
        // Clear a stale delivered summary. Future tasks and tray contents read
        // the effective local schedule; no already-exported calendar is changed.
        if let Err(error) = desktop_notifications::clear(&app.config().identifier) {
            let _ = app.emit("schedule:daily-notification-error", error.to_string());
        }
        refresh_tray_courses(app.clone(), true);
        wake_desktop_scheduler();
    }
    #[cfg(mobile)]
    let _ = app;
}

#[tauri::command(async)]
fn import_schedule_to_calendar(app: tauri::AppHandle) -> Result<String, String> {
    let generation = LOCAL_DATA.begin();
    LOCAL_DATA
        .with_current_account(generation, || {
            let Some(schedule) = load_current_schedule(&app)? else {
                return Err("请先获取/刷新个人课表，获取成功后会自动保存到本地。".to_string());
            };
            calendar_export::export_and_open(&app, &schedule)
                .map(|path| path.to_string_lossy().to_string())
                .map_err(|error| error.message)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command(async)]
fn import_favorite_deadlines_to_calendar(
    app: tauri::AppHandle,
    items: Vec<DeadlineItem>,
) -> Result<String, String> {
    let generation = LOCAL_DATA.begin();
    LOCAL_DATA
        .with_current(generation, || {
            calendar_export::export_favorites_and_open(&app, &items)
                .map(|path| path.to_string_lossy().to_string())
                .map_err(|error| error.message)
        })
        .map_err(LocalDataAccessError::message)
}

#[derive(serde::Deserialize)]
struct TodayClassroomsRequest {
    campus_id: String,
    target_date: Option<String>,
}

#[tauri::command]
async fn fetch_classrooms(
    app: tauri::AppHandle,
    payload: TodayClassroomsRequest,
) -> Result<ClassroomsCacheResponse, String> {
    fetch_today_classrooms(
        app,
        LOCAL_DATA.begin(),
        Some(payload.campus_id),
        payload.target_date,
        false,
    )
    .await
    .map_err(LocalDataAccessError::message)
}

// Only the saved academic pair can be used for SJD. Never read an old
// keychain item after sign-out, or a draft supplied by the webview.
fn classroom_credentials(app: &tauri::AppHandle) -> Option<credential_store::Credentials> {
    if LOCAL_DATA.account_access_revoked()
        || settings_store::account_access_revoked(app).unwrap_or(true)
    {
        return None;
    }
    load_saved_credentials_with_scope()
        .ok()
        .flatten()
        .filter(|saved| !saved.account.trim().is_empty() && !saved.password.is_empty())
}

fn classroom_scope(saved: Option<&credential_store::Credentials>) -> &str {
    saved.map_or(classrooms_store::PUBLIC_SCOPE, |saved| &saved.account_scope)
}

async fn fetch_today_classrooms(
    app: tauri::AppHandle,
    generation: LocalDataGeneration,
    campus_id: Option<String>,
    target_date: Option<String>,
    notify: bool,
) -> Result<ClassroomsCacheResponse, LocalDataAccessError> {
    let today = config::today_in_app_tz().to_string();
    if target_date.as_ref().is_some_and(|date| date != &today) {
        return Err(LocalDataAccessError::Operation(
            "空教室接口仅支持查询今天的数据。".into(),
        ));
    }
    let owner = app.clone();
    let (request, scope, revision, epoch) = tauri::async_runtime::spawn_blocking(move || {
        LOCAL_DATA.with_current(generation, || {
            let saved = classroom_credentials(&owner);
            let request = ClassroomsRequest {
                account: saved.as_ref().map(|s| s.account.clone()),
                password: saved.as_ref().map(|s| s.password.clone()),
                campus_id,
                target_date: Some(today),
            };
            Ok((
                request,
                classroom_scope(saved.as_ref()).to_owned(),
                academic_credential_revision(),
                classrooms::session_epoch(),
            ))
        })
    })
    .await
    .map_err(|e| LocalDataAccessError::Operation(e.to_string()))??;

    let result = classrooms::fetch_all_classrooms_at(epoch, &request).await;
    drop(request);
    // A public response uses the same generation fence as the authenticated
    // request. Revocation itself permits a fresh, explicitly anonymous query.
    tauri::async_runtime::spawn_blocking(move || {
        LOCAL_DATA.with_current(generation, || {
            ensure_academic_credential_revision(revision)?;
            if epoch != classrooms::session_epoch()
                || (scope != classrooms_store::PUBLIC_SCOPE && LOCAL_DATA.account_access_revoked())
            {
                return Err(STALE_LOCAL_DATA_MESSAGE.to_owned());
            }
            let snapshot = result.map_err(|error| error.message)?;
            let snapshot = classrooms_store::merge_and_save(&app, &scope, snapshot)
                .map_err(|error| error.message)?;
            if notify {
                let _ = app.emit(
                    "classrooms:auto-fetched",
                    ClassroomsUpdatedEvent {
                        account_scope: scope,
                    },
                );
            }
            Ok(snapshot)
        })
    })
    .await
    .map_err(|e| LocalDataAccessError::Operation(e.to_string()))?
}

#[tauri::command]
async fn fetch_holidays(
    app: tauri::AppHandle,
    payload: HolidaysRequest,
) -> Result<HolidaysResponse, String> {
    holidays::validate_fetch_year(payload.year).map_err(|error| error.message)?;
    let generation = LOCAL_DATA.begin();
    let cached = LOCAL_DATA
        .with_current(generation, || {
            Ok(holidays::load_cache(&app, payload.year).ok().flatten())
        })
        .map_err(LocalDataAccessError::message)?;
    if let Some(fresh) = cached
        .as_ref()
        .filter(|data| holidays::cache_is_fresh(data))
    {
        return Ok(fresh.clone());
    }

    match holidays::fetch_remote(payload.year).await {
        Ok(response) => {
            let cache_attempt = LOCAL_DATA.with_current(generation, || {
                holidays::save_cache(&app, &response).map_err(|error| error.message)
            });
            finish_remote_holiday_fetch(response, cache_attempt)
        }
        Err(_) => LOCAL_DATA
            .with_current(generation, || {
                if let Some(snapshot) = cached {
                    return Ok(snapshot);
                }
                holidays::offline_response(payload.year).map_err(|error| error.message)
            })
            .map_err(LocalDataAccessError::message),
    }
}

#[tauri::command]
async fn fetch_weather(payload: WeatherRequest) -> Result<WeatherResponse, String> {
    daily_info::fetch_weather(&payload)
        .await
        .map_err(|error| error.message)
}

#[tauri::command]
async fn fetch_almanac(payload: AlmanacRequest) -> Result<AlmanacResponse, String> {
    daily_info::fetch_almanac(&payload)
        .await
        .map_err(|error| error.message)
}

#[tauri::command]
async fn fetch_deadlines(payload: DeadlinesRequest) -> Result<DeadlinesResponse, String> {
    deadlines::fetch_deadlines(&payload)
        .await
        .map_err(|error| error.message)
}

#[tauri::command]
async fn fetch_important_events() -> Result<ImportantEventsResponse, String> {
    deadlines::fetch_important_events()
        .await
        .map_err(|error| error.message)
}

#[tauri::command]
async fn fetch_shuttle_bus() -> Result<ShuttleBusResponse, String> {
    shuttle::fetch_shuttle_bus()
        .await
        .map_err(|error| error.message)
}

#[tauri::command]
async fn fetch_grade_terms() -> Result<academic::GradeTerms, String> {
    let generation = LOCAL_DATA.begin();
    let (credentials, revision, session_epoch) = LOCAL_DATA
        .with_current_account(generation, || {
            let credentials = load_saved_credentials_with_scope()?
                .ok_or_else(|| "请先在设置中保存教务账号和密码。".to_string())?;
            Ok((
                credentials,
                academic_credential_revision(),
                classrooms::session_epoch(),
            ))
        })
        .map_err(LocalDataAccessError::message)?;
    let response =
        academic::fetch_terms_at(session_epoch, &credentials.account, &credentials.password)
            .await
            .map_err(|e| e.message)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            ensure_academic_credential_revision(revision)?;
            Ok(response)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn fetch_grades(payload: academic::GradeRequest) -> Result<academic::GradeReport, String> {
    let generation = LOCAL_DATA.begin();
    let (credentials, revision, session_epoch) = LOCAL_DATA
        .with_current_account(generation, || {
            let credentials = load_saved_credentials_with_scope()?
                .ok_or_else(|| "请先在设置中保存教务账号和密码。".to_string())?;
            Ok((
                credentials,
                academic_credential_revision(),
                classrooms::session_epoch(),
            ))
        })
        .map_err(LocalDataAccessError::message)?;
    let response = academic::fetch_grades_at(
        session_epoch,
        &credentials.account,
        &credentials.password,
        &payload,
    )
    .await
    .map_err(|e| e.message)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            ensure_academic_credential_revision(revision)?;
            Ok(response)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn fetch_assignments(payload: AssignmentsRequest) -> Result<AssignmentsResponse, String> {
    let generation = LOCAL_DATA.begin();
    let (credentials, credential_revision) = LOCAL_DATA
        .with_current_account(generation, || {
            let credentials = load_saved_credentials_with_scope()?
                .ok_or_else(|| "请先在设置中保存教务账号和密码。".to_string())?;
            Ok((credentials, assignments::credential_revision()))
        })
        .map_err(LocalDataAccessError::message)?;
    let response = assignments::fetch_assignments(
        &payload,
        &credentials.account,
        credentials.assignment_password(),
        &credentials.account_scope,
        credential_revision,
    )
    .await
    .map_err(|error| error.message)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            assignments::ensure_credential_revision(credential_revision)?;
            Ok(response)
        })
        .map_err(LocalDataAccessError::message)
}

#[derive(serde::Deserialize)]
struct AssignmentQueryRequest {
    #[serde(default)]
    force: bool,
    #[serde(default)]
    catalogue: bool,
    #[serde(default)]
    cache_only: bool,
}

#[derive(serde::Serialize)]
#[serde(untagged)]
enum CourseQueryResult {
    Directory(Vec<assignments::CourseRef>),
    Catalogue(Option<course_cache_store::CloudCatalogue>),
}

async fn read_or_fetch_cloud_catalogue(
    app: &tauri::AppHandle,
    force: bool,
    cache_only: bool,
) -> Result<Option<course_cache_store::CloudCatalogue>, String> {
    let generation = LOCAL_DATA.begin();
    let (credentials, revision, epoch) = LOCAL_DATA
        .with_current_account(generation, || {
            let credentials =
                load_saved_credentials_with_scope()?.ok_or("请先在设置中保存教务账号和密码。")?;
            Ok((
                credentials,
                assignments::credential_revision(),
                course_cache_store::cloud_owner(app).ok(),
            ))
        })
        .map_err(LocalDataAccessError::message)?;
    if let Some(epoch) = epoch
        .as_ref()
        .filter(|_| assignments::cached_catalogue(&credentials.account_scope, revision).is_none())
    {
        LOCAL_DATA
            .with_current_account(generation, || {
                assignments::ensure_credential_revision(revision)?;
                if let Some(value) =
                    course_cache_store::load_cloud(app, &credentials.account_scope, epoch)?
                {
                    assignments::restore_catalogue(&credentials.account_scope, revision, value)
                        .map_err(|error| error.message)?;
                }
                Ok(())
            })
            .map_err(LocalDataAccessError::message)?;
    }
    if cache_only {
        return LOCAL_DATA
            .with_current_account(generation, || {
                assignments::ensure_credential_revision(revision)?;
                Ok(assignments::cached_catalogue(
                    &credentials.account_scope,
                    revision,
                ))
            })
            .map_err(LocalDataAccessError::message);
    }
    let mut value = assignments::fetch_catalogue(
        &credentials.account,
        credentials.assignment_password(),
        &credentials.account_scope,
        revision,
        force,
    )
    .await
    .map_err(|error| error.message)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            assignments::ensure_credential_revision(revision)?;
            value.cache_warning = epoch.as_ref().is_none_or(|epoch| {
                value.new_assignment_ids = course_cache_store::observe_cloud(
                    app,
                    &credentials.account_scope,
                    epoch,
                    &value,
                    false,
                )
                .unwrap_or_default();
                !course_cache_store::save_cloud(app, &credentials.account_scope, epoch, &value)
                    .unwrap_or(false)
            });
            Ok(Some(value))
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn fetch_assignment_list(
    app: tauri::AppHandle,
    payload: AssignmentQueryRequest,
) -> Result<Vec<AssignmentDeadlineItem>, String> {
    Ok(read_or_fetch_cloud_catalogue(&app, payload.force, false)
        .await?
        .map(|value| value.assignments)
        .unwrap_or_default())
}

#[tauri::command]
async fn fetch_course_list(
    app: tauri::AppHandle,
    payload: AssignmentQueryRequest,
) -> Result<CourseQueryResult, String> {
    let value = read_or_fetch_cloud_catalogue(&app, payload.force, payload.cache_only).await?;
    if payload.catalogue || payload.cache_only {
        Ok(CourseQueryResult::Catalogue(value))
    } else {
        Ok(CourseQueryResult::Directory(
            value.map(|value| value.courses).unwrap_or_default(),
        ))
    }
}

#[tauri::command]
async fn fetch_exams(payload: academic::GradeRequest) -> Result<academic::ExamSchedule, String> {
    let generation = LOCAL_DATA.begin();
    let (credentials, revision, session_epoch) = LOCAL_DATA
        .with_current_account(generation, || {
            let credentials = load_saved_credentials_with_scope()?
                .ok_or_else(|| "请先在设置中保存教务账号和密码。".to_string())?;
            Ok((
                credentials,
                academic_credential_revision(),
                classrooms::session_epoch(),
            ))
        })
        .map_err(LocalDataAccessError::message)?;
    let response = academic::fetch_exams_at(
        session_epoch,
        &credentials.account,
        &credentials.password,
        payload.term_id.as_deref(),
    )
    .await
    .map_err(|e| e.message)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            ensure_academic_credential_revision(revision)?;
            Ok(response)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn fetch_deadline_calendar(
    payload: CalendarRangeRequest,
) -> Result<DeadlineCalendarResponse, String> {
    deadlines::fetch_deadline_calendar(&payload)
        .await
        .map_err(|error| error.message)
}

#[tauri::command]
async fn fetch_custom_deadline_calendar(
    payload: CustomDeadlineCalendarRequest,
) -> Result<DeadlineCalendarResponse, String> {
    deadlines::fetch_custom_deadline_calendar(&payload)
        .await
        .map_err(|error| error.message)
}

#[tauri::command]
async fn fetch_assignment_calendar(
    payload: CalendarRangeRequest,
) -> Result<AssignmentCalendarResponse, String> {
    let generation = LOCAL_DATA.begin();
    let (credentials, credential_revision) = LOCAL_DATA
        .with_current_account(generation, || {
            let credentials = load_saved_credentials_with_scope()?
                .ok_or_else(|| "请先在设置中保存教务账号和密码。".to_string())?;
            Ok((credentials, assignments::credential_revision()))
        })
        .map_err(LocalDataAccessError::message)?;
    let response = assignments::fetch_assignment_calendar(
        &payload,
        &credentials.account,
        credentials.assignment_password(),
        &credentials.account_scope,
        credential_revision,
    )
    .await
    .map_err(|error| error.message)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            assignments::ensure_credential_revision(credential_revision)?;
            Ok(response)
        })
        .map_err(LocalDataAccessError::message)
}

#[tauri::command]
async fn set_interface_language(app: tauri::AppHandle, payload: String) -> Result<(), String> {
    if !models::UI_LANGUAGES.contains(&payload.as_str()) {
        return Err("界面语言参数无效。".to_string());
    }
    #[cfg(not(mobile))]
    {
        let locale = models::UI_LANGUAGES
            .iter()
            .position(|value| *value == payload)
            .unwrap_or(0);
        DESKTOP_INTERFACE_LANGUAGE.store(locale, Ordering::SeqCst);
        // A same-locale retry must also acknowledge its actual local menu
        // work, not bypass a previous pending or failed submission.
        refresh_tray_courses_tracked(app, true).await?;
    }
    #[cfg(mobile)]
    let _ = app;
    Ok(())
}

#[cfg(test)]
#[test]
fn interface_language_command_is_authorized_only_in_the_local_main_window() {
    use tauri::ipc::Origin;

    // Exercise the same generated Tauri ACL that handles runtime IPC requests,
    // without opening a window or starting any network/background activity.
    let mut context: tauri::Context<tauri::Wry> = tauri::generate_context!(test = true);
    let authority = context.runtime_authority_mut();
    let command = "set_interface_language";
    assert!(authority
        .resolve_access(command, "main", "main", &Origin::Local)
        .is_some());
    assert!(authority
        .resolve_access(command, "qmplus", "qmplus", &Origin::Local)
        .is_none());
    let remote = Origin::Remote {
        url: tauri::Url::parse("https://qmplus.qmul.ac.uk/my/").unwrap(),
    };
    assert!(authority
        .resolve_access(command, "qmplus", "qmplus", &remote)
        .is_none());
    assert!(authority
        .resolve_access(command, "main", "main", &remote)
        .is_none());
}

#[cfg(not(mobile))]
fn show_main_window(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        let _ = window.unminimize();
        let _ = window.set_focus();
    }
}

#[cfg(not(mobile))]
enum TrayCourseContent {
    Loading,
    Message(String),
    Courses {
        today: TrayDayCourses,
        tomorrow: TrayDayCourses,
    },
}

#[cfg(not(mobile))]
struct TrayDayCourses {
    label: String,
    date: String,
    calendar_week_number: i64,
    week_number: i64,
    courses: Vec<String>,
}

#[cfg(not(mobile))]
fn non_empty_option(value: String) -> Option<String> {
    let trimmed = value.trim().to_string();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed)
    }
}

fn request_account_scope(account: &Option<String>) -> Result<String, String> {
    let requested_account = account
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .ok_or_else(|| "请输入教务账号。".to_string())?;
    let credentials = load_saved_credentials_with_scope()?
        .ok_or_else(|| "请先在设置中保存教务账号。".to_string())?;
    if credentials.account.trim() != requested_account {
        return Err("当前查询账号尚未保存，请先在设置中保存后再获取数据。".to_string());
    }
    Ok(credentials.account_scope.clone())
}

fn saved_account_scope() -> Result<Option<String>, String> {
    Ok(load_saved_credentials_with_scope()?.map(|credentials| credentials.account_scope.clone()))
}

fn load_saved_credentials_with_scope() -> Result<Option<credential_store::Credentials>, String> {
    let Some(mut credentials) = credential_store::load().map_err(|error| error.message)? else {
        return Ok(None);
    };
    if credentials.account.trim().is_empty() {
        return Ok(None);
    }
    if !scoped_cache::is_valid_account_scope(&credentials.account_scope) {
        credentials.account_scope =
            scoped_cache::new_account_scope().map_err(|error| error.message)?;
        credential_store::save(&credentials).map_err(|error| error.message)?;
    }
    Ok(Some(credentials))
}

fn require_saved_account_scope() -> Result<String, String> {
    saved_account_scope()?.ok_or_else(|| "请先在设置中保存教务账号。".to_string())
}

fn validate_account_scope_match(request_scope: &str, saved_scope: &str) -> Result<(), String> {
    if request_scope == saved_scope {
        Ok(())
    } else {
        Err("当前查询账号尚未保存，请先在设置中保存后再获取数据。".to_string())
    }
}

fn visible_cached_schedule(
    schedule: Option<ScheduleResponse>,
    automatic_term_detection_enabled: bool,
    today: NaiveDate,
) -> Option<ScheduleResponse> {
    if !automatic_term_detection_enabled {
        return schedule;
    }
    let current_term_id = config::suggested_term_for_date(today).0;
    schedule.filter(|cached| {
        let start = cached.term_start_date.trim();
        cached.term_id.trim() == current_term_id
            && NaiveDate::parse_from_str(start, "%Y-%m-%d")
                .is_ok_and(|date| date.to_string() == start)
    })
}

fn load_schedule_for_scope(
    app: &tauri::AppHandle,
    account_scope: &str,
) -> Result<Option<ScheduleResponse>, String> {
    let schedule = schedule_store::load(app, account_scope).map_err(|error| error.message)?;
    let settings = settings_store::load(app).map_err(|error| error.message)?;
    Ok(visible_cached_schedule(
        schedule,
        settings.automatic_term_detection_enabled,
        config::today_in_app_tz(),
    ))
}

fn load_current_schedule(app: &tauri::AppHandle) -> Result<Option<ScheduleResponse>, String> {
    let Some(account_scope) = saved_account_scope()? else {
        return Ok(None);
    };
    load_schedule_for_scope(app, &account_scope)
}

#[cfg(test)]
mod saved_schedule_visibility_tests {
    use super::*;

    fn fixture_schedule(term_id: &str, term_start_date: &str) -> ScheduleResponse {
        ScheduleResponse {
            term_id: term_id.to_string(),
            term_start_date: term_start_date.to_string(),
            fetched_at: "2026-08-24T12:00:00+08:00".to_string(),
            courses: Vec::new(),
            exam_schedule: None,
        }
    }

    #[test]
    fn automatic_cache_visibility_requires_current_term_and_strict_start_date() {
        let today = NaiveDate::from_ymd_opt(2026, 8, 24).unwrap();
        assert!(visible_cached_schedule(
            Some(fixture_schedule("2026-2027-1", "2026-09-07")),
            true,
            today,
        )
        .is_some());
        assert!(visible_cached_schedule(
            Some(fixture_schedule("2025-2026-2", "2026-03-02")),
            true,
            today,
        )
        .is_none());
        for invalid_start in ["", "2026-02-30", "2026-9-7"] {
            assert!(visible_cached_schedule(
                Some(fixture_schedule("2026-2027-1", invalid_start)),
                true,
                today,
            )
            .is_none());
        }
    }

    #[test]
    fn manual_cache_visibility_preserves_the_saved_schedule() {
        let today = NaiveDate::from_ymd_opt(2026, 8, 24).unwrap();
        let cached = fixture_schedule("2025-2026-2", "not-a-date");
        let visible = visible_cached_schedule(Some(cached), false, today)
            .expect("manual mode keeps the saved schedule");
        assert_eq!(visible.term_id, "2025-2026-2");
        assert_eq!(visible.term_start_date, "not-a-date");
    }
}

fn load_current_classrooms(
    app: &tauri::AppHandle,
    expected_scope: Option<&str>,
) -> Result<Option<ClassroomsCacheResponse>, String> {
    let credentials = classroom_credentials(app);
    let scope = classroom_scope(credentials.as_ref());
    if let Some(expected) = expected_scope {
        validate_account_scope_match(expected, scope)?;
    }
    classrooms_store::load(app, scope).map_err(|error| error.message)
}

#[cfg(not(mobile))]
#[derive(Debug, PartialEq, Eq)]
enum ScheduledClassroomRefreshError {
    Cancelled,
    Retryable(String),
}

#[cfg(not(mobile))]
impl ScheduledClassroomRefreshError {
    fn from_local_data(error: LocalDataAccessError) -> Self {
        match error {
            LocalDataAccessError::Stale | LocalDataAccessError::AccountAccessRevoked => {
                Self::Cancelled
            }
            LocalDataAccessError::Operation(message) => Self::Retryable(message),
        }
    }

    fn message(&self) -> Option<&str> {
        match self {
            Self::Retryable(message) => Some(message),
            Self::Cancelled => None,
        }
    }

    fn task_outcome(&self) -> DesktopTaskOutcome {
        match self {
            Self::Retryable(_) => DesktopTaskOutcome::RetryableFailure,
            Self::Cancelled => DesktopTaskOutcome::PermanentFailure,
        }
    }
}

#[cfg(not(mobile))]
async fn fetch_today_classrooms_from_saved_settings(
    app: tauri::AppHandle,
    generation: LocalDataGeneration,
) -> Result<ClassroomsCacheResponse, ScheduledClassroomRefreshError> {
    fetch_today_classrooms(app, generation, None, None, true)
        .await
        .map_err(ScheduledClassroomRefreshError::from_local_data)
}

#[cfg(not(mobile))]
fn truncate_menu_label(value: String, limit: usize) -> String {
    let mut output = String::new();
    for (index, character) in value.chars().enumerate() {
        if index >= limit {
            output.push('…');
            return output;
        }
        output.push(character);
    }
    output
}

#[cfg(not(mobile))]
static DESKTOP_INTERFACE_LANGUAGE: std::sync::atomic::AtomicUsize =
    std::sync::atomic::AtomicUsize::new(0);

#[cfg(not(mobile))]
static TRAY_REFRESH_REVISION: AtomicU64 = AtomicU64::new(0);

#[cfg(not(mobile))]
fn desktop_text<'a>(chinese: &'a str, english: &'a str) -> &'a str {
    use std::{collections::HashMap, sync::OnceLock};
    static CATALOG: OnceLock<HashMap<String, HashMap<String, String>>> = OnceLock::new();
    let locale = models::UI_LANGUAGES[DESKTOP_INTERFACE_LANGUAGE.load(Ordering::SeqCst)];
    if locale == "zh-Hans" {
        return chinese;
    }
    CATALOG
        .get_or_init(|| {
            serde_json::from_str(include_str!("../../src/ui-catalogs.generated.json"))
                .expect("validated build-time UI catalog")
        })
        .get(locale)
        .and_then(|values| values.get(chinese))
        .map(String::as_str)
        .unwrap_or(english)
}

#[cfg(not(mobile))]
fn localized_tray_message(message: &str, english: bool) -> &str {
    if !english {
        return message;
    }
    match message {
        "暂无本地课表。" => "No local schedule.",
        "暂无本地课表，请在应用中刷新个人课表。" => {
            "No local schedule. Refresh it in the app."
        }
        "暂无本地课表，请先获取/刷新个人课表。" => {
            "No local schedule. Please refresh your schedule."
        }
        "暂无本地课表，请先在设置中重新保存账号。" => {
            "No local schedule. Save your account in Settings."
        }
        "第一周周一日期格式不正确。" => "Invalid first-Monday date.",
        // Source/API errors remain raw; only known app chrome is translated.
        _ => message,
    }
}

#[cfg(not(mobile))]
fn localized_known_tray_message(message: &str) -> &str {
    let english = localized_tray_message(message, true);
    // Never translate arbitrary service errors or course/API content.
    if english == message {
        message
    } else {
        desktop_text(message, english)
    }
}

#[cfg(not(mobile))]
fn desktop_week_label(number: i64, teaching: bool) -> String {
    let locale = models::UI_LANGUAGES[DESKTOP_INTERFACE_LANGUAGE.load(Ordering::SeqCst)];
    if teaching && number <= 0 {
        return desktop_text("非教学周", "Outside teaching weeks").into();
    }
    let templates = match locale {
        "zh-Hans" => ["公历第 {n} 周", "第 {n} 教学周"],
        "zh-Hant" => ["公曆第 {n} 週", "第 {n} 教學週"],
        "ja" => ["暦の第 {n} 週", "授業第 {n} 週"],
        "es" => ["Semana del año {n}", "Semana lectiva {n}"],
        "pt" => ["Semana do ano {n}", "Semana letiva {n}"],
        "ar" => ["الأسبوع {n} من السنة", "الأسبوع الدراسي {n}"],
        "ru" => ["Календарная неделя {n}", "Учебная неделя {n}"],
        "tr" => ["Takvim haftası {n}", "Ders haftası {n}"],
        "th" => ["สัปดาห์ที่ {n} ของปี", "สัปดาห์เรียนที่ {n}"],
        "ms" => ["Minggu kalendar {n}", "Minggu pengajian {n}"],
        "vi" => ["Tuần dương lịch {n}", "Tuần học {n}"],
        "id" => ["Minggu kalender {n}", "Minggu perkuliahan {n}"],
        _ => ["Calendar week {n}", "Teaching week {n}"],
    };
    templates[usize::from(teaching)].replace("{n}", &number.to_string())
}

#[cfg(not(mobile))]
fn course_time_label(course: &crate::models::Course) -> String {
    if academic::is_exam(course) {
        return match academic::course_minutes(course) {
            Some(_) => format!(
                "{}-{}",
                course.start_time.as_deref().unwrap_or(""),
                course.end_time.as_deref().unwrap_or("")
            ),
            None => desktop_text("无时间", "No time").into(),
        };
    }
    if !course.time_range.trim().is_empty() {
        return course.time_range.clone();
    }
    let start = config::SLOT_TIMES
        .get(course.start_slot)
        .map(|slot| slot.0)
        .unwrap_or("--:--");
    let end = config::SLOT_TIMES
        .get(course.end_slot)
        .map(|slot| slot.1)
        .unwrap_or("--:--");
    format!("{start}-{end}")
}

#[cfg(not(mobile))]
fn format_course_menu_line(course: &crate::models::Course) -> String {
    let room = if course.room.trim().is_empty() {
        desktop_text("地点未标注", "Location unavailable").to_string()
    } else {
        course.room.clone()
    };
    truncate_menu_label(
        format!(
            "{}  {}{}  @ {}",
            course_time_label(course),
            if academic::is_exam(course) {
                desktop_text("考试 · ", "Exam · ")
            } else {
                ""
            },
            course.name,
            room
        ),
        42,
    )
}

#[cfg(not(mobile))]
fn append_menu_item<M: Manager<tauri::Wry>>(
    menu: &Menu<tauri::Wry>,
    app: &M,
    id: impl Into<String>,
    text: impl AsRef<str>,
    enabled: bool,
) -> tauri::Result<()> {
    let item = MenuItem::with_id(app, id.into(), text, enabled, None::<&str>)?;
    menu.append(&item)
}

#[cfg(not(mobile))]
fn append_separator<M: Manager<tauri::Wry>>(menu: &Menu<tauri::Wry>, app: &M) -> tauri::Result<()> {
    let separator = PredefinedMenuItem::separator(app)?;
    menu.append(&separator)
}

#[cfg(not(mobile))]
fn append_course_section<M: Manager<tauri::Wry>>(
    menu: &Menu<tauri::Wry>,
    app: &M,
    id_prefix: &str,
    day: &TrayDayCourses,
) -> tauri::Result<()> {
    append_menu_item(
        menu,
        app,
        format!("{id_prefix}_title"),
        format!(
            "{} · {} · {} · {} · {}",
            day.label,
            desktop_text("课程", "Courses"),
            day.date,
            desktop_week_label(day.calendar_week_number, false),
            desktop_week_label(day.week_number, true)
        ),
        true,
    )?;
    if day.courses.is_empty() {
        append_menu_item(
            menu,
            app,
            format!("{id_prefix}_empty"),
            format!("{} · {}", day.label, desktop_text("暂无课程", "No courses")),
            true,
        )?;
    } else {
        for (index, course) in day.courses.iter().enumerate() {
            append_menu_item(
                menu,
                app,
                format!("{id_prefix}_course_{index}"),
                course,
                true,
            )?;
        }
    }
    Ok(())
}

#[cfg(not(mobile))]
fn build_tray_menu<M: Manager<tauri::Wry>>(
    app: &M,
    content: TrayCourseContent,
) -> tauri::Result<Menu<tauri::Wry>> {
    let menu = Menu::new(app)?;
    append_menu_item(&menu, app, "tray_title", "Where To Study", true)?;
    append_menu_item(
        &menu,
        app,
        "tray_status",
        desktop_text(
            "空教室、教学日历与本地账号设置",
            "Empty classrooms, calendar, and local settings",
        ),
        true,
    )?;
    append_separator(&menu, app)?;

    match &content {
        TrayCourseContent::Loading => {
            append_menu_item(
                &menu,
                app,
                "loading_title",
                desktop_text("课程 · 正在更新", "Courses · Updating"),
                false,
            )?;
            append_menu_item(
                &menu,
                app,
                "loading_message",
                desktop_text(
                    "正在读取本地账号并获取课表…",
                    "Reading the local account and loading the schedule…",
                ),
                false,
            )?;
        }
        TrayCourseContent::Message(message) => {
            append_menu_item(
                &menu,
                app,
                "course_message_title",
                desktop_text("课程", "Courses"),
                true,
            )?;
            append_menu_item(
                &menu,
                app,
                "course_message",
                truncate_menu_label(localized_known_tray_message(message).to_string(), 42),
                true,
            )?;
        }
        TrayCourseContent::Courses { today, tomorrow } => {
            append_course_section(&menu, app, "today", today)?;
            append_separator(&menu, app)?;
            append_course_section(&menu, app, "tomorrow", tomorrow)?;
        }
    }

    append_separator(&menu, app)?;
    let open = MenuItem::with_id(
        app,
        "open",
        desktop_text("打开主窗口", "Open main window"),
        true,
        None::<&str>,
    )?;
    let planner = MenuItem::with_id(
        app,
        "planner",
        desktop_text("查看空教室", "View empty classrooms"),
        true,
        None::<&str>,
    )?;
    let calendar = MenuItem::with_id(
        app,
        "calendar",
        desktop_text("教学日历", "Teaching calendar"),
        true,
        None::<&str>,
    )?;
    let settings = MenuItem::with_id(
        app,
        "settings",
        desktop_text("设置", "Settings"),
        true,
        Some("CmdOrCtrl+,"),
    )?;
    let refresh = MenuItem::with_id(
        app,
        "refresh_today",
        desktop_text("刷新课程", "Refresh courses"),
        true,
        Some("CmdOrCtrl+R"),
    )?;
    let quit = MenuItem::with_id(
        app,
        "quit",
        desktop_text("退出", "Quit"),
        true,
        Some("CmdOrCtrl+Q"),
    )?;
    menu.append_items(&[&open, &planner, &calendar, &settings])?;
    append_separator(&menu, app)?;
    menu.append_items(&[&refresh, &quit])?;
    Ok(menu)
}

#[cfg(not(mobile))]
fn build_tray_day_courses(
    label: &str,
    courses: &[crate::models::Course],
    target_date: NaiveDate,
    term_start_date: NaiveDate,
) -> TrayDayCourses {
    let state = recommender::date_state(courses, target_date, term_start_date);
    TrayDayCourses {
        label: label.to_string(),
        date: target_date.to_string(),
        calendar_week_number: desktop_calendar_week_number(target_date),
        week_number: state.week_number,
        courses: state.courses.iter().map(format_course_menu_line).collect(),
    }
}

#[cfg(not(mobile))]
fn desktop_calendar_week_number(date: NaiveDate) -> i64 {
    i64::from(date.iso_week().week())
}

#[cfg(all(test, not(mobile)))]
mod desktop_calendar_week_tests {
    use super::*;

    #[test]
    fn calendar_week_matches_iso_8601_at_year_boundaries() {
        for (date, expected) in [
            ("2026-01-01", 1),
            ("2026-08-24", 35),
            ("2026-12-27", 52),
            ("2026-12-28", 53),
            ("2021-01-01", 53),
        ] {
            let date = NaiveDate::parse_from_str(date, "%Y-%m-%d").unwrap();
            assert_eq!(desktop_calendar_week_number(date), expected);
        }
    }
}

#[cfg(not(mobile))]
async fn load_today_course_content(
    app: tauri::AppHandle,
    generation: LocalDataGeneration,
    local_only: bool,
    requested_refresh_revision: u64,
) -> TrayCourseContent {
    if local_only {
        // Locale/date/course-edit updates must not turn an empty cache into
        // a network login. Startup schedule refresh is
        // owned by the frontend's existing automatic-term single-flight gate.
        return local_tray_course_content(
            LOCAL_DATA.with_current_account(generation, || load_current_schedule(&app)),
        );
    }

    let (request, account_scope, credential_revision, schedule_options_revision, session_epoch) =
        match LOCAL_DATA.with_current_account(generation, || {
            let settings = settings_store::load(&app).map_err(|error| error.message)?;
            let mut request = ScheduleRequest {
                account: non_empty_option(settings.account),
                password: None,
                term_id: non_empty_option(settings.term_id),
                term_start_date: non_empty_option(settings.term_start_date),
                automatic_term_detection_enabled: Some(settings.automatic_term_detection_enabled),
            };
            settings_store::apply_saved_credentials(&mut request.account, &mut request.password)
                .map_err(|error| error.message)?;
            let account_scope = request_account_scope(&request.account)?;
            Ok((
                request,
                account_scope,
                academic_credential_revision(),
                SCHEDULE_OPTIONS_REVISION.load(Ordering::Acquire),
                classrooms::session_epoch(),
            ))
        }) {
            Ok(request) => request,
            Err(error) => return TrayCourseContent::Message(error.message()),
        };
    let schedule = match schedule::fetch_schedule_at(session_epoch, &request).await {
        Ok(mut schedule) => {
            match LOCAL_DATA.with_current_account(generation, || {
                ensure_academic_credential_revision(credential_revision)?;
                ensure_schedule_options_revision(schedule_options_revision)?;
                let previous = schedule_store::load_raw(&app, &account_scope)
                    .map_err(|error| error.message)?;
                academic::merge_exam_fallback(&mut schedule, previous.as_ref());
                schedule_store::save(&app, &account_scope, &schedule)
                    .map_err(|error| error.message)?;
                COURSE_EDITS_REVISION.fetch_add(1, Ordering::SeqCst);
                let _ = app.emit(
                    "schedule:updated",
                    ScheduleUpdatedEvent {
                        account_scope: account_scope.clone(),
                    },
                );
                wake_desktop_scheduler();
                schedule_store::load(&app, &account_scope)
                    .map_err(|error| error.message)?
                    .ok_or_else(|| "无法读取已保存课表。".to_string())
            }) {
                Ok(effective) => {
                    // A language/date refresh may have superseded the remote
                    // request while it was in flight. Publish its newly saved
                    // schedule through a fresh local-only menu task, outside
                    // the account lock, using the current locale and scope.
                    if TRAY_REFRESH_REVISION.load(Ordering::SeqCst) != requested_refresh_revision {
                        refresh_tray_courses(app.clone(), true);
                    }
                    effective
                }
                Err(error) => return TrayCourseContent::Message(error.message()),
            }
        }
        Err(error) => return TrayCourseContent::Message(error.message),
    };
    schedule_to_tray_content(schedule)
}

#[cfg(not(mobile))]
fn local_tray_course_content(
    cached: Result<Option<ScheduleResponse>, LocalDataAccessError>,
) -> TrayCourseContent {
    match cached {
        Ok(Some(schedule)) => schedule_to_tray_content(schedule),
        Ok(None) => {
            TrayCourseContent::Message("暂无本地课表，请在应用中刷新个人课表。".to_string())
        }
        Err(error) => TrayCourseContent::Message(error.message()),
    }
}

#[cfg(all(test, not(mobile)))]
mod local_tray_refresh_tests {
    use super::*;

    #[test]
    fn an_empty_local_cache_remains_a_local_message() {
        let content = local_tray_course_content(Ok(None));
        match content {
            TrayCourseContent::Message(message) => {
                assert_eq!(message, "暂无本地课表，请在应用中刷新个人课表。");
                assert_eq!(
                    localized_tray_message(&message, true),
                    "No local schedule. Refresh it in the app."
                );
                assert_eq!(localized_tray_message(&message, false), message);
            }
            _ => panic!("An empty cache cannot become an implicit remote request."),
        }
    }

    #[test]
    fn local_access_failures_are_not_retried_as_network_fetches() {
        for failure in [
            LocalDataAccessError::Stale,
            LocalDataAccessError::AccountAccessRevoked,
        ] {
            assert!(matches!(
                local_tray_course_content(Err(failure)),
                TrayCourseContent::Message(_)
            ));
        }
    }

    #[test]
    fn source_text_is_never_translated() {
        assert_eq!(
            localized_tray_message("竞赛服务返回的原始信息", true),
            "竞赛服务返回的原始信息"
        );
    }
}

#[cfg(not(mobile))]
fn schedule_to_tray_content(schedule: ScheduleResponse) -> TrayCourseContent {
    let term_start_date = match NaiveDate::parse_from_str(&schedule.term_start_date, "%Y-%m-%d") {
        Ok(date) => date,
        Err(_) => {
            return TrayCourseContent::Message("第一周周一日期格式不正确。".to_string());
        }
    };
    let today_date = config::today_in_app_tz();
    let tomorrow_date = today_date + ChronoDuration::days(1);
    TrayCourseContent::Courses {
        today: build_tray_day_courses(
            desktop_text("今日", "Today"),
            &schedule.courses,
            today_date,
            term_start_date,
        ),
        tomorrow: build_tray_day_courses(
            desktop_text("明日", "Tomorrow"),
            &schedule.courses,
            tomorrow_date,
            term_start_date,
        ),
    }
}

#[cfg(not(mobile))]
fn set_tray_menu(app: &tauri::AppHandle, content: TrayCourseContent) -> tauri::Result<()> {
    if let Some(tray) = app.tray_by_id("where-to-study-tray") {
        let menu = build_tray_menu(app, content)?;
        tray.set_menu(Some(menu))?;
        tray.set_visible(true)?;
    }
    Ok(())
}

#[cfg(not(mobile))]
fn refresh_tray_courses(app: tauri::AppHandle, local_only: bool) {
    tauri::async_runtime::spawn(async move {
        let _ = refresh_tray_courses_tracked(app, local_only).await;
    });
}

#[cfg(not(mobile))]
async fn refresh_tray_courses_tracked(
    app: tauri::AppHandle,
    local_only: bool,
) -> Result<(), String> {
    let generation = LOCAL_DATA.begin();
    let refresh_revision = TRAY_REFRESH_REVISION.fetch_add(1, Ordering::SeqCst) + 1;
    let course_revision = COURSE_EDITS_REVISION.load(Ordering::SeqCst);
    if let Err(error) = LOCAL_DATA.with_current_account(generation, || {
        set_tray_menu(&app, TrayCourseContent::Loading).map_err(|error| error.to_string())
    }) {
        if error == LocalDataAccessError::AccountAccessRevoked {
            return LOCAL_DATA
                .with_current(generation, || {
                    set_tray_menu(
                        &app,
                        TrayCourseContent::Message(
                            "暂无本地课表，请先在设置中重新保存账号。".to_string(),
                        ),
                    )
                    .map_err(|error| error.to_string())
                })
                .map_err(LocalDataAccessError::message);
        }
        return Err(error.message());
    }
    let content =
        load_today_course_content(app.clone(), generation, local_only, refresh_revision).await;
    LOCAL_DATA
        .with_current_account(generation, || {
            // A delayed refresh must not replace the newer locale/date menu.
            if TRAY_REFRESH_REVISION.load(Ordering::SeqCst) != refresh_revision {
                return Err(STALE_LOCAL_DATA_MESSAGE.to_owned());
            }
            let content = if COURSE_EDITS_REVISION.load(Ordering::SeqCst) != course_revision {
                match load_current_schedule(&app)? {
                    Some(effective) => schedule_to_tray_content(effective),
                    None => TrayCourseContent::Message("暂无本地课表。".to_string()),
                }
            } else {
                content
            };
            set_tray_menu(&app, content).map_err(|error| error.to_string())
        })
        .map_err(LocalDataAccessError::message)
}

#[cfg(not(mobile))]
fn setup_tray(app: &mut tauri::App) -> tauri::Result<()> {
    let menu = build_tray_menu(app, TrayCourseContent::Loading)?;

    let mut tray = TrayIconBuilder::with_id("where-to-study-tray")
        .tooltip("Where To Study")
        .menu(&menu)
        .show_menu_on_left_click(true)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "open" | "tray_title" | "tray_status" => show_main_window(app),
            "planner" => {
                show_main_window(app);
                let _ = app.emit("tray:navigate", "planner");
            }
            id if id == "calendar"
                || id == "course_message_title"
                || id == "course_message"
                || id.starts_with("today_")
                || id.starts_with("tomorrow_") =>
            {
                show_main_window(app);
                let _ = app.emit("tray:navigate", "calendar");
            }
            "settings" => {
                show_main_window(app);
                let _ = app.emit("tray:navigate", "settings");
            }
            "refresh_today" => refresh_tray_courses(app.clone(), false),
            "quit" => app.exit(0),
            _ => {}
        });

    if let Ok(icon) = Image::from_bytes(include_bytes!("../icons/tray-icon.png")) {
        tray = tray.icon(icon).icon_as_template(true);
    } else if let Some(icon) = app.default_window_icon().cloned() {
        tray = tray.icon(icon).icon_as_template(false);
    }
    tray.build(app)?;
    refresh_tray_courses(app.app_handle().clone(), true);
    Ok(())
}

#[cfg(target_os = "windows")]
static HIDE_TO_TRAY_NOTIFIED: AtomicBool = AtomicBool::new(false);

#[cfg(not(mobile))]
fn keep_main_window_in_tray(window: &tauri::Window, event: &tauri::WindowEvent) {
    if window.label() != "main" {
        return;
    }
    if let tauri::WindowEvent::CloseRequested { api, .. } = event {
        api.prevent_close();
        let _ = window.hide();
        #[cfg(target_os = "windows")]
        {
            // Windows users often expect "close" to exit; explain once that
            // the app keeps running in the system tray.
            if !HIDE_TO_TRAY_NOTIFIED.swap(true, Ordering::Relaxed) {
                let _ = window.app_handle().emit(
                    "tray:hide-notice",
                    "窗口已隐藏，应用仍在系统托盘运行。右键托盘图标可退出。",
                );
            }
        }
    }
}

#[cfg(not(mobile))]
fn next_daily_trigger_after(now: NaiveDateTime, hour: u32, minute: u32) -> NaiveDateTime {
    let time = NaiveTime::from_hms_opt(hour, minute, 0).expect("valid daily trigger time");
    let today_trigger = now.date().and_time(time);
    if now < today_trigger {
        today_trigger
    } else {
        today_trigger + ChronoDuration::days(1)
    }
}

#[cfg(not(mobile))]
fn desktop_now() -> NaiveDateTime {
    chrono::Utc::now()
        .with_timezone(&chrono_tz::Asia::Shanghai)
        .naive_local()
}

#[cfg(not(mobile))]
const CLASSROOM_REFRESH_RETRY_DELAY: ChronoDuration = ChronoDuration::minutes(15);
#[cfg(not(mobile))]
const MAX_CLASSROOM_REFRESH_RETRIES: u8 = 2;
#[cfg(not(mobile))]
const NOTIFICATION_RETRY_DELAY: ChronoDuration = ChronoDuration::minutes(1);
#[cfg(not(mobile))]
const MAX_NOTIFICATION_RETRIES: u8 = 2;

#[cfg(not(mobile))]
fn next_desktop_schedule_boundary(
    now: NaiveDateTime,
    state: DesktopScheduleState,
    notifications_enabled: bool,
    notification_minutes: u16,
) -> NaiveDateTime {
    let mut boundaries = vec![
        next_daily_trigger_after(now, 0, 0),
        next_daily_trigger_after(now, 7, 0),
    ];
    if notifications_enabled {
        let minutes = notification_minutes.min(1439);
        boundaries.push(next_daily_trigger_after(
            now,
            u32::from(minutes / 60),
            u32::from(minutes % 60),
        ));
    }
    if let Some(retry) = state
        .classroom_retry
        .filter(|retry| retry.next_attempt_at > now)
    {
        boundaries.push(retry.next_attempt_at);
    }
    if notifications_enabled {
        if let Some(retry) = state
            .notification_retry
            .filter(|retry| retry.next_attempt_at > now)
        {
            boundaries.push(retry.next_attempt_at);
        }
    }
    boundaries
        .into_iter()
        .min()
        .expect("desktop schedule always has a boundary")
}

#[cfg(not(mobile))]
fn scheduler_sleep_duration(now: NaiveDateTime, boundary: NaiveDateTime) -> Duration {
    let wait = (boundary - now)
        .to_std()
        .unwrap_or_else(|_| Duration::from_secs(1));
    wait.max(Duration::from_secs(1))
}

#[cfg(not(mobile))]
fn sleep_until(boundary: NaiveDateTime) {
    std::thread::park_timeout(scheduler_sleep_duration(desktop_now(), boundary));
}

#[cfg(not(mobile))]
fn wake_desktop_scheduler() {
    course_reminders::wake();
    let scheduler = DESKTOP_SCHEDULER_THREAD
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
        .clone();
    if let Some(scheduler) = scheduler {
        scheduler.unpark();
    }
}

#[cfg(not(mobile))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DesktopScheduledTask {
    RebuildTrayForDate,
    RefreshClassroomsAndTray,
    SendCourseNotification,
}

#[cfg(not(mobile))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DesktopTaskOutcome {
    Completed,
    Superseded,
    PermanentFailure,
    RetryableFailure,
}

#[cfg(not(mobile))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct DesktopTaskRetry {
    date: NaiveDate,
    attempts: u8,
    next_attempt_at: NaiveDateTime,
}

#[cfg(not(mobile))]
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
struct PersistedDesktopTaskDates {
    classroom_refresh_date: Option<NaiveDate>,
    notification_date: Option<NaiveDate>,
}

#[cfg(not(mobile))]
#[derive(Debug, serde::Serialize, serde::Deserialize)]
struct PersistedDesktopTaskDatesFile {
    #[serde(default)]
    classroom_refresh_date: Option<String>,
    #[serde(default)]
    notification_date: Option<String>,
}

#[cfg(not(mobile))]
const DESKTOP_TASK_STATE_FILE_NAME: &str = "scheduler-state.json";

#[cfg(not(mobile))]
fn desktop_task_state_path(app: &tauri::AppHandle) -> Option<PathBuf> {
    app.path()
        .app_config_dir()
        .ok()
        .map(|directory| directory.join(DESKTOP_TASK_STATE_FILE_NAME))
}

#[cfg(not(mobile))]
fn load_persisted_desktop_task_dates(app: &tauri::AppHandle) -> PersistedDesktopTaskDates {
    let parse_date = |value: Option<String>| {
        value.and_then(|value| NaiveDate::parse_from_str(&value, "%Y-%m-%d").ok())
    };
    let empty = PersistedDesktopTaskDates {
        classroom_refresh_date: None,
        notification_date: None,
    };
    let Some(path) = desktop_task_state_path(app) else {
        return empty;
    };
    let Ok(bytes) = fs::read(&path) else {
        return empty;
    };
    let Ok(file) = serde_json::from_slice::<PersistedDesktopTaskDatesFile>(&bytes) else {
        return empty;
    };
    PersistedDesktopTaskDates {
        classroom_refresh_date: parse_date(file.classroom_refresh_date),
        notification_date: parse_date(file.notification_date),
    }
}

#[cfg(not(mobile))]
fn persist_desktop_task_dates(app: &tauri::AppHandle, state: &DesktopScheduleState) {
    let Some(path) = desktop_task_state_path(app) else {
        return;
    };
    let Some(parent) = path.parent() else {
        return;
    };
    if fs::create_dir_all(parent).is_err() {
        return;
    }
    let file = PersistedDesktopTaskDatesFile {
        classroom_refresh_date: state
            .classroom_refresh_date
            .map(|date| date.format("%Y-%m-%d").to_string()),
        notification_date: state
            .notification_date
            .map(|date| date.format("%Y-%m-%d").to_string()),
    };
    let Ok(bytes) = serde_json::to_vec(&file) else {
        return;
    };
    let Ok(mut temp) = NamedTempFile::new_in(parent) else {
        return;
    };
    let _ = temp.write_all(&bytes).is_err() || temp.persist(&path).is_err();
}

#[cfg(not(mobile))]
fn clear_desktop_task_state(app: &tauri::AppHandle) -> Result<(), String> {
    let Some(path) = desktop_task_state_path(app) else {
        return Ok(());
    };
    match fs::remove_file(&path) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(format!("无法清除桌面任务状态：{error}")),
    }
}

#[cfg(not(mobile))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct DesktopScheduleState {
    tray_date: NaiveDate,
    classroom_refresh_date: Option<NaiveDate>,
    notification_date: Option<NaiveDate>,
    classroom_retry: Option<DesktopTaskRetry>,
    notification_retry: Option<DesktopTaskRetry>,
}

#[cfg(not(mobile))]
impl DesktopScheduleState {
    fn after_startup(now: NaiveDateTime, persisted: PersistedDesktopTaskDates) -> Self {
        let today = now.date();
        Self {
            tray_date: today,
            classroom_refresh_date: (persisted.classroom_refresh_date == Some(today))
                .then_some(today),
            notification_date: (persisted.notification_date == Some(today)).then_some(today),
            classroom_retry: None,
            notification_retry: None,
        }
    }

    fn account_scope_changed(&mut self, today: NaiveDate, access_revoked: bool) {
        // A successful account switch can refresh its new classroom cache
        // today. A clear that leaves access revoked must not immediately
        // recreate the cache as an unrelated background query.
        self.classroom_refresh_date = access_revoked.then_some(today);
        self.classroom_retry = None;
        self.notification_date = None;
        self.notification_retry = None;
    }

    fn mark_completed(&mut self, task: DesktopScheduledTask, date: NaiveDate) {
        match task {
            DesktopScheduledTask::RebuildTrayForDate => self.tray_date = date,
            DesktopScheduledTask::RefreshClassroomsAndTray => {
                self.tray_date = date;
                self.classroom_refresh_date = Some(date);
                self.classroom_retry = None;
            }
            DesktopScheduledTask::SendCourseNotification => {
                self.notification_date = Some(date);
                self.notification_retry = None;
            }
        }
    }

    fn record_result(
        &mut self,
        task: DesktopScheduledTask,
        date: NaiveDate,
        completed_at: NaiveDateTime,
        outcome: DesktopTaskOutcome,
    ) {
        if outcome == DesktopTaskOutcome::Superseded {
            return;
        }
        if task == DesktopScheduledTask::SendCourseNotification
            && outcome == DesktopTaskOutcome::RetryableFailure
        {
            let attempts = self
                .notification_retry
                .filter(|retry| retry.date == date)
                .map_or(1, |retry| retry.attempts.saturating_add(1));
            if attempts > MAX_NOTIFICATION_RETRIES {
                self.mark_completed(task, date);
            } else {
                self.notification_retry = Some(DesktopTaskRetry {
                    date,
                    attempts,
                    next_attempt_at: completed_at + NOTIFICATION_RETRY_DELAY,
                });
            }
            return;
        }
        if task != DesktopScheduledTask::RefreshClassroomsAndTray
            || outcome != DesktopTaskOutcome::RetryableFailure
        {
            self.mark_completed(task, date);
            return;
        }

        let attempts = self
            .classroom_retry
            .filter(|retry| retry.date == date)
            .map(|retry| retry.attempts.saturating_add(1))
            .unwrap_or(1);
        if attempts > MAX_CLASSROOM_REFRESH_RETRIES {
            self.mark_completed(task, date);
            return;
        }

        self.classroom_retry = Some(DesktopTaskRetry {
            date,
            attempts,
            next_attempt_at: completed_at + CLASSROOM_REFRESH_RETRY_DELAY,
        });
    }
}

#[cfg(not(mobile))]
fn due_desktop_tasks(
    now: NaiveDateTime,
    state: DesktopScheduleState,
    notifications_enabled: bool,
    notification_minutes: u16,
) -> Vec<DesktopScheduledTask> {
    let today = now.date();
    let classroom_due = state.classroom_refresh_date != Some(today)
        && match state.classroom_retry.filter(|retry| retry.date == today) {
            Some(retry) => now >= retry.next_attempt_at,
            None => now.time() >= NaiveTime::from_hms_opt(7, 0, 0).expect("valid refresh time"),
        };
    let minutes = notification_minutes.min(1439);
    let notification_due = notifications_enabled
        && now.time()
            >= NaiveTime::from_hms_opt(u32::from(minutes / 60), u32::from(minutes % 60), 0)
                .expect("valid notification time")
        && state.notification_date != Some(today)
        && state
            .notification_retry
            .filter(|retry| retry.date == today)
            .is_none_or(|retry| now >= retry.next_attempt_at);

    let mut tasks = Vec::with_capacity(2);
    if classroom_due {
        tasks.push(DesktopScheduledTask::RefreshClassroomsAndTray);
    } else if state.tray_date != today {
        tasks.push(DesktopScheduledTask::RebuildTrayForDate);
    }
    if notification_due {
        tasks.push(DesktopScheduledTask::SendCourseNotification);
    }
    tasks
}

#[cfg(not(mobile))]
fn refresh_today_classrooms_and_emit(
    app: &tauri::AppHandle,
    generation: LocalDataGeneration,
) -> DesktopTaskOutcome {
    match tauri::async_runtime::block_on(fetch_today_classrooms_from_saved_settings(
        app.clone(),
        generation,
    )) {
        Ok(_) => DesktopTaskOutcome::Completed,
        Err(error) => {
            if let Some(message) = error.message() {
                let _ = app.emit(
                    "classrooms:auto-fetch-error",
                    format!("自动获取当天空教室失败：{message}"),
                );
            }
            error.task_outcome()
        }
    }
}

#[cfg(not(mobile))]
fn daily_course_notification_content(
    app: &tauri::AppHandle,
    today: NaiveDate,
    generation: LocalDataGeneration,
) -> Result<Option<(String, String)>, String> {
    let Some(schedule) =
        (match LOCAL_DATA.with_current_account(generation, || load_current_schedule(app)) {
            Ok(schedule) => schedule,
            Err(LocalDataAccessError::Stale) => return Err(STALE_LOCAL_DATA_MESSAGE.to_string()),
            Err(LocalDataAccessError::AccountAccessRevoked) => {
                return Err("本地账号访问已撤销。".to_string());
            }
            Err(LocalDataAccessError::Operation(message)) => {
                return Err(message);
            }
        })
    else {
        return Ok(None);
    };
    let term_start_date = match NaiveDate::parse_from_str(&schedule.term_start_date, "%Y-%m-%d") {
        Ok(date) => date,
        Err(_) => {
            return Err("第一周周一日期格式不正确，请在设置里修正。".to_string());
        }
    };
    let state = recommender::date_state(&schedule.courses, today, term_start_date);
    if state.courses.is_empty() {
        return Ok(None);
    }

    let mut lines: Vec<String> = state
        .courses
        .iter()
        .take(4)
        .map(format_course_menu_line)
        .collect();
    if state.courses.len() > lines.len() {
        lines.push(format!(
            "还有 {} 门课，打开应用查看完整日程。",
            state.courses.len() - lines.len()
        ));
    }
    Ok(Some((
        format!("今日有 {} 门课", state.courses.len()),
        lines.join("\n"),
    )))
}

#[cfg(not(mobile))]
fn send_daily_course_notification(
    app: &tauri::AppHandle,
    generation: LocalDataGeneration,
    today: NaiveDate,
    expected_preferences: DesktopNotificationPreferences,
) -> Result<bool, String> {
    if !expected_preferences.enabled {
        return Ok(false);
    }
    let course_revision = COURSE_EDITS_REVISION.load(Ordering::SeqCst);
    let summary = daily_course_notification_content(app, today, generation)?;
    LOCAL_DATA
        .with_current_account(generation, || {
            publish_current_course_content(&COURSE_EDITS_REVISION, course_revision, || {
                let Some((title, body)) = summary else {
                    return Ok(true);
                };
                deliver_with_current_preferences(
                    &DESKTOP_NOTIFICATION_PREFERENCES,
                    expected_preferences,
                    today,
                    desktop_now,
                    || desktop_notifications::show(&app.config().identifier, &title, &body),
                )
                .map(|result| result.is_some())
            })
            .map(|result| result.unwrap_or(false))
        })
        .map_err(LocalDataAccessError::message)
}

#[cfg(not(mobile))]
fn deliver_with_current_preferences<T>(
    preferences: &Mutex<DesktopNotificationPreferences>,
    expected: DesktopNotificationPreferences,
    planned_day: NaiveDate,
    now: impl FnOnce() -> NaiveDateTime,
    native_delivery: impl FnOnce() -> Result<T, String>,
) -> Result<Option<T>, String> {
    let current = preferences
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    if !notification_delivery_is_current(expected, *current, planned_day, now()) {
        return Ok(None);
    }
    // native_delivery must finish its actual platform call, not detach a task.
    native_delivery().map(Some)
}

#[cfg(not(mobile))]
fn notification_delivery_is_current(
    expected: DesktopNotificationPreferences,
    current: DesktopNotificationPreferences,
    planned_day: NaiveDate,
    now: NaiveDateTime,
) -> bool {
    current.enabled
        && current == expected
        && now.date() == planned_day
        && now.time()
            >= NaiveTime::from_hms_opt(
                u32::from(current.minutes / 60),
                u32::from(current.minutes % 60),
                0,
            )
            .unwrap_or_default()
}

#[cfg(not(mobile))]
fn run_desktop_scheduled_task(
    app: &tauri::AppHandle,
    generation: LocalDataGeneration,
    task: DesktopScheduledTask,
    today: NaiveDate,
    notification_preferences: DesktopNotificationPreferences,
) -> DesktopTaskOutcome {
    match task {
        DesktopScheduledTask::RebuildTrayForDate => {
            refresh_tray_courses(app.clone(), true);
            DesktopTaskOutcome::Completed
        }
        DesktopScheduledTask::RefreshClassroomsAndTray => {
            let outcome = refresh_today_classrooms_and_emit(app, generation);
            refresh_tray_courses(app.clone(), true);
            outcome
        }
        DesktopScheduledTask::SendCourseNotification => {
            match send_daily_course_notification(app, generation, today, notification_preferences) {
                Ok(false) => return DesktopTaskOutcome::Superseded,
                Ok(true) => {}
                Err(error) => {
                    eprintln!("daily course notification failed: {error}");
                    let _ = app.emit(
                        "schedule:daily-notification-error",
                        format!("发送今日课程提醒失败：{error}"),
                    );
                    return DesktopTaskOutcome::RetryableFailure;
                }
            }
            DesktopTaskOutcome::Completed
        }
    }
}

#[cfg(not(mobile))]
fn schedule_desktop_background_tasks(app: tauri::AppHandle) {
    std::thread::spawn(move || {
        *DESKTOP_SCHEDULER_THREAD
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = Some(std::thread::current());
        let started_at = desktop_now();
        let mut last_generation = LOCAL_DATA.begin();
        let persisted = LOCAL_DATA
            .with_current(last_generation, || {
                Ok(load_persisted_desktop_task_dates(&app))
            })
            .unwrap_or_default();
        let mut state = DesktopScheduleState::after_startup(started_at, persisted);
        let mut last_preferences = desktop_notification_preferences();

        loop {
            let now = desktop_now();
            let generation = LOCAL_DATA.begin();
            let Ok(access_revoked) =
                LOCAL_DATA.with_current(generation, || Ok(LOCAL_DATA.account_access_revoked()))
            else {
                continue;
            };
            let mut preferences = desktop_notification_preferences();
            preferences.enabled &= !access_revoked;
            if generation != last_generation {
                state.account_scope_changed(now.date(), access_revoked);
                last_generation = generation;
            }
            if preferences != last_preferences {
                state.notification_retry = None;
                last_preferences = preferences;
            }
            let mut completed = false;
            for task in due_desktop_tasks(now, state, preferences.enabled, preferences.minutes) {
                if LOCAL_DATA.begin() != generation {
                    break;
                }
                let outcome =
                    run_desktop_scheduled_task(&app, generation, task, now.date(), preferences);
                state.record_result(task, now.date(), desktop_now(), outcome);
                completed |= outcome != DesktopTaskOutcome::Superseded;
            }
            if completed {
                let _ = LOCAL_DATA.with_current(generation, || {
                    persist_desktop_task_dates(&app, &state);
                    Ok(())
                });
            }
            if LOCAL_DATA.begin() != generation {
                continue;
            }
            let now = desktop_now();
            let mut preferences = desktop_notification_preferences();
            preferences.enabled &= !access_revoked;
            // A preceding refresh may finish after midnight or a custom trigger.
            // Re-evaluate due work before choosing a strictly future wake-up.
            if !due_desktop_tasks(now, state, preferences.enabled, preferences.minutes).is_empty() {
                continue;
            }
            sleep_until(next_desktop_schedule_boundary(
                now,
                state,
                preferences.enabled,
                preferences.minutes,
            ));
        }
    });
}

#[cfg(all(test, not(mobile)))]
mod background_schedule_tests {
    use super::*;

    fn date_time(hour: u32, minute: u32, second: u32) -> NaiveDateTime {
        NaiveDate::from_ymd_opt(2026, 8, 3)
            .unwrap()
            .and_hms_opt(hour, minute, second)
            .unwrap()
    }

    #[test]
    fn cancellation_waits_for_native_delivery_and_rejects_work_prepared_before_it() {
        use std::sync::{mpsc, Arc};
        use std::thread;
        let expected = DesktopNotificationPreferences {
            enabled: true,
            minutes: 450,
        };
        let preferences = Arc::new(Mutex::new(expected));
        let events = Arc::new(Mutex::new(Vec::<&'static str>::new()));
        let (entered_tx, entered_rx) = mpsc::channel();
        let (finish_tx, finish_rx) = mpsc::channel();
        let send_preferences = preferences.clone();
        let send_events = events.clone();
        let sender = thread::spawn(move || {
            deliver_with_current_preferences(
                &send_preferences,
                expected,
                date_time(7, 30, 0).date(),
                || date_time(7, 30, 0),
                || {
                    entered_tx.send(()).unwrap();
                    finish_rx.recv_timeout(Duration::from_secs(2)).unwrap();
                    send_events.lock().unwrap().push("native delivery finished");
                    Ok(())
                },
            )
            .unwrap()
        });
        entered_rx.recv_timeout(Duration::from_secs(2)).unwrap();
        let cancel_preferences = preferences.clone();
        let cancel_events = events.clone();
        let canceller = thread::spawn(move || {
            let mut current = cancel_preferences.lock().unwrap();
            current.enabled = false;
            // Production invokes platform clear here while holding the same lock.
            cancel_events
                .lock()
                .unwrap()
                .push("native notification removed");
        });
        finish_tx.send(()).unwrap();
        assert_eq!(sender.join().unwrap(), Some(()));
        canceller.join().unwrap();
        assert_eq!(
            *events.lock().unwrap(),
            vec!["native delivery finished", "native notification removed"]
        );
        assert_eq!(
            deliver_with_current_preferences(
                &preferences,
                expected,
                date_time(7, 30, 0).date(),
                || date_time(7, 31, 0),
                || -> Result<(), String> { panic!("stale send reached native API") }
            )
            .unwrap(),
            None
        );
    }

    #[test]
    fn native_error_is_not_treated_as_success_and_retry_is_bounded() {
        let expected = DesktopNotificationPreferences {
            enabled: true,
            minutes: 450,
        };
        let preferences = Mutex::new(expected);
        let now = date_time(7, 30, 0);
        assert_eq!(
            deliver_with_current_preferences(
                &preferences,
                expected,
                now.date(),
                || now,
                || -> Result<(), String> { Err("native failure".into()) }
            )
            .unwrap_err(),
            "native failure"
        );
        let mut state = DesktopScheduleState::after_startup(
            now,
            PersistedDesktopTaskDates {
                classroom_refresh_date: Some(now.date()),
                notification_date: None,
            },
        );
        state.record_result(
            DesktopScheduledTask::SendCourseNotification,
            now.date(),
            now,
            DesktopTaskOutcome::RetryableFailure,
        );
        assert_eq!(state.notification_date, None);
        assert!(due_desktop_tasks(now, state, true, 450).is_empty());
        assert_eq!(
            next_desktop_schedule_boundary(now, state, true, 450),
            now + NOTIFICATION_RETRY_DELAY
        );
        for attempt in 1..=MAX_NOTIFICATION_RETRIES {
            let time = now + NOTIFICATION_RETRY_DELAY * i32::from(attempt);
            assert!(due_desktop_tasks(time, state, true, 450)
                .contains(&DesktopScheduledTask::SendCourseNotification));
            state.record_result(
                DesktopScheduledTask::SendCourseNotification,
                now.date(),
                time,
                DesktopTaskOutcome::RetryableFailure,
            );
        }
        assert_eq!(state.notification_date, Some(now.date()));
        assert!(state.notification_retry.is_none());
        assert!(due_desktop_tasks(date_time(8, 0, 0), state, true, 450).is_empty());
    }

    #[test]
    fn account_clear_cannot_complete_before_in_flight_native_delivery_is_removed() {
        use std::sync::{mpsc, Arc};
        use std::thread;
        let coordinator = Arc::new(LocalDataCoordinator::new());
        let generation = coordinator.begin();
        let events = Arc::new(Mutex::new(Vec::<&'static str>::new()));
        let (entered_tx, entered_rx) = mpsc::channel();
        let (finish_tx, finish_rx) = mpsc::channel();
        let send_coordinator = coordinator.clone();
        let send_events = events.clone();
        let sender = thread::spawn(move || {
            send_coordinator.with_current_account(generation, || {
                entered_tx.send(()).unwrap();
                finish_rx.recv_timeout(Duration::from_secs(2)).unwrap();
                send_events.lock().unwrap().push("native delivery");
                Ok(())
            })
        });
        entered_rx.recv_timeout(Duration::from_secs(2)).unwrap();
        let clear_coordinator = coordinator.clone();
        let clear_events = events.clone();
        let clearer = thread::spawn(move || {
            clear_coordinator.revoke_and_clear(
                || Ok(()),
                || {
                    clear_events
                        .lock()
                        .unwrap()
                        .push("remove native notification and private data");
                    Ok(())
                },
            )
        });
        finish_tx.send(()).unwrap();
        sender.join().unwrap().unwrap();
        clearer.join().unwrap().unwrap();
        assert_eq!(
            *events.lock().unwrap(),
            vec![
                "native delivery",
                "remove native notification and private data"
            ]
        );
        assert_eq!(
            coordinator.with_current_account(generation, || Ok(())),
            Err(LocalDataAccessError::Stale)
        );
    }

    #[test]
    fn custom_time_controls_due_tasks_and_next_wake_without_changing_classroom_time() {
        let today = date_time(0, 0, 0).date();
        let state = DesktopScheduleState {
            tray_date: today,
            classroom_refresh_date: Some(today),
            notification_date: None,
            classroom_retry: None,
            notification_retry: None,
        };
        assert!(!due_desktop_tasks(date_time(9, 14, 59), state, true, 555)
            .contains(&DesktopScheduledTask::SendCourseNotification));
        assert!(due_desktop_tasks(date_time(9, 15, 0), state, true, 555)
            .contains(&DesktopScheduledTask::SendCourseNotification));
        assert_eq!(
            next_desktop_schedule_boundary(date_time(9, 0, 0), state, true, 555),
            date_time(9, 15, 0)
        );
        assert_eq!(
            next_desktop_schedule_boundary(date_time(9, 0, 0), state, true, 1439),
            date_time(23, 59, 0)
        );
        assert!(due_desktop_tasks(date_time(0, 0, 0), state, true, 0)
            .contains(&DesktopScheduledTask::SendCourseNotification));
        assert!(due_desktop_tasks(date_time(23, 59, 0), state, true, 1439)
            .contains(&DesktopScheduledTask::SendCourseNotification));
        assert_eq!(
            next_daily_trigger_after(
                NaiveDate::from_ymd_opt(2026, 12, 31)
                    .unwrap()
                    .and_hms_opt(23, 59, 59)
                    .unwrap(),
                0,
                0
            ),
            NaiveDate::from_ymd_opt(2027, 1, 1)
                .unwrap()
                .and_hms_opt(0, 0, 0)
                .unwrap()
        );
    }

    #[test]
    fn reminder_changes_drop_old_work_without_marking_new_work_as_delivered() {
        let original = DesktopNotificationPreferences {
            enabled: true,
            minutes: 450,
        };
        let changed = DesktopNotificationPreferences {
            enabled: true,
            minutes: 555,
        };
        let disabled = DesktopNotificationPreferences {
            enabled: false,
            minutes: 450,
        };
        let now = date_time(7, 30, 0);
        assert!(notification_delivery_is_current(
            original,
            original,
            now.date(),
            now
        ));
        assert!(!notification_delivery_is_current(
            original,
            changed,
            now.date(),
            now
        ));
        assert!(!notification_delivery_is_current(
            original,
            disabled,
            now.date(),
            now
        ));
        assert!(!notification_delivery_is_current(
            original,
            original,
            now.date(),
            now + ChronoDuration::days(1)
        ));
        assert!(!notification_delivery_is_current(
            changed,
            changed,
            now.date(),
            now
        ));
        let mut state = DesktopScheduleState::after_startup(
            now,
            PersistedDesktopTaskDates {
                classroom_refresh_date: Some(now.date()),
                notification_date: None,
            },
        );
        state.record_result(
            DesktopScheduledTask::SendCourseNotification,
            now.date(),
            now,
            DesktopTaskOutcome::Superseded,
        );
        assert_eq!(state.notification_date, None);
        assert!(due_desktop_tasks(date_time(9, 15, 0), state, true, 555)
            .contains(&DesktopScheduledTask::SendCourseNotification));
        state.mark_completed(DesktopScheduledTask::SendCourseNotification, now.date());
        assert!(!due_desktop_tasks(date_time(12, 0, 0), state, true, 600)
            .contains(&DesktopScheduledTask::SendCourseNotification));
    }

    #[test]
    fn work_crossing_midnight_rechecks_due_notifications_before_sleeping() {
        let started = date_time(23, 59, 0);
        let completed = date_time(0, 0, 1) + ChronoDuration::days(1);
        let mut state = DesktopScheduleState::after_startup(
            started,
            PersistedDesktopTaskDates {
                classroom_refresh_date: None,
                notification_date: None,
            },
        );
        state.record_result(
            DesktopScheduledTask::RefreshClassroomsAndTray,
            started.date(),
            completed,
            DesktopTaskOutcome::Completed,
        );
        state.record_result(
            DesktopScheduledTask::SendCourseNotification,
            started.date(),
            completed,
            DesktopTaskOutcome::Superseded,
        );
        let due = due_desktop_tasks(completed, state, true, 0);
        assert!(due.contains(&DesktopScheduledTask::SendCourseNotification));
        assert!(due.contains(&DesktopScheduledTask::RebuildTrayForDate));
        // The scheduler must process these immediately, not sleep until 07:00.
        assert!(next_desktop_schedule_boundary(completed, state, true, 0) > completed);
        state.mark_completed(
            DesktopScheduledTask::SendCourseNotification,
            completed.date(),
        );
        state.mark_completed(DesktopScheduledTask::RebuildTrayForDate, completed.date());
        assert!(due_desktop_tasks(completed, state, true, 0).is_empty());
    }

    #[test]
    fn daily_trigger_is_strictly_after_now() {
        assert_eq!(
            next_daily_trigger_after(date_time(6, 59, 59), 7, 0),
            date_time(7, 0, 0)
        );
        assert_eq!(
            next_daily_trigger_after(date_time(7, 0, 0), 7, 0),
            date_time(7, 0, 0) + ChronoDuration::days(1)
        );
    }

    #[test]
    fn scheduler_uses_daily_boundaries_when_no_retry_is_pending() {
        let state = DesktopScheduleState::after_startup(
            date_time(6, 0, 0),
            PersistedDesktopTaskDates {
                classroom_refresh_date: None,
                notification_date: None,
            },
        );
        assert_eq!(
            next_desktop_schedule_boundary(date_time(6, 59, 59), state, true, 450),
            date_time(7, 0, 0)
        );
        assert_eq!(
            next_desktop_schedule_boundary(date_time(7, 0, 0), state, true, 450),
            date_time(7, 30, 0)
        );
        assert_eq!(
            next_desktop_schedule_boundary(date_time(7, 30, 0), state, true, 450),
            date_time(0, 0, 0) + ChronoDuration::days(1)
        );
    }

    #[test]
    fn midnight_rebuilds_tray_without_network_refresh() {
        let yesterday = date_time(0, 0, 0).date() - ChronoDuration::days(1);
        let state = DesktopScheduleState {
            tray_date: yesterday,
            classroom_refresh_date: Some(yesterday),
            notification_date: Some(yesterday),
            classroom_retry: None,
            notification_retry: None,
        };

        assert_eq!(
            due_desktop_tasks(date_time(0, 0, 1), state, true, 450),
            vec![DesktopScheduledTask::RebuildTrayForDate]
        );
    }

    #[test]
    fn delayed_wake_refreshes_classrooms_tray_and_notification_once() {
        let yesterday = date_time(0, 0, 0).date() - ChronoDuration::days(1);
        let mut state = DesktopScheduleState {
            tray_date: yesterday,
            classroom_refresh_date: Some(yesterday),
            notification_date: Some(yesterday),
            classroom_retry: None,
            notification_retry: None,
        };
        let now = date_time(8, 0, 0);
        let tasks = due_desktop_tasks(now, state, true, 450);
        assert_eq!(
            tasks,
            vec![
                DesktopScheduledTask::RefreshClassroomsAndTray,
                DesktopScheduledTask::SendCourseNotification,
            ]
        );

        for task in tasks {
            state.record_result(task, now.date(), now, DesktopTaskOutcome::Completed);
        }
        assert!(due_desktop_tasks(now, state, true, 450).is_empty());
    }

    #[test]
    fn startup_without_persisted_state_runs_todays_tasks_once() {
        let state = DesktopScheduleState::after_startup(
            date_time(8, 30, 0),
            PersistedDesktopTaskDates {
                classroom_refresh_date: None,
                notification_date: None,
            },
        );
        assert_eq!(
            due_desktop_tasks(date_time(8, 30, 0), state, true, 450),
            vec![
                DesktopScheduledTask::RefreshClassroomsAndTray,
                DesktopScheduledTask::SendCourseNotification,
            ]
        );
    }

    #[test]
    fn startup_reloads_persisted_completed_dates() {
        let today = date_time(8, 30, 0).date();
        let state = DesktopScheduleState::after_startup(
            date_time(8, 30, 0),
            PersistedDesktopTaskDates {
                classroom_refresh_date: Some(today),
                notification_date: Some(today),
            },
        );
        assert!(due_desktop_tasks(date_time(8, 30, 0), state, true, 450).is_empty());
    }

    #[test]
    fn account_scope_change_reschedules_the_new_accounts_classroom_refresh() {
        let now = date_time(8, 30, 0);
        let mut state = DesktopScheduleState::after_startup(
            now,
            PersistedDesktopTaskDates {
                classroom_refresh_date: Some(now.date()),
                notification_date: Some(now.date()),
            },
        );
        assert!(due_desktop_tasks(now, state, true, 450).is_empty());
        state.classroom_retry = Some(DesktopTaskRetry {
            date: now.date(),
            attempts: MAX_CLASSROOM_REFRESH_RETRIES,
            next_attempt_at: now + CLASSROOM_REFRESH_RETRY_DELAY,
        });
        state.account_scope_changed(now.date(), false);
        assert!(state.classroom_retry.is_none());
        assert_eq!(
            due_desktop_tasks(now, state, true, 450),
            vec![
                DesktopScheduledTask::RefreshClassroomsAndTray,
                DesktopScheduledTask::SendCourseNotification,
            ]
        );
        state.account_scope_changed(now.date(), true);
        assert!(due_desktop_tasks(now, state, false, 450).is_empty());
    }

    #[test]
    fn startup_before_seven_keeps_the_seven_oclock_refresh_due() {
        let state = DesktopScheduleState::after_startup(
            date_time(6, 0, 0),
            PersistedDesktopTaskDates {
                classroom_refresh_date: None,
                notification_date: None,
            },
        );
        assert!(due_desktop_tasks(date_time(6, 59, 59), state, true, 450).is_empty());
        assert_eq!(
            due_desktop_tasks(date_time(7, 0, 0), state, true, 450),
            vec![DesktopScheduledTask::RefreshClassroomsAndTray]
        );
    }

    #[test]
    fn transient_classroom_failures_retry_twice_at_low_frequency() {
        let mut state = DesktopScheduleState::after_startup(
            date_time(6, 0, 0),
            PersistedDesktopTaskDates {
                classroom_refresh_date: None,
                notification_date: None,
            },
        );
        let task = DesktopScheduledTask::RefreshClassroomsAndTray;

        state.record_result(
            task,
            date_time(7, 0, 0).date(),
            date_time(7, 0, 0),
            DesktopTaskOutcome::RetryableFailure,
        );
        assert!(due_desktop_tasks(date_time(7, 14, 59), state, true, 450).is_empty());
        assert_eq!(
            next_desktop_schedule_boundary(date_time(7, 0, 1), state, true, 450),
            date_time(7, 15, 0)
        );
        assert_eq!(
            due_desktop_tasks(date_time(7, 15, 0), state, true, 450),
            vec![task]
        );

        state.record_result(
            task,
            date_time(7, 15, 0).date(),
            date_time(7, 15, 0),
            DesktopTaskOutcome::RetryableFailure,
        );
        assert_eq!(state.classroom_retry.unwrap().attempts, 2);
        assert!(due_desktop_tasks(date_time(7, 29, 59), state, true, 450).is_empty());

        state.record_result(
            task,
            date_time(7, 30, 0).date(),
            date_time(7, 30, 0),
            DesktopTaskOutcome::RetryableFailure,
        );
        assert_eq!(
            state.classroom_refresh_date,
            Some(date_time(7, 30, 0).date())
        );
        assert!(state.classroom_retry.is_none());
    }

    #[test]
    fn cancelled_classroom_fetch_does_not_schedule_retries() {
        let mut state = DesktopScheduleState::after_startup(
            date_time(6, 0, 0),
            PersistedDesktopTaskDates {
                classroom_refresh_date: None,
                notification_date: None,
            },
        );
        let task = DesktopScheduledTask::RefreshClassroomsAndTray;
        let outcome = ScheduledClassroomRefreshError::Cancelled.task_outcome();
        assert_eq!(outcome, DesktopTaskOutcome::PermanentFailure);

        state.record_result(task, date_time(7, 0, 0).date(), date_time(7, 0, 0), outcome);

        assert!(state.classroom_retry.is_none());
        assert!(!due_desktop_tasks(date_time(8, 0, 0), state, true, 450).contains(&task));
    }

    #[test]
    fn disabled_notifications_skip_the_task_and_seven_thirty_boundary() {
        let yesterday = date_time(0, 0, 0).date() - ChronoDuration::days(1);
        let state = DesktopScheduleState {
            tray_date: date_time(8, 0, 0).date(),
            classroom_refresh_date: Some(date_time(8, 0, 0).date()),
            notification_date: Some(yesterday),
            classroom_retry: None,
            notification_retry: None,
        };

        assert!(due_desktop_tasks(date_time(8, 0, 0), state, false, 450).is_empty());
        assert_eq!(
            next_desktop_schedule_boundary(date_time(7, 0, 0), state, false, 450),
            date_time(0, 0, 0) + ChronoDuration::days(1)
        );
    }

    #[test]
    fn scheduler_sleep_reaches_the_next_boundary_without_periodic_wakeups() {
        assert_eq!(
            scheduler_sleep_duration(date_time(7, 0, 0), date_time(8, 0, 0)),
            Duration::from_secs(60 * 60)
        );
        assert_eq!(
            scheduler_sleep_duration(date_time(8, 0, 0), date_time(7, 0, 0)),
            Duration::from_secs(1)
        );
    }
}

fn setup_app(app: &mut tauri::App) -> tauri::Result<()> {
    let account_access_revoked =
        settings_store::account_access_revoked(app.app_handle()).unwrap_or(true);
    LOCAL_DATA.set_account_access_revoked(account_access_revoked);

    #[cfg(not(mobile))]
    {
        let settings = settings_store::load_preferences(app.app_handle())
            .unwrap_or_else(|_| SavedSettings::with_defaults());
        *DESKTOP_NOTIFICATION_PREFERENCES
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = DesktopNotificationPreferences {
            enabled: !account_access_revoked && settings.daily_course_notifications_enabled,
            minutes: settings.daily_course_notification_minutes,
        };
        course_reminders::initialize(&if account_access_revoked {
            SavedSettings::with_defaults()
        } else {
            settings
        });
        setup_tray(app)?;
        let handle = app.app_handle().clone();
        tauri::async_runtime::spawn_blocking(move || {
            // Clear our own historical notifications even when saved preferences
            // equal the disabled/default in-memory state after a cold start.
            if let Err(error) = desktop_notifications::clear(&handle.config().identifier) {
                let _ = handle.emit(
                    "schedule:daily-notification-error",
                    format!("旧课程通知清理失败：{error}"),
                );
            }
            course_reminders::start(handle.clone());
            schedule_desktop_background_tasks(handle);
        });
    }

    #[cfg(mobile)]
    let _ = app;

    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let builder = tauri::Builder::default().manage(qmplus::QmState::default());
    #[cfg(target_os = "linux")]
    let builder = qmplus_linux_ipc::configure(builder);
    #[cfg(not(mobile))]
    let builder = builder.plugin(tauri_plugin_single_instance::init(|app, _, _| {
        if let Some(window) = app.get_webview_window("main") {
            let _ = window.show();
            let _ = window.unminimize();
            let _ = window.set_focus();
        }
    }));

    builder
        .setup(|app| {
            setup_app(app)?;
            Ok(())
        })
        .on_window_event(|window, event| {
            #[cfg(not(mobile))]
            {
                keep_main_window_in_tray(window, event);
                if matches!(event, tauri::WindowEvent::Focused(true)) {
                    wake_desktop_scheduler();
                }
            }

            #[cfg(mobile)]
            let _ = (window, event);
        })
        .invoke_handler(tauri::generate_handler![
            qmplus::connect_qmplus,
            qmplus::set_qmplus_enabled,
            qmplus::begin_qmplus_sync,
            qmplus::load_qmplus,
            qmplus::load_qmplus_connection_status,
            qmplus::disconnect_qmplus,
            qmplus::accept_qmplus_snapshot,
            qmplus::accept_qmplus_auth,
            qmplus_login::load_qmplus_login,
            qmplus_login::save_qmplus_login,
            qmplus_login::set_qmplus_autofill,
            qmplus_login::clear_qmplus_login,
            get_metadata,
            desktop_update::check_desktop_update,
            desktop_update::open_desktop_update_release,
            get_campus_service_hours,
            get_classroom_forecast,
            load_saved_settings,
            save_saved_settings,
            clear_local_data,
            load_saved_schedule,
            load_course_deletions,
            delete_schedule_course,
            restore_schedule_course,
            load_saved_schedule_for_scope,
            load_saved_classrooms,
            load_saved_classrooms_for_scope,
            fetch_schedule,
            import_schedule_to_calendar,
            import_favorite_deadlines_to_calendar,
            fetch_classrooms,
            fetch_holidays,
            fetch_weather,
            fetch_almanac,
            fetch_deadlines,
            fetch_important_events,
            fetch_shuttle_bus,
            fetch_assignments,
            fetch_assignment_list,
            fetch_course_list,
            fetch_exams,
            fetch_grade_terms,
            fetch_grades,
            fetch_deadline_calendar,
            fetch_custom_deadline_calendar,
            fetch_assignment_calendar,
            set_interface_language,
        ])
        .build(tauri::generate_context!())
        .expect("error while building tauri application")
        .run(|_, event| {
            #[cfg(not(mobile))]
            if matches!(event, tauri::RunEvent::Resumed) {
                wake_desktop_scheduler();
            }

            #[cfg(mobile)]
            let _ = event;
        });
}
