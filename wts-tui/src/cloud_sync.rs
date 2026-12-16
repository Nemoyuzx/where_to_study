use std::collections::BTreeSet;
use std::time::{Duration, Instant};

use chrono::{DateTime, NaiveDate, NaiveDateTime};
use where_to_study_lib::assignments::CloudCatalogue;
use where_to_study_lib::config::now_in_app_clock;
use where_to_study_lib::error::ServiceResult;
use where_to_study_lib::models::AssignmentDeadlineItem;

const REFRESH_INTERVAL: Duration = Duration::from_secs(15 * 60);
const URGENT_REFRESH_INTERVAL: Duration = Duration::from_secs(10 * 60);
type AssignmentKey = (Option<String>, String);

#[derive(Default)]
pub struct CloudSync {
    pub catalogue: Option<CloudCatalogue>,
    pub error: Option<String>,
    pub show_courses: bool,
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
            && self.next_refresh.is_some_and(|next| now >= next)
    }

    pub fn has_requested(&self) -> bool {
        self.next_refresh.is_some()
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
                self.unread.retain(|key| current.contains(key));
                if let Some(previous) = &self.seen {
                    self.unread.extend(current.difference(previous).cloned());
                }
                self.seen = Some(current);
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
    (item.course_id.clone(), item.id.clone())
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

    #[test]
    fn sync_preserves_deadlines_hides_old_status_and_pauses_on_auth() {
        let mut sync = CloudSync::default();
        let t = Instant::now();
        assert!(!sync.due(t));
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
