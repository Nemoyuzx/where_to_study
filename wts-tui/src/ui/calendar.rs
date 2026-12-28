use chrono::{DateTime, Datelike, Duration, NaiveDate};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Modifier, Style};
use ratatui::widgets::{Borders, Cell, Paragraph, Row, Table, Wrap};
use ratatui::Frame;
use where_to_study_lib::shared_timetables;

use crate::app::App;
use crate::theme::Theme;

const WEEKDAY_HEADERS: [&str; 7] = ["一", "二", "三", "四", "五", "六", "日"];

pub fn draw(frame: &mut Frame, area: Rect, app: &App, theme: &Theme) {
    let month = app.calendar_month;
    let year = month.year();
    let month_index = month.month() - 1;

    // Header
    let header_chunks = Layout::default()
        .vertical_margin(0)
        .constraints([
            Constraint::Length(2),
            Constraint::Max(9),
            Constraint::Min(4),
        ])
        .split(area);

    let title = Paragraph::new(format!(
        "{}年{}月 · a 新增活动 · v 查看活动 · x 选分享 · u 自定义日程 · s 课表分享\n←→ 切换月份 · Shift+方向键 选日 · 空格 回到今天",
        year,
        month_index + 1
    ))
    .style(theme.strong_text());

    frame.render_widget(title, header_chunks[0]);

    // Calendar grid: 6 rows x 7 cols
    let first_day = NaiveDate::from_ymd_opt(year, month.month(), 1).unwrap();
    let offset = first_day.weekday().num_days_from_monday() as i64;
    let selected = app.calendar_date();
    let days_in_month = days_in_month(year, month_index + 1);
    let month_end = first_day + Duration::days(i64::from(days_in_month - 1));
    let from = first_day.to_string();
    let to = month_end.to_string();
    let personal_items: Vec<_> = app
        .personal_activities
        .iter()
        .filter(|entry| (from.as_str()..=to.as_str()).contains(&entry.fields.date.as_str()))
        .collect();
    let mut personal_counts = std::collections::HashMap::new();
    for entry in &personal_items {
        *personal_counts
            .entry(entry.fields.date.as_str())
            .or_insert(0_usize) += 1;
    }
    let mut assignment_counts = std::collections::HashMap::new();
    for item in app.cloud.deadlines(first_day, month_end) {
        if let Some(date) = item.deadline.get(..10) {
            *assignment_counts.entry(date).or_insert(0_usize) += 1;
        }
    }
    let custom_items = app
        .custom_calendar
        .response
        .as_ref()
        .filter(|response| response.start_date == first_day.to_string())
        .map_or(&[][..], |response| response.items.as_slice());
    let mut custom_counts = std::collections::HashMap::new();
    let timezone = where_to_study_lib::config::now_in_app_clock().timezone();
    for item in custom_items {
        if let Ok(date) = DateTime::parse_from_rfc3339(&item.primary_deadline) {
            *custom_counts
                .entry(date.with_timezone(&timezone).date_naive())
                .or_insert(0_usize) += 1;
        }
    }
    let important_events = app.all_query_events();

    let mut header = vec![];
    for label in WEEKDAY_HEADERS {
        header.push(Cell::from(label).style(theme.muted_text()));
    }

    let mut rows = vec![Row::new(header)];
    let mut cells: Vec<Cell> = Vec::new();
    // Fill leading blanks
    for _ in 0..offset {
        cells.push(Cell::from(""));
    }
    for day in 1..=days_in_month {
        let date = NaiveDate::from_ymd_opt(year, month.month(), day).unwrap();
        let is_selected = date == selected;
        let holiday = app.holiday_on(date);
        let courses = app.courses_on(date);
        let shared_count = shared_timetables::courses_on(&app.shared_timetables, date).len();
        let date_key = date.format("%Y-%m-%d").to_string();
        let (conference_count, other_event_count) = important_events
            .iter()
            .filter(|item| item.primary_deadline.get(..10) == Some(date_key.as_str()))
            .fold((0_usize, 0_usize), |(conference, other), item| {
                if matches!(
                    item.event_type.as_str(),
                    "conference" | "journal_special_issue"
                ) {
                    (conference + 1, other)
                } else {
                    (conference, other + 1)
                }
            });
        let mut content = day.to_string();
        if let Some((kind, _)) = &holiday {
            content = format!("{}{}", kind, content);
        }
        let personal_count = personal_counts.get(date_key.as_str()).copied().unwrap_or(0);
        if personal_count > 0 {
            if area.width < 45 {
                content.push('+');
            } else {
                content = format!("{content}·个{personal_count}");
            }
        }
        let custom_count = custom_counts.get(&date).copied().unwrap_or(0);
        if custom_count > 0 {
            if area.width < 45 {
                content.push('*');
            } else {
                content = format!("{content}·自{custom_count}");
            }
        }
        let assignments = assignment_counts
            .get(date_key.as_str())
            .copied()
            .unwrap_or(0);
        if assignments > 0 {
            content = format!("{content}·作{assignments}");
        }
        if !courses.is_empty() {
            content = format!("{content}·{}", courses.len());
        }
        if shared_count > 0 {
            content = format!("{content}·友{shared_count}");
        }
        if conference_count > 0 {
            content = format!("{content}·会{conference_count}");
        }
        if other_event_count > 0 {
            content = format!("{content}·事{other_event_count}");
        }
        let style = if is_selected {
            Style::default()
                .fg(theme.on_selected_date)
                .bg(theme.selected_date)
                .add_modifier(Modifier::BOLD)
        } else if holiday.as_ref().is_some_and(|(kind, _)| *kind == "休") {
            theme.danger_text()
        } else if holiday.as_ref().is_some_and(|(kind, _)| *kind == "班") {
            theme.workday_text()
        } else if conference_count > 0
            || other_event_count > 0
            || assignments > 0
            || custom_count > 0
            || personal_count > 0
        {
            Style::default().fg(theme.event)
        } else if !courses.is_empty() {
            theme.primary_text()
        } else {
            theme.muted_text()
        };
        cells.push(Cell::from(content).style(style));
    }
    // Pad to full weeks
    while !cells.len().is_multiple_of(7) {
        cells.push(Cell::from(""));
    }
    for chunk in cells.chunks(7) {
        rows.push(Row::new(chunk.to_vec()));
    }

    let widths = [Constraint::Percentage(14); 7];
    let table = Table::new(rows, widths).block(theme.card_block().borders(Borders::ALL).title(
        "月历（个/+=个人活动 · 自/*=自定义 · 休／班 · 作=作业 · 数字=本人课程 · 友=好友 · 会=会议 · 事=重要事件）",
    ));

    frame.render_widget(table, header_chunks[1]);
    let mut deadlines = Vec::new();
    if app.holidays.response(year).is_none() {
        deadlines.push(if app.holidays.loading(year) {
            format!("正在获取 {year} 年节假日安排…")
        } else {
            format!("{year} 年节假日数据暂不可用 · r 重试")
        });
    }
    if let Some(error) = &app.personal_activity_error {
        deadlines.push(error.clone());
    }
    deadlines.extend(personal_items.iter().map(|entry| {
        let fields = &entry.fields;
        format!(
            "{} {} · 个人活动 · {}",
            fields.date,
            fields.time_label(),
            fields.title
        )
    }));
    if app.custom_calendar.loading() {
        deadlines.push("正在读取本月自定义日程…".into());
    } else if let Some(error) = &app.custom_calendar.error {
        deadlines.push(error.clone());
    } else if app.custom_calendar.response.is_some() && custom_items.is_empty() {
        deadlines.push("本月暂无自定义日程。".into());
    }
    deadlines.extend(
        custom_items
            .iter()
            .map(where_to_study_lib::custom_calendar::display_item),
    );
    deadlines.extend(app.cloud.deadline_lines(first_day, month_end));
    let scroll = app
        .calendar_agenda_scroll
        .min(deadlines.len().saturating_sub(1));
    frame.render_widget(
        Paragraph::new(
            deadlines
                .into_iter()
                .skip(scroll)
                .collect::<Vec<_>>()
                .join("\n"),
        )
        .wrap(Wrap { trim: false })
        .block(
            theme
                .card_block()
                .borders(Borders::ALL)
                .title("本月日程 · ↑↓ 浏览"),
        ),
        header_chunks[2],
    );
}

fn days_in_month(year: i32, month: u32) -> u32 {
    let (next_year, next_month) = if month == 12 {
        (year + 1, 1)
    } else {
        (year, month + 1)
    };
    let first_next = NaiveDate::from_ymd_opt(next_year, next_month, 1).unwrap();
    (first_next - Duration::days(1)).day()
}

#[cfg(test)]
mod tests {
    use ratatui::backend::TestBackend;
    use ratatui::Terminal;
    use where_to_study_lib::models::{ImportantEventItem, ImportantEventsResponse};

    use super::*;

    #[test]
    fn selected_date_uses_the_custom_date_fill_and_preserves_default_primary() {
        let app = App::new(false);
        for dark in [false, true] {
            let default = crate::color_theme::ColorTheme::default().palette(dark);
            assert_eq!(default.selected_date, default.primary);
            let config = crate::color_theme::ColorTheme {
                preset: "custom".into(),
                primary: "#123456".into(),
                accent: "#ABCDEF".into(),
                selected_date: "#00796B".into(),
            };
            let theme = config.palette(dark);
            let mut terminal = Terminal::new(TestBackend::new(100, 18)).unwrap();
            terminal
                .draw(|frame| draw(frame, frame.area(), &app, &theme))
                .unwrap();
            assert!(terminal
                .backend()
                .buffer()
                .content()
                .iter()
                .any(|cell| cell.bg == theme.selected_date && cell.fg == theme.on_selected_date));
            assert_ne!(theme.selected_date, theme.primary_fill);
        }
    }

    fn event(id: &str, event_type: &str) -> ImportantEventItem {
        ImportantEventItem {
            id: id.to_string(),
            name: id.to_string(),
            event_type: event_type.to_string(),
            source_type: "contest_ddl".to_string(),
            primary_deadline: "2026-08-31T23:59:59+08:00".to_string(),
            deadline_label: Some("截止".to_string()),
            organizer: None,
            official_url: None,
            source_name: None,
            source_url: None,
            categories: Vec::new(),
            tags: Vec::new(),
            level: None,
            location: None,
            status: None,
            description: None,
            eligibility: None,
            notes: None,
            region: None,
            mode: None,
            published_at: None,
            stale: false,
            archived: false,
        }
    }

    #[test]
    fn month_calendar_marks_conferences_and_other_important_events() {
        let mut app = App::new(false);
        app.calendar_month = NaiveDate::from_ymd_opt(2026, 8, 1).unwrap();
        app.important_events = Some(ImportantEventsResponse {
            fetched_at: "2026-08-31T00:00:00+08:00".to_string(),
            source: "fixture".to_string(),
            used_backup: false,
            items: vec![
                event("conference", "conference"),
                event("contest", "competition"),
            ],
        });
        let backend = TestBackend::new(140, 18);
        let mut terminal = Terminal::new(backend).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), &app, &crate::theme::LIGHT))
            .unwrap();
        let rendered = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "");
        assert!(rendered.contains("会1"));
        assert!(rendered.contains("事1"));
        assert!(rendered.contains("会=会议"));
    }

    #[test]
    fn month_calendar_marks_and_lists_explicitly_loaded_custom_entries() {
        use where_to_study_lib::models::{DeadlineCalendarResponse, DeadlineItem};

        let mut app = App::new(false);
        app.calendar_month = NaiveDate::from_ymd_opt(2026, 8, 1).unwrap();
        let request = app.custom_calendar.begin().unwrap();
        app.custom_calendar.finish(
            request,
            Ok(DeadlineCalendarResponse {
                start_date: "2026-08-01".into(),
                end_date: "2026-08-31".into(),
                fetched_at: "2026-08-31T00:00:00+08:00".into(),
                source: "https://example.org/events".into(),
                used_backup: false,
                items: vec![DeadlineItem {
                    id: "custom:demo".into(),
                    name: "校内市集".into(),
                    event_type: "custom".into(),
                    source_type: "custom".into(),
                    primary_deadline: "2026-08-14T19:00:00Z".into(),
                    organizer: None,
                    official_url: None,
                    source_name: None,
                    source_url: None,
                }],
            }),
        );
        let mut terminal = Terminal::new(TestBackend::new(104, 16)).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), &app, &crate::theme::LIGHT))
            .unwrap();
        let rendered: String = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect();
        let compact = rendered.replace(' ', "");
        assert!(compact.contains("15·自1"));
        assert!(compact.contains("校内市集"));
        app.calendar_month = NaiveDate::from_ymd_opt(2026, 9, 1).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), &app, &crate::theme::LIGHT))
            .unwrap();
        assert!(!terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "")
            .contains("校内市集"));
    }
}
