use std::collections::HashSet;
use std::sync::{LazyLock, OnceLock};
use std::time::{Duration, Instant};

use chrono::{DateTime, Datelike, Days, NaiveDate, NaiveTime, Utc};
use chrono_tz::Asia::Shanghai;
use reqwest::{Client, Url};
use serde::{de::DeserializeOwned, Deserialize, Serialize};
use tokio::sync::Mutex;

use crate::config::{CAMPUSES, SLOT_TIMES};

const DINING_URL: &str = "https://where-to-study.cn/api/dining-hours";
const FORECAST_URL: &str = "https://where-to-study.cn/api/classrooms/forecast";
const DINING_CALENDAR: &str = "https://www.bupt.edu.cn/ggfw/xl.htm";
const SERVICE_SOURCE_HOSTS: &[&str] = &[
    "hq.bupt.edu.cn",
    "guide.byrdocs.org",
    "www.xiaohongshu.com",
    "zgtjh.com.cn",
];
const DINING_TERMS: [(&str, &str); 2] =
    [("2026-09-14", "2027-01-15"), ("2027-03-01", "2027-07-16")];
const DINING_CACHE_TTL: Duration = Duration::from_secs(300);
const DINING_RETRY_TTL: Duration = Duration::from_secs(60);
const SLOT_COUNT: usize = SLOT_TIMES.len();
const INVALID_DINING: &str = "校园服务时间数据格式不正确。";
const INVALID_FORECAST: &str = "教室展望数据与所选校区、日期或节次不一致。";
const FORECAST_TEACHING_WEEKS_ONLY: &str = "空教室预测仅在同一学期的教学周内开放。";

static HTTP: OnceLock<Result<Client, String>> = OnceLock::new();
static FORECAST_CALENDAR: LazyLock<Option<ClassroomTeachingCalendar>> = LazyLock::new(|| {
    Some(ClassroomTeachingCalendar {
        windows: parse_date_ranges(include_str!(
            "../../contracts/v1/classroom-teaching-windows.json"
        ))?,
        breaks: parse_date_ranges(include_str!(
            "../../contracts/v1/classroom-teaching-breaks.json"
        ))?,
    })
});
static DINING_CACHE: Mutex<DiningCache> = Mutex::const_new(DiningCache {
    snapshot: None,
    attempted: None,
    last_error: None,
});

#[derive(Debug, Serialize)]
pub struct CampusServiceHours {
    pub campus: String,
    pub today: String,
    pub date: String,
    pub time: String,
    pub server_time: String,
    pub checked_at: String,
    pub published: String,
    pub source: String,
    pub model: String,
    pub notices_url: String,
    pub calendar_url: String,
    pub image_url: String,
    pub declared: usize,
    pub count_matches: bool,
    pub warning: Option<String>,
    pub notices: Vec<ServiceNotice>,
    pub entries: Vec<ServiceEntry>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct ServiceNotice {
    pub title: String,
    pub url: String,
    pub published: String,
    pub start: Option<String>,
    pub end: Option<String>,
    pub campus: Option<String>,
    pub kind: Option<String>,
    pub resumes: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct ServiceEntry {
    pub category: String,
    pub group: String,
    pub place: String,
    pub room: String,
    pub location: Option<String>,
    pub aliases: Option<String>,
    pub periods: Vec<ServicePeriod>,
    pub hours: Vec<ServiceRule>,
    pub weekdays_only: bool,
    pub reference: bool,
    pub self_service: bool,
    pub source: ServiceSource,
    pub note: Option<String>,
    pub status: ServiceStatus,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct ServicePeriod {
    pub start: String,
    pub end: String,
    pub meal: Option<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct ServiceRule {
    pub start: String,
    pub end: String,
    pub days: Option<Vec<u8>>,
    pub label: Option<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct ServiceSource {
    pub label: String,
    pub url: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ServiceState {
    Open,
    Closed,
    Pending,
}

#[derive(Debug, Serialize)]
pub struct ServiceStatus {
    pub state: ServiceState,
    pub label: String,
    pub next: Option<ServiceChange>,
}

#[derive(Debug, Serialize)]
pub struct ServiceChange {
    pub date: String,
    pub time: String,
    pub action: String,
}

#[derive(Debug, Deserialize, Serialize)]
pub struct ClassroomForecast {
    pub today: String,
    pub date: String,
    pub campus_name: String,
    pub is_holiday: bool,
    pub observed_at: Option<String>,
    pub observed_slots: Vec<u8>,
    pub sample_dates: Vec<String>,
    pub lookback_weeks: usize,
    pub rooms: Vec<ForecastRoom>,
}

#[derive(Debug, Deserialize, Serialize)]
pub struct ForecastRoom {
    pub building: String,
    pub room: String,
    pub size: Option<u32>,
    pub available_slots: Vec<u8>,
    pub unavailable_slots: Vec<u8>,
    pub predicted_slots: Vec<u8>,
    pub sample_count_by_slot: [u8; SLOT_COUNT],
    pub free_count_by_slot: [u8; SLOT_COUNT],
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DiningSnapshot {
    #[serde(rename = "schema_version")]
    schema_version: String,
    status: String,
    server_time: String,
    time_zone: String,
    source: String,
    published: String,
    checked_at: String,
    model: String,
    notices: String,
    notice_review: NoticeReview,
    campuses: Vec<DiningCampus>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct NoticeReview {
    pages_checked: usize,
    candidates: Vec<ServiceNotice>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DiningCampus {
    campus: String,
    image: String,
    declared: usize,
    count_matches: bool,
    rows: Vec<DiningRoom>,
    services: Vec<CampusService>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct DiningRoom {
    hall: String,
    room: String,
    weekdays_only: bool,
    periods: Vec<ServicePeriod>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct CampusService {
    category: String,
    place: String,
    name: Option<String>,
    aliases: String,
    location: String,
    hours: Vec<ServiceRule>,
    source: ServiceSource,
    note: Option<String>,
    #[serde(default)]
    reference: bool,
    #[serde(default)]
    self_service: bool,
}

struct DiningCache {
    snapshot: Option<DiningSnapshot>,
    attempted: Option<Instant>,
    last_error: Option<String>,
}

struct ClassroomTeachingCalendar {
    windows: Vec<(NaiveDate, NaiveDate)>,
    breaks: Vec<(NaiveDate, NaiveDate)>,
}

impl DiningCache {
    fn needs_refresh(&self, requested_at: Instant, refresh: bool) -> bool {
        let ttl = if self.last_error.is_none() {
            DINING_CACHE_TTL
        } else {
            DINING_RETRY_TTL
        };
        self.attempted
            .is_none_or(|last| (refresh && last < requested_at) || last.elapsed() >= ttl)
    }
}

fn valid_text(value: &str, max: usize) -> bool {
    !value.trim().is_empty() && value.chars().count() <= max && !value.chars().any(char::is_control)
}

fn valid_link(value: &str, hosts: &[&str]) -> bool {
    valid_text(value, 1024)
        && Url::parse(value).is_ok_and(|url| {
            url.scheme() == "https"
                && url.host_str().is_some_and(|host| hosts.contains(&host))
                && url.port().is_none()
                && url.username().is_empty()
                && url.password().is_none()
        })
}

fn parse_date(value: &str) -> Option<NaiveDate> {
    let parsed = NaiveDate::parse_from_str(value, "%Y-%m-%d").ok()?;
    (value.len() == 10 && parsed.to_string() == value).then_some(parsed)
}

fn parse_date_ranges(source: &str) -> Option<Vec<(NaiveDate, NaiveDate)>> {
    serde_json::from_str::<Vec<(&str, &str)>>(source)
        .ok()?
        .into_iter()
        .map(|(start, end)| {
            let (start, end) = (parse_date(start)?, parse_date(end)?);
            (start <= end).then_some((start, end))
        })
        .collect()
}

fn parse_clock(value: &str) -> Option<NaiveTime> {
    let parsed = NaiveTime::parse_from_str(value, "%H:%M").ok()?;
    (value.len() == 5 && parsed.format("%H:%M").to_string() == value).then_some(parsed)
}

fn parse_timestamp(value: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(value)
        .ok()
        .map(|date| date.to_utc())
}

fn campus_name(campus: &str) -> Result<&'static str, String> {
    CAMPUSES
        .iter()
        .find(|known| known.id == campus || known.name == campus)
        .map(|known| known.name)
        .ok_or_else(|| "请选择西土城或沙河校区。".into())
}

fn date_in_window(
    selected: Option<&str>,
    today: NaiveDate,
    max_offset: u64,
) -> Result<NaiveDate, String> {
    let Some(selected) = selected else {
        return Ok(today);
    };
    parse_date(selected)
        .filter(|date| {
            *date >= today
                && today
                    .checked_add_days(Days::new(max_offset))
                    .is_some_and(|last| *date <= last)
        })
        .ok_or_else(|| {
            format!("日期应为 YYYY-MM-DD，且在北京时间今天至未来第 {max_offset} 天之间。")
        })
}

pub(crate) async fn fetch_json<T: DeserializeOwned>(
    url: &str,
    query: &[(&str, &str)],
    limit: usize,
    label: &str,
) -> Result<T, String> {
    let client = HTTP
        .get_or_init(|| {
            Client::builder()
                .connect_timeout(Duration::from_secs(5))
                .timeout(Duration::from_secs(9))
                .https_only(true)
                .redirect(reqwest::redirect::Policy::none())
                .user_agent(concat!("WhereToStudy/", env!("CARGO_PKG_VERSION")))
                .build()
                .map_err(|_| "无法初始化公共数据请求。".to_string())
        })
        .as_ref()
        .map_err(Clone::clone)?;
    let request = client.get(url);
    let request = if query.is_empty() {
        request
    } else {
        request.query(query)
    };
    let mut response = request
        .header(reqwest::header::ACCEPT, "application/json")
        .send()
        .await
        .map_err(|_| format!("无法连接{label}接口，请稍后重试。"))?;
    if !response.status().is_success() {
        return Err(format!(
            "{label}接口暂不可用（HTTP {}）。",
            response.status().as_u16()
        ));
    }
    let oversized = || format!("{label}数据超过大小上限。");
    if response
        .content_length()
        .is_some_and(|len| len > limit as u64)
    {
        return Err(oversized());
    }
    let mut data = Vec::new();
    while let Some(chunk) = response
        .chunk()
        .await
        .map_err(|_| format!("无法完整读取{label}数据，请稍后重试。"))?
    {
        if chunk.len() > limit.saturating_sub(data.len()) {
            return Err(oversized());
        }
        data.extend_from_slice(&chunk);
    }
    serde_json::from_slice(&data).map_err(|_| format!("{label}数据格式不正确。"))
}

impl ServiceNotice {
    fn applies(&self, campus: &str, date: &str) -> bool {
        self.campus.as_deref().is_none_or(|name| name == campus)
            && date >= self.start.as_deref().unwrap_or(&self.published)
            && self.end.as_deref().is_none_or(|end| date <= end)
    }

    fn valid(&self) -> bool {
        valid_text(&self.title, 200)
            && valid_link(&self.url, &["hq.bupt.edu.cn"])
            && parse_date(&self.published).is_some()
            && [&self.start, &self.end, &self.resumes]
                .into_iter()
                .all(|value| {
                    value
                        .as_deref()
                        .is_none_or(|date| parse_date(date).is_some())
                })
            && self
                .start
                .as_ref()
                .zip(self.end.as_ref())
                .is_none_or(|(start, end)| start <= end)
            && self
                .campus
                .as_ref()
                .is_none_or(|campus| CAMPUSES.iter().any(|known| known.name == campus))
            && self.kind.as_deref().is_none_or(|kind| valid_text(kind, 80))
    }
}

impl DiningSnapshot {
    fn validated(self) -> Result<Self, String> {
        if self.schema_version == "1.0"
            && self.time_zone == "Asia/Shanghai"
            && matches!(self.status.as_str(), "healthy" | "stale")
            && parse_timestamp(&self.server_time).is_some()
            && parse_timestamp(&self.checked_at).is_some()
            && parse_date(&self.published).is_some()
            && valid_text(&self.model, 80)
            && valid_link(&self.source, &["hq.bupt.edu.cn"])
            && valid_link(&self.notices, &["hq.bupt.edu.cn"])
            && self.notice_review.pages_checked > 0
            && self.notice_review.candidates.len() <= 100
            && self
                .notice_review
                .candidates
                .iter()
                .all(ServiceNotice::valid)
            && self.campuses.len() == CAMPUSES.len()
            && CAMPUSES.iter().all(|known| {
                self.campuses
                    .iter()
                    .any(|campus| campus.campus == known.name)
            })
            && self.campuses.iter().all(DiningCampus::valid)
        {
            Ok(self)
        } else {
            Err(INVALID_DINING.into())
        }
    }
}

impl DiningCampus {
    fn valid(&self) -> bool {
        let mut names = HashSet::new();
        let mut services = HashSet::new();
        valid_link(&self.image, &["hq.bupt.edu.cn"])
            && self.declared > 0
            && self.count_matches == (self.declared == self.rows.len())
            && (1..=48).contains(&self.rows.len())
            && self
                .rows
                .iter()
                .all(|row| names.insert((&row.hall, &row.room)) && row.valid())
            && self.services.len() <= 64
            && self.services.iter().all(|entry| {
                services.insert((&entry.category, &entry.place, &entry.name)) && entry.valid()
            })
    }
}

fn valid_period(start: &str, end: &str) -> bool {
    parse_clock(start).is_some() && parse_clock(end).is_some() && start < end
}

impl DiningRoom {
    fn valid(&self) -> bool {
        valid_text(&self.hall, 45)
            && valid_text(&self.room, 80)
            && (1..=3).contains(&self.periods.len())
            && self.periods.iter().all(|period| {
                valid_period(&period.start, &period.end)
                    && match period.meal.as_deref() {
                        Some("早餐" | "午餐" | "晚餐") => true,
                        None => self.periods.len() == 1,
                        _ => false,
                    }
            })
            && self
                .periods
                .windows(2)
                .all(|pair| pair[0].end <= pair[1].start)
    }

    fn allows(&self, date: NaiveDate) -> bool {
        !self.weekdays_only || date.weekday().number_from_monday() <= 5
    }
}

impl CampusService {
    fn valid(&self) -> bool {
        let mut seen_days = HashSet::new();
        valid_text(&self.category, 32)
            && valid_text(&self.place, 80)
            && valid_text(&self.location, 160)
            && valid_text(&self.aliases, 256)
            && valid_text(&self.source.label, 160)
            && self.name.as_deref().is_none_or(|name| valid_text(name, 80))
            && self
                .note
                .as_deref()
                .is_none_or(|note| valid_text(note, 512))
            && self.hours.len() <= 7
            && self.hours.iter().all(|rule| {
                valid_period(&rule.start, &rule.end)
                    && rule
                        .label
                        .as_deref()
                        .is_none_or(|label| valid_text(label, 80))
                    && match &rule.days {
                        Some(days) => {
                            !days.is_empty()
                                && days.iter().all(|day| *day < 7 && seen_days.insert(*day))
                        }
                        None => self.hours.len() == 1,
                    }
            })
    }

    fn rule_on(&self, date: NaiveDate) -> Option<&ServiceRule> {
        self.hours.iter().find(|rule| {
            rule.days
                .as_ref()
                .is_none_or(|days| days.contains(&(date.weekday().num_days_from_sunday() as u8)))
        })
    }
}

fn regular_term(date: &str) -> bool {
    DINING_TERMS
        .iter()
        .any(|(start, end)| (*start..=*end).contains(&date))
}

fn dining_warning(
    data: &DiningSnapshot,
    campus: &str,
    date: NaiveDate,
    now: DateTime<Utc>,
    refresh_failed: bool,
) -> Option<&'static str> {
    let key = date.to_string();
    if refresh_failed {
        return Some("本次更新未完成，以下保留最近一次核对的常规时间。");
    }
    if data.status != "healthy"
        || parse_timestamp(&data.checked_at).is_none_or(|checked| {
            let age = now.signed_duration_since(checked);
            age < chrono::Duration::minutes(-5) || age > chrono::Duration::hours(3)
        })
    {
        return Some("最近一次核对未完成或数据已过期，以下保留上次核对的常规时间。");
    }
    if data
        .notice_review
        .candidates
        .iter()
        .any(|notice| notice.applies(campus, &key))
    {
        return Some("后勤部有可能影响供餐的安排，请核对后勤通知。");
    }
    if !regular_term(&key) || key < data.published {
        return Some("该日期在已核对的常规学期范围之外，请以学校通知为准。");
    }
    if crate::holidays::is_offline_public_holiday(date) {
        return Some("节假日可能调整开放时间，请查看后勤通知。");
    }
    None
}

fn status(state: ServiceState, label: &str, next: Option<ServiceChange>) -> ServiceStatus {
    ServiceStatus {
        state,
        label: label.to_string(),
        next,
    }
}

fn change(date: NaiveDate, time: &str, action: &str) -> ServiceChange {
    ServiceChange {
        date: date.to_string(),
        time: time.to_string(),
        action: action.to_string(),
    }
}

fn dining_status(
    data: &DiningSnapshot,
    campus: &str,
    row: &DiningRoom,
    date: NaiveDate,
    time: &str,
    now: DateTime<Utc>,
    paused: bool,
) -> ServiceStatus {
    if paused {
        return status(ServiceState::Pending, "待确认", None);
    }
    let allowed = row.allows(date);
    if allowed {
        if let Some(serving) = row
            .periods
            .iter()
            .find(|period| period.start.as_str() <= time && time < period.end.as_str())
        {
            return status(
                ServiceState::Open,
                "供餐中",
                Some(change(date, &serving.end, "收餐")),
            );
        }
    }
    for offset in 0..=7 {
        let Some(day) = date.checked_add_days(Days::new(offset)) else {
            break;
        };
        if dining_warning(data, campus, day, now, false).is_some() {
            break;
        }
        if !row.allows(day) {
            continue;
        }
        if let Some(next) = row
            .periods
            .iter()
            .find(|period| offset > 0 || period.start.as_str() > time)
        {
            let label = if !allowed {
                "周末不供餐"
            } else if offset > 0 {
                "已收餐"
            } else if time < row.periods[0].start.as_str() {
                "未开餐"
            } else {
                "餐间休息"
            };
            return status(
                ServiceState::Closed,
                label,
                Some(change(day, &next.start, "开餐")),
            );
        }
    }
    status(
        ServiceState::Closed,
        if allowed {
            "已收餐"
        } else {
            "周末不供餐"
        },
        None,
    )
}

fn service_status(
    service: &CampusService,
    date: NaiveDate,
    time: &str,
    normal_day: bool,
) -> (Vec<ServicePeriod>, ServiceStatus) {
    let rule = service.rule_on(date);
    let periods = rule
        .map(|rule| {
            vec![ServicePeriod {
                start: rule.start.clone(),
                end: rule.end.clone(),
                meal: None,
            }]
        })
        .unwrap_or_default();
    let Some(rule) = rule.filter(|_| normal_day) else {
        return (periods, status(ServiceState::Pending, "待确认", None));
    };
    let before = time < rule.start.as_str();
    let inside = !before && time < rule.end.as_str();
    let shop = service.category == "商铺";
    let (label, start_action, end_action) = if service.self_service {
        (
            if inside {
                "常规营业"
            } else {
                "自助售卖"
            },
            "转常规",
            "转自助",
        )
    } else if shop {
        (
            if inside {
                "营业中"
            } else if before {
                "未营业"
            } else {
                "已打烊"
            },
            "营业",
            "打烊",
        )
    } else {
        (
            if inside {
                "开放中"
            } else if before {
                "未开放"
            } else {
                "已关闭"
            },
            "开放",
            "关闭",
        )
    };
    let next = if inside {
        Some(change(date, &rule.end, end_action))
    } else if before {
        Some(change(date, &rule.start, start_action))
    } else {
        date.succ_opt().and_then(|day| {
            let key = day.to_string();
            if !regular_term(&key) || crate::holidays::is_offline_public_holiday(day) {
                return None;
            }
            service
                .rule_on(day)
                .map(|next| change(day, &next.start, start_action))
        })
    };
    let state = if inside || service.self_service {
        ServiceState::Open
    } else {
        ServiceState::Closed
    };
    (periods, status(state, label, next))
}

fn campus_service_hours(
    data: &DiningSnapshot,
    campus: &str,
    selected_date: Option<&str>,
    selected_time: Option<NaiveTime>,
    now: DateTime<Utc>,
    refresh_failed: bool,
) -> Result<CampusServiceHours, String> {
    let now_local = now.with_timezone(&Shanghai);
    let today = now_local.date_naive();
    let date = date_in_window(selected_date, today, 6)?;
    let key = date.to_string();
    let time = selected_time
        .unwrap_or_else(|| now_local.time())
        .format("%H:%M")
        .to_string();
    let current = data
        .campuses
        .iter()
        .find(|row| row.campus == campus)
        .ok_or(INVALID_DINING)?;
    let warning = dining_warning(data, campus, date, now, refresh_failed);
    let normal_day =
        !refresh_failed && regular_term(&key) && !crate::holidays::is_offline_public_holiday(date);
    let mut entries: Vec<_> = current
        .rows
        .iter()
        .map(|row| ServiceEntry {
            category: "食堂".to_string(),
            group: row.hall.clone(),
            place: row.hall.clone(),
            room: row.room.clone(),
            location: None,
            aliases: None,
            periods: row.periods.clone(),
            hours: Vec::new(),
            weekdays_only: row.weekdays_only,
            reference: false,
            self_service: false,
            source: ServiceSource {
                label: "北邮后勤部 · 餐饮服务".to_string(),
                url: Some(data.source.clone()),
            },
            note: None,
            status: dining_status(data, campus, row, date, &time, now, warning.is_some()),
        })
        .collect();
    entries.extend(current.services.iter().map(|service| {
        let (periods, status) = service_status(service, date, &time, normal_day);
        ServiceEntry {
            category: service.category.clone(),
            group: service.category.clone(),
            place: service.place.clone(),
            room: service.name.as_ref().unwrap_or(&service.place).clone(),
            location: Some(service.location.clone()),
            aliases: Some(service.aliases.clone()),
            periods,
            hours: service.hours.clone(),
            weekdays_only: false,
            reference: service.reference,
            self_service: service.self_service,
            source: ServiceSource {
                label: service.source.label.clone(),
                url: service
                    .source
                    .url
                    .as_ref()
                    .filter(|url| valid_link(url, SERVICE_SOURCE_HOSTS))
                    .cloned(),
            },
            note: service.note.clone(),
            status,
        }
    }));
    Ok(CampusServiceHours {
        campus: campus.to_string(),
        today: today.to_string(),
        date: key,
        time,
        server_time: data.server_time.clone(),
        checked_at: data.checked_at.clone(),
        published: data.published.clone(),
        source: data.source.clone(),
        model: data.model.clone(),
        notices_url: data.notices.clone(),
        calendar_url: DINING_CALENDAR.to_string(),
        image_url: current.image.clone(),
        declared: current.declared,
        count_matches: current.count_matches,
        warning: warning.map(ToOwned::to_owned),
        notices: data
            .notice_review
            .candidates
            .iter()
            .filter(|notice| notice.campus.as_deref().is_none_or(|name| name == campus))
            .cloned()
            .collect(),
        entries,
    })
}

async fn query_campus_service_hours(
    campus: &str,
    date: Option<&str>,
    time: Option<&str>,
    refresh: bool,
) -> Result<CampusServiceHours, String> {
    let campus = campus_name(campus)?;
    let time = time
        .map(|selected| parse_clock(selected).ok_or("时间应为 HH:MM（北京时间）。"))
        .transpose()?;
    date_in_window(date, Utc::now().with_timezone(&Shanghai).date_naive(), 6)?;

    let requested_at = Instant::now();
    let mut cache = DINING_CACHE.lock().await;
    if cache.needs_refresh(requested_at, refresh) {
        let result = fetch_json::<DiningSnapshot>(DINING_URL, &[], 256 * 1024, "校园服务时间")
            .await
            .and_then(DiningSnapshot::validated);
        cache.attempted = Some(Instant::now());
        match result {
            Ok(snapshot) => {
                cache.snapshot = Some(snapshot);
                cache.last_error = None;
            }
            Err(error) => cache.last_error = Some(error),
        }
    }
    let snapshot = cache.snapshot.as_ref().ok_or_else(|| {
        cache
            .last_error
            .clone()
            .unwrap_or_else(|| INVALID_DINING.to_string())
    })?;
    campus_service_hours(
        snapshot,
        campus,
        date,
        time,
        Utc::now(),
        cache.last_error.is_some(),
    )
}

pub async fn fetch_campus_service_hours(
    campus: &str,
    date: Option<&str>,
    time: Option<&str>,
) -> Result<CampusServiceHours, String> {
    query_campus_service_hours(campus, date, time, false).await
}

pub async fn refresh_campus_service_hours(
    campus: &str,
    date: Option<&str>,
    time: Option<&str>,
) -> Result<CampusServiceHours, String> {
    query_campus_service_hours(campus, date, time, true).await
}

fn slot_set(slots: &[u8]) -> Option<HashSet<u8>> {
    let values: HashSet<_> = slots.iter().copied().collect();
    (values.len() == slots.len() && slots.iter().all(|slot| (*slot as usize) < SLOT_COUNT))
        .then_some(values)
}

/// Public forecast eligibility, independent of any personal timetable.
pub fn classroom_forecast_allowed(today: NaiveDate, date: NaiveDate) -> bool {
    let Some(calendar) = FORECAST_CALENDAR.as_ref() else {
        return false;
    };
    (0..=7).contains(&date.signed_duration_since(today).num_days())
        && calendar
            .windows
            .iter()
            .any(|&(start, end)| start <= today && date <= end)
        && !calendar
            .breaks
            .iter()
            .any(|&(start, end)| (start..=end).contains(&today) || (start..=end).contains(&date))
}

impl ForecastRoom {
    fn valid(&self, observed: &HashSet<u8>, predicted: &HashSet<u8>, sample_total: usize) -> bool {
        let (Some(available), Some(unavailable), Some(room_forecast)) = (
            slot_set(&self.available_slots),
            slot_set(&self.unavailable_slots),
            slot_set(&self.predicted_slots),
        ) else {
            return false;
        };
        valid_text(&self.building, 80)
            && valid_text(&self.room, 80)
            && self.size.is_none_or(|size| (1..=10_000).contains(&size))
            && available.is_disjoint(&unavailable)
            && &room_forecast == predicted
            && (0..SLOT_COUNT).all(|index| {
                let slot = index as u8;
                let count = self.sample_count_by_slot[index];
                let free = self.free_count_by_slot[index];
                let is_free = available.contains(&slot);
                let is_busy = unavailable.contains(&slot);
                if predicted.contains(&slot) {
                    free <= count
                        && usize::from(count) <= sample_total
                        && is_free == (free > count - free)
                        && is_busy == (free < count - free)
                } else {
                    count == 0 && free == 0 && (observed.contains(&slot) || (!is_free && !is_busy))
                }
            })
    }
}

impl ClassroomForecast {
    fn retain_observations(&mut self) {
        let observed = &self.observed_slots;
        self.sample_dates.clear();
        self.rooms.retain_mut(|room| {
            room.available_slots.retain(|slot| observed.contains(slot));
            room.unavailable_slots
                .retain(|slot| observed.contains(slot));
            room.predicted_slots.clear();
            room.sample_count_by_slot.fill(0);
            room.free_count_by_slot.fill(0);
            !room.available_slots.is_empty() || !room.unavailable_slots.is_empty()
        });
    }

    fn validated(self, campus: &str, date: NaiveDate, today: NaiveDate) -> Result<Self, String> {
        let Some(observed) = slot_set(&self.observed_slots) else {
            return Err(INVALID_FORECAST.into());
        };
        let predicted = (0..SLOT_COUNT as u8)
            .filter(|slot| !self.is_holiday && !observed.contains(slot))
            .collect();
        let mut room_names = HashSet::new();
        let mut sample_dates = HashSet::new();
        let samples_valid = self.sample_dates.len() <= self.lookback_weeks
            && self.sample_dates.iter().all(|sample| {
                parse_date(sample).is_some_and(|sample| {
                    let distance = date.signed_duration_since(sample).num_days();
                    sample <= today
                        && distance > 0
                        && distance % 7 == 0
                        && distance / 7 <= self.lookback_weeks as i64
                        && sample_dates.insert(sample)
                })
            });
        let observed_valid = match &self.observed_at {
            Some(observed_at) => {
                date == today
                    && parse_timestamp(observed_at)
                        .is_some_and(|time| time.with_timezone(&Shanghai).date_naive() == today)
            }
            None => observed.is_empty(),
        };
        if self.campus_name == campus
            && self.today == today.to_string()
            && self.date == date.to_string()
            && (1..=52).contains(&self.lookback_weeks)
            && observed_valid
            && samples_valid
            && (!self.is_holiday || self.sample_dates.is_empty())
            && self.rooms.len() <= 1_000
            && self.rooms.iter().all(|room| {
                room_names.insert((&room.building, &room.room))
                    && room.valid(&observed, &predicted, self.sample_dates.len())
            })
        {
            Ok(self)
        } else {
            Err(INVALID_FORECAST.into())
        }
    }
}

pub async fn fetch_classroom_forecast(
    campus: &str,
    date: Option<&str>,
) -> Result<ClassroomForecast, String> {
    let campus = campus_name(campus)?;
    let today = Utc::now().with_timezone(&Shanghai).date_naive();
    let date = date_in_window(date, today, 7)?;
    let forecast_allowed = classroom_forecast_allowed(today, date);
    if date != today && !forecast_allowed {
        return Err(FORECAST_TEACHING_WEEKS_ONLY.into());
    }
    let mut report = fetch_json::<ClassroomForecast>(
        FORECAST_URL,
        &[("campus", campus), ("date", &date.to_string())],
        1024 * 1024,
        "教室展望",
    )
    .await?
    .validated(campus, date, today)?;
    if !forecast_allowed || report.is_holiday {
        report.retain_observations();
    }
    Ok(report)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn dining() -> DiningSnapshot {
        let hall = json!({
            "hall": "学生食堂", "room": "三层", "weekdaysOnly": true,
            "periods": [
                {"start": "07:00", "end": "09:00", "meal": "早餐"},
                {"start": "11:00", "end": "13:00", "meal": "午餐"}
            ]
        });
        let shop = json!({
            "category": "商铺", "place": "超市", "location": "商贸街", "aliases": "自助",
            "hours": [{"start": "07:00", "end": "23:30"}],
            "source": {"label": "后勤部", "url": "https://hq.bupt.edu.cn/info/1006/1099.htm"},
            "selfService": true, "reference": true
        });
        let campuses: Vec<_> = CAMPUSES.iter().map(|known| json!({
            "campus": known.name, "image": "https://hq.bupt.edu.cn/__local/food.jpg", "declared": 2,
            "countMatches": false, "rows": [hall], "services": [shop]
        })).collect();
        serde_json::from_value::<DiningSnapshot>(json!({
            "schema_version": "1.0", "status": "healthy", "serverTime": "2026-12-14T00:00:00Z",
            "timeZone": "Asia/Shanghai", "source": "https://hq.bupt.edu.cn/info/1006/1096.htm",
            "published": "2026-08-19", "checkedAt": "2026-12-13T23:51:00Z", "model": "OCR",
            "notices": "https://hq.bupt.edu.cn/tzgg.htm",
            "noticeReview": {"pagesChecked": 5, "candidates": []}, "campuses": campuses
        }))
        .unwrap()
        .validated()
        .unwrap()
    }

    #[test]
    fn simultaneous_manual_dining_requests_share_one_completed_http_attempt() {
        let completed = Instant::now();
        let mut cache = DiningCache {
            snapshot: Some(dining()),
            attempted: Some(completed),
            last_error: None,
        };
        assert!(!cache.needs_refresh(completed - Duration::from_secs(1), true));
        assert!(cache.needs_refresh(completed + Duration::from_secs(1), true));
        assert!(!cache.needs_refresh(completed + Duration::from_secs(1), false));
        cache.last_error = Some("更新失败".into());
        cache.attempted = Some(completed - Duration::from_secs(61));
        assert!(cache.needs_refresh(completed, false));
    }

    #[test]
    fn campus_service_hours_use_the_full_year_including_spring_and_new_year_breaks() {
        for date in ["2027-01-02", "2027-04-05", "2027-05-04", "2027-06-09"] {
            let mut data = dining();
            let stamp = format!("{date}T00:00:00Z");
            data.checked_at.clone_from(&stamp);
            let report = campus_service_hours(
                &data,
                "西土城",
                None,
                None,
                parse_timestamp(&stamp).unwrap(),
                false,
            )
            .unwrap();
            assert!(report.warning.as_deref().unwrap().contains("节假日"));
            assert!(report
                .entries
                .iter()
                .all(|row| row.status.state == ServiceState::Pending && row.status.next.is_none()));
        }
        // A new term must not be enabled without a verified annual calendar.
        for (start, end) in DINING_TERMS {
            for year in parse_date(start).unwrap().year()..=parse_date(end).unwrap().year() {
                assert!(!crate::holidays::offline_response(year)
                    .unwrap()
                    .items
                    .is_empty());
            }
        }
    }

    #[test]
    fn dinner_uses_shanghai_clock_period_boundaries_and_a_seven_day_window() {
        let data = dining();
        let now = parse_timestamp("2026-12-13T23:52:00Z").unwrap();
        let current = campus_service_hours(&data, "西土城", None, None, now, false).unwrap();
        assert_eq!(current.date, "2026-12-14");
        assert_eq!(current.time, "07:52");
        assert_eq!(current.entries[0].status.state, ServiceState::Open);
        assert_eq!(
            current.entries[0].status.next.as_ref().unwrap().time,
            "09:00"
        );
        assert!(!current.count_matches);

        let pause =
            campus_service_hours(&data, "西土城", None, parse_clock("09:00"), now, false).unwrap();
        assert_eq!(pause.entries[0].status.label, "餐间休息");
        assert_eq!(pause.entries[0].status.next.as_ref().unwrap().time, "11:00");
        assert_eq!(pause.entries[1].status.label, "常规营业");

        let weekend = campus_service_hours(
            &data,
            "西土城",
            Some("2026-12-20"),
            parse_clock("23:30"),
            now,
            false,
        )
        .unwrap();
        assert_eq!(weekend.entries[0].status.label, "周末不供餐");
        assert_eq!(
            weekend.entries[0].status.next.as_ref().unwrap().date,
            "2026-12-21"
        );
        assert_eq!(weekend.entries[1].status.label, "自助售卖");
        assert!(weekend.entries[1].reference);
        assert!(
            campus_service_hours(&data, "西土城", Some("2026-12-21"), None, now, false).is_err()
        );
        assert!(parse_clock("7:00").is_none());
        assert!(parse_date("2026-02-29").is_none());
    }

    #[test]
    fn affected_notice_and_stale_snapshot_keep_the_dining_hours_with_pending_status() {
        let mut data = dining();
        data.notice_review.candidates.push(ServiceNotice {
            title: "临时供餐安排".into(),
            url: "https://hq.bupt.edu.cn/info/1010/1551.htm".into(),
            published: "2026-12-14".into(),
            start: Some("2026-12-15".into()),
            end: Some("2026-12-15".into()),
            campus: Some("西土城".into()),
            kind: Some("temporary".into()),
            resumes: None,
        });
        let now = parse_timestamp("2026-12-14T00:00:00Z").unwrap();
        let date = Some("2026-12-15");
        let paused = campus_service_hours(&data, "西土城", date, None, now, false).unwrap();
        assert!(paused.warning.is_some());
        assert_eq!(paused.entries[0].status.state, ServiceState::Pending);
        assert_eq!(paused.entries[0].periods.len(), 2);
        let unaffected = campus_service_hours(&data, "沙河", date, None, now, false).unwrap();
        assert_eq!(unaffected.entries[0].status.state, ServiceState::Open);
        assert!(unaffected.notices.is_empty());
        let history = campus_service_hours(&data, "沙河", date, None, now, true).unwrap();
        assert!(history.warning.is_some());
        assert!(history
            .entries
            .iter()
            .all(|row| row.status.state == ServiceState::Pending));
        data.status = "stale".into();
        let stale = campus_service_hours(&data, "沙河", date, None, now, false).unwrap();
        assert_eq!(stale.entries[0].status.state, ServiceState::Pending);
        assert_eq!(stale.entries[1].status.state, ServiceState::Open);
    }

    fn forecast() -> ClassroomForecast {
        let mut count = [0; SLOT_COUNT];
        count[..4].copy_from_slice(&[0, 2, 1, 1]);
        let mut free = [0; SLOT_COUNT];
        free[..4].copy_from_slice(&[0, 1, 1, 0]);
        ClassroomForecast {
            today: "2026-12-14".into(),
            date: "2026-12-14".into(),
            campus_name: "西土城".into(),
            is_holiday: false,
            observed_at: Some("2026-12-13T16:30:00Z".into()),
            observed_slots: vec![0],
            sample_dates: vec!["2026-12-07".into(), "2026-11-30".into()],
            lookback_weeks: 8,
            rooms: vec![ForecastRoom {
                building: "教2".into(),
                room: "201".into(),
                size: None,
                available_slots: vec![0, 2],
                unavailable_slots: vec![3],
                predicted_slots: (1..SLOT_COUNT as u8).collect(),
                sample_count_by_slot: count,
                free_count_by_slot: free,
            }],
        }
    }

    #[test]
    fn classroom_forecast_preserves_coverage_source_dates_and_unknown_slots() {
        let today = parse_date("2026-12-14").unwrap();
        let report = forecast().validated("西土城", today, today).unwrap();
        let room = &report.rooms[0];
        assert_eq!(report.observed_slots, [0]);
        assert_eq!(report.sample_dates, ["2026-12-07", "2026-11-30"]);
        for unknown in [1, 4] {
            assert!(!room.available_slots.contains(&unknown));
            assert!(!room.unavailable_slots.contains(&unknown));
        }
        assert_eq!(room.sample_count_by_slot[1], 2);
        assert_eq!(room.sample_count_by_slot[4], 0);
        assert!(date_in_window(Some("2026-12-21"), today, 7).is_ok());
        assert!(date_in_window(Some("2026-12-22"), today, 7).is_err());
        assert!(forecast().validated("沙河", today, today).is_err());
        let mut errors = forecast();
        errors.rooms[0].available_slots.push(1);
        assert!(errors.validated("西土城", today, today).is_err());
        let mut errors = forecast();
        errors.sample_dates[1] = "2026-12-01".into();
        assert!(errors.validated("西土城", today, today).is_err());
    }

    #[test]
    fn forecast_is_limited_to_the_same_public_teaching_window_and_excludes_holidays() {
        let allowed = |today, date| {
            classroom_forecast_allowed(parse_date(today).unwrap(), parse_date(date).unwrap())
        };
        assert!(!allowed("2026-09-20", "2026-09-21"));
        assert!(allowed("2026-09-21", "2026-09-24"));
        assert!(!allowed("2026-09-23", "2026-09-25"));
        assert!(allowed("2026-09-24", "2026-09-28"));
        assert!(!allowed("2026-10-03", "2026-10-08"));
        assert!(allowed("2026-12-27", "2026-12-31"));
        assert!(!allowed("2026-12-27", "2027-01-03"));
        assert!(!allowed("2026-12-28", "2027-01-04"));
        assert!(!allowed("2026-12-28", "2027-01-01"));
        assert!(!allowed("2027-02-28", "2027-03-01"));
        assert!(allowed("2027-03-01", "2027-03-08"));
        assert!(!allowed("2027-04-01", "2027-04-04"));
        assert!(!allowed("2027-04-05", "2027-04-06"));
        assert!(allowed("2027-04-06", "2027-04-10"));
        assert!(!allowed("2027-04-29", "2027-05-05"));
        assert!(!allowed("2027-05-04", "2027-05-06"));
        assert!(!allowed("2027-06-07", "2027-06-09"));
        assert!(allowed("2027-06-07", "2027-06-10"));
        assert!(!allowed("2027-03-01", "2027-03-09"));
        assert!(!allowed("2027-03-08", "2027-03-07"));
        assert!(allowed("2027-06-14", "2027-06-20"));
        assert!(!allowed("2027-06-14", "2027-06-21"));
        assert!(!allowed("2027-09-27", "2027-09-28"));
    }

    #[test]
    fn suppressing_prediction_preserves_current_observations_and_drops_history_only_rooms() {
        let mut report = forecast();
        report.rooms[0].unavailable_slots.push(4);
        report.observed_slots.push(4);
        let room = &report.rooms[0];
        report.rooms.push(ForecastRoom {
            building: room.building.clone(),
            room: "204".into(),
            size: None,
            available_slots: vec![2],
            unavailable_slots: vec![3],
            predicted_slots: room.predicted_slots.clone(),
            sample_count_by_slot: room.sample_count_by_slot,
            free_count_by_slot: room.free_count_by_slot,
        });

        report.retain_observations();

        assert_eq!(report.observed_slots, [0, 4]);
        assert_eq!(report.observed_at.as_deref(), Some("2026-12-13T16:30:00Z"));
        assert!(report.sample_dates.is_empty());
        assert_eq!(report.rooms.len(), 1);
        let room = &report.rooms[0];
        assert_eq!(room.available_slots, [0]);
        assert_eq!(room.unavailable_slots, [4]);
        assert!(room.predicted_slots.is_empty());
        assert_eq!(room.sample_count_by_slot, [0; SLOT_COUNT]);
        assert_eq!(room.free_count_by_slot, [0; SLOT_COUNT]);
    }

    #[test]
    fn forecast_allows_missing_days_and_holiday_days_without_inventing_rooms() {
        let today = parse_date("2026-12-14").unwrap();
        let date = parse_date("2026-12-21").unwrap();
        for holiday in [false, true] {
            let mut empty = forecast();
            empty.date = date.to_string();
            empty.observed_slots.clear();
            empty.observed_at = None;
            empty.is_holiday = holiday;
            empty.sample_dates.clear();
            empty.rooms.clear();
            assert!(empty
                .validated("西土城", date, today)
                .unwrap()
                .rooms
                .is_empty());
        }
    }
}
