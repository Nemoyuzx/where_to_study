use chrono::{Datelike, Days, NaiveDate};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::Modifier;
use ratatui::text::{Line, Span};
use ratatui::widgets::{Borders, List, ListItem, Paragraph, Wrap};
use ratatui::Frame;
use where_to_study_lib::campus_info::ServiceState;
use where_to_study_lib::config::now_in_app_clock;
use where_to_study_lib::public_queries::{
    forecast_has_unknown, forecast_room_is_free, forecast_room_matches, forecast_room_sources,
    service_entry_matches, service_entry_periods, ForecastPeriodSource,
};

use crate::app::{App, QuerySection};
use crate::campus_query::{forecast_day_available, CampusEdit, LAST_FORECAST_DAY};
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, area: Rect, app: &App, theme: &Theme) {
    if app.query_section == QuerySection::Forecast {
        draw_forecast(frame, area, app, theme);
        return;
    }
    let [filters, results] =
        Layout::vertical([Constraint::Length(6), Constraint::Min(2)]).areas(area);
    frame.render_widget(
        Paragraph::new(service_controls(app))
            .wrap(Wrap { trim: false })
            .block(
                theme
                    .control_block()
                    .borders(Borders::ALL)
                    .title("校园服务开放时间"),
            ),
        filters,
    );
    frame.render_widget(
        Paragraph::new(service_lines(app))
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

fn draw_forecast(frame: &mut Frame, area: Rect, app: &App, theme: &Theme) {
    let now = now_in_app_clock();
    let today = now.date_naive();
    let first_slot = app.campus_queries.forecast_first_slot(now.time());
    let weekday_block = theme
        .control_block()
        .borders(Borders::ALL)
        .title("星期（[ / ]）");
    let weekday_rows = forecast_weekday_strip(
        today,
        app.campus_queries.forecast.day_offset(),
        weekday_block.inner(area).width,
        theme,
    );
    let weekday_height = weekday_rows.len() as u16 + 2;
    let [days, content] =
        Layout::vertical([Constraint::Length(weekday_height), Constraint::Min(2)]).areas(area);
    frame.render_widget(Paragraph::new(weekday_rows).block(weekday_block), days);
    let [filters, results] = if content.width >= 80 {
        Layout::horizontal([Constraint::Length(44), Constraint::Min(20)]).areas(content)
    } else {
        let filters_height = if app.campus_queries.forecast.day_offset() == 0 {
            7
        } else {
            6
        };
        Layout::vertical([Constraint::Length(filters_height), Constraint::Min(2)]).areas(content)
    };
    frame.render_widget(
        Paragraph::new(forecast_controls(app, first_slot))
            .wrap(Wrap { trim: false })
            .block(theme.card_block().borders(Borders::ALL).title("筛选")),
        filters,
    );
    let (items, count) = forecast_rows(app, theme, first_slot);
    let scroll = app.query_scroll.min(items.len().saturating_sub(1));
    frame.render_widget(
        List::new(items.into_iter().skip(scroll)).block(
            theme
                .card_block()
                .borders(Borders::ALL)
                .title(format!("空教室结果（{count} 间）")),
        ),
        results,
    );
}

fn forecast_controls(app: &App, first_slot: usize) -> String {
    let queries = &app.campus_queries;
    let state = &queries.forecast;
    let slot = queries.forecast_selected_slot(first_slot).map_or_else(
        || "任意空闲节次".into(),
        |slot| format!("第 {} 节", slot + 1),
    );
    let mut controls = format!(
        "{} · {slot}\n搜索 {}\nr 查询 · c 校区 · t / T 节次 · / 搜索 · x 清空",
        state.campus().name,
        search_label(app, &state.search),
    );
    if state.day_offset() == 0 {
        let label = if queries.forecast_skip_past {
            "开"
        } else {
            "关"
        };
        controls.push_str(&format!("\n[p] 排除已过节次（{label}）"));
    }
    controls
}

fn forecast_weekday_strip(
    today: NaiveDate,
    selected: u64,
    width: u16,
    theme: &Theme,
) -> Vec<Line<'static>> {
    const WEEKDAYS: [&str; 7] = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];
    const SHORT_WEEKDAYS: [&str; 7] = ["一", "二", "三", "四", "五", "六", "日"];
    let width = usize::from(width);
    let full_width =
        Span::raw("今天").width() + LAST_FORECAST_DAY as usize * Span::raw(" 周一").width();
    let weekdays = if width >= full_width {
        WEEKDAYS
    } else {
        SHORT_WEEKDAYS
    };
    let mut rows = Vec::new();
    let mut spans = Vec::new();
    let mut used = 0;
    for offset in 0..=LAST_FORECAST_DAY {
        let date = today + Days::new(offset);
        let label = if offset == 0 {
            "今天"
        } else {
            weekdays[date.weekday().num_days_from_monday() as usize]
        };
        let span = if !forecast_day_available(today, offset) {
            Span::styled(label, theme.muted_text())
        } else if offset == selected {
            Span::styled(label, theme.primary_selected().add_modifier(Modifier::BOLD))
        } else {
            Span::raw(label)
        };
        if !spans.is_empty() && used + 1 + span.width() > width {
            rows.push(Line::from(std::mem::take(&mut spans)));
            used = 0;
        }
        if !spans.is_empty() {
            spans.push(Span::raw(" "));
            used += 1;
        }
        used += span.width();
        spans.push(span);
    }
    rows.push(Line::from(spans));
    rows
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

fn forecast_rows(app: &App, theme: &Theme, first_slot: usize) -> (Vec<ListItem<'static>>, usize) {
    let queries = &app.campus_queries;
    let state = &queries.forecast;
    let mut items: Vec<ListItem<'static>> = Vec::new();
    if state.loading() {
        items.push(ListItem::new("正在查询空教室…").style(theme.muted_text()));
    }
    if let Some(error) = &state.error {
        items.push(ListItem::new(format!("查询失败：{error}")).style(theme.danger_text()));
    }
    let Some(forecast) = &state.result else {
        if !state.loading() && state.error.is_none() {
            items
                .push(ListItem::new("按 r 查询所选校区和星期的空教室。").style(theme.muted_text()));
        }
        return (items, 0);
    };
    let selected_slot = queries.forecast_selected_slot(first_slot);
    let selected = selected_slot.as_slice();
    let matching = forecast
        .rooms
        .iter()
        .filter(|room| forecast_room_matches(room, &state.search));
    let has_unknown = forecast_has_unknown(matching.clone(), selected, first_slot);
    if has_unknown {
        items.push(ListItem::new("部分教室节次状态未知。").style(theme.muted_text()));
    }
    let mut available: Vec<_> = matching
        .filter(|room| forecast_room_is_free(room, selected, first_slot))
        .collect();
    available
        .sort_by(|left, right| (&left.building, &left.room).cmp(&(&right.building, &right.room)));
    let visible = available.len();
    let mut current_building = "";
    for room in available {
        if room.building != current_building {
            current_building = &room.building;
            items.push(ListItem::new(format!("[{current_building}]")).style(theme.strong_text()));
        }
        let size = room
            .size
            .filter(|&size| size > 0)
            .map_or_else(|| "座位未知".into(), |size| format!("{size}座"));
        let sources = forecast_room_sources(room, selected, first_slot)
            .map(ForecastPeriodSource::label)
            .collect::<Vec<_>>()
            .join(" / ");
        items.push(ListItem::new(format!(
            "  {} · {size} · {sources}",
            room.room
        )));
    }
    if visible == 0 {
        let status = if forecast.rooms.is_empty() {
            "所选校区和日期暂无教室数据。"
        } else if has_unknown {
            "暂无可确认空闲的教室。"
        } else {
            "暂无符合筛选条件的空教室。"
        };
        items.push(ListItem::new(status).style(theme.muted_text()));
    }
    (items, visible)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::theme::LIGHT;

    #[test]
    fn forecast_date_strip_shows_today_then_the_next_seven_weekdays() {
        let monday = NaiveDate::from_ymd_opt(2026, 12, 14).unwrap();
        let rows = forecast_weekday_strip(monday, 3, 39, &LIGHT);
        assert_eq!(rows.len(), 1);
        let row = &rows[0];
        let labels: Vec<_> = row
            .spans
            .iter()
            .filter(|span| span.content.as_ref() != " ")
            .collect();
        assert_eq!(
            labels
                .iter()
                .map(|span| span.content.as_ref())
                .collect::<Vec<_>>(),
            ["今天", "周二", "周三", "周四", "周五", "周六", "周日", "周一"]
        );
        assert_eq!(
            labels[3].style,
            LIGHT.primary_selected().add_modifier(Modifier::BOLD)
        );
        let end_of_window = NaiveDate::from_ymd_opt(2027, 6, 20).unwrap();
        let rows = forecast_weekday_strip(end_of_window, 0, 39, &LIGHT);
        let row = &rows[0];
        assert_eq!(
            row.spans[0].style,
            LIGHT.primary_selected().add_modifier(Modifier::BOLD)
        );
        assert_eq!(row.spans[2].content.as_ref(), "周一");
        assert_eq!(row.spans[2].style, LIGHT.muted_text());
    }

    #[test]
    fn narrow_forecast_strip_keeps_all_compact_weekdays_and_selection_styles() {
        let monday = NaiveDate::from_ymd_opt(2026, 12, 14).unwrap();
        for width in [38, 25, 24, 18, 8, 4] {
            let rows = forecast_weekday_strip(monday, 7, width, &LIGHT);
            assert_eq!(rows.len() == 1, width >= 25);
            assert!(rows.iter().all(|row| row.width() <= usize::from(width)));
            let labels: Vec<_> = rows
                .iter()
                .flat_map(|row| &row.spans)
                .filter(|span| span.content.as_ref() != " ")
                .collect();
            assert_eq!(
                labels
                    .iter()
                    .map(|span| span.content.as_ref())
                    .collect::<Vec<_>>(),
                ["今天", "二", "三", "四", "五", "六", "日", "一"]
            );
            assert_eq!(
                labels[7].style,
                LIGHT.primary_selected().add_modifier(Modifier::BOLD)
            );
        }
        let end = NaiveDate::from_ymd_opt(2027, 6, 20).unwrap();
        let rows = forecast_weekday_strip(end, 0, 18, &LIGHT);
        let labels: Vec<_> = rows
            .iter()
            .flat_map(|row| &row.spans)
            .filter(|span| span.content.as_ref() != " ")
            .collect();
        assert_eq!(labels[0].content.as_ref(), "今天");
        assert_eq!(
            labels[0].style,
            LIGHT.primary_selected().add_modifier(Modifier::BOLD)
        );
        assert!(labels[1..]
            .iter()
            .all(|span| span.style == LIGHT.muted_text()));
    }

    #[test]
    fn rendered_forecast_reserves_enough_rows_for_the_last_weekday() {
        use ratatui::{backend::TestBackend, Terminal};

        let app = App::new(false);
        let today = now_in_app_clock().date_naive();
        for width in [41, 40, 27, 26, 20, 12, 8, 6] {
            let expected = forecast_weekday_strip(today, 0, width - 2, &LIGHT);
            let mut terminal = Terminal::new(TestBackend::new(width, 32)).unwrap();
            terminal
                .draw(|frame| draw_forecast(frame, frame.area(), &app, &LIGHT))
                .unwrap();
            let cells = terminal.backend().buffer().content();
            for (index, line) in expected.iter().enumerate() {
                let expected = line
                    .spans
                    .iter()
                    .map(|span| span.content.as_ref())
                    .collect::<String>()
                    .replace(' ', "");
                let first = (index + 1) * usize::from(width);
                let actual = cells[first..first + usize::from(width)]
                    .iter()
                    .map(|cell| cell.symbol())
                    .collect::<String>()
                    .replace(' ', "");
                assert!(
                    actual.contains(&expected),
                    "{width} columns, row {index}: {actual:?} lost {expected:?}"
                );
            }
        }
    }
}
