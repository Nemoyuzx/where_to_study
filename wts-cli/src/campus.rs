use serde_json::json;
use where_to_study_lib::campus_info::{self, ClassroomForecast, ServiceState};
use where_to_study_lib::config::SLOT_TIMES;
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::public_queries::{
    forecast_has_unknown, forecast_period_source, forecast_room_is_free, forecast_room_matches,
    service_entry_matches, service_entry_periods,
};

use crate::commands::{parse_slot_filter, print_json};

pub async fn service_hours(
    campus: &str,
    date: Option<&str>,
    time: Option<&str>,
    search: Option<&str>,
    open_only: bool,
    as_json: bool,
) -> ServiceResult<()> {
    let mut hours = campus_info::fetch_campus_service_hours(campus, date, time)
        .await
        .map_err(ServiceError::new)?;
    hours.entries.retain(|entry| {
        service_entry_matches(entry, &hours.campus, search.unwrap_or_default())
            && (!open_only || entry.status.state == ServiceState::Open)
    });
    if as_json {
        return print_json(&json!({
            "reference": "开放时间与状态仅供参考，以学校最新通知和现场安排为准。",
            "search": search,
            "open_only": open_only,
            "result": hours,
        }));
    }

    println!(
        "{} · {} {}（北京时间）",
        hours.campus, hours.date, hours.time
    );
    println!("开放时间和状态仅供参考，以学校最新通知和现场安排为准。");
    println!("最近核对 {} · 来源 {}", hours.checked_at, hours.source);
    if let Some(warning) = hours.warning {
        println!("{warning}");
    }
    if hours.entries.is_empty() {
        println!("暂无符合条件的校园服务时间数据。");
    }
    for entry in &hours.entries {
        println!(
            "\n{} · {} · {} · {}",
            entry.category, entry.place, entry.room, entry.status.label
        );
        println!("  {}", service_entry_periods(entry));
        if let Some(location) = &entry.location {
            println!("  地点 {location}");
        }
        if let Some(next) = &entry.status.next {
            println!("  {} {} {}", next.date, next.time, next.action);
        }
        if let Some(note) = &entry.note {
            println!("  {note}");
        }
        println!("  来源 {}", entry.source.label);
    }
    if !hours.notices.is_empty() {
        println!("\n相关后勤通知");
        for notice in &hours.notices {
            println!("  {} {} {}", notice.published, notice.title, notice.url);
        }
    }
    Ok(())
}

pub async fn classroom_forecast(
    campus: &str,
    date: Option<&str>,
    slots: Option<&str>,
    search: Option<&str>,
    as_json: bool,
) -> ServiceResult<()> {
    let selected = slots
        .map(parse_slot_filter)
        .transpose()?
        .unwrap_or_default()
        .into_iter()
        .map(|slot| slot as u8)
        .collect::<Vec<_>>();
    let forecast = campus_info::fetch_classroom_forecast(campus, date)
        .await
        .map_err(ServiceError::new)?;
    print_forecast(forecast, &selected, search, as_json)
}

fn print_forecast(
    mut forecast: ClassroomForecast,
    selected: &[u8],
    search: Option<&str>,
    as_json: bool,
) -> ServiceResult<()> {
    let has_source_data = !forecast.rooms.is_empty();
    forecast
        .rooms
        .retain(|room| forecast_room_matches(room, search.unwrap_or_default()));
    let has_unknown = forecast_has_unknown(&forecast.rooms, selected);
    forecast
        .rooms
        .retain(|room| forecast_room_is_free(room, selected));
    if as_json {
        return print_json(&forecast_json(
            &forecast,
            selected,
            search,
            has_source_data,
            has_unknown,
        ));
    }

    println!("{} · {}（北京时间）", forecast.campus_name, forecast.date);
    if forecast.rooms.is_empty() {
        if has_unknown {
            println!("暂无可确认空闲的教室。");
        } else if has_source_data {
            println!("暂无符合筛选条件的空教室。");
        } else {
            println!("所选校区和日期暂无教室数据。");
        }
    }
    if has_unknown {
        println!("部分教室节次状态未知。");
    }
    for room in &forecast.rooms {
        let size = room
            .size
            .filter(|size| *size > 0)
            .map(|size| format!("{size} 座"))
            .unwrap_or_else(|| "座位数未知".into());
        println!("{} · {} · {}", room.building, room.room, size);
        let shown = if selected.is_empty() {
            &room.available_slots
        } else {
            selected
        };
        for &slot in shown {
            let (start, end) = SLOT_TIMES[usize::from(slot)];
            println!(
                "  第 {} 节 {}–{} · 空闲 · {}",
                slot + 1,
                start,
                end,
                forecast_period_source(room, slot).label()
            );
        }
    }
    Ok(())
}

fn forecast_json(
    forecast: &ClassroomForecast,
    selected: &[u8],
    search: Option<&str>,
    has_source_data: bool,
    has_unknown: bool,
) -> serde_json::Value {
    let rooms: Vec<_> = forecast
        .rooms
        .iter()
        .map(|room| {
            let shown = if selected.is_empty() {
                &room.available_slots
            } else {
                selected
            };
            let periods: Vec<_> = shown
                .iter()
                .map(|&slot| {
                    let (start, end) = SLOT_TIMES[usize::from(slot)];
                    json!({
                        "period": slot + 1,
                        "start": start,
                        "end": end,
                        "source": forecast_period_source(room, slot),
                    })
                })
                .collect();
            json!({
                "building": room.building,
                "room": room.room,
                "size": room.size.filter(|size| *size > 0),
                "available_periods": periods,
            })
        })
        .collect();
    json!({
        "search": search,
        "selected_periods": selected.iter().map(|slot| slot + 1).collect::<Vec<_>>(),
        "has_source_data": has_source_data,
        "has_unknown": has_unknown,
        "result": {
            "today": forecast.today,
            "date": forecast.date,
            "campus_name": forecast.campus_name,
            "rooms": rooms,
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use where_to_study_lib::campus_info::ForecastRoom;

    #[test]
    fn forecast_json_exposes_only_the_source_type_per_available_period() {
        let forecast = ClassroomForecast {
            today: "2026-12-14".into(),
            date: "2026-12-14".into(),
            campus_name: "西土城".into(),
            is_holiday: false,
            observed_at: Some("2026-12-14T08:36:41+08:00".into()),
            observed_slots: vec![0],
            sample_dates: vec!["2026-12-07".into(), "2026-11-30".into()],
            lookback_weeks: 8,
            rooms: vec![ForecastRoom {
                building: "教一".into(),
                room: "101".into(),
                size: Some(60),
                available_slots: vec![0, 1],
                unavailable_slots: Vec::new(),
                predicted_slots: (1..14).collect(),
                sample_count_by_slot: [0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
                free_count_by_slot: [0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            }],
        };
        let result = forecast_json(&forecast, &[], Some("101"), true, true);
        assert_eq!(
            result,
            json!({
                "search": "101", "selected_periods": [], "has_source_data": true, "has_unknown": true,
                "result": {
                    "today": "2026-12-14", "date": "2026-12-14", "campus_name": "西土城",
                    "rooms": [{
                        "building": "教一", "room": "101", "size": 60,
                        "available_periods": [
                            {"period": 1, "start": "08:00", "end": "08:45", "source": "observed"},
                            {"period": 2, "start": "08:50", "end": "09:35", "source": "estimated"},
                        ]
                    }]
                }
            })
        );
        let single_period = forecast_json(&forecast, &[1], None, true, false);
        assert_eq!(single_period["selected_periods"], json!([2]));
        assert_eq!(
            single_period["result"]["rooms"][0]["available_periods"],
            json!([{"period": 2, "start": "08:50", "end": "09:35", "source": "estimated"}])
        );
    }
}
