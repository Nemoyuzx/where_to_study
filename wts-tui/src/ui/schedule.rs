use chrono::{Datelike, Days, Duration, NaiveDate};
use crossterm::event::{KeyCode, KeyEvent};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::Style;
use ratatui::text::{Line, Span};
use ratatui::widgets::{Borders, Cell, Paragraph, Row, Table, Wrap};
use ratatui::Frame;
use where_to_study_lib::config::{today_in_app_tz, SLOT_TIMES};
use where_to_study_lib::models::Course;
use where_to_study_lib::shared_timetables;
use where_to_study_lib::terminal_schedule::{course_period_end_lines, period_end_lines};

use crate::app::App;
use crate::theme::Theme;

const WEEKDAYS: [&str; 7] = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];

#[derive(Default, PartialEq, Eq)]
enum Page {
    #[default]
    Grid,
    Period,
    Agenda,
}

#[derive(Default)]
pub struct ScheduleView {
    week_offset: i32,
    weekday: Option<usize>,
    slot: usize,
    page: Page,
    scroll: usize,
}

impl ScheduleView {
    fn monday(&self, today: NaiveDate) -> NaiveDate {
        let monday = today - Days::new(u64::from(today.weekday().num_days_from_monday()));
        monday
            .checked_add_signed(Duration::weeks(i64::from(self.week_offset)))
            .unwrap_or(monday)
    }

    fn weekday(&self, today: NaiveDate) -> usize {
        self.weekday
            .unwrap_or(today.weekday().num_days_from_monday() as usize)
    }

    pub fn selected_date(&self, today: NaiveDate) -> NaiveDate {
        self.monday(today)
            .checked_add_days(Days::new(self.weekday(today) as u64))
            .unwrap_or(today)
    }

    pub fn selected_slot(&self) -> usize {
        self.slot
    }

    pub fn key(&mut self, key: KeyEvent, today: NaiveDate) -> bool {
        if !key.modifiers.is_empty() {
            return false;
        }
        match key.code {
            KeyCode::Left | KeyCode::Right => {
                let delta = if key.code == KeyCode::Left { -1 } else { 1 };
                self.week_offset = self.week_offset.saturating_add(delta);
                self.scroll = 0;
            }
            KeyCode::Char(' ') => *self = Self::default(),
            KeyCode::Char('[' | ']') => {
                let day = self.weekday(today);
                self.weekday = Some(if key.code == KeyCode::Char('[') {
                    day.saturating_sub(1)
                } else {
                    (day + 1).min(6)
                });
                self.scroll = 0;
            }
            KeyCode::Enter if self.page == Page::Grid => {
                self.page = Page::Period;
                self.scroll = 0;
            }
            KeyCode::Char('a') => {
                self.page = if self.page == Page::Agenda {
                    Page::Grid
                } else {
                    Page::Agenda
                };
                self.scroll = 0;
            }
            KeyCode::Esc if self.page != Page::Grid => self.page = Page::Grid,
            KeyCode::Up | KeyCode::Down | KeyCode::PageUp | KeyCode::PageDown => {
                let delta = match key.code {
                    KeyCode::Up => -1,
                    KeyCode::Down => 1,
                    KeyCode::PageUp => -5,
                    _ => 5,
                };
                if self.page == Page::Grid {
                    self.slot = self
                        .slot
                        .saturating_add_signed(delta)
                        .min(SLOT_TIMES.len() - 1);
                } else {
                    self.scroll = self.scroll.saturating_add_signed(delta);
                }
            }
            _ => return false,
        }
        true
    }
}

struct Entry<'a> {
    name: &'a str,
    teacher: &'a str,
    room: &'a str,
    first: usize,
    last: usize,
    time: String,
    source: EntrySource<'a>,
}

enum EntrySource<'a> {
    Personal(&'a Course),
    Friend(&'a str),
}

impl Entry<'_> {
    fn occurs(&self, slot: usize) -> bool {
        (self.first..=self.last).contains(&slot)
    }
}

fn entries_on(app: &App, date: NaiveDate) -> Vec<Entry<'_>> {
    let own = app
        .courses_on(date)
        .into_iter()
        .filter(|course| !where_to_study_lib::academic::is_exam(course))
        .map(|course| Entry {
            name: &course.name,
            teacher: &course.teacher,
            room: &course.room,
            first: course.start_slot,
            last: course.end_slot,
            time: if course.time_range.is_empty() {
                match (
                    SLOT_TIMES.get(course.start_slot),
                    SLOT_TIMES.get(course.end_slot),
                ) {
                    (Some((start, _)), Some((_, end))) => format!("{start}–{end}"),
                    _ => "时段未标注".into(),
                }
            } else {
                course.time_range.clone()
            },
            source: EntrySource::Personal(course),
        });
    let friends = shared_timetables::courses_on(&app.shared_timetables, date)
        .into_iter()
        .map(|occurrence| {
            let course = occurrence.course;
            let (start, end) = course.time_range();
            Entry {
                name: &course.name,
                teacher: &course.teacher,
                room: &course.room,
                first: usize::from(course.start_slot),
                last: usize::from(course.end_slot),
                time: format!("{start}–{end}"),
                source: EntrySource::Friend(occurrence.source),
            }
        });
    own.chain(friends).collect()
}

pub fn draw(frame: &mut Frame, area: Rect, app: &mut App, theme: &Theme) {
    let today = today_in_app_tz();
    let monday = app.schedule_view.monday(today);
    let sunday = monday + Days::new(6);
    let weekday = app.schedule_view.weekday(today);
    let day = monday + Days::new(weekday as u64);
    let slot = app.schedule_view.slot;
    let week_title = format!(
        "{}–{} · 公历第{}周 · {}",
        monday.format("%m/%d"),
        sunday.format("%m/%d"),
        monday.iso_week().week(),
        app.schedule_week_on(monday)
            .map_or_else(|| "无教学周".into(), |week| format!("教学第{week}周"))
    );
    let title = match app.schedule_view.page {
        Page::Period => format!("{day} {} · 第{}节", WEEKDAYS[weekday], slot + 1),
        Page::Agenda => format!("周作业与考试 · {week_title}"),
        Page::Grid => week_title,
    };
    let [heading, main, footer] = Layout::vertical([
        Constraint::Length(u16::from(area.height >= 3)),
        Constraint::Min(1),
        Constraint::Length(u16::from(area.height >= 5)),
    ])
    .areas(area);
    frame.render_widget(Line::styled(title, theme.strong_text()), heading);
    let hint = match app.schedule_view.page {
        Page::Grid if area.width < 66 => {
            "←→ 周 · [ ] 日 · x 选分享 · ↑↓ 节 · Enter 详情 · a 周安排"
        }
        Page::Grid => {
            "←→ 切周 · 空格 本周 · [ ] 选星期 · ↑↓ 节次 · Enter 详情 · x 选分享 · a 周安排 · s 分享"
        }
        _ => "Esc 课表 · x 选分享 · ↑↓ / PgUp/PgDn 浏览 · ←→ 切周",
    };
    frame.render_widget(Line::styled(hint, theme.muted_text()), footer);

    match app.schedule_view.page {
        Page::Grid => {
            let preview_height = if main.height >= 10 { 5 } else { 0 };
            let [grid, preview] =
                Layout::vertical([Constraint::Min(1), Constraint::Length(preview_height)])
                    .areas(main);
            draw_grid(frame, grid, app, today, monday, theme);
            if !preview.is_empty() {
                frame.render_widget(
                    Paragraph::new(agenda(app, monday, sunday).join("\n"))
                        .wrap(Wrap { trim: false })
                        .block(
                            theme
                                .card_block()
                                .borders(Borders::ALL)
                                .title("周作业与考试 · a 完整查看"),
                        ),
                    preview,
                );
            }
        }
        Page::Period => {
            let mut rows: Vec<_> = entries_on(app, day)
                .into_iter()
                .filter(|entry| entry.occurs(slot))
                .flat_map(|entry| {
                    let (name, period_ends) = match entry.source {
                        EntrySource::Personal(course) => {
                            (entry.name.to_owned(), course_period_end_lines(course))
                        }
                        EntrySource::Friend(name) => (
                            format!("好友 {name} · {}", entry.name),
                            period_end_lines(entry.first, entry.last),
                        ),
                    };
                    [
                        name,
                        format!(
                            "{} · {} · {}",
                            entry.time,
                            if entry.teacher.is_empty() {
                                "教师未标注"
                            } else {
                                entry.teacher
                            },
                            if entry.room.is_empty() {
                                "地点未标注"
                            } else {
                                entry.room
                            },
                        ),
                    ]
                    .into_iter()
                    .chain(period_ends)
                })
                .collect();
            if rows.is_empty() {
                rows.push("这一节没有排课。".into());
            }
            draw_list(frame, main, rows, &mut app.schedule_view.scroll, theme);
        }
        Page::Agenda => {
            let rows = agenda(app, monday, sunday);
            draw_list(frame, main, rows, &mut app.schedule_view.scroll, theme);
        }
    }
}

fn agenda(app: &App, monday: NaiveDate, sunday: NaiveDate) -> Vec<String> {
    let mut rows = app.cloud.deadline_lines(monday, sunday);
    rows.iter_mut()
        .for_each(|line| line.insert_str(0, "作业 · "));
    rows.extend(app.exam_agenda(monday, 7));
    rows
}

fn draw_grid(
    frame: &mut Frame,
    area: Rect,
    app: &App,
    today: NaiveDate,
    monday: NaiveDate,
    theme: &Theme,
) {
    let selected_day = app.schedule_view.weekday(today);
    let selected_slot = app.schedule_view.slot;
    let days = if area.width >= 83 {
        0..7
    } else {
        selected_day..selected_day + 1
    };
    let bordered = area.width >= 18 && area.height >= 5;
    let mut card = theme.card_block();
    if bordered {
        card = card.borders(Borders::ALL);
    }
    if app.schedule.is_none() {
        card = card.title("尚未获取本人课表 · r 获取 · s 分享");
    }
    let inner = card.inner(area);
    if inner.is_empty() {
        return;
    }
    let header_height = u16::from(inner.height >= 2);
    let viewport = inner.height.saturating_sub(header_height);
    let days: Vec<_> = days
        .map(|index| {
            let day = monday + Days::new(index as u64);
            (index, day, entries_on(app, day))
        })
        .collect();
    let widths = std::iter::once(Constraint::Length(if inner.width >= 28 { 9 } else { 3 }))
        .chain(days.iter().map(|_| Constraint::Fill(1)));
    let header = Row::new(std::iter::once(Cell::from("节")).chain(days.iter().map(
        |&(index, date, _)| {
            let label = if days.len() == 1 {
                format!("{} {}", WEEKDAYS[index], date.format("%m/%d"))
            } else {
                format!("{}", date.format("%m/%d"))
            };
            Cell::from(label).style(if index == selected_day {
                theme.primary_selected()
            } else if date == today {
                theme.primary_text()
            } else {
                theme.muted_text()
            })
        },
    )))
    .height(header_height);
    let rows: Vec<_> = SLOT_TIMES
        .iter()
        .enumerate()
        .map(|(slot, (time, _))| {
            let mut height = 1;
            let label = if inner.width >= 28 {
                format!("{:02} {time}", slot + 1)
            } else {
                format!("{:02}", slot + 1)
            };
            let cells = std::iter::once(Cell::from(label).style(if slot == selected_slot {
                theme.primary_selected()
            } else {
                theme.muted_text()
            }))
            .chain(days.iter().map(|(index, _, entries)| {
                let (friends, own): (Vec<_>, Vec<_>) = entries
                    .iter()
                    .filter(|entry| entry.occurs(slot))
                    .partition(|entry| matches!(&entry.source, EntrySource::Friend(_)));
                let mut lines = Vec::new();
                let own_names = own
                    .iter()
                    .map(|entry| entry.name)
                    .collect::<Vec<_>>()
                    .join("、");
                let friend_names = friends
                    .iter()
                    .map(|entry| entry.name)
                    .collect::<Vec<_>>()
                    .join("、");
                if !own.is_empty() && !friends.is_empty() && viewport < 2 {
                    lines.push(Line::from(format!("{own_names} · 友 {friend_names}")));
                } else {
                    if !own.is_empty() {
                        lines.push(Line::from(own_names));
                    }
                    if !friends.is_empty() {
                        lines.push(Line::from(format!("友 {friend_names}")));
                    }
                }
                height = height.max(lines.len() as u16);
                Cell::from(ratatui::text::Text::from(lines)).style(
                    if *index == selected_day && slot == selected_slot {
                        theme.primary_selected()
                    } else {
                        theme.primary_text()
                    },
                )
            }))
            .collect::<Vec<_>>();
            (Row::new(cells).height(height), height)
        })
        .collect();
    let mut height = rows[selected_slot].1;
    let mut first = selected_slot;
    while first > 0 && height + rows[first - 1].1 <= viewport {
        first -= 1;
        height += rows[first].1;
    }
    let table = Table::new(rows.into_iter().skip(first).map(|(row, _)| row), widths).block(card);
    let table = if header_height > 0 {
        table.header(header)
    } else {
        table
    };
    frame.render_widget(table, area);
}

fn draw_list(frame: &mut Frame, area: Rect, rows: Vec<String>, scroll: &mut usize, theme: &Theme) {
    let card = if area.width >= 18 && area.height >= 5 {
        theme.card_block().borders(Borders::ALL)
    } else {
        theme.card_block()
    };
    let inner = card.inner(area);
    if inner.is_empty() {
        return;
    }
    let mut lines = Vec::new();
    let width = usize::from(inner.width);
    for row in rows {
        let row = Span::raw(row);
        let mut line = String::new();
        let mut columns = 0;
        for grapheme in row.styled_graphemes(Style::default()) {
            let size = Span::raw(grapheme.symbol).width();
            if size > width {
                continue;
            }
            if columns + size > width {
                lines.push(Line::from(std::mem::take(&mut line)));
                columns = 0;
            }
            line.push_str(grapheme.symbol);
            columns += size;
        }
        lines.push(Line::from(line));
    }
    let visible = usize::from(inner.height);
    *scroll = (*scroll).min(lines.len().saturating_sub(visible));
    frame.render_widget(
        Paragraph::new(
            lines
                .into_iter()
                .skip(*scroll)
                .take(visible)
                .collect::<Vec<_>>(),
        )
        .block(card),
        area,
    );
}
#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::{backend::TestBackend, Terminal};
    use where_to_study_lib::models::{Course, ScheduleResponse};

    fn key(app: &mut App, code: KeyCode) {
        assert!(app.schedule_view.key(
            KeyEvent::new(code, crossterm::event::KeyModifiers::NONE),
            today_in_app_tz(),
        ));
    }

    fn render(app: &mut App, width: u16, height: u16) -> String {
        let mut terminal = Terminal::new(TestBackend::new(width, height)).unwrap();
        terminal
            .draw(|frame| draw(frame, frame.area(), app, &crate::theme::LIGHT))
            .unwrap();
        terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "")
    }

    #[test]
    fn beta_grid_and_detail_show_enabled_friend_courses_at_their_actual_periods() {
        use where_to_study_lib::schedule_share::SharedTimetable;
        use where_to_study_lib::shared_timetables::SharedSchedule;

        let mut app = App::new(false);
        let monday = app.schedule_view.monday(today_in_app_tz());
        app.schedule_view.weekday = Some(0);
        app.schedule = Some(ScheduleResponse {
            term_start_date: monday.to_string(),
            courses: vec![Course {
                name: "本人".into(),
                weekday: 1,
                start_slot: 0,
                end_slot: 0,
                week_numbers: vec![1],
                ..Course::default()
            }],
            ..ScheduleResponse::default()
        });
        let fixture = include_str!("../../../contracts/v1/fixtures/schedule-share-v1.txt")
            .replace("2026-09-07", &monday.to_string());
        app.shared_timetables.push(SharedSchedule {
            name: "备注小林".into(),
            enabled: true,
            timetable: SharedTimetable::decode(&fixture).unwrap(),
        });
        for (width, height) in [(32, 3), (32, 8), (100, 26)] {
            let visible = render(&mut app, width, height);
            assert!(visible.contains("本人"), "{visible}");
            assert!(visible.contains("友数学"), "{visible}");
        }
        key(&mut app, KeyCode::Enter);
        let detail = render(&mut app, 42, 14);
        assert!(detail.contains("好友备注小林"));
        assert!(detail.contains("张老师") && detail.contains("教1"));
        for line in ["第1节08:45·课间5分钟", "第2节09:35"] {
            assert!(detail.contains(line), "{detail}");
        }
        assert_eq!(detail.matches("每节下课时间").count(), 2);
        assert_eq!(detail.matches("课间").count(), 1);
        key(&mut app, KeyCode::Esc);
        app.shared_timetables[0].enabled = false;
        assert!(!render(&mut app, 100, 26).contains("数学"));
    }

    #[test]
    fn narrow_grid_can_reach_period_fourteen_and_scroll_full_details() {
        let today = today_in_app_tz();
        let mut app = App::new(false);
        let monday = app.schedule_view.monday(today);
        app.schedule = Some(ScheduleResponse {
            term_start_date: monday.to_string(),
            courses: vec![Course {
                name: format!("{}课程末尾", "很长的中文课程名".repeat(6)),
                weekday: i64::from(today.weekday().number_from_monday()),
                start_slot: 13,
                end_slot: 13,
                week_numbers: vec![1],
                teacher: "示例教师".into(),
                room: "完整教室".into(),
                ..Course::default()
            }],
            ..ScheduleResponse::default()
        });
        for _ in 0..3 {
            key(&mut app, KeyCode::PageDown);
        }
        assert!(render(&mut app, 32, 6).contains("14"));
        key(&mut app, KeyCode::Enter);
        let detail = render(&mut app, 32, 6);
        assert!(detail.contains("第14节"));
        for _ in 0..4 {
            key(&mut app, KeyCode::PageDown);
        }
        let bottom = render(&mut app, 32, 6);
        assert!(bottom.contains("每节下课时间第14节20:55"), "{bottom}");
        assert!(!bottom.contains("课间"));
        key(&mut app, KeyCode::Up);
        let metadata = render(&mut app, 32, 6);
        assert!(metadata.contains("示例教师"));
        assert!(metadata.contains("完整教室"));
        key(&mut app, KeyCode::Esc);
        key(&mut app, KeyCode::Char(' '));
        assert_eq!(app.schedule_view.slot, 0);
    }

    #[test]
    fn shifting_week_changes_assignments_and_dated_exams_without_moving_the_month() {
        use where_to_study_lib::academic::{ExamArrangement, ExamSchedule};
        use where_to_study_lib::models::AssignmentDeadlineItem;
        let mut app = App::new(false);
        let first = app.schedule_view.monday(today_in_app_tz());
        let next = first + Days::new(7);
        let month = app.calendar_month;
        let due = |day, name: &str| AssignmentDeadlineItem {
            course_id: None,
            id: name.into(),
            title: name.into(),
            course_name: None,
            deadline: format!("{day} 20:00:00"),
            status: None,
        };
        app.cloud.catalogue = Some(crate::cloud_sync::sample_catalogue(vec![
            due(first, "本周作业"),
            due(next, "下周作业"),
        ]));
        app.schedule = Some(ScheduleResponse {
            exam_schedule: Some(ExamSchedule {
                status: "fresh".into(),
                message: "部分考试日期或时间待定".into(),
                items: vec![
                    ExamArrangement {
                        name: "本周考试".into(),
                        date: first.to_string(),
                        time_text: "具体时间待公布".into(),
                        ..Default::default()
                    },
                    ExamArrangement {
                        name: "下周考试".into(),
                        date: next.to_string(),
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
        key(&mut app, KeyCode::Char('a'));
        let current = render(&mut app, 80, 15);
        assert!(current.contains("本周作业") && current.contains("本周考试"));
        assert!(current.contains("具体时间待公布"));
        assert!(!current.contains("部分考试日期或时间待定") && !current.contains("无日期考试"));
        assert!(!current.contains("下周作业") && !current.contains("下周考试"));
        key(&mut app, KeyCode::Right);
        let upcoming = render(&mut app, 80, 15);
        assert!(upcoming.contains("下周作业") && upcoming.contains("下周考试"));
        assert!(!upcoming.contains("本周作业") && !upcoming.contains("本周考试"));
        key(&mut app, KeyCode::Left);
        assert_eq!(app.schedule_view.monday(today_in_app_tz()), first);
        assert_eq!(app.calendar_month, month);
    }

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
                    event_kind: Some("course".into()),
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
            .draw(|frame| draw(frame, frame.area(), &mut app, &crate::theme::LIGHT))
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

        key(&mut app, KeyCode::Down);
        key(&mut app, KeyCode::Down);
        key(&mut app, KeyCode::Enter);
        let detail = render(&mut app, 45, 9);
        for line in ["每节下课时间", "第3节10:35·课间5分钟", "第4节11:25"] {
            assert!(detail.contains(line), "{detail}");
        }
        assert!(!detail.contains("ExamX"));
    }
}
