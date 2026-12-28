use std::path::{Path, PathBuf};

use chrono::{Datelike, NaiveDate};

use crate::error::{ServiceError, ServiceResult};
use crate::holidays;
use crate::models::HolidaysResponse;
use crate::terminal_data::{check_private_file, config_root, ensure_private_directory};

use super::TodayShuttlePresentation;

fn directory() -> Option<PathBuf> {
    Some(config_root()?.join("where-to-study").join("holidays"))
}

fn cache_path(directory: &Path, year: i32) -> PathBuf {
    directory.join(format!("holidays_{year}.json"))
}

fn read(directory: &Path, year: i32) -> Option<HolidaysResponse> {
    let path = cache_path(directory, year);
    if !check_private_file(&path).ok()? {
        return None;
    }
    holidays::load_cache_from_path(&path, year)
        .ok()?
        .filter(|response| has_data(response, year))
}

fn save(directory: &Path, response: &HolidaysResponse) -> ServiceResult<()> {
    if response.items.is_empty() {
        return Ok(());
    }
    ensure_private_directory(directory)
        .map_err(|error| ServiceError::new(format!("无法创建节假日缓存目录：{error}")))?;
    let path = cache_path(directory, response.year);
    check_private_file(&path)
        .map_err(|error| ServiceError::new(format!("无法访问节假日缓存文件：{error}")))?;
    holidays::save_cache_to_path(&path, response)
}

pub fn has_data(response: &HolidaysResponse, year: i32) -> bool {
    response.year == year && !response.items.is_empty()
}

pub fn cached(year: i32) -> Option<HolidaysResponse> {
    read(&directory()?, year)
}

pub async fn refresh(year: i32) -> ServiceResult<HolidaysResponse> {
    holidays::validate_fetch_year(year)?;
    let response = holidays::fetch_remote(year).await?;
    if !has_data(&response, year) {
        return Err(ServiceError::new("该年度节假日数据暂不可用。"));
    }
    if let Some(directory) = directory() {
        let _ = save(&directory, &response);
    }
    Ok(response)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShuttleDay {
    Regular,
    Holiday,
    Unknown,
}

impl ShuttleDay {
    pub fn on(date: NaiveDate, response: Option<&HolidaysResponse>) -> Self {
        let Some(response) = response.filter(|response| has_data(response, date.year())) else {
            return Self::Unknown;
        };
        let date = date.to_string();
        if response
            .items
            .iter()
            .any(|item| item.date == date && item.kind == "holiday")
        {
            Self::Holiday
        } else {
            Self::Regular
        }
    }

    pub fn reference_only(self) -> bool {
        self != Self::Regular
    }
}

pub fn guard_shuttle_status(today: &mut TodayShuttlePresentation, day: ShuttleDay) {
    today.status = match day {
        ShuttleDay::Regular => return,
        ShuttleDay::Holiday => "今日放假，班车运行以学校通知为准",
        ShuttleDay::Unknown => "节假日数据暂不可用，班车运行状态待确认",
    }
    .into();
    today.next_departure = None;
    for departure in today
        .routes
        .iter_mut()
        .flat_map(|route| &mut route.departures)
    {
        departure.next = false;
        departure.departed = false;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::HolidayItem;

    #[test]
    fn confirmed_future_year_is_readable_after_reopen_and_empty_cannot_replace_it() {
        let directory = tempfile::tempdir().unwrap();
        let mut response = HolidaysResponse {
            year: 2028,
            source: "https://unpkg.com/holiday-calendar@latest/data/CN".into(),
            fetched_at: "2027-12-01T00:00:00+08:00".into(),
            items: [
                "01-01", "02-01", "02-02", "02-03", "02-04", "02-05", "02-06", "02-07", "02-08",
                "05-01", "10-01",
            ]
            .into_iter()
            .map(|suffix| HolidayItem {
                date: format!("2028-{suffix}"),
                name: if suffix == "01-01" {
                    "元旦"
                } else {
                    "合成假日"
                }
                .into(),
                kind: "holiday".into(),
            })
            .collect(),
        };
        let path = directory.path();
        save(path, &response).unwrap();
        assert_eq!(read(path, 2028).unwrap().items[0].name, "元旦");
        assert!(read(path, 2027).is_none());
        response.items.clear();
        save(path, &response).unwrap();
        assert_eq!(read(path, 2028).unwrap().items[0].name, "元旦");
    }

    #[test]
    fn holidays_and_unknown_days_keep_reference_times_without_live_shuttle_flags() {
        use super::super::{TodayShuttleDeparture, TodayShuttleRoute};

        let mut today = TodayShuttlePresentation {
            date: "2028-01-02".into(),
            status: "当前安排".into(),
            next_departure: Some("下一班 08:00".into()),
            notice_id: None,
            notice_title: None,
            notice_url: None,
            stops: vec![],
            notes: vec![],
            routes: vec![TodayShuttleRoute {
                from: "西土城".into(),
                to: "沙河".into(),
                period_label: "学期时段".into(),
                departures: vec![TodayShuttleDeparture {
                    time: "08:00".into(),
                    vehicle: "大巴".into(),
                    count: 1,
                    departed: true,
                    next: true,
                }],
            }],
            stale: false,
        };
        for (day, message) in [
            (ShuttleDay::Holiday, "今日放假"),
            (ShuttleDay::Unknown, "数据暂不可用"),
        ] {
            let mut reference = today.clone();
            guard_shuttle_status(&mut reference, day);
            assert!(reference.status.contains(message));
            assert!(reference.next_departure.is_none());
            assert_eq!(reference.routes[0].departures[0].time, "08:00");
            assert!(!reference.routes[0].departures[0].next);
            assert!(!reference.routes[0].departures[0].departed);
        }
        let known = today.clone();
        guard_shuttle_status(&mut today, ShuttleDay::Regular);
        assert_eq!(today, known);
    }

    #[test]
    fn published_spring_festival_is_reference_only_but_makeup_days_keep_the_weekly_table() {
        let record = holidays::offline_response(2027).unwrap();
        for (date, day) in [
            ("2027-02-06", ShuttleDay::Holiday),
            ("2027-02-14", ShuttleDay::Regular),
        ] {
            let date = NaiveDate::parse_from_str(date, "%Y-%m-%d").unwrap();
            assert_eq!(ShuttleDay::on(date, Some(&record)), day);
            assert_eq!(ShuttleDay::on(date, None), ShuttleDay::Unknown);
        }
    }
}
