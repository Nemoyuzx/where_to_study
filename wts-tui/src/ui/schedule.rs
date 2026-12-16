use chrono::{Datelike, Duration};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Modifier, Style};
use ratatui::widgets::{Borders, Cell, Paragraph, Row, Table, Wrap};
use ratatui::Frame;
use where_to_study_lib::config::{today_in_app_tz, SLOT_TIMES};
use where_to_study_lib::shared_timetables;

use crate::app::App;
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, area: Rect, app: &App, theme: &Theme) {
    let Some(_) = &app.schedule else {
        let msg =
            Paragraph::new("尚未获取课表。请在设置页登录并刷新，或按 r 获取。按 s 打开课表分享。")
                .block(theme.card_block().borders(Borders::ALL).title("周课表"))
                .style(theme.muted_text());
        frame.render_widget(msg, area);
        return;
    };

    // Build the week grid: 7 days x 14 slots
    let today = today_in_app_tz();
    let monday = today
        .checked_sub_days(chrono::Days::new(
            today.weekday().num_days_from_monday() as u64
        ))
        .unwrap_or(today);
    let week = app.schedule_week_on(today);
    let chunks = Layout::vertical([Constraint::Min(6), Constraint::Length(7)]).split(area);
    let days = (0..7)
        .map(|offset| {
            let day = monday + Duration::days(offset);
            let mut courses = app.courses_on(day);
            courses.retain(|course| !where_to_study_lib::academic::is_exam(course));
            (day, courses)
        })
        .collect::<Vec<_>>();

    let mut header = vec![Cell::from("节次").style(theme.strong_text())];
    for &(day, _) in &days {
        let is_today = day == today;
        let mut label = format!("{}", day.format("%m/%d"));
        let shared = shared_timetables::courses_on(&app.shared_timetables, day).len();
        if is_today {
            label = format!("▶ {label}");
        }
        if shared > 0 {
            label.push('友');
        }
        header.push(Cell::from(label).style(if is_today {
            Style::default()
                .fg(theme.primary)
                .add_modifier(Modifier::BOLD)
        } else {
            theme.muted_text()
        }));
    }

    let mut rows = vec![Row::new(header).style(theme.strong_text())];
    for (slot_index, (start, end)) in SLOT_TIMES.iter().enumerate() {
        let mut cells = vec![Cell::from(format!("{} {}", start, end)).style(theme.muted_text())];
        for (day, courses) in &days {
            let names = courses
                .iter()
                .filter(|c| c.start_slot <= slot_index && c.end_slot >= slot_index)
                .map(|c| c.name.as_str())
                .collect::<Vec<_>>();
            if names.is_empty() {
                cells.push(Cell::from(""));
            } else {
                let is_today = *day == today;
                cells.push(Cell::from(names.join(",")).style(if is_today {
                    theme.primary_selected()
                } else {
                    Style::default().fg(theme.primary)
                }));
            }
        }
        rows.push(Row::new(cells));
    }

    let widths = [
        Constraint::Length(12),
        Constraint::Length(10),
        Constraint::Length(10),
        Constraint::Length(10),
        Constraint::Length(10),
        Constraint::Length(10),
        Constraint::Length(10),
        Constraint::Length(10),
    ];
    let table =
        Table::new(rows, widths).block(theme.card_block().borders(Borders::ALL).title(format!(
            "本周课程 · 公历第 {} 周 · {} · s 课表分享",
            today.iso_week().week(),
            week.map_or_else(|| "教学周范围外".into(), |week| format!("教学第 {week} 周"))
        )));

    frame.render_widget(table, chunks[0]);
    let agenda = app.exam_agenda(monday, 7);
    let scroll = app
        .schedule_agenda_scroll
        .min(agenda.len().saturating_sub(1))
        .min(u16::MAX as usize) as u16;
    frame.render_widget(
        Paragraph::new(agenda.join("\n"))
            .wrap(Wrap { trim: false })
            .scroll((scroll, 0))
            .block(
                theme
                    .card_block()
                    .borders(Borders::ALL)
                    .title("本周考试与待定安排 · 真实时间 · ↑↓ 浏览"),
            ),
        chunks[1],
    );
}

#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::{backend::TestBackend, Terminal};
    use where_to_study_lib::models::{Course, ScheduleResponse};

    #[test]
    fn the_week_grid_keeps_multi_period_lessons_and_excludes_exact_date_exams() {
        let today = today_in_app_tz();
        let weekday = i64::from(today.weekday().number_from_monday());
        let mut app = App::new(false);
        app.schedule = Some(ScheduleResponse {
            term_start_date: (today - Duration::weeks(2)).to_string(),
            courses: vec![
                Course {
                    name: "LessonX".into(),
                    start_slot: 2,
                    end_slot: 3,
                    weekday,
                    week_numbers: vec![2, 3, 4],
                    ..Default::default()
                },
                Course {
                    name: "ExamX".into(),
                    event_kind: Some("exam".into()),
                    event_date: Some(today.to_string()),
                    ..Default::default()
                },
            ],
            ..Default::default()
        });
        let mut terminal = Terminal::new(TestBackend::new(100, 32)).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), &app, &crate::theme::LIGHT))
            .unwrap();
        let rendered = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>();
        assert_eq!(rendered.matches("LessonX").count(), 2);
        assert!(!rendered.contains("ExamX"));
    }
}
