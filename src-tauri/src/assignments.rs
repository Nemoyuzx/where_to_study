use std::collections::{BTreeMap, BTreeSet};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use chrono::{DateTime, NaiveDate, NaiveDateTime};
use chrono_tz::Asia::Shanghai;
use regex::Regex;
use reqwest::header::{
    HeaderMap, HeaderValue, ACCEPT, AUTHORIZATION, CONTENT_TYPE, COOKIE, LOCATION, REFERER,
    SET_COOKIE, USER_AGENT,
};
use reqwest::{Client, Response, Url};
use serde::Deserialize;
use serde::Serialize;
use serde_json::{json, Value};
use zeroize::{Zeroize, Zeroizing};

use crate::error::{ServiceError, ServiceResult};
use crate::models::{
    AssignmentCalendarResponse, AssignmentDeadlineItem, AssignmentsRequest, AssignmentsResponse,
    CalendarRangeRequest,
};
use crate::session_cache::{check_auth_payload, token_ttl, SessionCache};

/// Shared business DTO; persistence and desktop runtime policy stay in the app.
#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CloudCatalogue {
    pub fetched_at: String,
    pub courses: Vec<CourseRef>,
    pub assignments: Vec<AssignmentDeadlineItem>,
    #[serde(default)]
    pub cache_warning: bool,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub new_assignment_ids: Vec<String>,
}

const SOURCE_URL: &str = "https://ucloud.bupt.edu.cn/uclass/";
const UCLOUD_ORIGIN: &str = "https://apiucloud.bupt.edu.cn";
const UCLOUD_HOST: &str = "apiucloud.bupt.edu.cn";
const CAS_LOGIN_URL: &str =
    "https://auth.bupt.edu.cn/authserver/login?service=https%3A%2F%2Fucloud.bupt.edu.cn";
const CAS_SERVICE_ORIGIN: &str = "https://ucloud.bupt.edu.cn";
const CAS_SERVICE_HOST: &str = "ucloud.bupt.edu.cn";
// This is the public OAuth client identifier shipped by the official UCloud web app.
// It is not a user credential and matches the deployed where_to_study-site client.
const PORTAL_AUTHORIZATION: &str = "Basic  cG9ydGFsOnBvcnRhbF9zZWNyZXQ=";
const TENANT_ID: &str = "000000";
const USER_AGENT_VALUE: &str = concat!(
    "WhereToStudy/",
    env!("CARGO_PKG_VERSION"),
    " (+https://github.com/Nemoyuzx/where_to_study)"
);
const MAX_LOGIN_HTML_BYTES: usize = 1024 * 1024;
const MAX_TOKEN_BYTES: usize = 512 * 1024;
const MAX_API_BYTES: usize = 8 * 1024 * 1024;
const MAX_COOKIE_BYTES: usize = 16 * 1024;
const MAX_COURSES: usize = 100;
const MAX_ASSIGNMENTS: usize = 5_000;
const COURSE_PAGE_SIZE: usize = 9_999;
const ASSIGNMENT_PAGE_SIZE: usize = 9_999;
const CACHE_TTL: Duration = Duration::from_secs(10 * 60);
const MAX_CALENDAR_RANGE_DAYS: i64 = 370;

#[derive(Deserialize)]
struct TokenPayload {
    access_token: String,
    #[serde(default, alias = "userId")]
    user_id: Value,
    #[serde(default)]
    expires_in: Value,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CourseRef {
    pub id: String,
    pub name: Option<String>,
    pub teacher_names: Vec<String>,
    pub url: String,
}

#[derive(Clone)]
struct AuthenticatedClient {
    client: Client,
    access_token: Zeroizing<String>,
    user_id: String,
    ttl: Duration,
}

struct CachedAssignments {
    account_scope: String,
    credential_revision: u64,
    fetched_at: Instant,
    items: Vec<AssignmentDeadlineItem>,
}

impl Drop for CachedAssignments {
    fn drop(&mut self) {
        self.account_scope.zeroize();
        zeroize_items(&mut self.items);
    }
}

struct AssignmentCache {
    revision: AtomicU64,
    snapshot: Mutex<Option<CachedAssignments>>,
}

impl AssignmentCache {
    const fn new() -> Self {
        Self {
            revision: AtomicU64::new(0),
            snapshot: Mutex::new(None),
        }
    }

    fn clear(&self) {
        self.revision.fetch_add(1, Ordering::SeqCst);
        let mut cached = self
            .snapshot
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        *cached = None;
    }

    fn ensure_revision(&self, revision: u64) -> ServiceResult<()> {
        if self.revision.load(Ordering::SeqCst) == revision {
            Ok(())
        } else {
            Err(ServiceError::new("教学云平台凭据已更改，请重新获取作业。"))
        }
    }

    fn items(
        &self,
        account_scope: &str,
        request_revision: u64,
    ) -> ServiceResult<Option<Vec<AssignmentDeadlineItem>>> {
        let cached = self
            .snapshot
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        self.ensure_revision(request_revision)?;
        Ok(cached.as_ref().and_then(|snapshot| {
            (snapshot.account_scope == account_scope
                && snapshot.credential_revision == request_revision
                && snapshot.fetched_at.elapsed() < CACHE_TTL)
                .then(|| snapshot.items.clone())
        }))
    }

    fn save(
        &self,
        account_scope: &str,
        items: &[AssignmentDeadlineItem],
        request_revision: u64,
    ) -> ServiceResult<()> {
        let mut cached = self
            .snapshot
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        self.ensure_revision(request_revision)?;
        *cached = Some(CachedAssignments {
            account_scope: account_scope.to_string(),
            credential_revision: request_revision,
            fetched_at: Instant::now(),
            items: items.to_vec(),
        });
        Ok(())
    }
}

static ASSIGNMENT_CACHE: AssignmentCache = AssignmentCache::new();
static ASSIGNMENT_SESSION: SessionCache<AuthenticatedClient> = SessionCache::new();
static ASSIGNMENT_FETCH: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
struct CachedCourses {
    scope: String,
    revision: u64,
    fetched: Instant,
    courses: Vec<CourseRef>,
}
impl Drop for CachedCourses {
    fn drop(&mut self) {
        self.scope.zeroize();
        for course in &mut self.courses {
            course.id.zeroize();
            if let Some(name) = course.name.as_mut() {
                name.zeroize();
            }
            course.teacher_names.zeroize();
            course.url.zeroize();
        }
    }
}

struct CourseCache {
    snapshot: Mutex<Option<CachedCourses>>,
}

impl CourseCache {
    const fn new() -> Self {
        Self {
            snapshot: Mutex::new(None),
        }
    }

    fn clear(&self) {
        *self
            .snapshot
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = None;
    }

    fn courses(
        &self,
        credentials: &AssignmentCache,
        scope: &str,
        revision: u64,
    ) -> ServiceResult<Option<Vec<CourseRef>>> {
        let cached = self
            .snapshot
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        credentials.ensure_revision(revision)?;
        Ok(cached
            .as_ref()
            .filter(|cached| {
                cached.scope == scope
                    && cached.revision == revision
                    && cached.fetched.elapsed() < CACHE_TTL
            })
            .map(|cached| cached.courses.clone()))
    }

    fn save(
        &self,
        credentials: &AssignmentCache,
        scope: &str,
        courses: &[CourseRef],
        revision: u64,
    ) -> ServiceResult<()> {
        let mut cached = self
            .snapshot
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        credentials.ensure_revision(revision)?;
        *cached = Some(CachedCourses {
            scope: scope.into(),
            revision,
            fetched: Instant::now(),
            courses: courses.to_vec(),
        });
        Ok(())
    }
}

static COURSE_CACHE: CourseCache = CourseCache::new();
struct CachedCatalogue {
    scope: String,
    revision: u64,
    at: Instant,
    value: CloudCatalogue,
}
static CATALOGUE: Mutex<Option<CachedCatalogue>> = Mutex::new(None);
static CATALOGUE_SEQUENCE: AtomicU64 = AtomicU64::new(0);
struct CatalogueAttempt {
    scope: String,
    revision: u64,
    result: ServiceResult<CloudCatalogue>,
}
static CATALOGUE_ATTEMPT: Mutex<Option<CatalogueAttempt>> = Mutex::new(None);

fn clear_course_and_assignment_caches(assignments: &AssignmentCache, courses: &CourseCache) {
    // Revoke first, before waiting for either result cache. A late course
    // response must not use the pre-clear revision to refill an emptied cache.
    assignments.clear();
    courses.clear();
}

pub fn clear_cache() {
    clear_course_and_assignment_caches(&ASSIGNMENT_CACHE, &COURSE_CACHE);
    *CATALOGUE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner) = None;
    *CATALOGUE_ATTEMPT
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner) = None;
    CATALOGUE_SEQUENCE.fetch_add(1, Ordering::SeqCst);
    ASSIGNMENT_SESSION.clear();
}

pub fn restore_catalogue(scope: &str, revision: u64, value: CloudCatalogue) -> ServiceResult<()> {
    let mut cached = CATALOGUE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    ASSIGNMENT_CACHE.ensure_revision(revision)?;
    if cached
        .as_ref()
        .is_some_and(|current| current.scope == scope && current.revision == revision)
    {
        return Ok(());
    }
    COURSE_CACHE.save(&ASSIGNMENT_CACHE, scope, &value.courses, revision)?;
    ASSIGNMENT_CACHE.save(scope, &value.assignments, revision)?;
    *cached = Some(CachedCatalogue {
        scope: scope.into(),
        revision,
        at: Instant::now(),
        value,
    });
    CATALOGUE_SEQUENCE.fetch_add(1, Ordering::SeqCst);
    Ok(())
}

pub fn cached_catalogue(scope: &str, revision: u64) -> Option<CloudCatalogue> {
    let cached = CATALOGUE.lock().ok()?;
    if ASSIGNMENT_CACHE.ensure_revision(revision).is_err() {
        return None;
    }
    cached
        .as_ref()
        .filter(|current| current.scope == scope && current.revision == revision)
        .map(|current| current.value.clone())
}

pub async fn fetch_catalogue(
    account: &str,
    password: &str,
    scope: &str,
    revision: u64,
    force: bool,
) -> ServiceResult<CloudCatalogue> {
    // Capture before waiting: simultaneous forced callers join the successful
    // publication they waited for, rather than making serial duplicate GETs.
    let sequence = CATALOGUE_SEQUENCE.load(Ordering::SeqCst);
    let _guard = ASSIGNMENT_FETCH.lock().await;
    ASSIGNMENT_CACHE.ensure_revision(revision)?;
    if CATALOGUE_SEQUENCE.load(Ordering::SeqCst) != sequence {
        let attempt = CATALOGUE_ATTEMPT
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(attempt) = attempt
            .as_ref()
            .filter(|attempt| attempt.scope == scope && attempt.revision == revision)
        {
            return attempt.result.clone();
        }
    }
    {
        let cached = CATALOGUE
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(current) = cached.as_ref().filter(|current| {
            current.scope == scope
                && current.revision == revision
                && current.at.elapsed() < CACHE_TTL
                && (!force || CATALOGUE_SEQUENCE.load(Ordering::SeqCst) != sequence)
        }) {
            // A catalogue cache hit must share the same credential scope and
            // freshness as both validated component caches. Their accessors
            // fence late credential changes before the shared DTO is reused.
            if let (Some(courses), Some(items)) = (
                COURSE_CACHE.courses(&ASSIGNMENT_CACHE, scope, revision)?,
                ASSIGNMENT_CACHE.items(scope, revision)?,
            ) {
                let mut value = current.value.clone();
                value.courses = courses;
                value.assignments = items;
                return Ok(value);
            }
        }
    }
    let result = tokio::time::timeout(
        Duration::from_secs(120),
        fetch_all_catalogue_at(account, password, revision),
    )
    .await
    .map_err(|_| ServiceError::new("课程获取失败。"))
    .and_then(|value| value);
    let (courses, items) = match result {
        Ok(value) => value,
        Err(error) => {
            ASSIGNMENT_CACHE.ensure_revision(revision)?;
            *CATALOGUE_ATTEMPT
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner) = Some(CatalogueAttempt {
                scope: scope.into(),
                revision,
                result: Err(error.clone()),
            });
            CATALOGUE_SEQUENCE.fetch_add(1, Ordering::SeqCst);
            return Err(error);
        }
    };
    ASSIGNMENT_CACHE.ensure_revision(revision)?;
    let value = CloudCatalogue {
        fetched_at: chrono::Utc::now().to_rfc3339(),
        courses,
        assignments: items,
        cache_warning: false,
        new_assignment_ids: Vec::new(),
    };
    COURSE_CACHE.save(&ASSIGNMENT_CACHE, scope, &value.courses, revision)?;
    ASSIGNMENT_CACHE.save(scope, &value.assignments, revision)?;
    let mut cached = CATALOGUE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    ASSIGNMENT_CACHE.ensure_revision(revision)?;
    *cached = Some(CachedCatalogue {
        scope: scope.into(),
        revision,
        at: Instant::now(),
        value: value.clone(),
    });
    *CATALOGUE_ATTEMPT
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner) = Some(CatalogueAttempt {
        scope: scope.into(),
        revision,
        result: Ok(value.clone()),
    });
    CATALOGUE_SEQUENCE.fetch_add(1, Ordering::SeqCst);
    Ok(value)
}

pub fn credential_revision() -> u64 {
    ASSIGNMENT_CACHE.revision.load(Ordering::SeqCst)
}

pub fn ensure_credential_revision(revision: u64) -> Result<(), String> {
    ASSIGNMENT_CACHE
        .ensure_revision(revision)
        .map_err(|error| error.message)
}

fn zeroize_items(items: &mut [AssignmentDeadlineItem]) {
    for item in items {
        item.id.zeroize();
        item.title.zeroize();
        if let Some(course_name) = item.course_name.as_mut() {
            course_name.zeroize();
        }
        if let Some(course_id) = item.course_id.as_mut() {
            course_id.zeroize();
        }
        item.deadline.zeroize();
        if let Some(status) = item.status.as_mut() {
            status.zeroize();
        }
    }
}

fn parse_date(value: &str) -> ServiceResult<NaiveDate> {
    if value.len() != 10
        || value.as_bytes().get(4) != Some(&b'-')
        || value.as_bytes().get(7) != Some(&b'-')
    {
        return Err(ServiceError::with_status("作业日期格式不正确。", 400));
    }
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| ServiceError::with_status("作业日期格式不正确。", 400))
}

fn text(value: Option<&Value>) -> String {
    value
        .and_then(|item| {
            item.as_str()
                .map(ToOwned::to_owned)
                .or_else(|| item.as_i64().map(|number| number.to_string()))
                .or_else(|| item.as_u64().map(|number| number.to_string()))
        })
        .unwrap_or_default()
}

pub(crate) fn normalized_deadline(value: &str) -> Option<(NaiveDate, String)> {
    let trimmed = value.trim();
    let timestamp = DateTime::parse_from_rfc3339(trimmed)
        .map(|timestamp| timestamp.with_timezone(&Shanghai).naive_local())
        .ok()
        .or_else(|| {
            [
                "%Y-%m-%d %H:%M:%S%.f",
                "%Y-%m-%d %H:%M",
                "%Y-%m-%dT%H:%M:%S%.f",
                "%Y-%m-%dT%H:%M",
            ]
            .into_iter()
            .find_map(|format| NaiveDateTime::parse_from_str(trimmed, format).ok())
        })?;
    Some((
        timestamp.date(),
        timestamp.format("%Y-%m-%d %H:%M:%S%.f").to_string(),
    ))
}

fn assignment_status(raw: &Value) -> Option<String> {
    match raw.as_i64() {
        Some(99) => Some("未提交".to_string()),
        Some(0) => Some("已提交".to_string()),
        Some(1) => Some("已批改".to_string()),
        Some(2) => Some("已驳回".to_string()),
        _ => raw
            .as_str()
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .map(ToOwned::to_owned),
    }
}

fn collect_records(payload: &Value) -> Vec<&Value> {
    [
        "/data/records",
        "/data/data/records",
        "/records",
        "/data/undoneList",
        "/data/data/undoneList",
        "/undoneList",
    ]
    .into_iter()
    .find_map(|pointer| payload.pointer(pointer).and_then(Value::as_array))
    .map(|items| items.iter().collect())
    .unwrap_or_default()
}

fn validate_record_collection(payload: &Value) -> ServiceResult<()> {
    let records = [
        "/data/records",
        "/data/data/records",
        "/records",
        "/data/undoneList",
        "/data/data/undoneList",
        "/undoneList",
    ]
    .into_iter()
    .find_map(|pointer| payload.pointer(pointer));
    if records.is_some_and(Value::is_array) {
        Ok(())
    } else {
        Err(ServiceError::new("教学云列表格式不正确，保留上次结果。"))
    }
}

fn is_assignment_record(raw: &Value) -> bool {
    let Some(kind) = raw.get("type") else {
        return true;
    };
    let numeric = kind
        .as_i64()
        .or_else(|| kind.as_str().and_then(|value| value.parse::<i64>().ok()));
    numeric.is_none_or(|value| matches!(value, 3 | 5))
}

fn parse_assignment_record(
    raw: &Value,
    course_name_override: Option<&str>,
) -> Option<AssignmentDeadlineItem> {
    if !is_assignment_record(raw) {
        return None;
    }
    let deadline_text = text(raw.get("assignmentEndTime").or_else(|| raw.get("endTime")));
    let (_, deadline) = normalized_deadline(&deadline_text)?;
    let id = text(
        raw.get("id")
            .or_else(|| raw.get("assignmentId"))
            .or_else(|| raw.get("activityId")),
    );
    let title = text(
        raw.get("assignmentTitle")
            .or_else(|| raw.get("activityName"))
            .or_else(|| raw.get("title")),
    );
    if id.trim().is_empty() || title.trim().is_empty() {
        return None;
    }
    let embedded_course_name = text(
        raw.get("siteName")
            .or_else(|| raw.get("courseName"))
            .or_else(|| raw.get("siteTitle")),
    );
    let course_name = (!embedded_course_name.trim().is_empty())
        .then_some(embedded_course_name)
        .or_else(|| {
            course_name_override
                .map(str::trim)
                .filter(|value| !value.is_empty())
                .map(ToOwned::to_owned)
        });
    Some(AssignmentDeadlineItem {
        id,
        title,
        course_name,
        course_id: raw
            .get("siteId")
            .or_else(|| raw.get("courseId"))
            .map(|v| text(Some(v)))
            .map(|v| v.trim().to_string())
            .filter(|v| {
                !v.is_empty() && v.encode_utf16().count() <= 128 && !v.chars().any(char::is_control)
            }),
        deadline,
        status: raw.get("assignmentStatus").and_then(assignment_status),
    })
}

fn parse_all_assignment_deadlines(
    payload: &Value,
    course_name_override: Option<&str>,
) -> Vec<AssignmentDeadlineItem> {
    collect_records(payload)
        .into_iter()
        .filter_map(|raw| parse_assignment_record(raw, course_name_override))
        .collect()
}

pub fn parse_assignment_deadlines(
    payload: &Value,
    requested_date: NaiveDate,
) -> Vec<AssignmentDeadlineItem> {
    assignment_items_in_range(
        parse_all_assignment_deadlines(payload, None),
        requested_date,
        requested_date,
    )
}

fn sort_items(items: &mut [AssignmentDeadlineItem]) {
    items.sort_by(|left, right| {
        (&left.deadline, &left.course_name, &left.title, &left.id).cmp(&(
            &right.deadline,
            &right.course_name,
            &right.title,
            &right.id,
        ))
    });
}

fn assignment_items_in_range(
    all_items: Vec<AssignmentDeadlineItem>,
    start: NaiveDate,
    end: NaiveDate,
) -> Vec<AssignmentDeadlineItem> {
    let mut items: Vec<_> = all_items
        .into_iter()
        .filter_map(|mut item| {
            let (date, deadline) = normalized_deadline(&item.deadline)?;
            item.deadline = deadline;
            (date >= start && date <= end).then_some(item)
        })
        .collect();
    sort_items(&mut items);
    items
}

fn decode_html_attribute(value: &str) -> String {
    value
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&amp;", "&")
}

fn parse_execution(html: &str) -> Option<String> {
    let input_pattern = Regex::new(r"(?is)<input\b[^>]*>").expect("valid input regex");
    let attribute_pattern =
        Regex::new(r#"(?is)\b(name|value)\s*=\s*(?:\"([^\"]*)\"|'([^']*)'|([^\s>]+))"#)
            .expect("valid attribute regex");
    for input in input_pattern.find_iter(html) {
        let mut name = None;
        let mut value = None;
        for captures in attribute_pattern.captures_iter(input.as_str()) {
            let attribute_value = captures
                .get(2)
                .or_else(|| captures.get(3))
                .or_else(|| captures.get(4))
                .map(|capture| decode_html_attribute(capture.as_str()))?;
            match captures.get(1)?.as_str().to_ascii_lowercase().as_str() {
                "name" => name = Some(attribute_value),
                "value" => value = Some(attribute_value),
                _ => {}
            }
        }
        if name.as_deref() == Some("execution") {
            return value.filter(|item| !item.trim().is_empty());
        }
    }
    None
}

fn cookies_from(headers: &HeaderMap) -> ServiceResult<Zeroizing<String>> {
    let mut cookies = Vec::new();
    for value in headers.get_all(SET_COOKIE) {
        let value = value
            .to_str()
            .map_err(|_| ServiceError::new("统一认证返回了无效 Cookie。"))?;
        let cookie = value.split(';').next().unwrap_or_default().trim();
        if !cookie.is_empty() {
            cookies.push(cookie);
        }
    }
    let joined = cookies.join("; ");
    if joined.is_empty() || joined.len() > MAX_COOKIE_BYTES {
        return Err(ServiceError::new("统一认证未返回有效会话 Cookie。"));
    }
    Ok(Zeroizing::new(joined))
}

async fn read_limited(
    mut response: Response,
    maximum_bytes: usize,
    label: &str,
) -> ServiceResult<Zeroizing<Vec<u8>>> {
    if response
        .content_length()
        .is_some_and(|length| length > maximum_bytes as u64)
    {
        return Err(ServiceError::new(format!("{label}响应过大。")));
    }
    let mut bytes = Zeroizing::new(Vec::new());
    while let Some(chunk) = response
        .chunk()
        .await
        .map_err(|error| ServiceError::new(format!("无法读取{label}响应：{error}")))?
    {
        if chunk.len() > maximum_bytes.saturating_sub(bytes.len()) {
            return Err(ServiceError::new(format!("{label}响应过大。")));
        }
        bytes.extend_from_slice(&chunk);
    }
    Ok(bytes)
}

fn parse_json(bytes: &[u8], label: &str) -> ServiceResult<Value> {
    serde_json::from_slice(bytes)
        .map_err(|error| ServiceError::new(format!("{label}没有返回有效 JSON：{error}")))
}

fn business_success(payload: &Value) -> bool {
    match payload.get("code") {
        None => true,
        Some(Value::Number(number)) => number.as_i64() == Some(200),
        Some(Value::String(value)) => value == "200",
        _ => false,
    }
}

fn validate_api_url(url: &Url) -> ServiceResult<()> {
    if url.scheme() != "https"
        || url.host_str() != Some(UCLOUD_HOST)
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err(ServiceError::new("教学云接口地址不受信任。"));
    }
    Ok(())
}

fn validate_ticket_location(location: &str) -> ServiceResult<Zeroizing<String>> {
    let base = Url::parse(CAS_SERVICE_ORIGIN).expect("valid CAS service origin");
    let url = base
        .join(location)
        .map_err(|_| ServiceError::new("统一认证返回了无效跳转地址。"))?;
    if url.scheme() != "https"
        || url.host_str() != Some(CAS_SERVICE_HOST)
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err(ServiceError::new("统一认证返回了不受信任的跳转地址。"));
    }
    let ticket = url
        .query_pairs()
        .find_map(|(name, value)| (name == "ticket").then(|| value.into_owned()))
        .filter(|value| !value.trim().is_empty())
        .ok_or_else(|| {
            ServiceError::with_status(
                "统一认证未返回有效票据；请检查账号密码，若官方页面要求验证码请先完成验证。",
                401,
            )
        })?;
    Ok(Zeroizing::new(ticket))
}

fn base_headers() -> HeaderMap {
    let mut headers = HeaderMap::new();
    headers.insert(
        ACCEPT,
        HeaderValue::from_static("application/json, text/plain, */*"),
    );
    headers.insert(
        AUTHORIZATION,
        HeaderValue::from_static(PORTAL_AUTHORIZATION),
    );
    headers.insert("Tenant-Id", HeaderValue::from_static(TENANT_ID));
    headers.insert(USER_AGENT, HeaderValue::from_static(USER_AGENT_VALUE));
    headers.insert(
        REFERER,
        HeaderValue::from_static("https://ucloud.bupt.edu.cn/"),
    );
    headers
}

impl AuthenticatedClient {
    fn api_headers(&self) -> ServiceResult<HeaderMap> {
        let mut headers = base_headers();
        headers.insert(
            "Blade-Auth",
            HeaderValue::from_str(&self.access_token)
                .map_err(|_| ServiceError::new("教学云访问令牌格式不正确。"))?,
        );
        Ok(headers)
    }

    async fn get(&self, path: &str, query: &[(&str, String)]) -> ServiceResult<Value> {
        let mut url = Url::parse(UCLOUD_ORIGIN)
            .expect("valid UCloud origin")
            .join(path)
            .map_err(|error| ServiceError::new(format!("教学云接口地址无效：{error}")))?;
        validate_api_url(&url)?;
        url.query_pairs_mut()
            .extend_pairs(query.iter().map(|(name, value)| (*name, value.as_str())));
        let response = self
            .client
            .get(url)
            .headers(self.api_headers()?)
            .send()
            .await
            .map_err(|error| ServiceError::new(format!("无法连接教学云数据接口：{error}")))?;
        parse_api_response(response).await
    }

    async fn post_json(&self, path: &str, body: &Value) -> ServiceResult<Value> {
        let url = Url::parse(UCLOUD_ORIGIN)
            .expect("valid UCloud origin")
            .join(path)
            .map_err(|error| ServiceError::new(format!("教学云接口地址无效：{error}")))?;
        validate_api_url(&url)?;
        let response = self
            .client
            .post(url)
            .headers(self.api_headers()?)
            .json(body)
            .send()
            .await
            .map_err(|error| ServiceError::new(format!("无法连接教学云作业接口：{error}")))?;
        parse_api_response(response).await
    }
}

async fn parse_api_response(response: Response) -> ServiceResult<Value> {
    if response.status().is_redirection() {
        return Err(ServiceError::new("教学云接口返回了不受信任的重定向。"));
    }
    let status = response.status();
    let bytes = read_limited(response, MAX_API_BYTES, "教学云数据接口").await?;
    if !status.is_success() {
        return Err(ServiceError::with_status(
            format!("教学云数据接口返回 HTTP {}。", status.as_u16()),
            status.as_u16(),
        ));
    }
    let payload = parse_json(&bytes, "教学云数据接口")?;
    check_auth_payload(&payload)?;
    if !business_success(&payload) {
        return Err(ServiceError::new(format!(
            "教学云数据接口返回业务状态 {}。",
            text(payload.get("code")).trim()
        )));
    }
    Ok(payload)
}

async fn authenticate(account: &str, password: &str) -> ServiceResult<AuthenticatedClient> {
    if account.trim().is_empty() || password.is_empty() {
        return Err(ServiceError::with_status(
            "请先在设置中保存教务账号和密码。",
            401,
        ));
    }
    let client = Client::builder()
        .connect_timeout(Duration::from_secs(8))
        .timeout(Duration::from_secs(20))
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(|error| ServiceError::new(format!("无法创建教学云请求：{error}")))?;

    let login_page = client
        .get(CAS_LOGIN_URL)
        .header(ACCEPT, "text/html")
        .header(USER_AGENT, USER_AGENT_VALUE)
        .send()
        .await
        .map_err(|error| ServiceError::new(format!("无法连接统一认证登录页：{error}")))?;
    if !login_page.status().is_success() {
        return Err(ServiceError::new(format!(
            "统一认证登录页返回 HTTP {}。",
            login_page.status().as_u16()
        )));
    }
    let cookies = cookies_from(login_page.headers())?;
    let login_html = read_limited(login_page, MAX_LOGIN_HTML_BYTES, "统一认证登录页").await?;
    let login_html = std::str::from_utf8(&login_html)
        .map_err(|_| ServiceError::new("统一认证登录页编码不正确。"))?;
    let execution = Zeroizing::new(
        parse_execution(login_html)
            .ok_or_else(|| ServiceError::new("统一认证登录页缺少 execution 参数。"))?,
    );

    let login_response = client
        .post(CAS_LOGIN_URL)
        .header(CONTENT_TYPE, "application/x-www-form-urlencoded")
        .header(COOKIE, cookies.as_str())
        .header(REFERER, CAS_LOGIN_URL)
        .header(USER_AGENT, USER_AGENT_VALUE)
        .form(&[
            ("username", account.trim()),
            ("password", password),
            ("type", "username_password"),
            ("execution", execution.as_str()),
            ("_eventId", "submit"),
        ])
        .send()
        .await
        .map_err(|error| ServiceError::new(format!("无法提交统一认证登录：{error}")))?;
    let location = login_response
        .headers()
        .get(LOCATION)
        .and_then(|value| value.to_str().ok())
        .unwrap_or_default();
    let ticket = validate_ticket_location(location)?;

    let token_url = Url::parse(UCLOUD_ORIGIN)
        .expect("valid UCloud origin")
        .join("/ykt-basics/oauth/token")
        .expect("valid token endpoint");
    validate_api_url(&token_url)?;
    let token_response = client
        .post(token_url)
        .headers(base_headers())
        .form(&[("ticket", ticket.as_str()), ("grant_type", "third")])
        .send()
        .await
        .map_err(|error| ServiceError::new(format!("无法换取教学云访问令牌：{error}")))?;
    if token_response.status().is_redirection() {
        return Err(ServiceError::new("教学云令牌接口返回了不受信任的重定向。"));
    }
    let status = token_response.status();
    let token_bytes = read_limited(token_response, MAX_TOKEN_BYTES, "教学云令牌接口").await?;
    if !status.is_success() {
        return Err(ServiceError::new(format!(
            "教学云令牌接口返回 HTTP {}。",
            status.as_u16()
        )));
    }
    let token_payload: TokenPayload = serde_json::from_slice(&token_bytes)
        .map_err(|error| ServiceError::new(format!("教学云令牌接口数据格式不正确：{error}")))?;
    if token_payload.access_token.trim().is_empty() {
        return Err(ServiceError::new("教学云令牌接口未返回访问令牌。"));
    }
    let user_id = text(Some(&token_payload.user_id));
    if user_id.trim().is_empty() {
        return Err(ServiceError::new("教学云令牌接口未返回用户标识。"));
    }
    let ttl = token_ttl(
        &token_payload.access_token,
        token_payload
            .expires_in
            .as_u64()
            .or_else(|| token_payload.expires_in.as_str()?.parse().ok()),
    );
    Ok(AuthenticatedClient {
        client,
        access_token: Zeroizing::new(token_payload.access_token),
        user_id,
        ttl,
    })
}

fn parse_courses(payload: &Value) -> Vec<CourseRef> {
    let mut seen = BTreeSet::new();
    course_records(payload)
        .into_iter()
        .flatten()
        .filter_map(|record| {
            let id = text(
                record
                    .get("id")
                    .or_else(|| record.get("siteId"))
                    .or_else(|| record.get("courseId")),
            );
            let id = id.trim().to_string();
            if id.is_empty()
                || id.encode_utf16().count() > 128
                || id.chars().any(char::is_control)
                || !seen.insert(id.clone())
            {
                return None;
            }
            let name = bounded_course_text(
                &text(
                    record
                        .get("siteName")
                        .or_else(|| record.get("courseName"))
                        .or_else(|| record.get("siteTitle"))
                        .or_else(|| record.get("name")),
                ),
                512,
            );
            let mut teacher_names = Vec::new();
            for name in record
                .get("teachers")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .filter_map(|teacher| teacher.get("name").and_then(Value::as_str))
            {
                let name = bounded_course_text(name, 200);
                if !name.trim().is_empty() && !teacher_names.contains(&name) {
                    teacher_names.push(name);
                    if teacher_names.len() == 20 {
                        break;
                    }
                }
            }
            Some(CourseRef {
                teacher_names,
                url: "https://ucloud.bupt.edu.cn/uclass/index.html#/student/homePage".to_string(),
                id,
                name: (!name.trim().is_empty()).then_some(name),
            })
        })
        .take(MAX_COURSES)
        .collect()
}

fn bounded_course_text(value: &str, maximum_utf16: usize) -> String {
    let mut used = 0;
    value
        .chars()
        .take_while(|ch| {
            used += ch.len_utf16();
            used <= maximum_utf16
        })
        .collect()
}

fn course_records(payload: &Value) -> Option<&Vec<Value>> {
    ["/data/records", "/data/data/records", "/records"]
        .into_iter()
        .find_map(|pointer| payload.pointer(pointer).and_then(Value::as_array))
}

fn validate_course_collection(payload: &Value) -> ServiceResult<()> {
    if course_records(payload).is_some() {
        Ok(())
    } else {
        Err(ServiceError::new(
            "教学云课程列表格式不正确，保留上次结果。",
        ))
    }
}

pub(crate) fn merge_items(items: Vec<AssignmentDeadlineItem>) -> Vec<AssignmentDeadlineItem> {
    let mut groups = BTreeMap::<_, BTreeMap<_, AssignmentDeadlineItem>>::new();
    for item in items.into_iter().take(MAX_ASSIGNMENTS) {
        let courses = groups
            .entry((item.id.clone(), item.deadline.clone()))
            .or_default();
        let key = item.course_id.clone();
        match courses.get_mut(&key) {
            Some(existing) => {
                if existing.course_name.is_none() {
                    existing.course_name = item.course_name;
                }
            }
            None => {
                courses.insert(key, item);
            }
        }
    }
    let mut result = Vec::new();
    for mut courses in groups.into_values() {
        if courses.len() == 2 {
            if let Some(unknown) = courses.remove(&None) {
                if let Some(known) = courses.values_mut().next() {
                    if known.course_name.is_none() {
                        known.course_name = unknown.course_name;
                    }
                }
            }
        }
        result.extend(courses.into_values());
    }
    sort_items(&mut result);
    result
}

#[cfg(all(test, feature = "tauri-runtime"))]
async fn fetch_all_assignments(
    account: &str,
    password: &str,
) -> ServiceResult<Vec<AssignmentDeadlineItem>> {
    fetch_all_assignments_at(account, password, credential_revision()).await
}

#[cfg(all(test, feature = "tauri-runtime"))]
async fn fetch_all_assignments_at(
    account: &str,
    password: &str,
    revision: u64,
) -> ServiceResult<Vec<AssignmentDeadlineItem>> {
    Ok(fetch_all_catalogue_at(account, password, revision).await?.1)
}

async fn fetch_all_catalogue_at(
    account: &str,
    password: &str,
    revision: u64,
) -> ServiceResult<(Vec<CourseRef>, Vec<AssignmentDeadlineItem>)> {
    ASSIGNMENT_CACHE.ensure_revision(revision)?;
    ASSIGNMENT_SESSION
        .run(
            account,
            password,
            || async {
                ASSIGNMENT_CACHE.ensure_revision(revision)?;
                let authenticated = authenticate(account, password).await?;
                ASSIGNMENT_CACHE.ensure_revision(revision)?;
                let ttl = authenticated.ttl;
                Ok((authenticated, ttl))
            },
            |session| async move {
                ASSIGNMENT_CACHE.ensure_revision(revision)?;
                let items = fetch_all_with_session(session).await?;
                ASSIGNMENT_CACHE.ensure_revision(revision)?;
                Ok(items)
            },
        )
        .await
}

async fn fetch_all_with_session(
    authenticated: AuthenticatedClient,
) -> ServiceResult<(Vec<CourseRef>, Vec<AssignmentDeadlineItem>)> {
    let courses_payload = authenticated
        .get(
            "/ykt-site/site/list/student/current",
            &[
                ("size", COURSE_PAGE_SIZE.to_string()),
                ("current", "1".to_string()),
                ("userId", authenticated.user_id.clone()),
                ("siteRoleCode", "2".to_string()),
            ],
        )
        .await?;
    validate_course_collection(&courses_payload)?;
    let courses = parse_courses(&courses_payload);
    let mut all_items = Vec::new();
    for course in &courses {
        let body = json!({
            "siteId": course.id,
            "userId": authenticated.user_id,
            "keyword": "",
            "chapterId": "",
            "nodeId": "",
            "current": 1,
            "size": ASSIGNMENT_PAGE_SIZE,
            "studentAssignmentStatus": "",
            "status": "",
            "sortColumn": "",
            "sortType": ""
        });
        match authenticated
            .post_json("/ykt-site/work/student/list", &body)
            .await
        {
            Ok(payload) => {
                validate_record_collection(&payload)?;
                all_items.extend(
                    parse_all_assignment_deadlines(&payload, course.name.as_deref())
                        .into_iter()
                        .map(|mut item| {
                            item.course_id = Some(course.id.clone());
                            item
                        }),
                );
            }
            Err(error) => {
                // Never publish/cache an incomplete catalogue as an empty or
                // complete success. The caller keeps its previous snapshot.
                return Err(error);
            }
        }
        if all_items.len() >= MAX_ASSIGNMENTS {
            break;
        }
    }

    // The homepage list is merged after course lists. It covers pending
    // assignments that UCloud occasionally omits from a course page.
    match authenticated
        .get(
            "/ykt-site/site/student/undone",
            &[("userId", authenticated.user_id.clone())],
        )
        .await
    {
        Ok(undone_payload) => {
            all_items.extend(parse_all_assignment_deadlines(&undone_payload, None))
        }
        Err(error) if error.authentication_expired => return Err(error),
        Err(_) => (),
    }
    Ok((courses, merge_items(all_items)))
}

/// Current-course directory uses the same protected session as assignments.
pub async fn fetch_course_list(
    account: &str,
    password: &str,
    scope: &str,
    revision: u64,
    force: bool,
) -> ServiceResult<Vec<CourseRef>> {
    Ok(fetch_catalogue(account, password, scope, revision, force)
        .await?
        .courses)
}

/// Full course-assignment catalogue for Query. Shares the calendar data cache;
/// an explicit refresh invalidates results, not the authentication session.
pub async fn fetch_assignment_list(
    account: &str,
    password: &str,
    account_scope: &str,
    request_revision: u64,
    force: bool,
) -> ServiceResult<Vec<AssignmentDeadlineItem>> {
    Ok(
        fetch_catalogue(account, password, account_scope, request_revision, force)
            .await?
            .assignments,
    )
}

/// Capture `request_revision` alongside the credentials, under the caller's
/// credential-change guard. Never replace it with a newer revision after load.
pub async fn fetch_assignments(
    payload: &AssignmentsRequest,
    account: &str,
    password: &str,
    account_scope: &str,
    request_revision: u64,
) -> ServiceResult<AssignmentsResponse> {
    let date = parse_date(payload.date.trim())?;
    let all_items =
        fetch_assignment_list(account, password, account_scope, request_revision, false).await?;
    let items = assignment_items_in_range(all_items, date, date);
    ASSIGNMENT_CACHE.ensure_revision(request_revision)?;
    Ok(AssignmentsResponse {
        date: date.to_string(),
        source: SOURCE_URL.to_string(),
        items,
        unavailable_reason: None,
    })
}

/// Uses the same credential snapshot contract as `fetch_assignments`.
pub async fn fetch_assignment_calendar(
    payload: &CalendarRangeRequest,
    account: &str,
    password: &str,
    account_scope: &str,
    request_revision: u64,
) -> ServiceResult<AssignmentCalendarResponse> {
    let start = parse_date(payload.start_date.trim())?;
    let end = parse_date(payload.end_date.trim())?;
    let day_count = end.signed_duration_since(start).num_days() + 1;
    if !(1..=MAX_CALENDAR_RANGE_DAYS).contains(&day_count) {
        return Err(ServiceError::with_status(
            "作业日历查询范围必须在 1 至 370 天内。",
            400,
        ));
    }

    let all_items =
        fetch_assignment_list(account, password, account_scope, request_revision, false).await?;
    let items = assignment_items_in_range(all_items, start, end);
    ASSIGNMENT_CACHE.ensure_revision(request_revision)?;
    Ok(AssignmentCalendarResponse {
        start_date: start.to_string(),
        end_date: end.to_string(),
        source: SOURCE_URL.to_string(),
        items,
    })
}

#[cfg(test)]
mod tests {
    #[test]
    fn shared_catalogue_round_trips_without_a_desktop_runtime() {
        let value = CloudCatalogue {
            fetched_at: "2026-10-06T12:00:00Z".into(),
            courses: Vec::new(),
            assignments: Vec::new(),
            cache_warning: false,
            new_assignment_ids: vec!["new-item".into()],
        };
        let encoded = serde_json::to_value(&value).unwrap();
        let decoded: CloudCatalogue = serde_json::from_value(encoded.clone()).unwrap();
        assert_eq!(decoded.new_assignment_ids, value.new_assignment_ids);
        assert_eq!(decoded.fetched_at, value.fetched_at);
        assert!(!decoded.cache_warning);
        let mut invalid = encoded;
        invalid["unexpected"] = serde_json::json!(true);
        assert!(serde_json::from_value::<CloudCatalogue>(invalid).is_err());
    }

    #[test]
    fn course_ids_are_preserved_without_guessing_from_names_and_old_snapshots_remain_readable() {
        let payload = json!({"data":{"records":[{"id":"assignment-a","assignmentTitle":"Fixture",
            "siteId":"course-a","siteName":"Same name","assignmentEndTime":"2026-10-09 12:00:00","assignmentStatus":0}]}});
        let items = parse_all_assignment_deadlines(&payload, None);
        assert_eq!(items[0].course_id.as_deref(), Some("course-a"));
        let mut legacy = serde_json::to_value(&items[0]).unwrap();
        legacy.as_object_mut().unwrap().remove("course_id");
        let old: AssignmentDeadlineItem = serde_json::from_value(legacy).unwrap();
        assert!(old.course_id.is_none());
        let merged = merge_items(vec![old, items[0].clone()]);
        assert_eq!(merged.len(), 1);
        assert_eq!(merged[0].course_id.as_deref(), Some("course-a"));
    }

    #[test]
    fn assignment_identity_keeps_reused_ids_and_only_folds_unique_homepage_matches() {
        let payload = json!({"records":[
            {"id":"shared","siteId":"class-a","title":"A","endTime":"2026-10-05T18:00:00Z"},
            {"id":"shared","siteId":"class-b","title":"B","endTime":"2026-10-06 02:00:00"},
            {"id":"shared","title":"Homepage","endTime":"2026-10-06T02:00:00+08:00"}
        ]});
        let mut items = parse_all_assignment_deadlines(&payload, None);
        let merged = merge_items(items.clone());
        assert_eq!(merged.len(), 3);
        assert!(merged
            .iter()
            .any(|item| item.course_id.as_deref() == Some("class-a")));
        assert!(merged
            .iter()
            .any(|item| item.course_id.as_deref() == Some("class-b")));
        assert!(merged.iter().any(|item| item.course_id.is_none()));
        items.remove(1);
        let unique = merge_items(items);
        assert_eq!(unique.len(), 1);
        assert_eq!(unique[0].course_id.as_deref(), Some("class-a"));
        assert_eq!(unique[0].deadline, "2026-10-06 02:00:00");
    }

    #[test]
    fn list_and_calendar_assign_absolute_and_local_deadlines_to_the_shanghai_date() {
        let payload = json!({"records":[
            {"id":"midnight","title":"A","endTime":"2026-10-05T18:00:00Z"},
            {"id":"noon","title":"B","endTime":"2026-10-06 12:00:00"},
            {"id":"other","title":"C","endTime":"2026-10-06T00:15:00+09:00"}
        ]});
        let date = NaiveDate::from_ymd_opt(2026, 10, 6).unwrap();
        let listed = parse_assignment_deadlines(&payload, date);
        assert_eq!(
            listed
                .iter()
                .map(|item| item.deadline.as_str())
                .collect::<Vec<_>>(),
            ["2026-10-06 02:00:00", "2026-10-06 12:00:00"]
        );
        let calendar =
            assignment_items_in_range(parse_all_assignment_deadlines(&payload, None), date, date);
        assert_eq!(listed, calendar);
        let previous = parse_assignment_deadlines(&payload, date.pred_opt().unwrap());
        assert_eq!(previous[0].deadline, "2026-10-05 23:15:00");
    }

    use super::*;

    #[test]
    fn course_cache_rechecks_scope_revision_and_expiry_at_the_actual_read_and_write() {
        let assignments = AssignmentCache::new();
        let courses = CourseCache::new();
        let old_revision = assignments.revision.load(Ordering::SeqCst);
        let records = parse_courses(&json!({"data":{"records":[{"id":"one","siteName":"设置"}]}}));
        courses
            .save(&assignments, "account-a", &records, old_revision)
            .unwrap();
        assert_eq!(
            courses
                .courses(&assignments, "account-a", old_revision)
                .unwrap()
                .unwrap()[0]
                .name
                .as_deref(),
            Some("设置")
        );
        assert!(courses
            .courses(&assignments, "account-b", old_revision)
            .unwrap()
            .is_none());
        clear_course_and_assignment_caches(&assignments, &courses);
        assert!(courses
            .courses(&assignments, "account-a", old_revision)
            .is_err());
        assert!(courses
            .save(&assignments, "account-a", &records, old_revision)
            .is_err());
        assert!(courses.snapshot.lock().unwrap().is_none());
        let current = assignments.revision.load(Ordering::SeqCst);
        courses
            .save(&assignments, "account-b", &records, current)
            .unwrap();
        assert!(courses
            .save(&assignments, "account-a", &records, old_revision)
            .is_err());
        assert!(courses
            .courses(&assignments, "account-b", current)
            .unwrap()
            .is_some());
        courses.snapshot.lock().unwrap().as_mut().unwrap().fetched = Instant::now() - CACHE_TTL;
        assert!(courses
            .courses(&assignments, "account-b", current)
            .unwrap()
            .is_none());
    }

    #[test]
    fn clear_revokes_course_responses_before_waiting_for_the_course_cache_lock() {
        use std::sync::Arc;
        let assignments = Arc::new(AssignmentCache::new());
        let courses = Arc::new(CourseCache::new());
        let held_course_lock = courses.snapshot.lock().unwrap();
        let owner = assignments.clone();
        let result_cache = courses.clone();
        let clear =
            std::thread::spawn(move || clear_course_and_assignment_caches(&owner, &result_cache));
        let deadline = Instant::now() + Duration::from_secs(5);
        while assignments.revision.load(Ordering::SeqCst) == 0 && Instant::now() < deadline {
            std::thread::yield_now();
        }
        let revision_while_clear_is_blocked = assignments.revision.load(Ordering::SeqCst);
        drop(held_course_lock);
        clear.join().unwrap();
        assert_ne!(
            revision_while_clear_is_blocked, 0,
            "Credential revocation cannot wait behind the course cache lock"
        );
        assert!(courses.save(&assignments, "old-owner", &[], 0).is_err());
        assert!(courses.snapshot.lock().unwrap().is_none());
    }

    #[test]
    fn current_course_directory_requires_course_records_not_homepage_tasks() {
        assert!(validate_course_collection(&json!({"data":{"data":{"records":[]}}})).is_ok());
        assert!(validate_course_collection(&json!({"data":{"records":null}})).is_err());
        assert!(validate_course_collection(&json!({"data":{"undoneList":[]}})).is_err());
        assert!(parse_courses(
            &json!({"data":{"undoneList":[{"id":"task","name":"Not a course"}]}})
        )
        .is_empty());
    }

    #[test]
    fn course_names_teachers_and_directory_are_bounded_deduplicated_and_not_translated() {
        let mut teachers = vec![
            json!({"name":"Raw teacher 设置"}),
            json!({"name":"Raw teacher 设置"}),
            json!({"name":""}),
            json!({"other":"not a name"}),
        ];
        teachers
            .extend((1..=30).map(|index| json!({"name":format!("{index}{}", "😀".repeat(150))})));
        let mut records = vec![
            json!({"id":" one ","siteName":"设置","teachers":teachers,"url":"https://evil.test/"}),
            json!({"siteId":"one","siteName":"duplicate"}),
            json!({"id":"x".repeat(129),"siteName":"invalid ID"}),
        ];
        records.extend((1..=120).map(
            |index| json!({"courseId":format!("course-{index}"),"courseName":"😀".repeat(300)}),
        ));
        let parsed = parse_courses(&json!({"data":{"records":records}}));
        assert_eq!(parsed.len(), MAX_COURSES);
        assert_eq!(parsed[0].id, "one");
        assert_eq!(parsed[0].name.as_deref(), Some("设置"));
        assert_eq!(parsed[0].teacher_names.len(), 20);
        assert_eq!(parsed[0].teacher_names[0], "Raw teacher 设置");
        assert!(parsed[0]
            .teacher_names
            .iter()
            .all(|name| name.encode_utf16().count() <= 200));
        assert!(parsed.iter().all(|course| course
            .name
            .as_ref()
            .is_none_or(|name| name.encode_utf16().count() <= 512)));
        assert!(parsed
            .iter()
            .all(|course| course.url
                == "https://ucloud.bupt.edu.cn/uclass/index.html#/student/homePage"));
        assert_eq!(bounded_course_text("😀", 1), ""); // Do not create a dangling surrogate while bounding API text.
    }

    #[test]
    fn malformed_catalogue_is_not_successful_empty_data() {
        assert!(validate_record_collection(&json!({"data":{"records":[]}})).is_ok());
        assert!(validate_record_collection(&json!({"code":200,"data":{}})).is_err());
        assert!(validate_record_collection(&json!({"data":{"records":null}})).is_err());
        assert!(validate_record_collection(&json!({"data":{"records":""}})).is_err());
    }

    #[test]
    fn credential_changes_reject_old_requests_before_reads_writes_and_responses() {
        let cache = AssignmentCache::new();
        let original_revision = cache.revision.load(Ordering::SeqCst);
        let old_items = vec![AssignmentDeadlineItem {
            id: "old-assignment".into(),
            title: "原凭据作业".into(),
            course_name: None,
            course_id: None,
            deadline: "2026-09-11 12:00:00".into(),
            status: None,
        }];
        cache
            .save("account-a", &old_items, original_revision)
            .unwrap();
        assert_eq!(
            cache
                .items("account-a", original_revision)
                .unwrap()
                .unwrap()[0]
                .id,
            "old-assignment"
        );
        assert!(cache
            .items("account-b", original_revision)
            .unwrap()
            .is_none());

        cache.clear();
        let current_revision = cache.revision.load(Ordering::SeqCst);
        assert_ne!(original_revision, current_revision);
        // Includes a request whose credentials were loaded before the change,
        // but which enters the fetch function only after the cache was cleared.
        assert!(cache.items("account-a", original_revision).is_err());
        assert!(cache
            .save("account-a", &old_items, original_revision)
            .is_err());
        assert!(cache.ensure_revision(original_revision).is_err());
        assert!(cache
            .items("account-a", current_revision)
            .unwrap()
            .is_none());

        let mut new_items = old_items.clone();
        new_items[0].id = "new-assignment".into();
        cache
            .save("account-a", &new_items, current_revision)
            .unwrap();
        // A late HTTP response must not replace the current credential cache.
        assert!(cache
            .save("account-a", &old_items, original_revision)
            .is_err());
        assert_eq!(
            cache.items("account-a", current_revision).unwrap().unwrap()[0].id,
            "new-assignment"
        );
        cache.ensure_revision(current_revision).unwrap();

        cache.snapshot.lock().unwrap().as_mut().unwrap().fetched_at = Instant::now() - CACHE_TTL;
        assert!(cache
            .items("account-a", current_revision)
            .unwrap()
            .is_none());
    }

    #[test]
    fn parses_confirmed_student_assignment_list_contract() {
        let payload = serde_json::json!({
          "code": 200,
          "data": {
            "records": [
              {"id": 7, "assignmentTitle": "第四次作业", "siteName": "神经网络与深度学习", "assignmentEndTime": "2026-06-30 23:59:00", "assignmentStatus": 99},
              {"id": 8, "assignmentTitle": "第三次作业", "assignmentEndTime": "2026-06-21 23:59:00", "assignmentStatus": 0}
            ]
          }
        });
        let requested = NaiveDate::from_ymd_opt(2026, 6, 30).unwrap();
        let parsed = parse_assignment_deadlines(&payload, requested);
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].title, "第四次作业");
        assert_eq!(parsed[0].course_name.as_deref(), Some("神经网络与深度学习"));
        assert_eq!(parsed[0].status.as_deref(), Some("未提交"));
    }

    #[test]
    fn parses_homepage_undone_assignments_and_skips_other_task_types() {
        let payload = serde_json::json!({
          "data": {
            "undoneList": [
              {"activityId":"a1","activityName":"课程作业","type":3,"endTime":"2026-08-22 18:00:00"},
              {"activityId":"q1","activityName":"课程测验","type":"4","endTime":"2026-08-22 20:00:00"}
            ]
          }
        });
        let requested = NaiveDate::from_ymd_opt(2026, 8, 22).unwrap();
        let parsed = parse_assignment_deadlines(&payload, requested);
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].id, "a1");
    }

    #[test]
    fn execution_parser_accepts_attribute_order_and_escapes() {
        assert_eq!(
            parse_execution(r#"<input value='e1&amp;s1' type='hidden' name='execution'>"#)
                .as_deref(),
            Some("e1&s1")
        );
        assert_eq!(
            parse_execution(r#"<input name=execution value=token-2>"#).as_deref(),
            Some("token-2")
        );
    }

    #[test]
    fn ticket_redirect_is_https_and_host_pinned() {
        assert_eq!(
            validate_ticket_location("https://ucloud.bupt.edu.cn/?ticket=ST-test")
                .unwrap()
                .as_str(),
            "ST-test"
        );
        assert!(validate_ticket_location("http://ucloud.bupt.edu.cn/?ticket=ST-test").is_err());
        assert!(validate_ticket_location("https://evil.example/?ticket=ST-test").is_err());
        assert!(validate_ticket_location("https://ucloud.bupt.edu.cn/").is_err());
    }

    #[test]
    fn course_name_is_injected_and_homepage_duplicate_does_not_replace_it() {
        let course_payload = json!({"data":{"records":[
            {"id":"a1","assignmentTitle":"作业一","assignmentEndTime":"2026-08-22 23:59:00","assignmentStatus":99}
        ]}});
        let homepage_payload = json!({"data":{"undoneList":[
            {"activityId":"a1","activityName":"作业一","type":3,"endTime":"2026-08-22 23:59:00"}
        ]}});
        let mut items = parse_all_assignment_deadlines(&course_payload, Some("示例课程"));
        items.extend(parse_all_assignment_deadlines(&homepage_payload, None));
        let merged = merge_items(items);
        assert_eq!(merged.len(), 1);
        assert_eq!(merged[0].course_name.as_deref(), Some("示例课程"));
    }

    #[test]
    fn parses_current_course_contract_and_discards_invalid_rows() {
        let payload = json!({"data":{"records":[
            {"id":1,"siteName":"课程一"},
            {"siteId":"2","courseName":"课程二"},
            {"id":"","siteName":"无效课程"}
        ]}});
        let courses = parse_courses(&payload);
        assert_eq!(courses.len(), 2);
        assert_eq!(courses[0].id, "1");
        assert_eq!(courses[1].name.as_deref(), Some("课程二"));
    }

    #[test]
    fn calendar_range_keeps_only_assignments_inside_the_visible_dates() {
        let items = vec![
            AssignmentDeadlineItem {
                id: "before".to_string(),
                title: "范围前".to_string(),
                course_name: None,
                course_id: None,
                deadline: "2026-08-16T23:59:00+08:00".to_string(),
                status: None,
            },
            AssignmentDeadlineItem {
                id: "inside".to_string(),
                title: "范围内".to_string(),
                course_name: Some("课程".to_string()),
                course_id: None,
                deadline: "2026-08-18T23:59:00+08:00".to_string(),
                status: None,
            },
            AssignmentDeadlineItem {
                id: "after".to_string(),
                title: "范围后".to_string(),
                course_name: None,
                course_id: None,
                deadline: "2026-08-24T23:59:00+08:00".to_string(),
                status: None,
            },
        ];
        let start = NaiveDate::from_ymd_opt(2026, 8, 17).unwrap();
        let end = NaiveDate::from_ymd_opt(2026, 8, 23).unwrap();
        let filtered = assignment_items_in_range(items, start, end);
        assert_eq!(filtered.len(), 1);
        assert_eq!(filtered[0].id, "inside");
    }

    #[cfg(feature = "tauri-runtime")]
    #[test]
    #[ignore = "requires the current user's saved Keychain credentials and live BUPT services"]
    fn live_saved_credentials_can_fetch_assignments_without_browser_state() {
        let credentials = crate::credential_store::load()
            .expect("saved credentials should be readable")
            .expect("saved credentials should exist");
        let items = tauri::async_runtime::block_on(fetch_all_assignments(
            &credentials.account,
            credentials.assignment_password(),
        ))
        .expect("native UCloud assignment sync should succeed");
        assert!(
            !items.is_empty(),
            "the saved account should return at least one assignment"
        );
    }
}
