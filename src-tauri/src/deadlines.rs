use std::collections::{HashMap, HashSet};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, ToSocketAddrs};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use chrono::{DateTime, FixedOffset, NaiveDate};
use reqwest::Url;
use serde::Deserialize;

use crate::error::{ServiceError, ServiceResult};
use crate::models::{
    CalendarRangeRequest, DeadlineCalendarResponse, DeadlineItem, DeadlinesRequest,
    DeadlinesResponse, ImportantEventItem, ImportantEventsResponse,
};

const PRIMARY_URL: &str = "https://nemoyuzx.github.io/contest-ddl/data/competitions.json";
const PRIMARY_HOST: &str = "nemoyuzx.github.io";
const MIRROR_URL: &str = "https://where-to-study.cn/contest-ddl/data/competitions.json";
const BACKUP_URL: &str = "https://where-to-study.cn/api/contest-events";
const SCHOOL_NOTICES_URL: &str = "https://where-to-study.cn/api/contest-notices";
const BACKUP_HOST: &str = "where-to-study.cn";
const MAX_RESPONSE_BYTES: usize = 2 * 1024 * 1024;
const MAX_CONTEST_RESPONSE_BYTES: usize = 4 * 1024 * 1024;
const MAX_ITEMS_PER_DAY: usize = 100;
const MAX_CUSTOM_ITEMS: usize = 5_000;
const MAX_CALENDAR_RANGE_DAYS: i64 = 370;
const CUSTOM_CONNECT_TIMEOUT: Duration = Duration::from_secs(8);
const CUSTOM_REQUEST_TIMEOUT: Duration = Duration::from_secs(15);
const SOURCE_CACHE_TTL: Duration = Duration::from_secs(5 * 60);
const USER_AGENT: &str = concat!("WhereToStudy/", env!("CARGO_PKG_VERSION"));

struct SourceCacheEntry {
    fetched_at: Instant,
    bytes: Vec<u8>,
}

static SOURCE_CACHE: OnceLock<Mutex<HashMap<String, SourceCacheEntry>>> = OnceLock::new();

fn source_cache() -> &'static Mutex<HashMap<String, SourceCacheEntry>> {
    SOURCE_CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn cached_source(endpoint: &str) -> Option<Vec<u8>> {
    let cache = source_cache()
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    cache
        .get(endpoint)
        .filter(|entry| entry.fetched_at.elapsed() < SOURCE_CACHE_TTL)
        .map(|entry| entry.bytes.clone())
}

fn cache_source(endpoint: &str, bytes: &[u8]) {
    let mut cache = source_cache()
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    cache.insert(
        endpoint.to_string(),
        SourceCacheEntry {
            fetched_at: Instant::now(),
            bytes: bytes.to_vec(),
        },
    );
}

#[derive(Debug, Deserialize)]
struct SourceEnvelope {
    schema_version: String,
    generated_at: String,
    timezone: String,
    items: Vec<SourceDeadline>,
}

fn parse_contest_envelope(bytes: &[u8]) -> ServiceResult<(SourceEnvelope, DateTime<FixedOffset>)> {
    let envelope: SourceEnvelope = serde_json::from_slice(bytes)
        .map_err(|error| ServiceError::new(format!("公开竞赛数据解析失败：{error}")))?;
    let generated_at = DateTime::parse_from_rfc3339(&envelope.generated_at)
        .map_err(|_| ServiceError::new("公开竞赛数据更新时间无效。"))?;
    if envelope.schema_version != "1.4"
        || envelope.timezone != "Asia/Shanghai"
        || envelope.items.len() > MAX_CUSTOM_ITEMS
    {
        return Err(ServiceError::new("公开竞赛数据不符合 Schema 1.4。"));
    }
    Ok((envelope, generated_at))
}

#[derive(Debug, Deserialize)]
struct CustomSourceEnvelope {
    version: u32,
    source: String,
    #[serde(default)]
    homepage: Option<String>,
    #[serde(default)]
    updated_at: Option<String>,
    items: Vec<CustomSourceDeadline>,
    #[serde(flatten)]
    extra: HashMap<String, serde_json::Value>,
}

#[derive(Debug, Deserialize)]
struct CustomSourceDeadline {
    id: String,
    name: String,
    event_type: String,
    primary_deadline: Option<String>,
    #[serde(default)]
    organizer: Option<String>,
    #[serde(default)]
    official_url: Option<String>,
    #[serde(flatten)]
    extra: HashMap<String, serde_json::Value>,
}

#[derive(Debug, Deserialize)]
struct SourceDeadline {
    id: String,
    name: String,
    event_type: String,
    primary_deadline: Option<String>,
    #[serde(default)]
    organizer: Option<String>,
    #[serde(default)]
    official_url: Option<String>,
    #[serde(default)]
    categories: Vec<String>,
    #[serde(default)]
    tags: Vec<String>,
    #[serde(default)]
    level: Option<String>,
    #[serde(default)]
    location: Option<String>,
    #[serde(default)]
    status: Option<String>,
    #[serde(default)]
    description: Option<String>,
    #[serde(default)]
    eligibility: Option<String>,
    #[serde(default)]
    notes: Option<String>,
    #[serde(default)]
    region: Option<String>,
    #[serde(default)]
    mode: Option<String>,
    #[serde(default)]
    registration_deadline: Option<String>,
    #[serde(default)]
    abstract_deadline: Option<String>,
    #[serde(default)]
    submission_deadline: Option<String>,
    #[serde(default)]
    competition_start: Option<String>,
    #[serde(default)]
    competition_end: Option<String>,
    #[serde(default)]
    source: Option<SourceEvidence>,
    #[serde(default)]
    stale: bool,
    #[serde(default)]
    archived: bool,
}

#[derive(Debug, Deserialize)]
struct SourceEvidence {
    #[serde(default)]
    name: Option<String>,
    #[serde(default)]
    url: Option<String>,
}

#[derive(Debug, Deserialize)]
struct SchoolNoticeEnvelope {
    #[serde(default)]
    items: Vec<SchoolNotice>,
}

#[derive(Debug, Deserialize)]
struct SchoolNotice {
    id: String,
    #[serde(default)]
    name: Option<String>,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    primary_deadline: Option<String>,
    #[serde(default)]
    primary_deadline_label: Option<String>,
    #[serde(default)]
    deadlines: Vec<SchoolNoticeDeadline>,
    #[serde(default)]
    source: Option<String>,
    #[serde(default)]
    source_url: Option<String>,
    #[serde(default)]
    published_at: Option<String>,
}

#[derive(Debug, Deserialize)]
struct SchoolNoticeDeadline {
    date: String,
    #[serde(default)]
    label: Option<String>,
}

fn parse_date(value: &str) -> ServiceResult<NaiveDate> {
    if value.len() != 10
        || value.as_bytes().get(4) != Some(&b'-')
        || value.as_bytes().get(7) != Some(&b'-')
    {
        return Err(ServiceError::with_status("DDL 日期格式不正确。", 400));
    }
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| ServiceError::with_status("DDL 日期格式不正确。", 400))
}

fn validate_endpoint(url: &Url, host: &str, allow_plain_http: bool) -> ServiceResult<()> {
    let scheme_allowed = url.scheme() == "https" || (allow_plain_http && url.scheme() == "http");
    if !scheme_allowed || url.host_str() != Some(host) {
        return Err(ServiceError::new("DDL 数据源地址不受信任。"));
    }
    if !url.username().is_empty() || url.password().is_some() {
        return Err(ServiceError::new("DDL 数据源地址不得携带用户信息。"));
    }
    Ok(())
}

fn blocked_ipv4(address: Ipv4Addr) -> bool {
    let [first, second, third, _] = address.octets();
    first == 0
        || first == 10
        || first == 127
        || (first == 100 && (64..=127).contains(&second))
        || (first == 169 && second == 254)
        || (first == 172 && (16..=31).contains(&second))
        || (first == 192 && second == 0)
        || (first == 192 && second == 168)
        || (first == 192 && second == 88 && third == 99)
        || (first == 198 && (second == 18 || second == 19))
        || (first == 198 && second == 51 && third == 100)
        || (first == 203 && second == 0 && third == 113)
        || first >= 224
}

fn blocked_ipv6(address: Ipv6Addr) -> bool {
    if let Some(mapped) = address.to_ipv4() {
        return blocked_ipv4(mapped);
    }
    let segments = address.segments();
    // Use global-unicast space and exclude protocol assignments, transition networks and documentation.
    !(0x2000..=0x3fff).contains(&segments[0])
        || (segments[0] == 0x2001 && (segments[1] <= 0x01ff || segments[1] == 0x0db8))
        || segments[0] == 0x2002
        || (segments[0] == 0x3fff && segments[1] <= 0x0fff)
}

fn blocked_literal_address(host: &str) -> bool {
    match host.parse::<IpAddr>() {
        Ok(IpAddr::V4(address)) => blocked_ipv4(address),
        Ok(IpAddr::V6(address)) => blocked_ipv6(address),
        Err(_) => false,
    }
}

pub fn validate_custom_feed_endpoint(endpoint: &str) -> ServiceResult<Url> {
    let trimmed = endpoint.trim();
    let url = Url::parse(trimmed)
        .map_err(|error| ServiceError::with_status(format!("自定义日程地址无效：{error}"), 400))?;
    let Some(host) = url.host_str() else {
        return Err(ServiceError::with_status("自定义日程地址缺少主机名。", 400));
    };
    let normalized_host = host.trim_end_matches('.').to_ascii_lowercase();
    let literal_host = normalized_host
        .strip_prefix('[')
        .and_then(|value| value.strip_suffix(']'))
        .unwrap_or(&normalized_host);
    if url.scheme() != "https"
        || !url.username().is_empty()
        || url.password().is_some()
        || url.fragment().is_some()
        || normalized_host == "localhost"
        || normalized_host.ends_with(".localhost")
        || blocked_literal_address(literal_host)
    {
        return Err(ServiceError::with_status(
            "自定义日程只允许不含凭据、片段或本地地址的公开 HTTPS URL。",
            400,
        ));
    }
    Ok(url)
}

async fn read_limited(mut response: reqwest::Response, maximum: usize) -> ServiceResult<Vec<u8>> {
    if response
        .content_length()
        .is_some_and(|length| length > maximum as u64)
    {
        return Err(ServiceError::new("DDL 数据响应过大。"));
    }
    let mut body = Vec::new();
    while let Some(chunk) = response
        .chunk()
        .await
        .map_err(|error| ServiceError::new(format!("无法读取 DDL 数据：{error}")))?
    {
        if body.len() + chunk.len() > maximum {
            return Err(ServiceError::new("DDL 数据响应过大。"));
        }
        body.extend_from_slice(&chunk);
    }
    Ok(body)
}

async fn fetch_source(
    endpoint: &str,
    host: &'static str,
    allow_plain_http: bool,
    maximum: usize,
) -> ServiceResult<Vec<u8>> {
    if let Some(bytes) = cached_source(endpoint) {
        return Ok(bytes);
    }
    let url = Url::parse(endpoint)
        .map_err(|error| ServiceError::new(format!("DDL 数据源地址无效：{error}")))?;
    validate_endpoint(&url, host, allow_plain_http)?;
    let client = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(8))
        .timeout(Duration::from_secs(15))
        // Both endpoints are fixed. Refusing redirects prevents either source
        // from becoming an open redirect to another host.
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(|error| ServiceError::new(format!("无法创建 DDL 请求：{error}")))?;
    let response = client
        .get(url)
        .header(reqwest::header::ACCEPT, "application/json")
        .header(reqwest::header::USER_AGENT, USER_AGENT)
        .send()
        .await
        .map_err(|error| ServiceError::new(format!("无法获取 DDL 数据：{error}")))?;
    if response.status().is_redirection() {
        return Err(ServiceError::new("DDL 数据源返回了不受信任的重定向。"));
    }
    let response = response
        .error_for_status()
        .map_err(|error| ServiceError::new(format!("DDL 数据源返回错误：{error}")))?;
    let bytes = read_limited(response, maximum).await?;
    cache_source(endpoint, &bytes);
    Ok(bytes)
}

fn public_dns_addresses(addresses: Vec<SocketAddr>) -> ServiceResult<Vec<SocketAddr>> {
    if addresses.is_empty()
        || addresses.iter().any(|address| match address.ip() {
            IpAddr::V4(ip) => blocked_ipv4(ip),
            IpAddr::V6(ip) => blocked_ipv6(ip),
        })
    {
        return Err(ServiceError::new("自定义日程地址没有只解析到公开 IP。"));
    }
    Ok(addresses)
}

async fn resolve_custom_host(host: &str, port: u16) -> ServiceResult<Vec<SocketAddr>> {
    let host = host.to_string();
    let (sender, receiver) = tokio::sync::oneshot::channel();
    // Keep blocking system DNS off the async executor. The deadline also stays
    // effective when a command-line runtime shuts down during a stalled lookup.
    std::thread::Builder::new()
        .name("custom-calendar-dns".into())
        .spawn(move || {
            let result = (host.as_str(), port)
                .to_socket_addrs()
                .map(|addresses| addresses.collect::<Vec<_>>());
            let _ = sender.send(result);
        })
        .map_err(|_| ServiceError::new("无法开始解析自定义日程地址。"))?;
    let addresses = tokio::time::timeout(CUSTOM_CONNECT_TIMEOUT, receiver)
        .await
        .map_err(|_| ServiceError::new("解析自定义日程地址超时。"))?
        .map_err(|_| ServiceError::new("无法解析自定义日程地址。"))?
        .map_err(|_| ServiceError::new("无法解析自定义日程地址。"))?;
    public_dns_addresses(addresses)
}

async fn fetch_custom_source(endpoint: &str) -> ServiceResult<Vec<u8>> {
    let url = validate_custom_feed_endpoint(endpoint)?;
    let cache_key = format!("custom:{url}");
    if let Some(bytes) = cached_source(&cache_key) {
        return Ok(bytes);
    }
    let started = Instant::now();
    let host = url.host_str().expect("custom endpoint validates host");
    let mut client = reqwest::Client::builder()
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none());
    if host.trim_matches(['[', ']']).parse::<IpAddr>().is_err() {
        let addresses =
            resolve_custom_host(host, url.port_or_known_default().unwrap_or(443)).await?;
        // Pin validated addresses while keeping the original HTTPS URL for TLS and Host.
        client = client.resolve_to_addrs(host, &addresses);
    }
    let remaining = CUSTOM_REQUEST_TIMEOUT.saturating_sub(started.elapsed());
    if remaining.is_zero() {
        return Err(ServiceError::new("获取自定义日程超时。"));
    }
    let client = client
        .connect_timeout(CUSTOM_CONNECT_TIMEOUT.min(remaining))
        .timeout(remaining)
        .build()
        .map_err(|error| ServiceError::new(format!("无法创建自定义日程请求：{error}")))?;
    let response = client
        .get(url)
        .header(reqwest::header::ACCEPT, "application/json")
        .header(reqwest::header::USER_AGENT, USER_AGENT)
        .send()
        .await
        .map_err(|error| {
            ServiceError::new(format!("无法获取自定义日程：{}", error.without_url()))
        })?;
    if response.status().is_redirection() {
        return Err(ServiceError::new("自定义日程接口返回了不受信任的重定向。"));
    }
    let response = response.error_for_status().map_err(|error| {
        ServiceError::new(format!("自定义日程接口返回错误：{}", error.without_url()))
    })?;
    let bytes = read_limited(response, MAX_RESPONSE_BYTES).await?;
    cache_source(&cache_key, &bytes);
    Ok(bytes)
}

fn parse_source_range(
    bytes: &[u8],
    start_date: NaiveDate,
    end_date: NaiveDate,
) -> ServiceResult<(Vec<DeadlineItem>, DateTime<FixedOffset>)> {
    let (envelope, generated_at) = parse_contest_envelope(bytes)?;
    let max_items = MAX_ITEMS_PER_DAY.saturating_mul(
        (end_date.signed_duration_since(start_date).num_days() + 1).max(1) as usize,
    );
    let mut items = Vec::new();
    for source in envelope.items {
        if !matches!(
            source.event_type.as_str(),
            "competition"
                | "conference"
                | "journal_special_issue"
                | "hackathon"
                | "summer_camp"
                | "pre_admission"
        ) {
            continue;
        }
        let Some(deadline) = source.primary_deadline else {
            continue;
        };
        let Ok(parsed_deadline) = DateTime::parse_from_rfc3339(&deadline) else {
            continue;
        };
        let Some(deadline_date) = deadline
            .get(..10)
            .and_then(|value| NaiveDate::parse_from_str(value, "%Y-%m-%d").ok())
        else {
            continue;
        };
        if deadline_date < start_date || deadline_date > end_date {
            continue;
        }
        let id = source.id.trim();
        let name = source.name.trim();
        if id.is_empty() || name.is_empty() {
            continue;
        }
        let official_url = trusted_https_url(source.official_url);
        items.push(DeadlineItem {
            id: id.to_string(),
            name: name.to_string(),
            event_type: source.event_type,
            source_type: "contest_ddl".to_string(),
            primary_deadline: parsed_deadline.to_rfc3339(),
            organizer: source
                .organizer
                .map(|value| value.trim().to_string())
                .filter(|value| !value.is_empty()),
            official_url,
            source_name: None,
            source_url: None,
        });
        if items.len() >= max_items {
            break;
        }
    }
    items.sort_by(|left, right| {
        (&left.primary_deadline, &left.name).cmp(&(&right.primary_deadline, &right.name))
    });
    Ok((items, generated_at))
}

fn parse_custom_source_range(
    bytes: &[u8],
    start_date: NaiveDate,
    end_date: NaiveDate,
    feed_url: &str,
) -> ServiceResult<Vec<DeadlineItem>> {
    let envelope: CustomSourceEnvelope = serde_json::from_slice(bytes)
        .map_err(|error| ServiceError::new(format!("自定义日程数据解析失败：{error}")))?;
    if envelope.version != 1 {
        return Err(ServiceError::with_status(
            "自定义日程接口版本必须为 1。",
            400,
        ));
    }
    if !envelope.extra.is_empty() {
        return Err(ServiceError::with_status(
            "自定义日程不符合 v1 接口规范。",
            400,
        ));
    }
    let source_name = envelope.source.trim();
    if source_name.is_empty() || source_name.chars().count() > 80 {
        return Err(ServiceError::with_status("自定义日程来源名称无效。", 400));
    }
    if envelope.items.len() > MAX_CUSTOM_ITEMS {
        return Err(ServiceError::with_status(
            "自定义日程条目超过 5000 项。",
            400,
        ));
    }
    if envelope
        .homepage
        .as_deref()
        .is_some_and(|value| trusted_https_url(Some(value.to_string())).is_none())
    {
        return Err(ServiceError::with_status(
            "自定义日程来源主页必须使用 HTTPS。",
            400,
        ));
    }
    let source_url = trusted_https_url(envelope.homepage.clone())
        .or_else(|| trusted_https_url(Some(feed_url.to_string())));
    if envelope
        .updated_at
        .as_deref()
        .is_some_and(|value| DateTime::parse_from_rfc3339(value).is_err())
    {
        return Err(ServiceError::with_status(
            "自定义日程更新时间格式不正确。",
            400,
        ));
    }

    let max_items = MAX_ITEMS_PER_DAY.saturating_mul(
        (end_date.signed_duration_since(start_date).num_days() + 1).max(1) as usize,
    );
    let mut items = Vec::new();
    let mut accepted_per_day = HashMap::<NaiveDate, usize>::new();
    for source in envelope.items {
        if !source.extra.is_empty() {
            continue;
        }
        if !matches!(
            source.event_type.as_str(),
            "competition" | "summer_camp" | "hackathon" | "custom"
        ) {
            continue;
        }
        let Some(deadline) = source.primary_deadline else {
            continue;
        };
        let Ok(parsed_deadline) = DateTime::parse_from_rfc3339(&deadline) else {
            continue;
        };
        let Some(deadline_date) = deadline
            .get(..10)
            .and_then(|value| NaiveDate::parse_from_str(value, "%Y-%m-%d").ok())
        else {
            continue;
        };
        if deadline_date < start_date || deadline_date > end_date {
            continue;
        }
        if accepted_per_day
            .get(&deadline_date)
            .is_some_and(|count| *count >= MAX_ITEMS_PER_DAY)
        {
            continue;
        }
        let id = source.id.trim();
        let name = source.name.trim();
        if id.is_empty()
            || id.chars().count() > 128
            || name.is_empty()
            || name.chars().count() > 200
        {
            continue;
        }
        let organizer = match source.organizer {
            Some(value) => {
                let normalized = value.trim();
                if normalized.is_empty() || normalized.chars().count() > 200 {
                    continue;
                }
                Some(normalized.to_string())
            }
            None => None,
        };
        let official_url = match source.official_url {
            Some(value) => {
                let Some(url) = trusted_https_url(Some(value)) else {
                    continue;
                };
                Some(url)
            }
            None => None,
        };
        items.push(DeadlineItem {
            id: format!("custom:{id}"),
            name: name.to_string(),
            event_type: source.event_type,
            source_type: "custom".to_string(),
            primary_deadline: parsed_deadline.to_rfc3339(),
            organizer: organizer.or_else(|| Some(source_name.to_string())),
            official_url,
            source_name: Some(source_name.to_string()),
            source_url: source_url.clone(),
        });
        *accepted_per_day.entry(deadline_date).or_default() += 1;
        if items.len() >= max_items {
            break;
        }
    }
    items.sort_by(|left, right| {
        (&left.primary_deadline, &left.name).cmp(&(&right.primary_deadline, &right.name))
    });
    Ok(items)
}

#[cfg(test)]
fn parse_source(bytes: &[u8], requested_date: NaiveDate) -> ServiceResult<Vec<DeadlineItem>> {
    parse_source_range(bytes, requested_date, requested_date).map(|(items, _)| items)
}

fn parse_school_notices_range(
    bytes: &[u8],
    start_date: NaiveDate,
    end_date: NaiveDate,
) -> ServiceResult<Vec<DeadlineItem>> {
    let envelope: SchoolNoticeEnvelope = serde_json::from_slice(bytes)
        .map_err(|error| ServiceError::new(format!("校内竞赛通知解析失败：{error}")))?;
    let max_items = MAX_ITEMS_PER_DAY.saturating_mul(
        (end_date.signed_duration_since(start_date).num_days() + 1).max(1) as usize,
    );
    let mut items = Vec::new();
    for notice in envelope.items {
        let id = notice.id.trim().to_string();
        let name = notice
            .name
            .as_deref()
            .or(notice.title.as_deref())
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .map(str::to_string);
        let Some(name) = name else { continue };
        if id.is_empty() {
            continue;
        }
        let source_name = notice
            .source
            .as_deref()
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .unwrap_or("北京邮电大学教学云平台")
            .to_string();
        let official_url = trusted_https_url(notice.source_url);
        let deadlines = if notice.deadlines.is_empty() {
            notice
                .primary_deadline
                .map(|date| {
                    vec![SchoolNoticeDeadline {
                        date,
                        label: notice.primary_deadline_label,
                    }]
                })
                .unwrap_or_default()
        } else {
            notice.deadlines
        };
        for (index, entry) in deadlines.into_iter().enumerate() {
            let deadline = entry.date.trim();
            let Ok(parsed_deadline) = DateTime::parse_from_rfc3339(deadline) else {
                continue;
            };
            let Some(deadline_date) = deadline
                .get(..10)
                .and_then(|value| NaiveDate::parse_from_str(value, "%Y-%m-%d").ok())
            else {
                continue;
            };
            if deadline_date < start_date || deadline_date > end_date {
                continue;
            }
            let label = entry
                .label
                .as_deref()
                .map(str::trim)
                .filter(|value| !value.is_empty())
                .unwrap_or("截止时间");
            items.push(DeadlineItem {
                id: format!("school:{id}:{index}"),
                name: name.clone(),
                event_type: "competition".to_string(),
                source_type: "school_notice".to_string(),
                primary_deadline: parsed_deadline.to_rfc3339(),
                organizer: Some(format!("{source_name} · {label}")),
                official_url: official_url.clone(),
                source_name: None,
                source_url: None,
            });
            if items.len() >= max_items {
                break;
            }
        }
        if items.len() >= max_items {
            break;
        }
    }
    items.sort_by(|left, right| {
        (&left.primary_deadline, &left.name).cmp(&(&right.primary_deadline, &right.name))
    });
    Ok(items)
}

fn parse_school_notices(
    bytes: &[u8],
    requested_date: NaiveDate,
) -> ServiceResult<Vec<DeadlineItem>> {
    parse_school_notices_range(bytes, requested_date, requested_date)
}

fn trusted_https_url(value: Option<String>) -> Option<String> {
    value.and_then(|value| {
        let trimmed = value.trim();
        Url::parse(trimmed)
            .ok()
            .filter(|url| {
                url.scheme() == "https"
                    && url.host_str().is_some()
                    && url.username().is_empty()
                    && url.password().is_none()
            })
            .map(|_| trimmed.to_string())
    })
}

fn normalized_optional_text(value: Option<String>, maximum: usize) -> Option<String> {
    value.and_then(|value| {
        let trimmed = value.trim();
        (!trimmed.is_empty() && trimmed.chars().count() <= maximum).then(|| trimmed.to_string())
    })
}

fn normalized_labels(values: Vec<String>) -> Vec<String> {
    let mut seen = HashSet::new();
    values
        .into_iter()
        .filter_map(|value| {
            let trimmed = value.trim();
            if trimmed.is_empty() || trimmed.chars().count() > 80 {
                return None;
            }
            let normalized = trimmed.to_string();
            seen.insert(normalized.clone()).then_some(normalized)
        })
        .take(32)
        .collect()
}

fn public_deadline_label(source: &SourceDeadline) -> Option<String> {
    let deadline = source.primary_deadline.as_deref()?;
    [
        (source.registration_deadline.as_deref(), "报名截止"),
        (source.abstract_deadline.as_deref(), "摘要截止"),
        (source.submission_deadline.as_deref(), "提交截止"),
        (source.competition_start.as_deref(), "活动开始"),
        (source.competition_end.as_deref(), "活动结束"),
    ]
    .into_iter()
    .find_map(|(candidate, label)| (candidate == Some(deadline)).then(|| label.to_string()))
}

fn parse_important_public_events(
    bytes: &[u8],
) -> ServiceResult<(Vec<ImportantEventItem>, DateTime<FixedOffset>)> {
    let (envelope, generated_at) = parse_contest_envelope(bytes)?;
    let mut items = Vec::new();
    for source in envelope.items {
        if !matches!(
            source.event_type.as_str(),
            "competition"
                | "conference"
                | "journal_special_issue"
                | "hackathon"
                | "summer_camp"
                | "pre_admission"
        ) {
            continue;
        }
        let id = source.id.trim();
        let name = source.name.trim();
        if id.is_empty()
            || id.chars().count() > 128
            || name.is_empty()
            || name.chars().count() > 240
        {
            continue;
        }
        let Some(deadline) = source.primary_deadline.as_deref() else {
            continue;
        };
        let Ok(parsed_deadline) = DateTime::parse_from_rfc3339(deadline) else {
            continue;
        };
        let deadline_label = public_deadline_label(&source);
        let source_name = source
            .source
            .as_ref()
            .and_then(|evidence| normalized_optional_text(evidence.name.clone(), 120));
        let source_url = source
            .source
            .as_ref()
            .and_then(|evidence| trusted_https_url(evidence.url.clone()));
        items.push(ImportantEventItem {
            id: id.to_string(),
            name: name.to_string(),
            event_type: source.event_type,
            source_type: "contest_ddl".to_string(),
            primary_deadline: parsed_deadline.to_rfc3339(),
            deadline_label,
            organizer: normalized_optional_text(source.organizer, 200),
            official_url: trusted_https_url(source.official_url),
            source_name,
            source_url,
            categories: normalized_labels(source.categories),
            tags: normalized_labels(source.tags),
            level: normalized_optional_text(source.level, 120),
            location: normalized_optional_text(source.location, 200),
            status: normalized_optional_text(source.status, 64),
            description: normalized_optional_text(source.description, 2_000),
            eligibility: normalized_optional_text(source.eligibility, 500),
            notes: normalized_optional_text(source.notes, 4_000),
            region: normalized_optional_text(source.region, 80),
            mode: normalized_optional_text(source.mode, 80),
            published_at: None,
            stale: source.stale,
            archived: source.archived,
        });
    }
    items.sort_by(|left, right| {
        (&left.primary_deadline, &left.name).cmp(&(&right.primary_deadline, &right.name))
    });
    Ok((items, generated_at))
}

fn parse_important_school_notices(bytes: &[u8]) -> ServiceResult<Vec<ImportantEventItem>> {
    let envelope: SchoolNoticeEnvelope = serde_json::from_slice(bytes)
        .map_err(|error| ServiceError::new(format!("校内重要事件解析失败：{error}")))?;
    if envelope.items.len() > MAX_CUSTOM_ITEMS {
        return Err(ServiceError::new("校内重要事件条目超过安全上限。"));
    }
    let mut items = Vec::new();
    for notice in envelope.items {
        let id = notice.id.trim().to_string();
        let name = notice
            .name
            .as_deref()
            .or(notice.title.as_deref())
            .map(str::trim)
            .filter(|value| !value.is_empty() && value.chars().count() <= 240)
            .map(str::to_string);
        let Some(name) = name else { continue };
        if id.is_empty() || id.chars().count() > 128 {
            continue;
        }
        let source_name = notice
            .source
            .as_deref()
            .map(str::trim)
            .filter(|value| !value.is_empty() && value.chars().count() <= 120)
            .unwrap_or("北京邮电大学教学云平台")
            .to_string();
        let official_url = trusted_https_url(notice.source_url.clone());
        let published_at = notice.published_at.and_then(|value| {
            NaiveDate::parse_from_str(value.trim(), "%Y-%m-%d")
                .ok()
                .map(|_| value.trim().to_string())
        });
        let deadlines = if notice.deadlines.is_empty() {
            notice
                .primary_deadline
                .map(|date| {
                    vec![SchoolNoticeDeadline {
                        date,
                        label: notice.primary_deadline_label,
                    }]
                })
                .unwrap_or_default()
        } else {
            notice.deadlines
        };
        for (index, entry) in deadlines.into_iter().enumerate() {
            let Ok(parsed_deadline) = DateTime::parse_from_rfc3339(entry.date.trim()) else {
                continue;
            };
            let deadline_label =
                normalized_optional_text(entry.label, 80).or_else(|| Some("截止时间".to_string()));
            let status = if parsed_deadline.timestamp() >= chrono::Utc::now().timestamp() {
                "upcoming"
            } else {
                "ended"
            };
            items.push(ImportantEventItem {
                id: format!("school:{id}:{index}"),
                name: name.clone(),
                event_type: "competition".to_string(),
                source_type: "school_notice".to_string(),
                primary_deadline: parsed_deadline.to_rfc3339(),
                deadline_label,
                organizer: Some(source_name.clone()),
                official_url: official_url.clone(),
                source_name: Some(source_name.clone()),
                source_url: official_url.clone(),
                categories: vec!["校内竞赛通知".to_string()],
                tags: Vec::new(),
                level: None,
                location: None,
                status: Some(status.to_string()),
                description: None,
                eligibility: None,
                notes: None,
                region: None,
                mode: None,
                published_at: published_at.clone(),
                stale: false,
                archived: false,
            });
        }
    }
    items.sort_by(|left, right| {
        (&left.primary_deadline, &left.name).cmp(&(&right.primary_deadline, &right.name))
    });
    Ok(items)
}

fn merge_items(groups: impl IntoIterator<Item = Vec<DeadlineItem>>) -> Vec<DeadlineItem> {
    merge_items_with_limit(groups, MAX_ITEMS_PER_DAY)
}

fn merge_items_with_limit(
    groups: impl IntoIterator<Item = Vec<DeadlineItem>>,
    max_items: usize,
) -> Vec<DeadlineItem> {
    let mut seen = HashSet::new();
    let mut items = Vec::new();
    for item in groups.into_iter().flatten() {
        let key = format!(
            "{}\u{1f}{}\u{1f}{}\u{1f}{}",
            item.source_type,
            item.event_type,
            item.name.trim().to_lowercase(),
            item.primary_deadline
        );
        if seen.insert(key) {
            items.push(item);
        }
    }
    items.sort_by(|left, right| {
        (&left.primary_deadline, &left.name).cmp(&(&right.primary_deadline, &right.name))
    });
    items.truncate(max_items);
    items
}

fn choose_contest_source<T>(
    primary: ServiceResult<(T, DateTime<FixedOffset>)>,
    mirror: ServiceResult<(T, DateTime<FixedOffset>)>,
) -> ServiceResult<(T, &'static str, bool)> {
    match (primary, mirror) {
        (Ok((primary_items, primary_at)), Ok((mirror_items, mirror_at))) => {
            if mirror_at > primary_at {
                Ok((mirror_items, MIRROR_URL, true))
            } else {
                Ok((primary_items, PRIMARY_URL, false))
            }
        }
        (Ok((items, _)), Err(_)) => Ok((items, PRIMARY_URL, false)),
        (Err(_), Ok((items, _))) => Ok((items, MIRROR_URL, true)),
        (Err(primary_error), Err(mirror_error)) => Err(ServiceError::new(format!(
            "GitHub 竞赛数据不可用（{}）；站点镜像也不可用（{}）。",
            primary_error.message, mirror_error.message
        ))),
    }
}

async fn fetch_contest_deadlines(
    date: NaiveDate,
) -> ServiceResult<(Vec<DeadlineItem>, String, bool)> {
    fetch_contest_deadlines_range(date, date).await
}

async fn fetch_contest_deadlines_range(
    start_date: NaiveDate,
    end_date: NaiveDate,
) -> ServiceResult<(Vec<DeadlineItem>, String, bool)> {
    let (primary, mirror) = tokio::join!(
        fetch_source(PRIMARY_URL, PRIMARY_HOST, false, MAX_CONTEST_RESPONSE_BYTES),
        fetch_source(MIRROR_URL, BACKUP_HOST, false, MAX_CONTEST_RESPONSE_BYTES)
    );
    let selected = choose_contest_source(
        primary.and_then(|bytes| parse_source_range(&bytes, start_date, end_date)),
        mirror.and_then(|bytes| parse_source_range(&bytes, start_date, end_date)),
    );
    match selected {
        Ok((items, source, used_backup)) => Ok((items, source.to_string(), used_backup)),
        Err(source_error) => {
            let items = fetch_source(BACKUP_URL, BACKUP_HOST, false, MAX_CONTEST_RESPONSE_BYTES)
                .await
                .and_then(|bytes| parse_source_range(&bytes, start_date, end_date))
                .map_err(|backup_error| {
                    ServiceError::new(format!(
                        "GitHub 和站点镜像均不可用（{}）；备用 API 也不可用（{}）。",
                        source_error.message, backup_error.message
                    ))
                })?;
            Ok((items.0, BACKUP_URL.to_string(), true))
        }
    }
}

async fn fetch_public_important_events() -> ServiceResult<(Vec<ImportantEventItem>, String, bool)> {
    let (primary, mirror) = tokio::join!(
        fetch_source(PRIMARY_URL, PRIMARY_HOST, false, MAX_CONTEST_RESPONSE_BYTES),
        fetch_source(MIRROR_URL, BACKUP_HOST, false, MAX_CONTEST_RESPONSE_BYTES)
    );
    let selected = choose_contest_source(
        primary.and_then(|bytes| parse_important_public_events(&bytes)),
        mirror.and_then(|bytes| parse_important_public_events(&bytes)),
    );
    match selected {
        Ok((items, source, used_backup)) => Ok((items, source.to_string(), used_backup)),
        Err(source_error) => {
            let items = fetch_source(BACKUP_URL, BACKUP_HOST, false, MAX_CONTEST_RESPONSE_BYTES)
                .await
                .and_then(|bytes| parse_important_public_events(&bytes))
                .map_err(|backup_error| {
                    ServiceError::new(format!(
                        "GitHub 和站点镜像均不可用（{}）；备用 API 也不可用（{}）。",
                        source_error.message, backup_error.message
                    ))
                })?;
            Ok((items.0, BACKUP_URL.to_string(), true))
        }
    }
}

pub async fn fetch_important_events() -> ServiceResult<ImportantEventsResponse> {
    let public = fetch_public_important_events().await;
    let school = fetch_source(SCHOOL_NOTICES_URL, BACKUP_HOST, false, MAX_RESPONSE_BYTES)
        .await
        .and_then(|bytes| parse_important_school_notices(&bytes));
    let (mut items, source, used_backup) = match (public, school) {
        (Ok((mut public_items, source, used_backup)), Ok(school_items)) => {
            public_items.extend(school_items);
            (
                public_items,
                format!("{source} + {SCHOOL_NOTICES_URL}"),
                used_backup,
            )
        }
        (Ok((public_items, source, used_backup)), Err(_)) => (public_items, source, used_backup),
        (Err(_), Ok(school_items)) => (school_items, SCHOOL_NOTICES_URL.to_string(), false),
        (Err(public_error), Err(school_error)) => {
            return Err(ServiceError::new(format!(
                "公开重要事件不可用（{}）；校内竞赛通知也不可用（{}）。",
                public_error.message, school_error.message
            )));
        }
    };
    let mut seen = HashSet::new();
    items.retain(|item| {
        seen.insert((
            item.source_type.clone(),
            item.id.clone(),
            item.primary_deadline.clone(),
        ))
    });
    items.sort_by(|left, right| {
        (&left.primary_deadline, &left.name).cmp(&(&right.primary_deadline, &right.name))
    });
    items.truncate(MAX_CUSTOM_ITEMS);
    Ok(ImportantEventsResponse {
        fetched_at: crate::config::now_in_app_tz(),
        source,
        used_backup,
        items,
    })
}

pub async fn fetch_deadlines(payload: &DeadlinesRequest) -> ServiceResult<DeadlinesResponse> {
    let date = parse_date(payload.date.trim())?;
    let contest = fetch_contest_deadlines(date).await;
    let school = fetch_source(SCHOOL_NOTICES_URL, BACKUP_HOST, false, MAX_RESPONSE_BYTES)
        .await
        .and_then(|bytes| parse_school_notices(&bytes, date));
    let (contest_items, source, used_backup) = match (contest, school) {
        (Ok((contest_items, source, used_backup)), Ok(school_items)) => (
            merge_items([contest_items, school_items]),
            source,
            used_backup,
        ),
        (Ok((contest_items, source, used_backup)), Err(_)) => (contest_items, source, used_backup),
        (Err(_), Ok(school_items)) => (school_items, SCHOOL_NOTICES_URL.to_string(), false),
        (Err(contest_error), Err(school_error)) => {
            return Err(ServiceError::new(format!(
                "公开活动 DDL 不可用（{}）；校内竞赛通知也不可用（{}）。",
                contest_error.message, school_error.message
            )));
        }
    };
    Ok(DeadlinesResponse {
        date: date.to_string(),
        fetched_at: crate::config::now_in_app_tz(),
        source,
        used_backup,
        items: contest_items,
    })
}

pub async fn fetch_deadline_calendar(
    payload: &CalendarRangeRequest,
) -> ServiceResult<DeadlineCalendarResponse> {
    let start = parse_date(payload.start_date.trim())?;
    let end = parse_date(payload.end_date.trim())?;
    let day_count = end.signed_duration_since(start).num_days() + 1;
    if !(1..=MAX_CALENDAR_RANGE_DAYS).contains(&day_count) {
        return Err(ServiceError::with_status(
            "DDL 日历查询范围必须在 1 至 370 天内。",
            400,
        ));
    }

    let contest = fetch_contest_deadlines_range(start, end).await;
    let school = fetch_source(SCHOOL_NOTICES_URL, BACKUP_HOST, false, MAX_RESPONSE_BYTES)
        .await
        .and_then(|bytes| parse_school_notices_range(&bytes, start, end));
    let (contest_items, source, used_backup) = match (contest, school) {
        (Ok((contest_items, source, used_backup)), Ok(school_items)) => (
            merge_items_with_limit(
                [contest_items, school_items],
                MAX_ITEMS_PER_DAY.saturating_mul(day_count as usize),
            ),
            source,
            used_backup,
        ),
        (Ok((contest_items, source, used_backup)), Err(_)) => (contest_items, source, used_backup),
        (Err(_), Ok(school_items)) => (school_items, SCHOOL_NOTICES_URL.to_string(), false),
        (Err(contest_error), Err(school_error)) => {
            return Err(ServiceError::new(format!(
                "公开活动 DDL 不可用（{}）；校内竞赛通知也不可用（{}）。",
                contest_error.message, school_error.message
            )));
        }
    };

    Ok(DeadlineCalendarResponse {
        start_date: start.to_string(),
        end_date: end.to_string(),
        fetched_at: crate::config::now_in_app_tz(),
        source,
        used_backup,
        items: contest_items,
    })
}

pub async fn fetch_custom_deadline_calendar(
    payload: &crate::models::CustomDeadlineCalendarRequest,
) -> ServiceResult<DeadlineCalendarResponse> {
    let start = parse_date(payload.start_date.trim())?;
    let end = parse_date(payload.end_date.trim())?;
    let day_count = end.signed_duration_since(start).num_days() + 1;
    if !(1..=MAX_CALENDAR_RANGE_DAYS).contains(&day_count) {
        return Err(ServiceError::with_status(
            "自定义日程查询范围必须在 1 至 370 天内。",
            400,
        ));
    }
    let url = validate_custom_feed_endpoint(&payload.url)?;
    let bytes = fetch_custom_source(url.as_str()).await?;
    let items = parse_custom_source_range(&bytes, start, end, url.as_str())?;
    Ok(DeadlineCalendarResponse {
        start_date: start.to_string(),
        end_date: end.to_string(),
        fetched_at: crate::config::now_in_app_tz(),
        source: url.to_string(),
        used_backup: false,
        items,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parser_filters_selected_day_and_supported_types() {
        let data = r#"{
          "schema_version":"1.4","generated_at":"2026-08-30T13:21:07+08:00","timezone":"Asia/Shanghai",
          "items":[
            {"id":"c1","name":"数据库竞赛","event_type":"competition","primary_deadline":"2026-08-22T18:00:00+08:00","organizer":"组委会","official_url":"https://example.com/c1"},
            {"id":"h1","name":"校园黑客松","event_type":"hackathon","primary_deadline":"2026-08-22T23:59:59+08:00"},
            {"id":"m1","name":"学术会议","event_type":"conference","primary_deadline":"2026-08-22T20:00:00+08:00"},
            {"id":"s1","name":"夏令营","event_type":"summer_camp","primary_deadline":"2026-08-23T23:59:59+08:00"},
            {"id":"x1","name":"未知类型","event_type":"other","primary_deadline":"2026-08-22T12:00:00+08:00"}
          ]
        }"#;
        let date = NaiveDate::from_ymd_opt(2026, 8, 22).unwrap();
        let parsed = parse_source(data.as_bytes(), date).unwrap();
        assert_eq!(parsed.len(), 3);
        assert_eq!(parsed[0].event_type, "competition");
        assert_eq!(parsed[0].source_type, "contest_ddl");
        assert_eq!(parsed[1].event_type, "conference");
        assert_eq!(parsed[2].event_type, "hackathon");
    }

    #[test]
    fn parser_drops_plaintext_official_links() {
        let data = r#"{"schema_version":"1.4","generated_at":"2026-08-30T13:21:07+08:00","timezone":"Asia/Shanghai","items":[{"id":"c1","name":"竞赛","event_type":"competition","primary_deadline":"2026-08-22T18:00:00+08:00","official_url":"http://example.com"}]}"#;
        let date = NaiveDate::from_ymd_opt(2026, 8, 22).unwrap();
        let parsed = parse_source(data.as_bytes(), date).unwrap();
        assert_eq!(parsed[0].official_url, None);
    }

    #[test]
    fn calendar_parser_returns_each_supported_deadline_in_the_requested_range() {
        let data = r#"{"schema_version":"1.4","generated_at":"2026-08-30T13:21:07+08:00","timezone":"Asia/Shanghai","items":[
          {"id":"d1","name":"第一项","event_type":"competition","primary_deadline":"2026-08-17T18:00:00+08:00"},
          {"id":"d2","name":"第二项","event_type":"hackathon","primary_deadline":"2026-08-23T23:59:59+08:00"},
          {"id":"d3","name":"范围外","event_type":"summer_camp","primary_deadline":"2026-08-24T23:59:59+08:00"}
        ]}"#;
        let start = NaiveDate::from_ymd_opt(2026, 8, 17).unwrap();
        let end = NaiveDate::from_ymd_opt(2026, 8, 23).unwrap();
        let parsed = parse_source_range(data.as_bytes(), start, end).unwrap().0;
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].id, "d1");
        assert_eq!(parsed[1].id, "d2");
    }

    #[test]
    fn important_event_parser_keeps_search_metadata_and_every_public_type() {
        let data = r#"{"schema_version":"1.4","generated_at":"2026-08-30T13:21:07+08:00","timezone":"Asia/Shanghai","items":[
          {"id":"conf-1","name":"Example Conference","event_type":"conference","categories":["人工智能"],"tags":["CCF A"],"level":"CCF A","location":"Beijing","description":"Paper deadline","eligibility":"Open to students","notes":"See CFP","region":"China","mode":"hybrid","primary_deadline":"2026-09-01T23:59:59+08:00","submission_deadline":"2026-09-01T23:59:59+08:00","official_url":"https://conference.example/cfp","source":{"name":"CCFDDL","url":"https://ccfddl.com/source"}},
          {"id":"journal-1","name":"Special Issue","event_type":"journal_special_issue","categories":["软件工程"],"primary_deadline":"2026-10-01T23:59:59+08:00"},
          {"id":"pre-1","name":"预推免","event_type":"pre_admission","categories":["预推免"],"primary_deadline":"2026-09-15T12:00:00+08:00"},
          {"id":"bad","name":"Unknown","event_type":"other","primary_deadline":"2026-09-01T12:00:00+08:00"}
        ]}"#;
        let parsed = parse_important_public_events(data.as_bytes()).unwrap().0;
        assert_eq!(parsed.len(), 3);
        let conference = parsed
            .iter()
            .find(|item| item.event_type == "conference")
            .unwrap();
        assert_eq!(conference.deadline_label.as_deref(), Some("提交截止"));
        assert_eq!(conference.categories, ["人工智能"]);
        assert_eq!(conference.tags, ["CCF A"]);
        assert_eq!(conference.eligibility.as_deref(), Some("Open to students"));
        assert_eq!(conference.notes.as_deref(), Some("See CFP"));
        assert_eq!(conference.region.as_deref(), Some("China"));
        assert_eq!(conference.mode.as_deref(), Some("hybrid"));
        assert_eq!(conference.source_name.as_deref(), Some("CCFDDL"));
        assert_eq!(
            conference.source_url.as_deref(),
            Some("https://ccfddl.com/source")
        );
    }

    #[test]
    fn important_school_parser_expands_deadlines_without_assignments() {
        let data = r#"{"items":[{
          "id":"notice-1","name":"校内创新竞赛","published_at":"2026-08-20",
          "deadlines":[{"date":"2026-09-01T10:00:00+08:00","label":"材料提交"},{"date":"2026-09-03T23:59:59+08:00","label":"报名截止"}],
          "source":"北京邮电大学教学云平台","source_url":"https://ucloud.bupt.edu.cn/#/consulting?id=1"
        }]}"#;
        let parsed = parse_important_school_notices(data.as_bytes()).unwrap();
        assert_eq!(parsed.len(), 2);
        assert!(parsed
            .iter()
            .all(|item| item.source_type == "school_notice"));
        assert!(parsed.iter().all(|item| item.event_type == "competition"));
        assert_eq!(parsed[0].deadline_label.as_deref(), Some("材料提交"));
        assert_eq!(parsed[0].categories, ["校内竞赛通知"]);
    }

    #[tokio::test]
    #[ignore = "requires the live public Contest DDL and school-notice services"]
    async fn live_important_event_query_contains_conferences_and_school_notices() {
        let response = fetch_important_events().await.unwrap();
        assert!(response
            .items
            .iter()
            .any(|item| item.event_type == "conference"));
        assert!(response
            .items
            .iter()
            .any(|item| item.source_type == "school_notice"));
        assert!(response
            .items
            .iter()
            .all(|item| item.event_type != "assignment"));
    }

    #[test]
    fn calendar_merge_does_not_apply_the_single_day_item_cap_to_a_year() {
        let items: Vec<_> = (0..150)
            .map(|index| DeadlineItem {
                id: format!("id-{index}"),
                name: format!("event-{index}"),
                event_type: "competition".to_string(),
                source_type: "contest_ddl".to_string(),
                primary_deadline: format!(
                    "2026-{:02}-{:02}T18:00:00+08:00",
                    (index / 28) + 1,
                    (index % 28) + 1
                ),
                organizer: None,
                official_url: None,
                source_name: None,
                source_url: None,
            })
            .collect();
        assert_eq!(merge_items([items.clone()]).len(), MAX_ITEMS_PER_DAY);
        assert_eq!(
            merge_items_with_limit([items], 365 * MAX_ITEMS_PER_DAY).len(),
            150
        );
    }

    #[test]
    fn endpoint_policy_only_allows_the_pinned_primary_and_backup_hosts() {
        assert!(validate_endpoint(&Url::parse(PRIMARY_URL).unwrap(), PRIMARY_HOST, false).is_ok());
        assert!(validate_endpoint(&Url::parse(MIRROR_URL).unwrap(), BACKUP_HOST, false).is_ok());
        assert!(validate_endpoint(&Url::parse(BACKUP_URL).unwrap(), BACKUP_HOST, false).is_ok());
        assert!(
            validate_endpoint(&Url::parse(SCHOOL_NOTICES_URL).unwrap(), BACKUP_HOST, false).is_ok()
        );
        assert!(validate_endpoint(
            &Url::parse("http://example.com/data").unwrap(),
            BACKUP_HOST,
            false
        )
        .is_err());
    }

    #[test]
    fn contest_mirror_requires_a_strictly_newer_generation() {
        let stamp = |value| DateTime::parse_from_rfc3339(value).unwrap();
        let primary = || Ok(("github", stamp("2026-10-01T16:00:00+08:00")));
        let mirror = || Ok(("mirror", stamp("2026-10-01T08:01:00Z")));
        assert_eq!(
            choose_contest_source(primary(), mirror()).unwrap(),
            ("mirror", MIRROR_URL, true)
        );
        assert_eq!(
            choose_contest_source(primary(), Ok(("mirror", stamp("2026-10-01T08:00:00Z"))))
                .unwrap(),
            ("github", PRIMARY_URL, false)
        );
        assert_eq!(
            choose_contest_source(primary(), Err(ServiceError::new("镜像不可用"))).unwrap(),
            ("github", PRIMARY_URL, false)
        );
        assert_eq!(
            choose_contest_source(Err(ServiceError::new("GitHub 不可用")), mirror()).unwrap(),
            ("mirror", MIRROR_URL, true)
        );
    }

    #[test]
    fn contest_source_rejects_missing_or_invalid_freshness_metadata() {
        let date = NaiveDate::from_ymd_opt(2026, 8, 22).unwrap();
        for payload in [
            r#"{"items":[]}"#,
            r#"{"schema_version":"1.3","generated_at":"2026-08-30T13:21:07+08:00","timezone":"Asia/Shanghai","items":[]}"#,
            r#"{"schema_version":"1.4","generated_at":"not-a-date","timezone":"Asia/Shanghai","items":[]}"#,
        ] {
            assert!(parse_source_range(payload.as_bytes(), date, date).is_err());
            assert!(parse_important_public_events(payload.as_bytes()).is_err());
        }
    }

    #[test]
    fn custom_endpoint_policy_requires_public_credential_free_https() {
        assert!(validate_custom_feed_endpoint("https://calendar.example.com/feed.json").is_ok());
        for rejected in [
            "http://calendar.example.com/feed.json",
            "https://localhost/feed.json",
            "https://calendar.localhost/feed.json",
            "https://127.0.0.1/feed.json",
            "https://192.168.1.2/feed.json",
            "https://[::1]/feed.json",
            "https://user:password@example.com/feed.json",
            "https://example.com/feed.json#fragment",
        ] {
            assert!(
                validate_custom_feed_endpoint(rejected).is_err(),
                "unexpectedly accepted {rejected}"
            );
        }
    }

    #[test]
    fn rejects_dns_results_that_include_local_or_transition_addresses() {
        let addresses = |values: &[&str]| {
            values
                .iter()
                .map(|value| value.parse::<SocketAddr>().unwrap())
                .collect()
        };
        let public = ["1.1.1.1:443", "[2606:4700:4700::1111]:443"];
        assert_eq!(public_dns_addresses(addresses(&public)).unwrap().len(), 2);
        assert!(public_dns_addresses(Vec::new()).is_err());
        for invalid in [
            "127.0.0.1:443",
            "10.10.0.1:443",
            "169.254.169.254:443",
            "[::ffff:10.0.0.1]:443",
            "[64:ff9b::a00:1]:443",
            "[2002:a00:1::1]:443",
            "[2001:db8::1]:443",
            "[fe80::1]:443",
        ] {
            assert!(public_dns_addresses(addresses(&[public[0], invalid])).is_err());
        }
        assert!(validate_custom_feed_endpoint("https://[::ffff:127.0.0.1]/feed").is_err());
    }

    #[test]
    fn custom_feed_fixture_uses_v1_contract_and_custom_source_identity() {
        let fixture = include_bytes!("../../contracts/v1/fixtures/custom-deadline-feed.json");
        let start = NaiveDate::from_ymd_opt(2026, 9, 1).unwrap();
        let end = NaiveDate::from_ymd_opt(2026, 10, 31).unwrap();
        let parsed = parse_custom_source_range(
            fixture,
            start,
            end,
            "https://calendar.example.com/feed.json",
        )
        .unwrap();
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].id, "custom:example-registration");
        assert_eq!(parsed[0].event_type, "custom");
        assert_eq!(parsed[0].source_type, "custom");
        assert_eq!(parsed[0].organizer.as_deref(), Some("示例组织方"));
        assert_eq!(parsed[0].source_name.as_deref(), Some("示例自定义日程"));
        assert_eq!(
            parsed[0].source_url.as_deref(),
            Some("https://example.com/calendar")
        );
        assert_eq!(parsed[1].id, "custom:example-competition");
    }

    #[test]
    fn custom_feed_rejects_unknown_contract_versions() {
        let payload = br#"{"version":2,"source":"test","items":[]}"#;
        let date = NaiveDate::from_ymd_opt(2026, 9, 1).unwrap();
        assert!(parse_custom_source_range(
            payload,
            date,
            date,
            "https://calendar.example.com/feed.json",
        )
        .is_err());
    }

    #[test]
    fn custom_feed_rejects_invalid_envelopes_and_skips_unsafe_items() {
        let date = NaiveDate::from_ymd_opt(2026, 9, 18).unwrap();
        for payload in [
            br#"{"version":1,"source":"missing items"}"#.as_slice(),
            br#"{"version":1,"source":"bad homepage","homepage":"http://example.com","items":[]}"#
                .as_slice(),
            br#"{"version":1,"source":"bad update","updated_at":"2026-08-24","items":[]}"#
                .as_slice(),
            br#"{"version":1,"source":"extra","items":[],"unknown":true}"#.as_slice(),
        ] {
            assert!(parse_custom_source_range(
                payload,
                date,
                date,
                "https://calendar.example.com/feed.json",
            )
            .is_err());
        }

        let oversized_organizer = "x".repeat(201);
        let payload = serde_json::to_vec(&serde_json::json!({
            "version": 1,
            "source": "Example",
            "items": [
                {
                    "id": "unsafe",
                    "name": "Unsafe",
                    "event_type": "custom",
                    "primary_deadline": "2026-09-18T12:00:00+08:00",
                    "official_url": "http://example.com"
                },
                {
                    "id": "organizer",
                    "name": "Organizer",
                    "event_type": "custom",
                    "primary_deadline": "2026-09-18T13:00:00+08:00",
                    "organizer": oversized_organizer
                },
                {
                    "id": "unknown-field",
                    "name": "Unknown field",
                    "event_type": "custom",
                    "primary_deadline": "2026-09-18T14:00:00+08:00",
                    "unknown": true
                }
            ]
        }))
        .unwrap();
        let parsed = parse_custom_source_range(
            &payload,
            date,
            date,
            "https://calendar.example.com/feed.json",
        )
        .unwrap();
        assert!(parsed.is_empty());
    }

    #[test]
    fn custom_feed_caps_each_calendar_day_at_one_hundred_items() {
        let items = (0..105)
            .map(|index| {
                serde_json::json!({
                    "id": format!("item-{index}"),
                    "name": format!("Item {index}"),
                    "event_type": "custom",
                    "primary_deadline": "2026-09-18T23:59:00+08:00"
                })
            })
            .collect::<Vec<_>>();
        let payload = serde_json::to_vec(&serde_json::json!({
            "version": 1,
            "source": "Daily limit fixture",
            "items": items
        }))
        .unwrap();
        let date = NaiveDate::from_ymd_opt(2026, 9, 18).unwrap();

        let parsed = parse_custom_source_range(
            &payload,
            date,
            date,
            "https://calendar.example.com/feed.json",
        )
        .unwrap();
        assert_eq!(parsed.len(), MAX_ITEMS_PER_DAY);
    }

    #[test]
    fn source_cache_reuses_the_complete_feed_payload() {
        let endpoint = "test://deadline-startup-preheat";
        let payload = br#"{"items":[{"id":"first"},{"id":"last"}]}"#;
        cache_source(endpoint, payload);
        assert_eq!(cached_source(endpoint).as_deref(), Some(payload.as_slice()));
        source_cache()
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .remove(endpoint);
    }

    #[test]
    fn school_notice_parser_expands_deadlines_and_filters_the_selected_day() {
        let data = r#"{
          "items":[{
            "id":"bupt-ucloud-1",
            "name":"校内创新竞赛",
            "deadlines":[
              {"date":"2026-08-22T10:00:00+08:00","label":"材料提交"},
              {"date":"2026-08-23T23:59:59+08:00","label":"报名截止"}
            ],
            "source":"北京邮电大学教学云平台",
            "source_url":"https://ucloud.bupt.edu.cn/#/consulting?type=1&id=1"
          }]
        }"#;
        let date = NaiveDate::from_ymd_opt(2026, 8, 22).unwrap();
        let parsed = parse_school_notices(data.as_bytes(), date).unwrap();
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].event_type, "competition");
        assert_eq!(parsed[0].source_type, "school_notice");
        assert_eq!(
            parsed[0].organizer.as_deref(),
            Some("北京邮电大学教学云平台 · 材料提交")
        );
        assert_eq!(
            parsed[0].official_url.as_deref(),
            Some("https://ucloud.bupt.edu.cn/#/consulting?type=1&id=1")
        );
    }
}
