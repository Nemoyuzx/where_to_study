use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::text::Line;
use ratatui::widgets::{Borders, Paragraph, Wrap};
use ratatui::Frame;
use where_to_study_lib::campus_info::ServiceState;
use where_to_study_lib::config::SLOT_TIMES;
use where_to_study_lib::public_queries::{
    forecast_has_unknown, forecast_period_source, forecast_room_is_free, forecast_room_matches,
    service_entry_matches, service_entry_periods,
};

use crate::app::{App, QuerySection};
use crate::campus_query::CampusEdit;
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, area: Rect, app: &App, theme: &Theme) {
    let service = app.query_section == QuerySection::ServiceHours;
    let (title, controls, lines) = if service {
        (
            "校园服务开放时间",
            service_controls(app),
            service_lines(app),
        )
    } else {
        ("空教室查询", forecast_controls(app), forecast_lines(app))
    };
    let [filters, results] =
        Layout::vertical([Constraint::Length(6), Constraint::Min(2)]).areas(area);
    frame.render_widget(
        Paragraph::new(controls)
            .wrap(Wrap { trim: false })
            .block(theme.control_block().borders(Borders::ALL).title(title)),
        filters,
    );
    frame.render_widget(
        Paragraph::new(lines)
            .wrap(Wrap { trim: false })
            .scroll((app.query_scroll.min(u16::MAX as usize) as u16, 0))
            .block(theme.card_block().borders(Borders::ALL).title("结果")),
        results,
    );
}

fn search_label(app: &App, search: &str) -> String {
    if matches!(app.campus_queries.edit, Some(CampusEdit::Search)) {
        format!("{search}▏")
    } else if search.is_empty() {
        "全部".into()
    } else {
        search.into()
    }
}

fn service_controls(app: &App) -> String {
    let queries = &app.campus_queries;
    let state = &queries.service;
    let time = match &queries.edit {
        Some(CampusEdit::Time(value)) => format!("{value}▏ Enter 确认 / Esc 取消"),
        _ => queries.time.as_deref().unwrap_or("当前时间").to_string(),
    };
    let open = if queries.open_only {
        "仅显示开放"
    } else {
        "全部状态"
    };
    format!(
        "{} · {} · {time}（北京时间） · {open}\n搜索 {}\nc 校区 · [ / ] 日期 · t 时间 · o 开放筛选 · / 搜索 · x 清空 · r 查询",
        state.campus().name,
        state.date(),
        search_label(app, &state.search),
    )
}

fn forecast_controls(app: &App) -> String {
    let queries = &app.campus_queries;
    let state = &queries.forecast;
    let slot = queries.slot.map_or_else(
        || "任意空闲节次".into(),
        |slot| {
            let (start, end) = SLOT_TIMES[usize::from(slot)];
            format!("第 {} 节 {start}–{end}", slot + 1)
        },
    );
    format!(
        "{} · {}（北京时间） · {slot}\n搜索 {}\nc 校区 · [ / ] 日期 · t / T 节次 · / 搜索 · x 清空 · r 查询",
        state.campus().name,
        state.date(),
        search_label(app, &state.search),
    )
}

fn service_lines(app: &App) -> Vec<Line<'static>> {
    let queries = &app.campus_queries;
    let state = &queries.service;
    let mut lines = vec![Line::from(
        "开放时间与状态仅供参考，以学校最新通知和现场安排为准。",
    )];
    if state.loading() {
        lines.push("正在查询校园服务时间…".into());
    }
    if let Some(error) = &state.error {
        lines.push(format!("查询失败：{error}").into());
    }
    let Some(hours) = &state.result else {
        if !state.loading() && state.error.is_none() {
            lines.push("按 r 查询所选校区和日期的服务时间。".into());
        }
        return lines;
    };
    lines.push(
        format!(
            "{} {} · 最近核对 {}",
            hours.date, hours.time, hours.checked_at
        )
        .into(),
    );
    if let Some(warning) = &hours.warning {
        lines.push(warning.clone().into());
    }
    let mut visible = 0;
    for entry in &hours.entries {
        if !service_entry_matches(entry, &hours.campus, &state.search)
            || (queries.open_only && entry.status.state != ServiceState::Open)
        {
            continue;
        }
        visible += 1;
        let name = if entry.place == entry.room {
            entry.room.clone()
        } else {
            format!("{} · {}", entry.place, entry.room)
        };
        lines.push(format!("{} · {name} · {}", entry.category, entry.status.label).into());
        lines.push(format!("  {}", service_entry_periods(entry)).into());
        if let Some(location) = &entry.location {
            lines.push(format!("  {location}").into());
        }
        if let Some(next) = &entry.status.next {
            lines.push(format!("  {} {} {}", next.date, next.time, next.action).into());
        }
        if let Some(note) = &entry.note {
            lines.push(format!("  {note}").into());
        }
        lines.push(format!("  来源 {}", entry.source.label).into());
    }
    if visible == 0 {
        lines.push("暂无符合条件的校园服务时间数据。".into());
    }
    for notice in &hours.notices {
        lines.push(format!("后勤通知 {} · {}", notice.published, notice.title).into());
    }
    lines
}

fn forecast_lines(app: &App) -> Vec<Line<'static>> {
    let queries = &app.campus_queries;
    let state = &queries.forecast;
    let mut lines = Vec::new();
    if state.loading() {
        lines.push("正在查询空教室…".into());
    }
    if let Some(error) = &state.error {
        lines.push(format!("查询失败：{error}").into());
    }
    let Some(forecast) = &state.result else {
        if !state.loading() && state.error.is_none() {
            lines.push("按 r 查询所选校区和日期的空教室。".into());
        }
        return lines;
    };
    lines.push(format!("{} · {}", forecast.campus_name, forecast.date).into());
    let selected = queries.slot.as_slice();
    let matches = forecast
        .rooms
        .iter()
        .filter(|room| forecast_room_matches(room, &state.search));
    let has_unknown = forecast_has_unknown(matches.clone(), selected);
    if has_unknown {
        lines.push("部分教室节次状态未知。".into());
    }
    let mut visible = 0;
    for room in matches {
        if !forecast_room_is_free(room, selected) {
            continue;
        }
        visible += 1;
        let size = room
            .size
            .filter(|&size| size > 0)
            .map_or_else(|| "座位数未知".into(), |size| format!("{size} 座"));
        lines.push(format!("{} · {} · {size}", room.building, room.room).into());
        let shown = if selected.is_empty() {
            &room.available_slots
        } else {
            selected
        };
        lines.extend(shown.iter().map(|&slot| {
            let (start, end) = SLOT_TIMES[usize::from(slot)];
            Line::from(format!(
                "  第 {} 节 {start}–{end}（{}）",
                slot + 1,
                forecast_period_source(room, slot).label()
            ))
        }));
    }
    if visible == 0 {
        let status = if forecast.rooms.is_empty() {
            "所选校区和日期暂无教室数据。"
        } else if has_unknown {
            "暂无可确认空闲的教室。"
        } else {
            "暂无符合筛选条件的空教室。"
        };
        lines.push(status.into());
    }
    lines
}
