use std::collections::BTreeSet;
use std::hash::{BuildHasher, RandomState};
use std::time::{Duration, Instant};

use chrono::{DateTime, NaiveDate, NaiveDateTime};
use where_to_study_lib::assignments::CloudCatalogue;
use where_to_study_lib::config::now_in_app_clock;
use where_to_study_lib::credential_store::Credentials;
use where_to_study_lib::error::ServiceResult;
use where_to_study_lib::models::AssignmentDeadlineItem;
use where_to_study_lib::scoped_cache::new_account_scope;

const REFRESH_INTERVAL: Duration = Duration::from_secs(15 * 60);
const URGENT_REFRESH_INTERVAL: Duration = Duration::from_secs(10 * 60);
type AssignmentKey = (String, Option<String>);

struct Owner {
    fingerprint: u64,
    cache_scope: String,
}

#[derive(Default)]
pub struct CloudSync {
    pub catalogue: Option<CloudCatalogue>,
    pub error: Option<String>,
    pub show_courses: bool,
    owner: Option<Owner>,
    signatures: RandomState,
    next_refresh: Option<Instant>,
    auth_blocked: bool,
    automatic_disabled: bool,
    seen: Option<BTreeSet<AssignmentKey>>,
    unread: BTreeSet<AssignmentKey>,
}

impl CloudSync {
    pub fn due(&self, now: Instant) -> bool {
        self.automatic_enabled()
            && !self.auth_blocked
            && self.has_requested()
            && self.next_refresh.is_some_and(|next| now >= next)
    }

    pub fn has_requested(&self) -> bool {
        self.owner.is_some()
    }

    fn fingerprint(&self, credentials: &Credentials) -> u64 {
        // The keyed hasher and matching tag live only inside this TUI process.
        self.signatures.hash_one((
            &credentials.account,
            &credentials.account_scope,
            &credentials.password,
            &credentials.teaching_cloud_password,
        ))
    }

    pub fn authorize_request(
        &mut self,
        credentials: &Credentials,
        explicit: bool,
    ) -> ServiceResult<Option<(String, bool)>> {
        if let Some(owner) = &self.owner {
            if owner.fingerprint == self.fingerprint(credentials) {
                return Ok(Some((owner.cache_scope.clone(), false)));
            }
            self.revoke_credentials();
        }
        if !explicit {
            return Ok(None);
        }
        // A consent has its own in-process scope even for legacy saved login
        // files with a missing scope. Never join a previous owner's fetch.
        let cache_scope = new_account_scope()?;
        self.owner = Some(Owner {
            fingerprint: self.fingerprint(credentials),
            cache_scope: cache_scope.clone(),
        });
        Ok(Some((cache_scope, true)))
    }

    pub fn revoke_credentials(&mut self) {
        self.clear_owner();
        self.error = Some("教学云凭据已改变或不可读取，请在作业页按 r 重新获取。".into());
    }

    pub fn automatic_enabled(&self) -> bool {
        !self.automatic_disabled
    }

    pub fn toggle_automatic(&mut self) {
        self.automatic_disabled = !self.automatic_disabled;
    }

    pub fn clear_owner(&mut self) {
        *self = Self {
            automatic_disabled: self.automatic_disabled,
            ..Self::default()
        };
    }

    pub fn apply(&mut self, result: ServiceResult<CloudCatalogue>, now: Instant) {
        self.next_refresh = Some(now + REFRESH_INTERVAL);
        match result {
            Ok(mut value) => {
                value
                    .assignments
                    .sort_by(|a, b| (&a.deadline, &a.title).cmp(&(&b.deadline, &b.title)));
                let current = value
                    .assignments
                    .iter()
                    .map(assignment_key)
                    .collect::<BTreeSet<_>>();
                if let Some(seen) = &mut self.seen {
                    let additions: Vec<_> = current
                        .difference(seen)
                        .filter(|key| {
                            assignment_alias(seen, &current, key)
                                .is_none_or(|previous| self.unread.contains(previous))
                        })
                        .cloned()
                        .collect();
                    self.unread.retain(|key| current.contains(key));
                    self.unread.extend(additions);
                    seen.extend(current);
                } else {
                    self.seen = Some(current);
                }
                if has_urgent_assignment(&value.assignments, now_in_app_clock().naive_local()) {
                    self.next_refresh = Some(now + URGENT_REFRESH_INTERVAL);
                }
                self.auth_blocked = false;
                self.error = None;
                self.catalogue = Some(value);
            }
            Err(error) => {
                self.auth_blocked = error.authentication_expired
                    || ["统一认证", "验证码", "双重验证", "MFA", "凭据已改变"]
                        .iter()
                        .any(|reason| error.message.contains(reason));
                self.error = Some(if self.auth_blocked {
                    "教学云更新失败，自动刷新已暂停。请检查设置或完成学校要求的验证，再按 r 重试。"
                        .into()
                } else {
                    "教学云更新失败，按 r 重试。".into()
                });
            }
        }
    }

    pub fn unread_count(&self) -> usize {
        self.unread.len()
    }

    pub fn is_unread(&self, item: &AssignmentDeadlineItem) -> bool {
        self.unread.contains(&assignment_key(item))
    }

    pub fn mark_read(&mut self) {
        self.unread.clear();
    }

    pub fn deadlines(&self, from: NaiveDate, to: NaiveDate) -> Vec<&AssignmentDeadlineItem> {
        self.catalogue
            .iter()
            .flat_map(|value| &value.assignments)
            .filter(|item| assignment_date(item).is_some_and(|day| from <= day && day <= to))
            .collect()
    }

    pub fn status<'a>(&self, item: &'a AssignmentDeadlineItem) -> &'a str {
        if self.error.is_some() {
            "状态待更新"
        } else {
            item.status.as_deref().unwrap_or("状态未标注")
        }
    }

    pub fn last_success(&self) -> Option<String> {
        let time = DateTime::parse_from_rfc3339(&self.catalogue.as_ref()?.fetched_at).ok()?;
        Some(
            time.with_timezone(&now_in_app_clock().timezone())
                .format("%Y-%m-%d %H:%M")
                .to_string(),
        )
    }

    pub fn deadline_lines(&self, from: NaiveDate, to: NaiveDate) -> Vec<String> {
        if self.catalogue.is_none() {
            return vec![self
                .error
                .as_deref()
                .unwrap_or("首次同步请在查询 → 作业按 r")
                .to_owned()];
        }
        let mut lines = Vec::new();
        if self.error.is_some() {
            let timestamp = self.last_success().unwrap_or_else(|| "时间未知".into());
            lines.push(format!("教学云更新失败 · 上次成功 {timestamp}"));
        }
        let items = self.deadlines(from, to);
        if items.is_empty() {
            lines.push(
                if self.error.is_some() {
                    "上次同步在这段时间内暂无作业截止"
                } else {
                    "这段时间暂无作业截止"
                }
                .into(),
            );
        }
        lines.extend(items.into_iter().map(|item| {
            let deadline = if from == to {
                item.deadline
                    .split_once(' ')
                    .map_or(item.deadline.as_str(), |(_, time)| time)
            } else {
                item.deadline.as_str()
            };
            format!(
                "{deadline} · {} · {} · {}",
                item.title,
                item.course_name.as_deref().unwrap_or("课程未标注"),
                self.status(item),
            )
        }));
        lines
    }
}

fn has_urgent_assignment(items: &[AssignmentDeadlineItem], now: NaiveDateTime) -> bool {
    items.iter().any(|item| {
        if item.status.as_deref() != Some("未提交") {
            return false;
        }
        NaiveDateTime::parse_from_str(&item.deadline, "%Y-%m-%d %H:%M:%S%.f").is_ok_and(
            |deadline| {
                let remaining = deadline - now;
                remaining >= chrono::Duration::zero() && remaining <= chrono::Duration::hours(24)
            },
        )
    })
}

fn assignment_date(item: &AssignmentDeadlineItem) -> Option<NaiveDate> {
    // The shared Teaching Cloud parser normalizes timestamps to Beijing time.
    NaiveDate::parse_from_str(item.deadline.get(..10)?, "%Y-%m-%d").ok()
}

fn assignment_key(item: &AssignmentDeadlineItem) -> AssignmentKey {
    (item.id.clone(), item.course_id.clone())
}

fn assignment_alias<'a>(
    seen: &'a BTreeSet<AssignmentKey>,
    current: &BTreeSet<AssignmentKey>,
    key: &AssignmentKey,
) -> Option<&'a AssignmentKey> {
    fn single_match<'a>(keys: &'a BTreeSet<AssignmentKey>, id: &str) -> Option<&'a AssignmentKey> {
        let mut matches = keys
            .range((id.to_owned(), None)..)
            .take_while(|(candidate, _)| candidate == id);
        let first = matches.next()?;
        matches.next().is_none().then_some(first)
    }

    // The homepage feed sometimes omits the class ID. Treat that as the
    // same assignment only when exactly one class can own it.
    single_match(current, &key.0)?;
    let previous = single_match(seen, &key.0)?;
    (previous.1.is_none() || key.1.is_none()).then_some(previous)
}

#[cfg(test)]
pub fn sample_catalogue(assignments: Vec<AssignmentDeadlineItem>) -> CloudCatalogue {
    CloudCatalogue {
        fetched_at: "2026-12-16T00:00:00Z".into(),
        courses: Vec::new(),
        assignments,
        cache_warning: false,
        new_assignment_ids: Vec::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use where_to_study_lib::error::ServiceError;

    fn assignment(course: &str) -> AssignmentDeadlineItem {
        AssignmentDeadlineItem {
            course_id: Some(course.into()),
            id: "same-id".into(),
            title: "期末报告".into(),
            course_name: Some("软件工程".into()),
            deadline: "2000-12-16 01:30:00".into(),
            status: Some("未提交".into()),
        }
    }

    fn credentials(account: &str, academic: &str, cloud: &str) -> Credentials {
        Credentials {
            account: account.into(),
            password: academic.into(),
            teaching_cloud_password: Some(cloud.into()),
            account_scope: String::new(),
        }
    }

    #[test]
    fn background_requires_same_consent_and_each_owner_gets_a_private_cache_scope() {
        let mut sync = CloudSync::default();
        let academic = new_account_scope().unwrap();
        let replacement = new_account_scope().unwrap();
        let first = credentials("test-A", &academic, &new_account_scope().unwrap());
        let changed = credentials("test-A", &academic, &replacement);
        let other = credentials("test-B", &academic, &replacement);
        assert_eq!(sync.authorize_request(&first, false).unwrap(), None);
        let (first_scope, rotated) = sync.authorize_request(&first, true).unwrap().unwrap();
        assert!(rotated);
        assert_eq!(
            sync.authorize_request(&first, false).unwrap(),
            Some((first_scope.clone(), false)),
        );
        sync.apply(Ok(sample_catalogue(vec![assignment("A")])), Instant::now());
        assert_eq!(sync.authorize_request(&changed, false).unwrap(), None);
        assert!(sync.catalogue.is_none());
        assert!(!sync.has_requested());
        let (changed_scope, rotated) = sync.authorize_request(&changed, true).unwrap().unwrap();
        assert!(rotated);
        assert_ne!(changed_scope, first_scope);
        assert_eq!(sync.authorize_request(&other, false).unwrap(), None);
        let (other_scope, _) = sync.authorize_request(&other, true).unwrap().unwrap();
        assert_ne!(other_scope, changed_scope);
    }

    #[test]
    fn already_seen_assignments_do_not_realert_after_disappearing_or_gaining_class_id() {
        let mut sync = CloudSync::default();
        let now = Instant::now();
        let mut homepage = assignment("A");
        homepage.course_id = None;
        sync.apply(Ok(sample_catalogue(vec![homepage])), now);
        sync.apply(Ok(sample_catalogue(vec![])), now);
        sync.apply(Ok(sample_catalogue(vec![assignment("A")])), now);
        assert_eq!(sync.unread_count(), 0);

        sync.apply(
            Ok(sample_catalogue(vec![assignment("A"), assignment("B")])),
            now,
        );
        assert_eq!(sync.unread_count(), 1);
        assert!(sync.is_unread(&assignment("B")));
        sync.mark_read();
        sync.apply(Ok(sample_catalogue(vec![assignment("A")])), now);
        sync.apply(
            Ok(sample_catalogue(vec![assignment("A"), assignment("B")])),
            now,
        );
        assert_eq!(sync.unread_count(), 0);
    }

    #[test]
    fn sync_preserves_deadlines_hides_old_status_and_pauses_on_auth() {
        let mut sync = CloudSync::default();
        let t = Instant::now();
        assert!(!sync.due(t));
        let login = credentials(
            "test-school",
            &new_account_scope().unwrap(),
            &new_account_scope().unwrap(),
        );
        sync.authorize_request(&login, true).unwrap().unwrap();
        sync.apply(Ok(sample_catalogue(vec![assignment("A")])), t);
        assert!(!sync.due(t + REFRESH_INTERVAL - Duration::from_secs(1)));
        assert!(sync.due(t + REFRESH_INTERVAL));
        assert_eq!(sync.unread_count(), 0);
        let day = NaiveDate::from_ymd_opt(2000, 12, 16).unwrap();
        assert_eq!(sync.deadlines(day, day).len(), 1);
        sync.apply(Err(ServiceError::new("offline")), t);
        assert_eq!(sync.deadlines(day, day).len(), 1);
        assert_eq!(sync.status(sync.deadlines(day, day)[0]), "状态待更新");
        assert!(sync.last_success().is_some());
        assert!(sync.due(t + REFRESH_INTERVAL));
        sync.toggle_automatic();
        assert!(!sync.due(t + REFRESH_INTERVAL));
        sync.toggle_automatic();
        sync.apply(Err(ServiceError::new("统一认证未返回有效票据")), t);
        assert!(!sync.due(t + REFRESH_INTERVAL * 2));
        assert!(sync.error.as_deref().unwrap().contains("已暂停"));
        sync.apply(
            Ok(sample_catalogue(vec![assignment("A"), assignment("B")])),
            t,
        );
        assert_eq!(sync.unread_count(), 1);
        assert!(sync.is_unread(&assignment("B")));
        sync.mark_read();
        sync.apply(
            Ok(sample_catalogue(vec![assignment("A"), assignment("B")])),
            t,
        );
        assert_eq!(sync.unread_count(), 0);
        assert!(sync.due(t + REFRESH_INTERVAL));
    }
    #[test]
    fn urgent_interval_uses_beijing_deadlines_of_pending_assignments() {
        let item = assignment("A");
        let now = NaiveDate::from_ymd_opt(2000, 12, 15)
            .unwrap()
            .and_hms_opt(1, 30, 0)
            .unwrap();
        assert!(has_urgent_assignment(std::slice::from_ref(&item), now));
        assert!(!has_urgent_assignment(
            std::slice::from_ref(&item),
            now - chrono::Duration::minutes(1)
        ));
        assert!(!has_urgent_assignment(
            &[AssignmentDeadlineItem {
                status: Some("已提交".into()),
                ..item
            }],
            now
        ));
    }
}
