use std::collections::HashMap;
use std::sync::LazyLock;
use std::time::Duration;

use crate::session_cache::{token_ttl, SessionCache, SessionEpoch};
use chrono::NaiveDate;
use regex::Regex;
use reqwest::header::{HeaderMap, HeaderValue, ORIGIN, REFERER, USER_AGENT};
use reqwest::Url;
use serde_json::Value;
use zeroize::Zeroizing;

static SJD_SESSION: SessionCache<Zeroizing<String>> = SessionCache::new();

pub fn clear_session() {
    SJD_SESSION.clear();
}
pub fn session_epoch() -> SessionEpoch {
    SJD_SESSION.epoch()
}

pub fn with_sjd_session<'a, T, F, Fut>(
    account: &'a str,
    password: &'a str,
    request: F,
) -> impl std::future::Future<Output = ServiceResult<T>> + 'a
where
    F: FnMut(Zeroizing<String>) -> Fut + 'a,
    Fut: std::future::Future<Output = ServiceResult<T>> + 'a,
    T: 'a,
{
    with_sjd_session_at(session_epoch(), account, password, request)
}

pub async fn with_sjd_session_at<T, F, Fut>(
    epoch: SessionEpoch,
    account: &str,
    password: &str,
    request: F,
) -> ServiceResult<T>
where
    F: FnMut(Zeroizing<String>) -> Fut,
    Fut: std::future::Future<Output = ServiceResult<T>>,
{
    SJD_SESSION
        .run_at(
            epoch,
            account,
            password,
            || async {
                let (token, ttl) = login_uncached(account, password).await?;
                Ok((Zeroizing::new(token), ttl))
            },
            request,
        )
        .await
}

use crate::config::{
    campus_name, now_in_app_tz, today_in_app_tz, CAMPUSES, EMPTY_CLASSROOM_LOGIN_URL,
    EMPTY_CLASSROOM_TODAY_URL, SJD_LOGIN_PAGE_URL, SJD_ORIGIN, SJD_REST_CLASSROOM_PAGE_URL,
};
use crate::error::{ServiceError, ServiceResult};
use crate::models::{
    ClassroomStatus, ClassroomsCacheResponse, ClassroomsRequest, ClassroomsResponse,
    CLASSROOMS_CACHE_VERSION,
};

const MAX_SJD_REDIRECTS: usize = 10;
pub(crate) const MAX_SJD_LOGIN_RESPONSE_BYTES: usize = 64 * 1024;
pub(crate) const MAX_SJD_DATA_RESPONSE_BYTES: usize = 4 * 1024 * 1024;

#[derive(Debug, Clone)]
struct RoomAccumulator {
    id: String,
    building: String,
    room: String,
    name: String,
    size: Option<usize>,
    available_slots: Vec<usize>,
}

pub fn sjd_headers(token: Option<&str>, referer: &str) -> HeaderMap {
    let mut headers = HeaderMap::new();
    headers.insert(ORIGIN, HeaderValue::from_static(SJD_ORIGIN));
    headers.insert(
        REFERER,
        HeaderValue::from_str(referer).unwrap_or_else(|_| HeaderValue::from_static(SJD_ORIGIN)),
    );
    headers.insert(USER_AGENT, HeaderValue::from_static("Mozilla/5.0"));
    if let Some(token) = token.filter(|value| !value.trim().is_empty()) {
        if let Ok(value) = HeaderValue::from_str(token) {
            headers.insert("token", value);
        }
    }
    headers
}

#[allow(dead_code)]
pub fn parse_classroom(raw: &str) -> Option<(String, String, Option<usize>)> {
    static ROOM_SIZE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"[\(（]\s*(\d+)\s*[\)）]").expect("valid regex"));
    let mut clean = raw.trim().to_string();
    if clean.is_empty() {
        return None;
    }

    let mut size = None;
    if let Some(captures) = ROOM_SIZE.captures(&clean) {
        if let Some(value) = captures
            .get(1)
            .and_then(|item| item.as_str().parse::<usize>().ok())
        {
            size = Some(value);
        }
        if let Some(size_match) = captures.get(0) {
            clean = clean[..size_match.start()].trim().to_string();
        }
    }

    clean = clean.replace(['－', '—', '–'], "-");
    let parts: Vec<&str> = clean
        .split('-')
        .map(str::trim)
        .filter(|part| !part.is_empty())
        .collect();
    let (building, room) = if parts.len() >= 3 && matches!(parts[0], "校本部" | "西土城" | "沙河")
    {
        (
            clean[..clean.find(parts[2]).unwrap_or(clean.len())]
                .trim_end_matches('-')
                .trim(),
            clean[clean.find(parts[2]).unwrap_or(0)..].trim(),
        )
    } else {
        clean
            .split_once('-')
            .map(|(building, room)| (building.trim(), room.trim()))
            .unwrap_or(("未知教学楼", clean.trim()))
    };
    let building = if building.is_empty() {
        "未知教学楼"
    } else {
        building
    };
    let room = if room.is_empty() {
        clean.as_str()
    } else {
        room
    };
    Some((building.to_string(), room.to_string(), size))
}

fn validate_sjd_redirect_target(
    origin: &Url,
    target: &Url,
    previous_request_count: usize,
) -> Result<(), &'static str> {
    if previous_request_count > MAX_SJD_REDIRECTS {
        return Err("SJD redirect limit exceeded");
    }
    if target.scheme() != "https" {
        return Err("SJD redirect must keep HTTPS");
    }
    if !target.username().is_empty() || target.password().is_some() {
        return Err("SJD redirect must not include user information");
    }
    if target.host_str() != origin.host_str()
        || target.port_or_known_default() != origin.port_or_known_default()
    {
        return Err("SJD redirect must keep the configured origin");
    }
    Ok(())
}

fn sjd_redirect_policy() -> reqwest::redirect::Policy {
    let origin = Url::parse(SJD_ORIGIN).expect("SJD origin must be a valid URL");
    reqwest::redirect::Policy::custom(move |attempt| {
        match validate_sjd_redirect_target(&origin, attempt.url(), attempt.previous().len()) {
            Ok(()) => attempt.follow(),
            Err(message) => attempt.error(message),
        }
    })
}

pub(crate) fn sjd_http_client(timeout_secs: u64) -> ServiceResult<reqwest::Client> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(timeout_secs))
        .redirect(sjd_redirect_policy())
        .build()
        .map_err(|error| ServiceError::new(format!("无法初始化网络客户端：{error}")))
}

fn append_limited_body_chunk(
    body: &mut Vec<u8>,
    chunk: &[u8],
    max_bytes: usize,
    response_name: &str,
) -> ServiceResult<()> {
    if chunk.len() > max_bytes.saturating_sub(body.len()) {
        return Err(ServiceError::new(format!("{response_name}响应过大。")));
    }
    body.extend_from_slice(chunk);
    Ok(())
}

fn parse_limited_json_bytes(
    body: &[u8],
    max_bytes: usize,
    response_name: &str,
) -> ServiceResult<Value> {
    if body.len() > max_bytes {
        return Err(ServiceError::new(format!("{response_name}响应过大。")));
    }
    serde_json::from_slice(body)
        .map_err(|error| ServiceError::new(format!("{response_name}返回了无法识别的数据：{error}")))
}

pub(crate) async fn read_sjd_json_response(
    mut response: reqwest::Response,
    max_bytes: usize,
    response_name: &str,
) -> ServiceResult<Value> {
    let status = response.status().as_u16();
    if status == 401 {
        return Err(ServiceError::expired());
    }
    let mut body = Vec::new();
    while let Some(chunk) = response
        .chunk()
        .await
        .map_err(|error| ServiceError::new(format!("无法读取{response_name}响应：{error}")))?
    {
        append_limited_body_chunk(&mut body, &chunk, max_bytes, response_name)?;
    }
    parse_sjd_response_bytes(status, &body, max_bytes, response_name)
}

fn parse_sjd_response_bytes(
    status: u16,
    body: &[u8],
    max_bytes: usize,
    response_name: &str,
) -> ServiceResult<Value> {
    if status == 401 {
        return Err(ServiceError::expired());
    }
    let payload = parse_limited_json_bytes(body, max_bytes, response_name)?;
    let code = payload
        .get("code")
        .and_then(|value| value.as_i64().or_else(|| value.as_str()?.parse().ok()));
    // Verified SJD contract: an invalid token can return HTTP 500 with JSON
    // {"code":"401","message":"非法访问：/currentTerm"}. This exception is
    // specific to SJD; other HTTP failures and message-only hints never relogin.
    if ((200..300).contains(&status) || status == 500) && code == Some(401) {
        return Err(ServiceError::expired());
    }
    if !(200..300).contains(&status) {
        return Err(ServiceError::new(format!(
            "{response_name}获取失败，HTTP {status}。"
        )));
    }
    Ok(payload)
}

pub fn login_empty_classroom<'a>(
    account: &'a str,
    password: &'a str,
) -> impl std::future::Future<Output = ServiceResult<String>> + 'a {
    with_sjd_session(
        account,
        password,
        |token| async move { Ok(token.to_string()) },
    )
}

async fn login_uncached(account: &str, password: &str) -> ServiceResult<(String, Duration)> {
    let client = sjd_http_client(20)?;
    let response = client
        .post(EMPTY_CLASSROOM_LOGIN_URL)
        .headers(sjd_headers(None, SJD_LOGIN_PAGE_URL))
        .form(&[("userNo", account), ("pwd", password)])
        .send()
        .await
        .map_err(|_| {
            ServiceError::new("无法连接空教室服务，请确认网络能访问 jwglweixin.bupt.edu.cn。")
        })?;

    if response.status().as_u16() >= 400 {
        return Err(ServiceError::new(format!(
            "空教室服务登录失败，HTTP {}。",
            response.status().as_u16()
        )));
    }

    let payload =
        read_sjd_json_response(response, MAX_SJD_LOGIN_RESPONSE_BYTES, "空教室服务").await?;
    if !code_is_success(&payload) {
        let message = payload
            .get("Msg")
            .or_else(|| payload.get("msg"))
            .and_then(Value::as_str)
            .unwrap_or("空教室服务登录失败。");
        return Err(ServiceError::with_status(message, 401));
    }

    let token = payload
        .get("data")
        .and_then(|data| data.get("token"))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .trim()
        .to_string();
    if token.is_empty() {
        return Err(ServiceError::new("空教室服务登录成功但没有返回 token。"));
    }
    let data = payload.get("data").unwrap_or(&payload);
    let expiry = data
        .get("expires_in")
        .or_else(|| data.get("expiresIn"))
        .and_then(|v| v.as_u64().or_else(|| v.as_str()?.parse().ok()));
    let ttl = token_ttl(&token, expiry);
    Ok((token, ttl))
}

fn code_is_success(payload: &Value) -> bool {
    payload
        .get("code")
        .and_then(Value::as_i64)
        .map(|code| code == 1)
        .unwrap_or(false)
        || payload.get("code").and_then(Value::as_str) == Some("1")
}

fn value_string(value: Option<&Value>) -> String {
    value
        .and_then(|item| {
            item.as_str()
                .map(ToOwned::to_owned)
                .or_else(|| item.as_i64().map(|number| number.to_string()))
                .or_else(|| item.as_u64().map(|number| number.to_string()))
        })
        .unwrap_or_default()
}

fn normalize_building_name(name: &str) -> String {
    let normalized_separator = name.trim().replace(['－', '—', '–'], "-");
    let clean = ["校本部-", "西土城-", "沙河-"]
        .iter()
        .find_map(|prefix| normalized_separator.strip_prefix(prefix))
        .unwrap_or(&normalized_separator)
        .trim();

    let compact = clean.replace([' ', '　'], "");

    match compact.as_str() {
        "1" | "教一楼" => "教1".to_string(),
        "2" | "教二楼" => "教2".to_string(),
        "3" | "教三楼" => "教3".to_string(),
        "4" | "教四楼" => "教4".to_string(),
        "未来学习大楼" => "主楼".to_string(),
        "N"
        | "N楼"
        | "N座"
        | "北楼"
        | "综合教学楼N"
        | "综合教学楼N楼"
        | "综合教学楼N座"
        | "综合楼N"
        | "综合楼N楼"
        | "综合N" => "综合教学楼N".to_string(),
        "S"
        | "S楼"
        | "S座"
        | "南楼"
        | "综合教学楼S"
        | "综合教学楼S楼"
        | "综合教学楼S座"
        | "综合楼S"
        | "综合楼S楼"
        | "综合S" => "综合教学楼S".to_string(),
        "教学实验综合楼N"
        | "教学实验综合楼N楼"
        | "教学实验综合楼N座"
        | "教学实验综合楼北"
        | "教学实验综合楼北楼"
        | "教学实验综合楼-N"
        | "教学实验综合楼-N楼"
        | "教学实验综合楼(综教)N"
        | "教学实验综合楼（综教）N"
        | "教学实验综合楼N(综教)"
        | "教学实验综合楼N（综教）"
        | "综教N"
        | "综教N楼"
        | "综教N座"
        | "综教北"
        | "综教北楼"
        | "综教-N"
        | "综教-N楼" => "教学实验综合楼N".to_string(),
        "教学实验综合楼S"
        | "教学实验综合楼S楼"
        | "教学实验综合楼S座"
        | "教学实验综合楼南"
        | "教学实验综合楼南楼"
        | "教学实验综合楼-S"
        | "教学实验综合楼-S楼"
        | "教学实验综合楼(综教)S"
        | "教学实验综合楼（综教）S"
        | "教学实验综合楼S(综教)"
        | "教学实验综合楼S（综教）"
        | "综教S"
        | "综教S楼"
        | "综教S座"
        | "综教南"
        | "综教南楼"
        | "综教-S"
        | "综教-S楼" => "教学实验综合楼S".to_string(),
        "智慧楼" | "智慧教室楼" | "智慧教室" => "智慧教学楼".to_string(),
        _ if clean.is_empty() => "未知教学楼".to_string(),
        _ => clean.to_string(),
    }
}

fn original_building_name(name: &str) -> bool {
    matches!(
        name,
        "教1"
            | "教2"
            | "教3"
            | "教4"
            | "主楼"
            | "综合教学楼N"
            | "综合教学楼S"
            | "教学实验综合楼N"
            | "教学实验综合楼S"
            | "智慧教学楼"
    )
}

fn infer_teaching_experiment_side(building: String, room_name: String) -> (String, String) {
    if building != "教学实验综合楼" {
        return (building, room_name);
    }

    let clean_room = room_name
        .trim()
        .replace(['－', '—', '–'], "-")
        .replace([' ', '　'], "");
    let Some(side) = clean_room.chars().next() else {
        return (building, room_name);
    };
    let rest = clean_room[side.len_utf8()..].trim_start_matches('-');
    if rest.is_empty()
        || !rest
            .chars()
            .next()
            .is_some_and(|value| value.is_ascii_digit())
    {
        return (building, room_name);
    }

    match side {
        'N' | 'n' | '北' => ("教学实验综合楼N".to_string(), rest.to_string()),
        'S' | 's' | '南' => ("教学实验综合楼S".to_string(), rest.to_string()),
        _ => (building, room_name),
    }
}

fn extract_room_name(value: &str, building: &str) -> Option<String> {
    static ROOM_NUMBER: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"\d{3}(?:-\d{3})?").expect("valid regex"));
    let mut clean = value.trim().replace(['－', '—', '–'], "-");
    if clean.is_empty() {
        return None;
    }

    if let Some(building_number) = building.strip_prefix('教') {
        if let Some(rest) = clean.strip_prefix(&format!("{building_number}-")) {
            clean = rest.trim().to_string();
        } else if let Some(rest) = clean.strip_prefix(&format!("教{building_number}-")) {
            clean = rest.trim().to_string();
        }
    }

    ROOM_NUMBER
        .find(&clean)
        .map(|item| item.as_str().to_string())
}

fn node_name_to_slot(value: &str) -> Option<usize> {
    static NODE_NUMBER: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"\d+").expect("valid regex"));
    let node = NODE_NUMBER
        .find(value.trim())?
        .as_str()
        .parse::<usize>()
        .ok()?;
    (1..=14).contains(&node).then(|| node - 1)
}

fn parse_available_classrooms(items: &[Value], room_map: &mut HashMap<String, RoomAccumulator>) {
    for item in items {
        let Some(slot) = node_name_to_slot(&value_string(
            item.get("NODENAME")
                .or_else(|| item.get("nodeName"))
                .or_else(|| item.get("nodename")),
        )) else {
            continue;
        };
        let classrooms = value_string(
            item.get("CLASSROOMS")
                .or_else(|| item.get("classrooms"))
                .or_else(|| item.get("Classrooms")),
        );

        for classroom in classrooms
            .split(',')
            .map(str::trim)
            .filter(|value| !value.is_empty())
        {
            let Some((building_name, room_name, size)) = parse_classroom(classroom) else {
                continue;
            };
            let (building, room_name) =
                infer_teaching_experiment_side(normalize_building_name(&building_name), room_name);
            if !original_building_name(&building) {
                continue;
            }
            let Some(room) = extract_room_name(&room_name, &building) else {
                continue;
            };
            let key = format!("{building}-{room}");
            let entry = room_map
                .entry(key.clone())
                .or_insert_with(|| RoomAccumulator {
                    id: key.clone(),
                    building: building.clone(),
                    room: room.clone(),
                    name: key.clone(),
                    size,
                    available_slots: Vec::new(),
                });
            if entry.size.is_none() && size.is_some() {
                entry.size = size;
            }
            if !entry.available_slots.contains(&slot) {
                entry.available_slots.push(slot);
            }
        }
    }
}

async fn fetch_realtime_classrooms(
    client: &reqwest::Client,
    token: &str,
    campus_id: &str,
) -> ServiceResult<Vec<Value>> {
    let response = client
        .get(EMPTY_CLASSROOM_TODAY_URL)
        .query(&[("campusId", campus_id.to_string())])
        .headers(sjd_headers(Some(token), SJD_REST_CLASSROOM_PAGE_URL))
        .send()
        .await
        .map_err(|_| ServiceError::new("实时教室数据获取失败，请稍后重试。"))?;

    let payload =
        read_sjd_json_response(response, MAX_SJD_DATA_RESPONSE_BYTES, "实时教室服务").await?;
    if !code_is_success(&payload) {
        let message = payload
            .get("Msg")
            .or_else(|| payload.get("msg"))
            .and_then(Value::as_str)
            .map(ToOwned::to_owned)
            .unwrap_or_else(|| "实时教室数据获取失败。".to_string());
        return Err(ServiceError::new(message));
    }

    payload
        .get("data")
        .and_then(Value::as_array)
        .filter(|items| !items.is_empty() && items.iter().all(Value::is_object))
        .cloned()
        .ok_or_else(|| ServiceError::new("实时教室数据格式不正确。"))
}

fn service_date_from_payload(payload: &ClassroomsRequest) -> ServiceResult<NaiveDate> {
    let service_date = match payload
        .target_date
        .as_deref()
        .filter(|value| !value.trim().is_empty())
    {
        Some(target_date) => NaiveDate::parse_from_str(target_date.trim(), "%Y-%m-%d")
            .map_err(|_| ServiceError::with_status("查询日期格式不正确。", 400))?,
        None => today_in_app_tz(),
    };

    if service_date != today_in_app_tz() {
        return Err(ServiceError::with_status(
            "空教室实时接口仅支持当天查询。",
            400,
        ));
    }

    Ok(service_date)
}

fn classrooms_response_from_items(
    campus_id: &str,
    service_date: NaiveDate,
    fetched_at: &str,
    available_classrooms: &[Value],
) -> ClassroomsResponse {
    let mut room_map = HashMap::new();
    parse_available_classrooms(available_classrooms, &mut room_map);

    let mut rooms: Vec<ClassroomStatus> = room_map
        .into_values()
        .map(|mut item| {
            item.available_slots.sort_unstable();
            item.available_slots.dedup();
            ClassroomStatus {
                id: item.id,
                building: item.building,
                room: item.room,
                name: item.name,
                size: item.size,
                r#type: String::new(),
                available_slots: item.available_slots,
                source: "sjd".to_string(),
            }
        })
        .collect();
    rooms.sort_by(|left, right| {
        (left.building.as_str(), left.room.as_str())
            .cmp(&(right.building.as_str(), right.room.as_str()))
    });

    ClassroomsResponse {
        campus_id: campus_id.to_string(),
        campus_name: campus_name(campus_id),
        target_date: service_date.to_string(),
        fetched_at: fetched_at.to_string(),
        realtime: true,
        provider: "sjd".to_string(),
        rooms,
    }
}

pub fn fetch_all_classrooms(
    payload: &ClassroomsRequest,
) -> impl std::future::Future<Output = ServiceResult<ClassroomsCacheResponse>> + '_ {
    fetch_all_classrooms_at(session_epoch(), payload)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClassroomOrigin {
    University,
    PublicSite,
}

pub async fn fetch_all_classrooms_at(
    epoch: SessionEpoch,
    payload: &ClassroomsRequest,
) -> ServiceResult<ClassroomsCacheResponse> {
    fetch_all_classrooms_with_origin_at(epoch, payload)
        .await
        .map(|(snapshot, _)| snapshot)
}

pub async fn fetch_all_classrooms_with_origin_at(
    epoch: SessionEpoch,
    payload: &ClassroomsRequest,
) -> ServiceResult<(ClassroomsCacheResponse, ClassroomOrigin)> {
    let date = service_date_from_payload(payload)?;
    let campus = requested_campus(payload.campus_id.as_deref())?;
    let credentials = payload
        .account
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .zip(payload.password.as_deref().filter(|s| !s.is_empty()));
    route_classrooms(
        credentials,
        || session_epoch() == epoch && today_in_app_tz() == date,
        |(user, secret)| {
            with_sjd_session_at(epoch, user, secret, |token| {
                fetch_school_classrooms(date, campus, token)
            })
        },
        || shared_public_classrooms(date, epoch),
    )
    .await
}

async fn route_classrooms<'a, S, P>(
    credentials: Option<(&'a str, &'a str)>,
    is_current: impl Fn() -> bool,
    school: impl FnOnce((&'a str, &'a str)) -> S,
    public: impl FnOnce() -> P,
) -> ServiceResult<(ClassroomsCacheResponse, ClassroomOrigin)>
where
    S: std::future::Future<Output = ServiceResult<ClassroomsCacheResponse>>,
    P: std::future::Future<Output = ServiceResult<ClassroomsCacheResponse>>,
{
    let check = || {
        if is_current() {
            Ok(())
        } else {
            Err(ServiceError::new("账号或日期已变化，请重新查询。"))
        }
    };
    check()?;
    if let Some(pair) = credentials {
        let result = school(pair).await;
        check()?;
        if let Ok(snapshot) = result {
            return Ok((snapshot, ClassroomOrigin::University));
        }
    }
    // The fallback has no credential argument and uses the separate public client.
    let snapshot = public().await;
    check()?;
    snapshot.map(|value| (value, ClassroomOrigin::PublicSite))
}

const PUBLIC_CLASSROOM_URL: &str = "https://where-to-study.cn/api/classrooms";

// The public URL returns both campuses. Keep only a weak reference to unfinished
// work, so a retry after success, failure or cancellation is always a new GET.
type PublicResult = tokio::sync::OnceCell<ServiceResult<ClassroomsCacheResponse>>;

struct PublicLookup {
    day: NaiveDate,
    epoch: SessionEpoch,
    work: std::sync::Weak<PublicResult>,
}

static PUBLIC_LOOKUP: std::sync::Mutex<Option<PublicLookup>> = std::sync::Mutex::new(None);

impl PublicLookup {
    fn join(
        active: &mut Option<Self>,
        day: NaiveDate,
        epoch: SessionEpoch,
    ) -> std::sync::Arc<PublicResult> {
        if let Some(work) = active
            .as_ref()
            .filter(|job| job.day == day && job.epoch == epoch)
            .and_then(|job| job.work.upgrade())
            .filter(|work| !work.initialized())
        {
            return work;
        }
        let work = std::sync::Arc::new(PublicResult::new());
        *active = Some(Self {
            day,
            epoch,
            work: std::sync::Arc::downgrade(&work),
        });
        work
    }
}

async fn shared_public_classrooms(
    date: NaiveDate,
    epoch: SessionEpoch,
) -> ServiceResult<ClassroomsCacheResponse> {
    let work = PublicLookup::join(
        &mut PUBLIC_LOOKUP
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner),
        date,
        epoch,
    );
    work.get_or_init(|| fetch_public_classrooms(date))
        .await
        .clone()
}

async fn fetch_public_classrooms(date: NaiveDate) -> ServiceResult<ClassroomsCacheResponse> {
    let payload = crate::campus_info::fetch_json::<Value>(
        PUBLIC_CLASSROOM_URL,
        &[],
        2 * 1024 * 1024,
        "当天空教室",
    )
    .await
    .map_err(ServiceError::new)?;
    parse_public_classrooms(payload, date, chrono::Utc::now())
}

fn parse_public_classrooms(
    raw: Value,
    date: NaiveDate,
    now: chrono::DateTime<chrono::Utc>,
) -> ServiceResult<ClassroomsCacheResponse> {
    use crate::config::SLOT_TIMES;
    use chrono::{DateTime, SecondsFormat};
    use chrono_tz::Asia::Shanghai;
    use std::collections::HashSet;

    let invalid = || ServiceError::new("当天空教室数据与校区、日期或节次不一致。");
    let day = date.to_string();
    let timestamp = |raw: &Value| {
        let time = DateTime::parse_from_rfc3339(raw.get("fetched_at")?.as_str()?).ok()?;
        let local = time.with_timezone(&Shanghai);
        (raw.get("target_date")?.as_str()? == day
            && raw.get("provider")?.as_str()? == "sjd"
            && raw.get("realtime")?.as_bool()?
            && local.date_naive() == date
            && time <= now)
            .then_some(local)
    };
    if raw.get("cache_version").and_then(Value::as_u64) != Some(CLASSROOMS_CACHE_VERSION.into()) {
        return Err(invalid());
    }
    let observed_at = timestamp(&raw).ok_or_else(invalid)?;
    let fetched_at = observed_at.to_rfc3339_opts(SecondsFormat::Secs, false);
    let rows = raw
        .get("campuses")
        .and_then(Value::as_array)
        .filter(|v| v.len() == CAMPUSES.len())
        .ok_or_else(invalid)?;
    let mut campuses = Vec::with_capacity(CAMPUSES.len());
    let valid_text = |text: &str| {
        !text.trim().is_empty() && text.len() <= 1024 && !text.chars().any(char::is_control)
    };
    for campus in CAMPUSES {
        let row = rows
            .iter()
            .find(|v| v.get("campus_id").and_then(Value::as_str) == Some(campus.id))
            .ok_or_else(invalid)?;
        let time = timestamp(row).ok_or_else(invalid)?;
        if row.get("campus_name").and_then(Value::as_str) != Some(campus.name)
            || time != observed_at
        {
            return Err(invalid());
        }
        let mut observed = [false; SLOT_TIMES.len()];
        for index in row
            .get("observed_slots")
            .and_then(Value::as_array)
            .filter(|slots| !slots.is_empty() && slots.len() <= SLOT_TIMES.len())
            .ok_or_else(invalid)?
        {
            let slot = index
                .as_u64()
                .and_then(|n| usize::try_from(n).ok())
                .ok_or_else(invalid)?;
            let flag = observed.get_mut(slot).ok_or_else(invalid)?;
            if *flag {
                return Err(invalid());
            }
            *flag = true;
        }
        let values = row
            .get("rooms")
            .and_then(Value::as_array)
            .filter(|rooms| !rooms.is_empty() && rooms.len() <= 1000)
            .ok_or_else(invalid)?;
        let mut ids = HashSet::new();
        let mut rooms = Vec::with_capacity(values.len());
        for value in values {
            if value.get("source").and_then(Value::as_str) != Some("sjd")
                || !value.get("available_slots").is_some_and(Value::is_array)
            {
                return Err(invalid());
            }
            let mut room: ClassroomStatus =
                serde_json::from_value(value.clone()).map_err(|_| invalid())?;
            let slots = &mut room.available_slots;
            if ![&room.id, &room.building, &room.room, &room.name]
                .iter()
                .all(|s| valid_text(s))
                || !ids.insert(room.id.clone())
                || slots.is_empty()
                || slots.len() > SLOT_TIMES.len()
                || slots.iter().any(|&s| observed.get(s) != Some(&true))
            {
                return Err(invalid());
            }
            slots.sort_unstable();
            if slots.windows(2).any(|pair| pair[0] == pair[1]) {
                return Err(invalid());
            }
            room.r#type.clear();
            rooms.push(room);
        }
        campuses.push(ClassroomsResponse {
            campus_id: campus.id.into(),
            campus_name: campus.name.into(),
            target_date: day.clone(),
            fetched_at: fetched_at.clone(),
            realtime: true,
            provider: "sjd".into(),
            rooms,
        });
    }
    Ok(ClassroomsCacheResponse {
        cache_version: CLASSROOMS_CACHE_VERSION,
        target_date: day,
        fetched_at,
        realtime: true,
        provider: "sjd".into(),
        campuses,
    })
}

fn checked_school_campus(
    campus_id: &str,
    date: NaiveDate,
    fetched_at: &str,
    items: &[Value],
) -> ServiceResult<ClassroomsResponse> {
    let invalid = || ServiceError::new("实时教室数据格式不正确。");
    let mut empty_slots = [false; crate::config::SLOT_TIMES.len()];
    let mut has_labels = false;
    for item in items {
        let node = item
            .get("NODENAME")
            .or_else(|| item.get("nodeName"))
            .or_else(|| item.get("nodename"));
        let Some(slot) = node_name_to_slot(&value_string(node)) else {
            continue;
        };
        let labels = item
            .get("CLASSROOMS")
            .or_else(|| item.get("classrooms"))
            .or_else(|| item.get("Classrooms"))
            .and_then(Value::as_str)
            .ok_or_else(invalid)?;
        if labels.trim().is_empty() {
            empty_slots[slot] = true;
        } else {
            has_labels = true;
        }
    }
    let response = classrooms_response_from_items(campus_id, date, fetched_at, items);
    if response.rooms.is_empty() && (has_labels || empty_slots.contains(&false)) {
        return Err(invalid());
    }
    Ok(response)
}

/// A missing selector is reserved for callers that need both campuses (daily job).
/// Reject invalid IDs before login or falling back to the public service.
fn requested_campus(id: Option<&str>) -> ServiceResult<Option<&'static str>> {
    id.map(|value| {
        let id = value.trim();
        CAMPUSES
            .iter()
            .find(|c| c.id == id)
            .map(|c| c.id)
            .ok_or_else(|| ServiceError::new("请选择西土城（01）或沙河（04）校区。"))
    })
    .transpose()
}

/// Callers must isolate records by account and reject requests from an expired
/// day before publishing. A late public response can include an older copy of
/// the other campus, so compare the per-campus instants, not the envelope.
pub fn merge_classroom_snapshots(
    existing: Option<&ClassroomsCacheResponse>,
    mut fetched: ClassroomsCacheResponse,
) -> ClassroomsCacheResponse {
    let previous = existing.filter(|old| {
        old.target_date == fetched.target_date
            && old.cache_version == fetched.cache_version
            && old.realtime == fetched.realtime
            && old.provider == fetched.provider
    });
    let day = &fetched.target_date;
    let mut incoming = std::mem::take(&mut fetched.campuses);
    let mut latest = None;
    for campus in CAMPUSES {
        let belongs =
            |row: &ClassroomsResponse| row.campus_id == campus.id && row.target_date == *day;
        let old = previous.and_then(|cache| cache.campuses.iter().find(|row| belongs(row)));
        let next = incoming
            .iter()
            .position(belongs)
            .map(|index| incoming.swap_remove(index));
        let time =
            |row: &ClassroomsResponse| chrono::DateTime::parse_from_rfc3339(&row.fetched_at).ok();
        let chosen = match (old, next) {
            (Some(old), Some(next)) if time(old) > time(&next) => old.clone(),
            (_, Some(next)) => next,
            (Some(old), None) => old.clone(),
            (None, None) => continue,
        };
        if let Some(observed) = time(&chosen) {
            if latest.is_none_or(|value| observed > value) {
                latest = Some(observed);
                fetched.fetched_at.clone_from(&chosen.fetched_at);
            }
        }
        fetched.campuses.push(chosen);
    }
    fetched
}

async fn fetch_school_classrooms(
    date: NaiveDate,
    campus: Option<&'static str>,
    token: Zeroizing<String>,
) -> ServiceResult<ClassroomsCacheResponse> {
    let client = sjd_http_client(30)?;
    query_school_campuses(date, campus, |id| {
        fetch_realtime_classrooms(&client, &token, id)
    })
    .await
}

async fn query_school_campuses<F, Fut>(
    date: NaiveDate,
    campus: Option<&'static str>,
    mut fetch: F,
) -> ServiceResult<ClassroomsCacheResponse>
where
    F: FnMut(&'static str) -> Fut,
    Fut: std::future::Future<Output = ServiceResult<Vec<Value>>>,
{
    let mut campuses = Vec::new();
    for target in CAMPUSES {
        if campus.is_some_and(|id| id != target.id) {
            continue;
        }
        if today_in_app_tz() != date {
            return Err(ServiceError::new("日期已变化，请重新查询。"));
        }
        let items = fetch(target.id).await?;
        let observed = now_in_app_tz();
        if today_in_app_tz() != date {
            return Err(ServiceError::new("日期已变化，请重新查询。"));
        }
        campuses.push(checked_school_campus(target.id, date, &observed, &items)?);
    }
    let fetched_at = campuses
        .last()
        .ok_or_else(|| ServiceError::new("校区不正确。"))?
        .fetched_at
        .clone();
    Ok(ClassroomsCacheResponse {
        cache_version: CLASSROOMS_CACHE_VERSION,
        target_date: date.to_string(),
        fetched_at,
        realtime: true,
        provider: "sjd".to_string(),
        campuses,
    })
}

#[cfg(test)]
mod tests {
    fn temporary_password() -> String {
        let mut bytes = [0_u8; 16];
        getrandom::fill(&mut bytes).expect("generate random test password");
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }
    use super::*;

    #[tokio::test]
    async fn single_campus_uses_one_request_and_does_not_depend_on_other_campus() {
        use std::cell::RefCell;
        let day = today_in_app_tz();
        for (id, expected) in [
            (Some("01"), vec!["01"]),
            (Some("04"), vec!["04"]),
            (None, vec!["01", "04"]),
        ] {
            let calls = RefCell::new(Vec::new());
            let snapshot = query_school_campuses(day, requested_campus(id).unwrap(), |campus| {
                calls.borrow_mut().push(campus);
                let json = match campus {
                    "01" => {
                        include_str!("../../contracts/v1/fixtures/sjd-classrooms-xitucheng.json")
                    }
                    "04" => include_str!("../../contracts/v1/fixtures/sjd-classrooms-shahe.json"),
                    _ => panic!("unrecognized campus"),
                };
                let mut data: Value = serde_json::from_str(json).unwrap();
                let items = serde_json::from_value(data["data"].take()).unwrap();
                std::future::ready(Ok(items))
            })
            .await
            .unwrap();
            assert_eq!(*calls.borrow(), expected);
            assert_eq!(
                snapshot
                    .campuses
                    .iter()
                    .map(|row| row.campus_id.as_str())
                    .collect::<Vec<_>>(),
                expected
            );
            assert!(snapshot
                .campuses
                .iter()
                .all(|c| !c.rooms.is_empty() && c.target_date == day.to_string()));
        }
    }

    #[tokio::test]
    async fn invalid_campus_and_stale_day_cannot_start_a_lookup() {
        for id in ["", "*", "99", "01,04"] {
            assert!(requested_campus(Some(id)).is_err());
        }
        let yesterday = today_in_app_tz().pred_opt().unwrap();
        let mut called = false;
        let result = query_school_campuses(yesterday, Some("01"), |_| {
            called = true;
            std::future::ready(Ok(Vec::new()))
        })
        .await;
        assert!(result.is_err());
        assert!(!called);
    }

    #[test]
    fn per_campus_merge_resists_late_results_and_does_not_mix_days() {
        let mut snapshot: ClassroomsCacheResponse =
            serde_json::from_str(include_str!("../../contracts/v1/fixtures/classrooms.json"))
                .unwrap();
        let mut west = snapshot.clone();
        west.campuses.remove(0);
        west.campuses[0].fetched_at = "2026-08-03T08:30:00+08:00".into();
        west.campuses[0].rooms.clear();
        // A late dual-campus public reply has an older 04 and newer 01.
        snapshot.campuses[0].fetched_at = "2026-08-03T09:00:00+08:00".into();
        snapshot.campuses[1].fetched_at = "2026-08-03T00:29:59Z".into();
        let merged = merge_classroom_snapshots(Some(&west), snapshot.clone());
        assert_eq!(merged.campuses.len(), 2);
        assert_eq!(merged.campuses[0].campus_id, "01");
        assert_eq!(merged.fetched_at, snapshot.campuses[0].fetched_at);
        assert_eq!(merged.campuses[1].fetched_at, west.campuses[0].fetched_at);
        assert!(merged.campuses[1].rooms.is_empty());
        snapshot.campuses[1]
            .fetched_at
            .clone_from(&west.campuses[0].fetched_at);
        let tied = merge_classroom_snapshots(Some(&west), snapshot);
        assert!(!tied.campuses[1].rooms.is_empty());
        west.target_date = "2026-08-04".into();
        west.campuses[0].target_date.clone_from(&west.target_date);
        west.campuses[0].fetched_at = "2026-08-04T00:00:01+08:00".into();
        let tomorrow = merge_classroom_snapshots(Some(&merged), west);
        assert_eq!(tomorrow.campuses.len(), 1);
        assert_eq!(tomorrow.campuses[0].campus_id, "04");
    }

    #[test]
    fn broken_school_rows_fall_back_but_explicit_empty_schedule_succeeds() {
        let date = today_in_app_tz();
        let empty: Vec<Value> = (1..=14)
            .map(|n| serde_json::json!({"NODENAME":n, "CLASSROOMS":""}))
            .collect();
        let read = |items: &[Value]| checked_school_campus("01", date, &now_in_app_tz(), items);
        assert!(read(&empty).unwrap().rooms.is_empty());
        assert!(read(&empty[..12]).is_err());
        assert!(read(&[serde_json::json!({"NODENAME":"1"})]).is_err());
        assert!(read(&[serde_json::json!({"NODENAME":"1","CLASSROOMS":"invalid"})]).is_err());
    }

    #[tokio::test]
    async fn public_requests_only_share_unfinished_work_on_the_same_day_and_epoch() {
        use std::sync::Arc;
        let day = today_in_app_tz();
        let sessions = SessionCache::<String>::new();
        let mut active = None;
        let first = PublicLookup::join(&mut active, day, sessions.epoch());
        let second = PublicLookup::join(&mut active, day, sessions.epoch());
        assert!(Arc::ptr_eq(&first, &second));
        let _ = first
            .get_or_init(|| async { Err(ServiceError::new("offline")) })
            .await;
        let retry = PublicLookup::join(&mut active, day, sessions.epoch());
        assert!(!Arc::ptr_eq(&first, &retry));
        sessions.clear();
        let reset = PublicLookup::join(&mut active, day, sessions.epoch());
        assert!(!Arc::ptr_eq(&retry, &reset));
        let tomorrow = PublicLookup::join(&mut active, day.succ_opt().unwrap(), sessions.epoch());
        assert!(!Arc::ptr_eq(&reset, &tomorrow));
        drop(tomorrow);
        assert!(active.unwrap().work.upgrade().is_none());
    }

    fn public_fixture() -> Value {
        let mut value: Value =
            serde_json::from_str(include_str!("../../contracts/v1/fixtures/classrooms.json"))
                .unwrap();
        let measured = "2026-08-02T17:00:33.913Z";
        value["fetched_at"] = measured.into();
        for campus in value["campuses"].as_array_mut().unwrap() {
            campus["fetched_at"] = measured.into();
            campus["observed_slots"] = serde_json::json!((0..14).collect::<Vec<_>>());
            for room in campus["rooms"].as_array_mut().unwrap() {
                room.as_object_mut().unwrap().remove("type");
            }
        }
        value
    }

    #[test]
    fn public_classrooms_validate_each_campus_and_preserve_observation_time() {
        let day = NaiveDate::from_ymd_opt(2026, 8, 3).unwrap();
        let now = "2026-08-03T01:30:00Z".parse().unwrap();
        let mut payload = public_fixture();
        payload["campuses"].as_array_mut().unwrap().reverse();
        let parsed = parse_public_classrooms(payload.clone(), day, now).unwrap();
        assert_eq!(parsed.fetched_at, "2026-08-03T01:00:33+08:00");
        assert_eq!(parsed.campuses[0].campus_id, "01");
        assert!(parsed
            .campuses
            .iter()
            .all(|c| c.fetched_at == parsed.fetched_at
                && c.rooms.iter().all(|room| room.r#type.is_empty())));
        for (path, invalid) in [
            ("/target_date", serde_json::json!("2026-08-02")),
            ("/fetched_at", serde_json::json!("2026-08-02T15:59:00Z")),
            ("/fetched_at", serde_json::json!("2026-08-03T15:00:00Z")),
            ("/provider", serde_json::json!("forecast")),
            ("/campuses/0/campus_id", serde_json::json!("01")),
            ("/campuses/1/rooms", serde_json::json!([])),
            ("/campuses/1/observed_slots", serde_json::json!([0, 1])),
            ("/campuses/1/observed_slots", serde_json::json!([0, 0, 14])),
            (
                "/campuses/1/rooms/0/available_slots",
                serde_json::json!([14]),
            ),
            (
                "/campuses/1/rooms/0/available_slots",
                serde_json::json!([1, 1]),
            ),
        ] {
            let mut copy = payload.clone();
            *copy.pointer_mut(path).unwrap() = invalid;
            assert!(parse_public_classrooms(copy, day, now).is_err(), "{path}");
        }
    }

    #[tokio::test]
    async fn classroom_routes_are_exclusive_and_fallback_does_not_receive_the_school_error() {
        use std::cell::RefCell;
        let password = temporary_password();
        for (signed_in, fail_school, fail_public, expected) in [
            (false, false, false, vec!["public"]),
            (true, false, false, vec!["school"]),
            (true, true, false, vec!["school", "public"]),
            (true, true, true, vec!["school", "public"]),
        ] {
            let calls = RefCell::new(Vec::new());
            let snapshot = || serde_json::from_value(public_fixture()).unwrap();
            let pair = ("fixture", password.as_str());
            let routed = route_classrooms(
                signed_in.then_some(pair),
                || true,
                |received| {
                    assert_eq!(received, pair);
                    calls.borrow_mut().push("school");
                    std::future::ready(if fail_school {
                        Err(ServiceError::new("private login error"))
                    } else {
                        Ok(snapshot())
                    })
                },
                || async {
                    calls.borrow_mut().push("public");
                    if fail_public {
                        Err(ServiceError::new("public error"))
                    } else {
                        Ok(snapshot())
                    }
                },
            )
            .await;
            assert_eq!(*calls.borrow(), expected);
            if fail_public {
                assert_eq!(routed.unwrap_err().message, "public error");
            } else {
                assert_eq!(
                    routed.unwrap().1,
                    if signed_in && !fail_school {
                        ClassroomOrigin::University
                    } else {
                        ClassroomOrigin::PublicSite
                    }
                );
            }
        }
    }

    #[tokio::test]
    async fn revoked_requests_neither_fall_back_nor_publish_a_late_public_snapshot() {
        use std::cell::Cell;
        let active = Cell::new(true);
        let password = temporary_password();
        let old = route_classrooms(
            Some(("fixture", &password)),
            || active.get(),
            |_| async {
                active.set(false);
                Err(ServiceError::expired())
            },
            || async { panic!("must not start fallback for a revoked request") },
        )
        .await;
        assert!(old.is_err());
        active.set(true);
        let late = route_classrooms(
            None,
            || active.get(),
            |_| async { panic!("guest must not log in") },
            || async {
                active.set(false);
                Ok(serde_json::from_value(public_fixture()).unwrap())
            },
        )
        .await;
        assert!(late.is_err());
    }

    #[test]
    fn sjd_http_500_expiry_requires_explicit_401_body_code() {
        // Sanitized response from a request carrying a deliberately invalid
        // token; contains no saved credentials or student information.
        for body in [
            r#"{"code":"401","message":"非法访问：/currentTerm"}"#,
            r#"{"code":401,"message":"非法访问：/currentTerm"}"#,
        ] {
            for status in [200, 500] {
                assert!(
                    parse_sjd_response_bytes(status, body.as_bytes(), 4096, "教务查询")
                        .unwrap_err()
                        .authentication_expired
                );
            }
            for status in [403, 423, 503] {
                assert!(
                    !parse_sjd_response_bytes(status, body.as_bytes(), 4096, "教务查询")
                        .unwrap_err()
                        .authentication_expired
                );
            }
        }
        for body in [
            r#"{"code":500,"message":"token expired"}"#,
            r#"{"code":403,"message":"请先登录"}"#,
            r#"{"code":423,"message":"token expired"}"#,
            r#"{"message":"token expired"}"#,
            "<html>login required</html>",
        ] {
            assert!(
                !parse_sjd_response_bytes(500, body.as_bytes(), 4096, "教务查询")
                    .unwrap_err()
                    .authentication_expired
            );
        }
        assert!(parse_sjd_response_bytes(
            200,
            br#"{"code":0,"message":"token expired"}"#,
            4096,
            "教务查询"
        )
        .is_ok());
        assert!(
            parse_sjd_response_bytes(401, b"", 4096, "教务查询")
                .unwrap_err()
                .authentication_expired
        );
    }

    #[tokio::test]
    async fn sjd_http_500_code_401_refreshes_once_but_generic_500_does_not() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let sessions = SessionCache::new();
        let password = temporary_password();
        let logins = AtomicUsize::new(0);
        let requests = AtomicUsize::new(0);
        let result = sessions
            .run(
                "synthetic",
                &password,
                || async {
                    logins.fetch_add(1, Ordering::SeqCst);
                    Ok(("synthetic-token", Duration::from_secs(60)))
                },
                |_| async {
                    let attempt = requests.fetch_add(1, Ordering::SeqCst);
                    if attempt == 0 {
                        parse_sjd_response_bytes(500, br#"{"code":"401"}"#, 4096, "教务查询")
                    } else {
                        parse_sjd_response_bytes(200, br#"{"code":1,"data":[]}"#, 4096, "教务查询")
                    }
                },
            )
            .await;
        assert!(result.is_ok());
        assert_eq!(logins.load(Ordering::SeqCst), 2);
        assert_eq!(requests.load(Ordering::SeqCst), 2);
        for status in [500, 503, 403, 423] {
            let result = sessions
                .run(
                    "synthetic",
                    &password,
                    || async { panic!("ordinary failures must reuse the existing token") },
                    |_| async {
                        parse_sjd_response_bytes(
                            status,
                            br#"{"message":"token expired"}"#,
                            4096,
                            "教务查询",
                        )
                    },
                )
                .await;
            assert!(!result.unwrap_err().authentication_expired);
        }
        let attempts = AtomicUsize::new(0);
        let result = sessions
            .run(
                "synthetic",
                &password,
                || async {
                    logins.fetch_add(1, Ordering::SeqCst);
                    Ok(("replacement-token", Duration::from_secs(60)))
                },
                |_| async {
                    attempts.fetch_add(1, Ordering::SeqCst);
                    parse_sjd_response_bytes(500, br#"{"code":"401"}"#, 4096, "教务查询")
                },
            )
            .await;
        assert!(result.unwrap_err().authentication_expired);
        assert_eq!(attempts.load(Ordering::SeqCst), 2);
        assert_eq!(logins.load(Ordering::SeqCst), 3);
    }

    #[test]
    fn sjd_redirects_allow_same_host_and_effective_https_port() {
        let origin = Url::parse(SJD_ORIGIN).unwrap();
        for target in [
            "https://jwglweixin.bupt.edu.cn/bjyddx/next",
            "https://jwglweixin.bupt.edu.cn:443/bjyddx/next",
        ] {
            assert!(validate_sjd_redirect_target(&origin, &Url::parse(target).unwrap(), 1).is_ok());
        }
    }

    #[test]
    fn sjd_redirects_reject_cross_origin_port_and_https_downgrade() {
        let origin = Url::parse(SJD_ORIGIN).unwrap();
        for target in [
            "https://example.com/bjyddx/next",
            "https://jwglweixin.bupt.edu.cn:8443/bjyddx/next",
            "https://user:password@jwglweixin.bupt.edu.cn/bjyddx/next",
            "http://jwglweixin.bupt.edu.cn/bjyddx/next",
        ] {
            assert!(
                validate_sjd_redirect_target(&origin, &Url::parse(target).unwrap(), 1).is_err()
            );
        }
        assert!(validate_sjd_redirect_target(
            &origin,
            &Url::parse("https://jwglweixin.bupt.edu.cn/bjyddx/next").unwrap(),
            MAX_SJD_REDIRECTS + 1,
        )
        .is_err());
    }

    #[test]
    fn sjd_json_body_limit_accepts_boundary_and_rejects_before_parsing_oversize() {
        let exact = br#"{"code":1}"#;
        let parsed = parse_limited_json_bytes(exact, exact.len(), "测试服务")
            .expect("boundary-sized JSON must be accepted");
        assert_eq!(parsed["code"], 1);

        let oversized_invalid_json = vec![b'x'; exact.len() + 1];
        let error = parse_limited_json_bytes(&oversized_invalid_json, exact.len(), "测试服务")
            .expect_err("oversized body must be rejected before JSON parsing");
        assert_eq!(error.message, "测试服务响应过大。");
    }

    #[test]
    fn sjd_streaming_body_limit_rejects_chunk_that_crosses_the_boundary() {
        let mut body = Vec::new();
        append_limited_body_chunk(&mut body, b"1234", 8, "测试服务").unwrap();
        append_limited_body_chunk(&mut body, b"5678", 8, "测试服务").unwrap();
        assert_eq!(body, b"12345678");

        let error = append_limited_body_chunk(&mut body, b"9", 8, "测试服务")
            .expect_err("chunk beyond the hard limit must be rejected");
        assert_eq!(error.message, "测试服务响应过大。");
        assert_eq!(body, b"12345678");
    }

    #[test]
    fn parse_classroom_with_size() {
        assert_eq!(
            parse_classroom("教一楼-101(80)"),
            Some(("教一楼".to_string(), "101".to_string(), Some(80)))
        );
        assert_eq!(
            parse_classroom("校本部-教三楼-3-335(90)"),
            Some(("校本部-教三楼".to_string(), "3-335".to_string(), Some(90)))
        );
    }

    #[test]
    fn classroom_node_accepts_only_one_through_fourteen() {
        assert_eq!(node_name_to_slot("第0节"), None);
        assert_eq!(node_name_to_slot("第1节"), Some(0));
        assert_eq!(node_name_to_slot("第14节"), Some(13));
        assert_eq!(node_name_to_slot("第15节"), None);
    }

    #[test]
    fn parse_available_classrooms_merges_slots() {
        let mut room_map = HashMap::new();
        let items = serde_json::json!([
            {
                "NODENAME": "1",
                "CLASSROOMS": "校本部-教三楼-3-335(90)"
            },
            {
                "NODENAME": "3",
                "CLASSROOMS": "教三楼-3-335(90)"
            }
        ]);
        let items = items.as_array().unwrap();

        parse_available_classrooms(items, &mut room_map);

        let room = room_map.get("教3-335").unwrap();
        assert_eq!(room.building, "教3");
        assert_eq!(room.room, "335");
        assert_eq!(room.size, Some(90));
        assert_eq!(room.available_slots, vec![0, 2]);
    }

    #[test]
    fn parse_available_classrooms_uses_three_digit_room_number() {
        let mut room_map = HashMap::new();
        let items = serde_json::json!([
            {
                "NODENAME": "1",
                "CLASSROOMS": "校本部-教二楼-101A441(60),教二楼-406（信通实验室）(30),教二楼-107343(60)"
            }
        ]);
        let items = items.as_array().unwrap();

        parse_available_classrooms(items, &mut room_map);

        assert!(room_map.contains_key("教2-101"));
        assert!(room_map.contains_key("教2-406"));
        assert!(room_map.contains_key("教2-107"));
        assert!(!room_map.contains_key("教2-101A441"));
        assert!(!room_map.contains_key("教2-107343"));
    }

    #[test]
    fn parse_available_classrooms_keeps_original_buildings_only() {
        let mut room_map = HashMap::new();
        let items = serde_json::json!([
            {
                "NODENAME": "1",
                "CLASSROOMS": "校本部-教师自行安排-x(0),未来学习大楼-101(80)"
            }
        ]);
        let items = items.as_array().unwrap();

        parse_available_classrooms(items, &mut room_map);

        assert!(!room_map.contains_key("教师自行安排-x"));
        assert!(room_map.contains_key("主楼-101"));
    }

    #[test]
    fn parse_available_classrooms_keeps_future_building_door_ranges() {
        let mut room_map = HashMap::new();
        let items = serde_json::json!([
            {
                "NODENAME": "10",
                "CLASSROOMS": "未来学习大楼-105(36),未来学习大楼-115(34),未来学习大楼-119(36),未来学习大楼-201(64),未来学习大楼-202-203(60),未来学习大楼-205(64),未来学习大楼-215(64),未来学习大楼-217-218(60),未来学习大楼-301(64),未来学习大楼-302-303(60),未来学习大楼-305(64),未来学习大楼-315(64),未来学习大楼-317-318(58),未来学习大楼-319(64),未来学习大楼-321-322(70)"
            }
        ]);
        let items = items.as_array().unwrap();

        parse_available_classrooms(items, &mut room_map);

        for room in [
            "主楼-105",
            "主楼-202-203",
            "主楼-217-218",
            "主楼-302-303",
            "主楼-317-318",
            "主楼-321-322",
        ] {
            assert_eq!(room_map.get(room).unwrap().available_slots, vec![9]);
        }
        assert!(!room_map.contains_key("主楼-217"));
        assert!(!room_map.contains_key("主楼-218"));
    }

    #[test]
    fn parse_available_classrooms_keeps_shahe_buildings() {
        let mut room_map = HashMap::new();
        let items = serde_json::json!([
            {
                "NODENAME": "2",
                "CLASSROOMS": "沙河-N-101(90),沙河-S楼-202(80),智慧教学楼-305-306(60)"
            },
            {
                "NODENAME": "4",
                "CLASSROOMS": "沙河-智慧教室楼-101(64),沙河-综合教学楼N-120(90),综合教学楼S-211(80)"
            },
            {
                "NODENAME": "6",
                "CLASSROOMS": "沙河-教学实验综合楼-N101(90),教学实验综合楼-N110(117),沙河-教学实验综合楼-北305(60),沙河-教学实验综合楼-S101(90),教学实验综合楼-S202(208),沙河-教学实验综合楼-南305(60),沙河-教学实验综合楼-999(10)"
            },
            {
                "NODENAME": "8",
                "CLASSROOMS": "沙河-教学实验综合楼N-101(90),沙河-综教N楼-202(80),教学实验综合楼（综教）N-305-306(60),沙河-教学实验综合楼S-101(90),沙河-综教S楼-202(80),教学实验综合楼（综教）S-305-306(60)"
            }
        ]);
        let items = items.as_array().unwrap();

        parse_available_classrooms(items, &mut room_map);

        assert_eq!(
            room_map.get("综合教学楼N-101").unwrap().available_slots,
            vec![1]
        );
        assert_eq!(
            room_map.get("综合教学楼S-202").unwrap().available_slots,
            vec![1]
        );
        assert_eq!(
            room_map.get("智慧教学楼-305-306").unwrap().available_slots,
            vec![1]
        );
        assert_eq!(
            room_map.get("智慧教学楼-101").unwrap().available_slots,
            vec![3]
        );
        assert_eq!(
            room_map.get("综合教学楼N-120").unwrap().available_slots,
            vec![3]
        );
        assert_eq!(
            room_map.get("综合教学楼S-211").unwrap().available_slots,
            vec![3]
        );
        assert_eq!(
            room_map.get("教学实验综合楼N-101").unwrap().available_slots,
            vec![5, 7]
        );
        assert_eq!(
            room_map.get("教学实验综合楼N-110").unwrap().available_slots,
            vec![5]
        );
        assert_eq!(
            room_map.get("教学实验综合楼N-305").unwrap().available_slots,
            vec![5]
        );
        assert_eq!(
            room_map.get("教学实验综合楼N-202").unwrap().available_slots,
            vec![7]
        );
        assert_eq!(
            room_map
                .get("教学实验综合楼N-305-306")
                .unwrap()
                .available_slots,
            vec![7]
        );
        assert_eq!(
            room_map.get("教学实验综合楼S-101").unwrap().available_slots,
            vec![5, 7]
        );
        assert_eq!(
            room_map.get("教学实验综合楼S-202").unwrap().available_slots,
            vec![5, 7]
        );
        assert_eq!(
            room_map.get("教学实验综合楼S-305").unwrap().available_slots,
            vec![5]
        );
        assert_eq!(
            room_map
                .get("教学实验综合楼S-305-306")
                .unwrap()
                .available_slots,
            vec![7]
        );
        assert!(!room_map.contains_key("教学实验综合楼-999"));
    }

    #[test]
    fn node_name_to_slot_uses_one_based_nodes() {
        assert_eq!(node_name_to_slot("1"), Some(0));
        assert_eq!(node_name_to_slot("第14节"), Some(13));
        assert_eq!(node_name_to_slot("15"), None);
    }

    #[test]
    fn shared_classroom_fixtures_match_contract() {
        let xitucheng: Value = serde_json::from_str(include_str!(
            "../../contracts/v1/fixtures/sjd-classrooms-xitucheng.json"
        ))
        .unwrap();
        let shahe: Value = serde_json::from_str(include_str!(
            "../../contracts/v1/fixtures/sjd-classrooms-shahe.json"
        ))
        .unwrap();
        let expected: ClassroomsCacheResponse =
            serde_json::from_str(include_str!("../../contracts/v1/fixtures/classrooms.json"))
                .unwrap();
        let service_date = NaiveDate::parse_from_str(&expected.target_date, "%Y-%m-%d").unwrap();
        let campuses = [("01", xitucheng), ("04", shahe)]
            .into_iter()
            .map(|(campus_id, payload)| {
                classrooms_response_from_items(
                    campus_id,
                    service_date,
                    &expected.fetched_at,
                    payload.get("data").and_then(Value::as_array).unwrap(),
                )
            })
            .collect();
        let actual = ClassroomsCacheResponse {
            cache_version: CLASSROOMS_CACHE_VERSION,
            target_date: expected.target_date.clone(),
            fetched_at: expected.fetched_at.clone(),
            realtime: true,
            provider: "sjd".to_string(),
            campuses,
        };

        assert_eq!(
            serde_json::to_value(actual).unwrap(),
            serde_json::to_value(expected).unwrap()
        );
    }
}
