use crate::deadlines::fetch_custom_deadline_calendar;
use crate::error::{ServiceError, ServiceResult};
use crate::models::{CustomDeadlineCalendarRequest, DeadlineCalendarResponse};

pub const SOURCE_ENV: &str = "WTS_CUSTOM_SCHEDULE_URL";

pub async fn fetch(from: &str, to: &str) -> ServiceResult<DeadlineCalendarResponse> {
    let url = std::env::var(SOURCE_ENV)
        .ok()
        .filter(|url| !url.trim().is_empty())
        .ok_or_else(|| {
            ServiceError::new(
                "请在启动前设置 WTS_CUSTOM_SCHEDULE_URL，指向公开 HTTPS 自定义日程源。",
            )
        })?;
    fetch_custom_deadline_calendar(&CustomDeadlineCalendarRequest {
        url,
        start_date: from.to_string(),
        end_date: to.to_string(),
    })
    .await
}

pub fn display_item(item: &crate::models::DeadlineItem) -> String {
    let name: String = item
        .name
        .chars()
        .filter(|value| !value.is_control()
            && !matches!(value, '\u{2028}' | '\u{2029}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}'))
        .collect();
    format!("{} · 自定义 · {name}", item.primary_deadline)
}
