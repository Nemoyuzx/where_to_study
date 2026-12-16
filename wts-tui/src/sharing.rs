use std::fs::File;
use std::path::Path;

use chrono::{Datelike, Duration, NaiveDate};
use crossterm::event::{KeyCode, KeyEvent, KeyModifiers};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{BorderType, Borders, Paragraph};
use ratatui::Frame;
use where_to_study_lib::config::today_in_app_tz;
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::models::ScheduleResponse;
use where_to_study_lib::schedule_share::{selectable_names, SharedTimetable};
use where_to_study_lib::shared_timetables::{
    courses_on, normalize_name, SharedSchedule, SharedTimetableStore,
};

use crate::{app::App, theme::Theme};

enum Screen {
    Browse,
    ImportFile,
    ImportName(SharedTimetable),
    Preview {
        name: String,
        timetable: SharedTimetable,
    },
    Clear,
    ExportCourse,
    ExportFile(SharedTimetable),
}

enum Notice {
    Success(&'static str),
    Error(String),
}

pub struct SharingPanel {
    screen: Screen,
    date: NaiveDate,
    selected: usize,
    scroll: usize,
    input: String,
    notice: Option<Notice>,
    preview_drawn: bool,
}

impl SharingPanel {
    pub fn new(calendar_month: Option<NaiveDate>) -> Self {
        let today = today_in_app_tz();
        let date = calendar_month
            .filter(|month| month.year() != today.year() || month.month() != today.month());
        Self {
            screen: Screen::Browse,
            date: date.unwrap_or(today),
            selected: 0,
            scroll: 0,
            input: String::new(),
            notice: None,
            preview_drawn: false,
        }
    }

    pub fn key(&mut self, key: KeyEvent, app: &mut App) -> bool {
        if key.code == KeyCode::Esc {
            if matches!(self.screen, Screen::Browse) {
                return false;
            }
            self.screen = Screen::Browse;
            self.input.clear();
            self.notice = None;
            self.scroll = 0;
            return true;
        }
        match &self.screen {
            Screen::Browse => self.browse_key(key, app),
            Screen::Preview { .. } | Screen::Clear => {
                if key.code == KeyCode::Char('y') && self.preview_drawn {
                    self.submit(app);
                } else if key.code == KeyCode::Down {
                    self.scroll = self.scroll.saturating_add(1);
                } else if key.code == KeyCode::Up {
                    self.scroll = self.scroll.saturating_sub(1);
                }
            }
            _ => match key.code {
                KeyCode::Enter => self.submit(app),
                KeyCode::Down if matches!(self.screen, Screen::ExportCourse) => {
                    self.scroll = self.scroll.saturating_add(1);
                }
                KeyCode::Up if matches!(self.screen, Screen::ExportCourse) => {
                    self.scroll = self.scroll.saturating_sub(1);
                }
                KeyCode::Backspace => {
                    self.input.pop();
                }
                KeyCode::Char('u') if key.modifiers == KeyModifiers::CONTROL => self.input.clear(),
                KeyCode::Char(c) if !c.is_control() && self.input.len() + c.len_utf8() <= 4096 => {
                    self.input.push(c)
                }
                _ => {}
            },
        }
        true
    }

    fn browse_key(&mut self, key: KeyEvent, app: &mut App) {
        match key.code {
            KeyCode::Left | KeyCode::Right | KeyCode::PageUp | KeyCode::PageDown => {
                let days = match key.code {
                    KeyCode::Left => -1,
                    KeyCode::Right => 1,
                    KeyCode::PageUp => -7,
                    _ => 7,
                };
                self.date = self
                    .date
                    .checked_add_signed(Duration::days(days))
                    .unwrap_or(self.date);
                self.scroll = 0;
            }
            KeyCode::Up => self.selected = self.selected.saturating_sub(1),
            KeyCode::Down => {
                self.selected =
                    (self.selected + 1).min(app.shared_timetables.len().saturating_sub(1))
            }
            KeyCode::Char('j') => self.scroll = self.scroll.saturating_add(1),
            KeyCode::Char('k') => self.scroll = self.scroll.saturating_sub(1),
            KeyCode::Char('i') => {
                self.input.clear();
                self.notice = None;
                self.screen = Screen::ImportFile;
            }
            KeyCode::Char('c') if !app.shared_timetables.is_empty() => {
                self.preview_drawn = false;
                self.notice = None;
                self.screen = Screen::Clear;
            }
            KeyCode::Char('e') if app.schedule.is_some() => {
                self.input.clear();
                self.notice = None;
                self.scroll = 0;
                self.screen = Screen::ExportCourse;
            }
            KeyCode::Char('e') => {
                self.notice = Some(Notice::Error("先刷新本人课表，再离线导出。".into()));
            }
            KeyCode::Char('r') => match SharedTimetableStore::open().and_then(|store| store.load())
            {
                Ok(entries) => {
                    app.shared_timetables = entries;
                    self.selected = self
                        .selected
                        .min(app.shared_timetables.len().saturating_sub(1));
                    self.notice = None;
                }
                Err(error) => self.notice = Some(Notice::Error(error.message)),
            },
            KeyCode::Char(' ') => {
                if let Some(entry) = app.shared_timetables.get(self.selected) {
                    match SharedTimetableStore::open()
                        .and_then(|store| store.set_enabled(&entry.name, !entry.enabled))
                    {
                        Ok(entries) => {
                            app.shared_timetables = entries;
                            self.notice = None;
                            self.scroll = 0;
                        }
                        Err(error) => self.notice = Some(Notice::Error(error.message)),
                    }
                }
            }
            _ => {}
        }
    }

    fn submit(&mut self, app: &mut App) {
        let result: ServiceResult<Screen> = match &self.screen {
            Screen::Browse => return,
            Screen::ImportFile => read_file(Path::new(self.input.trim())).map(Screen::ImportName),
            Screen::ImportName(timetable) => {
                normalize_name(&self.input).map(|name| Screen::Preview {
                    name: name.to_string(),
                    timetable: timetable.clone(),
                })
            }
            Screen::Preview { name, timetable } => SharedTimetableStore::open()
                .and_then(|store| store.add(name, timetable.clone()))
                .map(|entries| {
                    app.shared_timetables = entries;
                    self.selected = app.shared_timetables.len().saturating_sub(1);
                    Screen::Browse
                }),
            Screen::Clear => SharedTimetableStore::open()
                .and_then(|store| store.clear())
                .map(|()| {
                    app.shared_timetables.clear();
                    self.selected = 0;
                    Screen::Browse
                }),
            Screen::ExportCourse => {
                let names = if self.input.trim().is_empty() {
                    Vec::new()
                } else {
                    vec![self.input.clone()]
                };
                app.schedule
                    .as_ref()
                    .ok_or_else(|| ServiceError::new("没有本人课表。"))
                    .and_then(|schedule| SharedTimetable::from_schedule(schedule, &names))
                    .map(Screen::ExportFile)
            }
            Screen::ExportFile(timetable) => timetable
                .write_new(Path::new(self.input.trim()))
                .map(|_| Screen::Browse),
        };
        match result {
            Ok(screen) => {
                self.notice = match self.screen {
                    Screen::Preview { .. } => {
                        Some(Notice::Success("已导入，按空格显示选中的课表。"))
                    }
                    Screen::Clear => Some(Notice::Success("已清除全部好友课表。")),
                    Screen::ExportFile(_) => Some(Notice::Success("已创建 WTS1 文本文件。")),
                    _ => None,
                };
                self.screen = screen;
                self.input.clear();
                self.preview_drawn = false;
                self.scroll = 0;
            }
            Err(error) => self.notice = Some(Notice::Error(error.message)),
        }
    }

    pub fn draw(
        &mut self,
        frame: &mut Frame,
        entries: &[SharedSchedule],
        schedule: Option<&ScheduleResponse>,
        theme: &Theme,
    ) {
        let area = frame.area();
        let bordered = area.width >= 28 && area.height >= 12;
        let mut card = theme.card_block();
        if bordered {
            card = card.borders(Borders::ALL).border_type(BorderType::Rounded);
        }
        let inner = card.inner(area);
        frame.render_widget(card, area);

        let hints = key_hints(self.shortcuts(), inner.width, theme);
        let body_min = match self.screen {
            Screen::Browse => 4,
            Screen::Preview { .. } => 3,
            _ => 2,
        };
        let notice = match &self.notice {
            Some(Notice::Success(text)) => wrap_text(
                text,
                inner.width,
                theme.primary_text().add_modifier(Modifier::BOLD),
            ),
            Some(Notice::Error(text)) => wrap_text(text, inner.width, theme.danger_text()),
            None => Vec::new(),
        };
        let ancillary = inner.height.saturating_sub(2 + body_min);
        let notice_height = (notice.len() as u16)
            .min(2)
            .min(ancillary.saturating_sub(1));
        let footer_height = (hints.len() as u16).min(ancillary - notice_height);
        let [title, tabs, body, status, footer] = Layout::vertical([
            Constraint::Length(1),
            Constraint::Length(1),
            Constraint::Min(0),
            Constraint::Length(notice_height),
            Constraint::Length(footer_height),
        ])
        .areas(inner);

        frame.render_widget(
            Paragraph::new(Span::styled("课表分享", theme.strong_text())),
            title,
        );
        frame.render_widget(
            Paragraph::new(self.mode_tabs(tabs.width, theme)).block(theme.control_block()),
            tabs,
        );
        frame.render_widget(Paragraph::new(notice), status);
        frame.render_widget(Paragraph::new(hints).block(theme.control_block()), footer);

        self.preview_drawn = false;
        if body.is_empty() {
            return;
        }
        match &self.screen {
            Screen::Browse => self.draw_friends(frame, body, entries, theme),
            Screen::Clear => {
                let question = format!("清除全部 {} 份本地好友课表？", entries.len());
                let lines = wrap_text(&question, body.width, theme.danger_text());
                self.preview_drawn = footer_height > 0
                    && usize::from(body.height) >= lines.len()
                    && body.width >= 14;
                frame.render_widget(Paragraph::new(lines), body);
            }
            Screen::Preview { name, timetable } => {
                let [heading, summary, courses] = Layout::vertical([
                    Constraint::Length(1),
                    Constraint::Length(1),
                    Constraint::Min(0),
                ])
                .areas(body);
                frame.render_widget(
                    Line::styled(format!("导入预览 · {name}"), theme.strong_text()),
                    heading,
                );
                frame.render_widget(
                    Line::from(format!(
                        "默认隐藏 · {} · {} 条排课",
                        timetable.start(),
                        timetable.courses().len(),
                    )),
                    summary,
                );
                let rows = timetable.courses().iter().map(|course| {
                    let (start, end) = course.time_range();
                    format!(
                        "周{} {start}–{end} · {} · {} · 教学周 {:?}",
                        course.weekday,
                        course.name,
                        course.room,
                        course.weeks()
                    )
                });
                draw_scrolling_lines(frame, courses, rows, &mut self.scroll);
                self.preview_drawn = footer_height > 0 && courses.height > 0 && body.width >= 20;
            }
            screen => {
                let (label, detail) = match screen {
                    Screen::ImportFile => ("读取分享文件", "输入 WTS1 文本文件路径"),
                    Screen::ImportName(_) => ("填写好友备注", "备注仅保存在本机"),
                    Screen::ExportCourse => {
                        ("选择本人课程", "留空分享本学期全部课程，或填写精确课程名")
                    }
                    Screen::ExportFile(_) => ("保存分享文件", "WTS1 文本为明文，已有文件不会覆盖"),
                    _ => unreachable!(),
                };
                let details = wrap_text(detail, body.width, theme.muted_text());
                let detail_height = (details.len() as u16).min(body.height.saturating_sub(2));
                let [heading, input, help, names] = Layout::vertical([
                    Constraint::Length(1),
                    Constraint::Length(1),
                    Constraint::Length(detail_height),
                    Constraint::Min(0),
                ])
                .areas(body);
                frame.render_widget(Line::styled(label, theme.strong_text()), heading);
                self.draw_input(frame, input, theme);
                frame.render_widget(Paragraph::new(details), help);
                if matches!(screen, Screen::ExportCourse) {
                    if let Some(schedule) = schedule {
                        draw_scrolling_lines(
                            frame,
                            names,
                            selectable_names(schedule),
                            &mut self.scroll,
                        );
                    }
                }
            }
        }
    }

    fn mode_tabs(&self, width: u16, theme: &Theme) -> Line<'static> {
        let active = match self.screen {
            Screen::ExportCourse | Screen::ExportFile(_) => 0,
            Screen::ImportFile | Screen::ImportName(_) | Screen::Preview { .. } => 1,
            Screen::Browse | Screen::Clear => 2,
        };
        let labels = if width >= 24 {
            [" 分享 ", " 导入 ", " 好友 "]
        } else {
            ["分享", "导入", "好友"]
        };
        let selected = theme
            .primary_selected()
            .add_modifier(Modifier::BOLD | Modifier::UNDERLINED);
        if width < 14 {
            return Line::styled(labels[active], selected);
        }
        let muted = theme.muted_text();
        let separator = Span::styled(if width >= 18 { " / " } else { "/" }, muted);
        let mut tabs = Vec::new();
        for (index, label) in labels.into_iter().enumerate() {
            if index != 0 {
                tabs.push(separator.clone());
            }
            tabs.push(Span::styled(
                label,
                if index == active { selected } else { muted },
            ));
        }
        Line::from(tabs)
    }

    fn shortcuts(&self) -> &'static [(&'static str, &'static str)] {
        match self.screen {
            Screen::Browse => &[
                ("e", "分享"),
                ("i", "导入"),
                ("Esc", "返回"),
                ("↑↓", "选好友"),
                ("空格", "显隐"),
                ("←→", "日期"),
                ("PgUp/PgDn", "切周"),
                ("j/k", "滚动课程"),
                ("r", "重读"),
                ("c", "清除"),
            ],
            Screen::Clear => &[("y", "确认清除"), ("Esc", "取消")],
            Screen::Preview { .. } => &[("y", "确认导入"), ("Esc", "取消"), ("↑↓", "浏览")],
            Screen::ImportFile => &[("Enter", "读取"), ("Esc", "返回"), ("Ctrl+U", "清空")],
            Screen::ImportName(_) => &[("Enter", "预览"), ("Esc", "返回"), ("Ctrl+U", "清空")],
            Screen::ExportCourse => &[
                ("Enter", "下一步"),
                ("Esc", "返回"),
                ("↑↓", "浏览课程名"),
                ("Ctrl+U", "清空"),
            ],
            Screen::ExportFile(_) => &[("Enter", "保存"), ("Esc", "返回"), ("Ctrl+U", "清空")],
        }
    }

    fn draw_friends(
        &mut self,
        frame: &mut Frame,
        area: Rect,
        entries: &[SharedSchedule],
        theme: &Theme,
    ) {
        let selected = self.selected.min(entries.len().saturating_sub(1));
        let wide = area.width >= 84;
        let [friends, courses] = if wide {
            Layout::horizontal([Constraint::Percentage(38), Constraint::Min(0)])
                .spacing(2)
                .areas(area)
        } else {
            let friend_height = (entries.len() as u16 + 1)
                .clamp(2, 6)
                .min(area.height.saturating_sub(2).max(1));
            Layout::vertical([Constraint::Length(friend_height), Constraint::Min(0)]).areas(area)
        };
        let [friend_title, friend_rows] =
            Layout::vertical([Constraint::Length(1), Constraint::Min(0)]).areas(friends);
        let title = if entries.is_empty() {
            "本地好友".to_string()
        } else {
            format!("本地好友 · {}/{}", selected + 1, entries.len())
        };
        frame.render_widget(Line::styled(title, theme.strong_text()), friend_title);
        let visible = usize::from(friend_rows.height);
        let first = selected
            .saturating_sub(visible / 2)
            .min(entries.len().saturating_sub(visible));
        let mut friends = Vec::new();
        for (index, entry) in entries.iter().enumerate().skip(first).take(visible) {
            let is_selected = index == selected;
            let state = if entry.enabled { "显示" } else { "隐藏" };
            let state_style = if is_selected {
                Style::default()
            } else if entry.enabled {
                theme.primary_text()
            } else {
                theme.muted_text()
            };
            let line = vec![
                Span::raw(if is_selected { "▶ " } else { "  " }),
                Span::styled(state, state_style),
                Span::raw(format!(" · {} · {}", entry.name, entry.timetable.start())),
            ];
            friends.push(Line::from(line).style(if is_selected {
                theme.primary_selected().add_modifier(Modifier::BOLD)
            } else {
                Style::default()
            }));
        }
        if entries.is_empty() {
            friends.push(Line::styled("尚未导入好友课表。", theme.muted_text()));
        }
        frame.render_widget(Paragraph::new(friends), friend_rows);

        let [date, agenda] =
            Layout::vertical([Constraint::Length(1), Constraint::Min(0)]).areas(courses);
        frame.render_widget(
            Line::styled(format!("{} · 好友课程", self.date), theme.strong_text()),
            date,
        );
        let rows = courses_on(entries, self.date);
        if rows.is_empty() {
            frame.render_widget(
                Line::styled("当天没有启用的好友课程。", theme.muted_text()),
                agenda,
            );
            self.scroll = 0;
        } else {
            let lines = rows.into_iter().map(|row| {
                let (start, end) = row.course.time_range();
                format!(
                    "{start}–{end} · {} · {} · {}",
                    row.source, row.course.name, row.course.room
                )
            });
            draw_scrolling_lines(frame, agenda, lines, &mut self.scroll);
        }
    }

    fn draw_input(&self, frame: &mut Frame, area: Rect, theme: &Theme) {
        if area.width < 4 || area.is_empty() {
            return;
        }
        let available = usize::from(area.width) - 3;
        let text = Span::raw(self.input.as_str());
        let width = text.width();
        let (prefix, value) = if width <= available {
            ("> ", self.input.as_str())
        } else {
            let mut excess = width - (available - 1);
            let mut start = 0;
            for grapheme in text.styled_graphemes(Style::default()) {
                start += grapheme.symbol.len();
                excess = excess.saturating_sub(Span::raw(grapheme.symbol).width());
                if excess == 0 {
                    break;
                }
            }
            ("> …", &self.input[start..])
        };
        let line = Line::from(vec![
            Span::styled(prefix, theme.primary_text()),
            Span::raw(value),
        ]);
        frame.set_cursor_position((area.x + line.width() as u16, area.y));
        frame.render_widget(Paragraph::new(line).block(theme.control_block()), area);
    }
}

fn key_hints(keys: &[(&str, &str)], width: u16, theme: &Theme) -> Vec<Line<'static>> {
    let mut lines = vec![Line::default()];
    for (key, action) in keys {
        let key = Span::styled(format!("{key} "), theme.strong_text());
        let action = Span::styled((*action).to_string(), theme.muted_text());
        let current = lines.last_mut().expect("key hint line");
        let pair_width = key.width() + action.width();
        if !current.spans.is_empty() && current.width() + 3 + pair_width > usize::from(width) {
            lines.push(Line::from(vec![key, action]));
        } else {
            if !current.spans.is_empty() {
                current.spans.push(Span::styled(" · ", theme.muted_text()));
            }
            current.spans.extend([key, action]);
        }
    }
    lines
}

fn wrap_text(text: &str, width: u16, style: Style) -> Vec<Line<'static>> {
    let span = Span::raw(text);
    let mut lines = Vec::new();
    let mut chunk = String::new();
    let mut columns = 0;
    for grapheme in span.styled_graphemes(Style::default()) {
        let size = Span::raw(grapheme.symbol).width();
        if size > usize::from(width) {
            continue;
        }
        if columns + size > usize::from(width) {
            lines.push(Line::styled(std::mem::take(&mut chunk), style));
            columns = 0;
        }
        chunk.push_str(grapheme.symbol);
        columns += size;
    }
    lines.push(Line::styled(chunk, style));
    lines
}

fn draw_scrolling_lines(
    frame: &mut Frame,
    area: Rect,
    rows: impl IntoIterator<Item = String>,
    scroll: &mut usize,
) {
    if area.is_empty() {
        return;
    }
    let visible = usize::from(area.height);
    let lines: Vec<_> = rows
        .into_iter()
        .flat_map(|row| wrap_text(&row, area.width, Style::default()))
        .take(scroll.saturating_add(visible))
        .collect();
    *scroll = (*scroll).min(lines.len().saturating_sub(visible));
    frame.render_widget(
        Paragraph::new(
            lines
                .into_iter()
                .skip(*scroll)
                .take(visible)
                .collect::<Vec<_>>(),
        ),
        area,
    );
}

fn read_file(path: &Path) -> ServiceResult<SharedTimetable> {
    let metadata = path
        .metadata()
        .map_err(|error| ServiceError::new(format!("无法打开课表文件：{error}")))?;
    if !metadata.is_file() {
        return Err(ServiceError::new("请选择普通课表文本文件。"));
    }
    let file = File::open(path)
        .map_err(|error| ServiceError::new(format!("无法打开课表文件：{error}")))?;
    SharedTimetable::read(file)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::{backend::TestBackend, Terminal};

    const FIXTURE: &str = include_str!("../../contracts/v1/fixtures/schedule-share-v1.txt");

    fn key(code: KeyCode) -> KeyEvent {
        KeyEvent::new(code, KeyModifiers::NONE)
    }

    fn render(panel: &mut SharingPanel, app: &App, width: u16, height: u16) -> TestBackend {
        let mut terminal = Terminal::new(TestBackend::new(width, height)).unwrap();
        terminal
            .draw(|frame| {
                panel.draw(
                    frame,
                    &app.shared_timetables,
                    app.schedule.as_ref(),
                    &crate::theme::LIGHT,
                );
            })
            .unwrap();
        terminal.backend().clone()
    }

    fn rendered_text(backend: &TestBackend) -> String {
        backend
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "")
    }

    #[test]
    fn preview_rejects_confirmation_delivered_before_the_terminal_draws() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        panel.screen = Screen::ImportName(SharedTimetable::decode(FIXTURE).unwrap());
        panel.input = "本地备注".into();
        assert!(panel.key(key(KeyCode::Enter), &mut app));
        assert!(matches!(panel.screen, Screen::Preview { .. }));
        assert!(panel.key(key(KeyCode::Char('y')), &mut app));
        assert!(matches!(panel.screen, Screen::Preview { .. }));
        assert!(app.shared_timetables.is_empty());
        render(&mut panel, &app, 16, 4);
        assert!(!panel.preview_drawn);
        assert!(panel.key(key(KeyCode::Char('y')), &mut app));
        assert!(matches!(panel.screen, Screen::Preview { .. }));
        let preview = rendered_text(&render(&mut panel, &app, 30, 8));
        assert!(preview.contains("导入预览·本地备注"));
        assert!(preview.contains("默认隐藏"));
        assert!(preview.contains("y确认导入"));
        assert!(panel.preview_drawn);
        assert!(panel.key(key(KeyCode::Esc), &mut app));
        assert!(matches!(panel.screen, Screen::Browse));
    }

    #[test]
    fn hidden_schedule_stays_in_the_list_without_overlaying_the_date() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        panel.date = NaiveDate::from_ymd_opt(2026, 9, 21).unwrap();
        app.shared_timetables.push(SharedSchedule {
            name: "小林".into(),
            enabled: false,
            timetable: SharedTimetable::decode(FIXTURE).unwrap(),
        });

        for (width, height) in [(30, 8), (80, 24), (120, 30)] {
            let draw = |panel: &mut SharingPanel, app: &App| {
                rendered_text(&render(panel, app, width, height))
            };
            let hidden = draw(&mut panel, &app);
            assert!(hidden.contains("隐藏·小林"));
            assert!(!hidden.contains("数学"));
            app.shared_timetables[0].enabled = true;
            let visible = draw(&mut panel, &app);
            assert!(visible.contains("显示·小林"));
            assert!(visible.contains("小林·数学"));
            app.shared_timetables[0].enabled = false;
        }
    }

    #[test]
    fn keyboard_modes_use_theme_and_narrow_input_keeps_its_cursor_at_the_end() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        let check_mode = |panel: &mut SharingPanel, app: &App, active: &str| {
            let terminal = render(panel, app, 30, 8);
            let cells = terminal.buffer().content();
            for label in ["分", "导", "友"] {
                let cell = cells
                    .iter()
                    .find(|cell| {
                        cell.symbol() == label
                            && cell.modifier.contains(Modifier::UNDERLINED) == (label == active)
                    })
                    .unwrap();
                if label == active {
                    assert_eq!(cell.bg, crate::theme::LIGHT.primary_fill);
                }
            }
            assert!(rendered_text(&terminal).contains("分享/导入/好友"));
            terminal
        };

        let home = check_mode(&mut panel, &app, "友");
        assert!(rendered_text(&home).contains("课表分享"));
        assert!(rendered_text(&home).contains("e分享·i导入"));
        panel.key(key(KeyCode::Char('i')), &mut app);
        check_mode(&mut panel, &app, "导");

        panel.input = format!("{}/课表目录/好友🧑‍💻.txt", "很长的".repeat(100));
        let terminal = render(&mut panel, &app, 24, 6);
        let path = rendered_text(&terminal);
        assert!(path.contains("…"));
        assert!(path.contains("好友🧑‍💻.txt"), "{path}");
        assert_eq!(terminal.cursor_position().y, 3);
        assert!(terminal.cursor_position().x < 24);
        panel.key(key(KeyCode::Esc), &mut app);
        check_mode(&mut panel, &app, "友");

        app.schedule = Some(ScheduleResponse {
            term_id: "2026-2027-1".into(),
            term_start_date: "2026-09-07".into(),
            fetched_at: String::new(),
            courses: Vec::new(),
            exam_schedule: None,
        });
        panel.key(key(KeyCode::Char('e')), &mut app);
        let sharing = check_mode(&mut panel, &app, "分");
        assert!(rendered_text(&sharing).contains("选择本人课程"));
        panel.key(key(KeyCode::Esc), &mut app);
        assert!(!panel.key(key(KeyCode::Esc), &mut app));
    }

    #[test]
    fn compact_panel_keeps_selected_friend_and_confirmation_visible() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        app.shared_timetables = (1..=8)
            .map(|index| SharedSchedule {
                name: format!("备注{index}"),
                enabled: false,
                timetable: SharedTimetable::decode(FIXTURE).unwrap(),
            })
            .collect();
        for _ in 0..7 {
            panel.key(key(KeyCode::Down), &mut app);
        }
        let terminal = render(&mut panel, &app, 26, 8);
        assert!(rendered_text(&terminal).contains("▶隐藏·备注8"));
        let marker = terminal
            .buffer()
            .content()
            .iter()
            .find(|cell| cell.symbol() == "▶")
            .unwrap();
        assert_eq!(marker.bg, crate::theme::LIGHT.primary_fill);

        panel.key(key(KeyCode::Char('c')), &mut app);
        assert!(!panel.preview_drawn);
        let clear = rendered_text(&render(&mut panel, &app, 26, 8));
        assert!(clear.contains("清除全部8份本地好友课表？"));
        assert!(clear.contains("y确认清除·Esc取消"));
        assert!(panel.preview_drawn);
    }

    #[test]
    fn long_preview_can_scroll_without_moving_confirmation_controls() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        let timetable = SharedTimetable::decode(
            &FIXTURE.replace("教1", &format!("{}最后一个教室", "宽字符".repeat(30),)),
        )
        .unwrap();
        panel.screen = Screen::Preview {
            name: "本地备注".into(),
            timetable,
        };
        let start = rendered_text(&render(&mut panel, &app, 28, 8));
        assert!(!start.contains("最后一个教室"));
        for _ in 0..20 {
            panel.key(key(KeyCode::Down), &mut app);
        }
        let end = rendered_text(&render(&mut panel, &app, 28, 8));
        assert!(end.contains("最后一个教室"));
        assert!(end.contains("导入预览·本地备注"));
        assert!(end.contains("y确认导入·Esc取消"));
        panel.key(key(KeyCode::Up), &mut app);
        assert_ne!(end, rendered_text(&render(&mut panel, &app, 28, 8)));
    }
}
