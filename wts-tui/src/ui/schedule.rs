use chrono::{Datelike, Duration};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Modifier, Style};
use ratatui::widgets::{Borders, Cell, Paragraph, Row, Table, Wrap};
use ratatui::Frame;
use where_to_study_lib::config::{today_in_app_tz, SLOT_TIMES};

use crate::app::App;
use crate::theme::Theme;

pub fn draw(frame: &mut Frame, area: Rect, app: &App, theme: &Theme) {
    let Some(_) = &app.schedule else {
        let msg = Paragraph::new("尚未获取课表。请在设置页登录并刷新，或按 r 获取。")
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

    let mut header = vec![Cell::from("节次").style(theme.strong_text())];
    for offset in 0..7 {
        let day = monday + Duration::days(offset);
        let is_today = day == today;
        let mut label = format!("{}", day.format("%m/%d"));
        if is_today {
            label = format!("▶ {label}");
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
        for offset in 0..7 {
            let day = monday + Duration::days(offset);
            let courses: Vec<&where_to_study_lib::models::Course> = app
                .courses_on(day)
                .into_iter()
                .filter(|c| !where_to_study_lib::academic::is_exam(c))
                .filter(|c| c.start_slot <= slot_index && c.end_slot >= slot_index)
                .collect();
            if courses.is_empty() {
                cells.push(Cell::from(""));
            } else {
                let is_today = day == today;
                let name = courses
                    .iter()
                    .map(|c| c.name.clone())
                    .collect::<Vec<_>>()
                    .join(",");
                cells.push(Cell::from(name).style(if is_today {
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
            "本周课程 · 公历第 {} 周 · {}",
            today_in_app_tz().iso_week().week(),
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
                    .title("本周考试 · 真实时间 · ↑↓ 浏览"),
            ),
        chunks[1],
    );
}

#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::{backend::TestBackend, Terminal};
    use where_to_study_lib::{
        academic::{ExamArrangement, ExamSchedule},
        models::ScheduleResponse,
    };

    #[test]
    fn week_agenda_shows_only_exams_with_dates_in_that_week() {
        let today = today_in_app_tz();
        let mut app = App::new(false);
        let monday = today - Duration::days(i64::from(today.weekday().num_days_from_monday()));
        app.schedule = Some(ScheduleResponse {
            term_start_date: monday.to_string(),
            exam_schedule: Some(ExamSchedule {
                status: "fresh".into(),
                message: "部分考试日期或时间待定".into(),
                items: vec![
                    ExamArrangement {
                        name: "本周考试".into(),
                        date: today.to_string(),
                        time_text: "具体时间待公布".into(),
                        ..Default::default()
                    },
                    ExamArrangement {
                        name: "下周考试".into(),
                        date: (today + Duration::days(7)).to_string(),
                        ..Default::default()
                    },
                    ExamArrangement {
                        name: "无日期考试".into(),
                        ..Default::default()
                    },
                ],
                ..Default::default()
            }),
            ..Default::default()
        });
        let mut terminal = Terminal::new(TestBackend::new(100, 30)).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), &app, &crate::theme::LIGHT))
            .unwrap();
        let visible = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "");
        assert!(visible.contains("本周考试") && visible.contains("具体时间待公布"));
        assert!(!visible.contains("下周考试"));
        assert!(!visible.contains("部分考试日期或时间待定") && !visible.contains("无日期考试"));
    }
}
