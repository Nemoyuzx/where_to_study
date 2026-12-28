use std::collections::BTreeSet;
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
use where_to_study_lib::schedule_share::{
    selectable_names, write_share_text_new, SharedTimetable, MAX_SHARE_BYTES,
};
use where_to_study_lib::shared_timetables::{
    courses_on, normalize_name, ConfirmedDeletion, SharedSchedule, SharedTimetableStore,
};
use where_to_study_lib::terminal_schedule::period_end_lines;

use crate::{app::App, calendar_sharing, theme::Theme};

const MAX_FIELD_BYTES: usize = 4096;

enum Screen {
    Browse,
    ImportFile,
    ImportText,
    ImportName(SharedTimetable),
    Preview {
        name: String,
        timetable: SharedTimetable,
    },
    Clear(Vec<SharedSchedule>),
    Remove(SharedSchedule),
    ExportCourse(ExportChoices),
    ExportCalendar(calendar_sharing::Selection),
    ExportCalendarPreview {
        selection: calendar_sharing::Selection,
        export: calendar_sharing::Export,
    },
    ExportFile(SharedTimetable),
    ExportTextFile {
        text: String,
        count: usize,
    },
}

struct ExportChoices {
    names: Vec<String>,
    selected: BTreeSet<String>,
    cursor: usize,
}

impl ExportChoices {
    fn new(schedule: &ScheduleResponse) -> Self {
        Self {
            names: selectable_names(schedule),
            selected: BTreeSet::new(),
            cursor: 0,
        }
    }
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
    input_limit_reached: bool,
}

impl SharingPanel {
    pub fn new(calendar_month: Option<NaiveDate>) -> Self {
        let today = today_in_app_tz();
        let date = calendar_month
            .filter(|month| month.year() != today.year() || month.month() != today.month());
        Self::new_at(date.unwrap_or(today))
    }

    pub fn new_at(date: NaiveDate) -> Self {
        Self {
            screen: Screen::Browse,
            date,
            selected: 0,
            scroll: 0,
            input: String::new(),
            notice: None,
            preview_drawn: false,
            input_limit_reached: false,
        }
    }

    pub fn choose_calendar(app: &App, date: NaiveDate, slot: Option<usize>) -> Self {
        let mut panel = Self::new_at(date);
        panel.switch_screen(Screen::ExportCalendar(calendar_sharing::Selection::new(
            app, date, slot,
        )));
        panel
    }

    pub fn key(&mut self, key: KeyEvent, app: &mut App) -> bool {
        if key.code == KeyCode::Esc {
            if matches!(self.screen, Screen::Browse) {
                return false;
            }
            if let Screen::ExportCalendarPreview { selection, .. } = &self.screen {
                self.switch_screen(Screen::ExportCalendar(selection.clone()));
                return true;
            }
            self.switch_screen(Screen::Browse);
            return true;
        }
        match &self.screen {
            Screen::Browse if key.modifiers.is_empty() => self.browse_key(key, app),
            Screen::Browse => {}
            Screen::Preview { .. } | Screen::Clear(_) | Screen::Remove(_) => {
                if key.modifiers.is_empty() {
                    match key.code {
                        KeyCode::Char('y') if self.preview_drawn => self.submit(app),
                        KeyCode::Down => self.scroll = self.scroll.saturating_add(1),
                        KeyCode::Up => self.scroll = self.scroll.saturating_sub(1),
                        _ => {}
                    }
                }
            }
            Screen::ExportCourse(_) => self.export_key(key, app),
            Screen::ExportCalendar(_) => self.calendar_key(key, app),
            Screen::ExportCalendarPreview { selection, export } => {
                if key.modifiers.is_empty() {
                    match key.code {
                        KeyCode::Enter if self.preview_drawn => {
                            let next = match export.clone() {
                                calendar_sharing::Export::Timetable(timetable) => {
                                    Screen::ExportFile(timetable)
                                }
                                calendar_sharing::Export::Text(text) => Screen::ExportTextFile {
                                    text,
                                    count: selection.len(),
                                },
                            };
                            self.switch_screen(next);
                        }
                        KeyCode::Down => self.scroll = self.scroll.saturating_add(1),
                        KeyCode::Up => self.scroll = self.scroll.saturating_sub(1),
                        KeyCode::PageDown => self.scroll = self.scroll.saturating_add(5),
                        KeyCode::PageUp => self.scroll = self.scroll.saturating_sub(5),
                        _ => {}
                    }
                }
            }
            _ => match key.code {
                KeyCode::Char('u') if key.modifiers == KeyModifiers::CONTROL => {
                    self.input.clear();
                    self.input_limit_reached = false;
                    self.notice = None;
                }
                _ if !(key.modifiers - KeyModifiers::SHIFT).is_empty() => {}
                KeyCode::Enter if !self.input_limit_reached => self.submit(app),
                KeyCode::Backspace => {
                    self.input.pop();
                    self.input_limit_reached = false;
                    self.notice = None;
                }
                KeyCode::Char(c) if !c.is_control() => {
                    if self.input.len() + c.len_utf8() <= self.input_limit() {
                        self.input.push(c);
                    } else {
                        self.reject_input();
                    }
                }
                _ => {}
            },
        }
        true
    }

    pub fn paste(&mut self, text: &str) {
        let prefix = text.trim_start();
        let compressed = prefix.starts_with("WTSZ1:") || prefix.starts_with("WTSZ2:");
        if matches!(self.screen, Screen::Browse) && (prefix.starts_with("WTS1:") || compressed) {
            self.switch_screen(Screen::ImportText);
        }
        if matches!(self.screen, Screen::ImportText) {
            // Preserve WTS1's allowance for a final transport LF/CRLF.
            let text = if compressed {
                text
            } else {
                text.strip_suffix("\r\n")
                    .or_else(|| text.strip_suffix('\n'))
                    .unwrap_or(text)
            };
            self.input.clear();
            if text.len() > self.input_limit() {
                self.reject_input();
            } else if text.trim().chars().any(|c| {
                (c.is_control() && (compressed || c != '\t'))
                    || matches!(c, '\u{2028}' | '\u{2029}')
            }) {
                self.notice = Some(Notice::Error(
                    "请粘贴一行 WTS1、WTSZ1 或 WTSZ2 分享文本。".into(),
                ));
                self.input_limit_reached = true;
            } else {
                self.input.push_str(text.trim());
                self.input_limit_reached = false;
                self.notice = None;
            }
        } else if matches!(
            self.screen,
            Screen::ImportFile
                | Screen::ImportName(_)
                | Screen::ExportFile(_)
                | Screen::ExportTextFile { .. }
        ) {
            if text.len() > self.input_limit().saturating_sub(self.input.len()) {
                self.reject_input();
            } else if text.chars().any(char::is_control) {
                self.notice = Some(Notice::Error("输入中不能包含控制字符。".into()));
                self.input_limit_reached = true;
            } else {
                self.input.push_str(text);
                self.input_limit_reached = false;
                self.notice = None;
            }
        }
    }

    fn input_limit(&self) -> usize {
        if matches!(self.screen, Screen::ImportText) {
            MAX_SHARE_BYTES
        } else {
            MAX_FIELD_BYTES
        }
    }

    fn reject_input(&mut self) {
        self.input_limit_reached = true;
        self.notice = Some(Notice::Error(
            if matches!(self.screen, Screen::ImportText) {
                "共享文本超过 128 KiB。".into()
            } else {
                "输入过长。".into()
            },
        ));
    }

    fn switch_screen(&mut self, screen: Screen) {
        self.screen = screen;
        self.input.clear();
        self.input_limit_reached = false;
        self.notice = None;
        self.preview_drawn = false;
        self.scroll = 0;
    }

    fn export_key(&mut self, key: KeyEvent, app: &App) {
        if !key.modifiers.is_empty() {
            return;
        }
        let Screen::ExportCourse(choices) = &mut self.screen else {
            return;
        };
        match key.code {
            KeyCode::Up => choices.cursor = choices.cursor.saturating_sub(1),
            KeyCode::Down => {
                choices.cursor = (choices.cursor + 1).min(choices.names.len().saturating_sub(1))
            }
            KeyCode::Char(' ') => {
                if let Some(name) = choices.names.get(choices.cursor) {
                    if !choices.selected.remove(name) {
                        choices.selected.insert(name.clone());
                    }
                    self.notice = None;
                }
            }
            KeyCode::Enter if choices.selected.is_empty() => {
                self.notice = Some(Notice::Error("请先选择课程，或按 a 分享整学期。".into()));
            }
            KeyCode::Enter | KeyCode::Char('a') => {
                let names = if key.code == KeyCode::Enter {
                    choices.selected.iter().cloned().collect()
                } else {
                    Vec::new()
                };
                match app
                    .schedule
                    .as_ref()
                    .ok_or_else(|| ServiceError::new("没有本人课表。"))
                    .and_then(|schedule| SharedTimetable::from_schedule(schedule, &names))
                {
                    Ok(timetable) => self.switch_screen(Screen::ExportFile(timetable)),
                    Err(error) => self.notice = Some(Notice::Error(error.message)),
                }
            }
            _ => {}
        }
    }

    fn calendar_key(&mut self, key: KeyEvent, app: &App) {
        if !key.modifiers.is_empty() {
            return;
        }
        let Screen::ExportCalendar(selection) = &mut self.screen else {
            return;
        };
        let entries = calendar_sharing::entries_on(app, selection.date);
        selection.cursor = selection.cursor.min(entries.len().saturating_sub(1));
        match key.code {
            KeyCode::Left | KeyCode::Right | KeyCode::PageUp | KeyCode::PageDown => {
                let days = match key.code {
                    KeyCode::Left => -1,
                    KeyCode::Right => 1,
                    KeyCode::PageUp => -7,
                    _ => 7,
                };
                selection.date = selection
                    .date
                    .checked_add_signed(Duration::days(days))
                    .unwrap_or(selection.date);
                selection.cursor = 0;
            }
            KeyCode::Up => selection.cursor = selection.cursor.saturating_sub(1),
            KeyCode::Down => {
                selection.cursor = (selection.cursor + 1).min(entries.len().saturating_sub(1))
            }
            KeyCode::Char(' ') => {
                if let Some(entry) = entries.into_iter().nth(selection.cursor) {
                    selection.toggle(entry);
                    self.notice = None;
                }
            }
            KeyCode::Enter => match selection.export(app) {
                Ok(export) => {
                    let next = Screen::ExportCalendarPreview {
                        selection: selection.clone(),
                        export,
                    };
                    self.switch_screen(next);
                }
                Err(error) => self.notice = Some(Notice::Error(error.message)),
            },
            _ => {}
        }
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
            KeyCode::Char('i') => self.switch_screen(Screen::ImportFile),
            KeyCode::Char('p') => self.switch_screen(Screen::ImportText),
            KeyCode::Char('d') | KeyCode::Delete => {
                if let Some(entry) = app.shared_timetables.get(self.selected) {
                    self.switch_screen(Screen::Remove(entry.clone()));
                }
            }
            KeyCode::Char('c') if !app.shared_timetables.is_empty() => {
                self.switch_screen(Screen::Clear(app.shared_timetables.clone()));
            }
            KeyCode::Char('e') => {
                if app.credentials_changing {
                    self.notice = Some(Notice::Error("账号正在更新，请稍后分享。".into()));
                } else if let Some(schedule) = &app.schedule {
                    self.switch_screen(Screen::ExportCourse(ExportChoices::new(schedule)));
                } else {
                    self.notice = Some(Notice::Error("先刷新本人课表，再离线导出。".into()));
                }
            }
            KeyCode::Char('x') if app.credentials_changing => {
                self.notice = Some(Notice::Error("账号正在更新，请稍后分享。".into()))
            }
            KeyCode::Char('x') => self.switch_screen(Screen::ExportCalendar(
                calendar_sharing::Selection::new(app, self.date, None),
            )),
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
                    let selected_name = entry.name.clone();
                    match SharedTimetableStore::open()
                        .and_then(|store| store.toggle_if_current(entry))
                    {
                        Ok((entries, applied)) => {
                            app.shared_timetables = entries;
                            self.selected = app
                                .shared_timetables
                                .iter()
                                .position(|entry| entry.name == selected_name)
                                .unwrap_or_else(|| {
                                    self.selected
                                        .min(app.shared_timetables.len().saturating_sub(1))
                                });
                            self.notice = (!applied).then(|| {
                                Notice::Error("好友课表已在其他终端变更，请重新选择。".into())
                            });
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
            Screen::Browse
            | Screen::ExportCourse(_)
            | Screen::ExportCalendar(_)
            | Screen::ExportCalendarPreview { .. } => return,
            Screen::ImportText => SharedTimetable::decode(&self.input).map(Screen::ImportName),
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
            Screen::Clear(expected) => {
                let result =
                    SharedTimetableStore::open().and_then(|store| store.clear_confirmed(expected));
                return self.complete_deletion(app, result, "已清除全部好友课表。");
            }
            Screen::Remove(expected) => {
                let result =
                    SharedTimetableStore::open().and_then(|store| store.remove_confirmed(expected));
                return self.complete_deletion(app, result, "已删除选中的好友课表。");
            }
            Screen::ExportFile(_) | Screen::ExportTextFile { .. } if app.credentials_changing => {
                Err(ServiceError::new("账号正在更新，请稍后分享。"))
            }
            Screen::ExportFile(timetable) => timetable
                .write_new(Path::new(self.input.trim()))
                .map(|_| Screen::Browse),
            Screen::ExportTextFile { text, .. } => {
                write_share_text_new(Path::new(self.input.trim()), text).map(|_| Screen::Browse)
            }
        };
        match result {
            Ok(screen) => {
                let notice = match self.screen {
                    Screen::Preview { .. } => {
                        Some(Notice::Success("已导入，按空格显示选中的课表。"))
                    }
                    Screen::ExportFile(_) => Some(Notice::Success("已创建 WTS1 文本文件。")),
                    Screen::ExportTextFile { .. } => {
                        Some(Notice::Success("已创建所选日程文本文件。"))
                    }
                    _ => None,
                };
                self.switch_screen(screen);
                self.notice = notice;
            }
            Err(error) => self.notice = Some(Notice::Error(error.message)),
        }
    }

    fn complete_deletion(
        &mut self,
        app: &mut App,
        result: ServiceResult<ConfirmedDeletion>,
        success: &'static str,
    ) {
        let (entries, notice) = match result {
            Ok(ConfirmedDeletion::Applied(entries)) => (entries, Notice::Success(success)),
            Ok(ConfirmedDeletion::Changed(entries)) => (
                entries,
                Notice::Error("好友课表已在其他终端变更，请重新选择并确认。".into()),
            ),
            Err(error) => {
                self.notice = Some(Notice::Error(error.message));
                return;
            }
        };
        app.shared_timetables = entries;
        self.selected = self
            .selected
            .min(app.shared_timetables.len().saturating_sub(1));
        self.switch_screen(Screen::Browse);
        self.notice = Some(notice);
    }

    pub fn draw(&mut self, frame: &mut Frame, app: &App, theme: &Theme) {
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
            Screen::Preview { .. }
            | Screen::ExportCourse(_)
            | Screen::ExportCalendar(_)
            | Screen::ExportCalendarPreview { .. } => 3,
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
            Screen::Browse => self.draw_friends(frame, body, &app.shared_timetables, theme),
            Screen::Clear(expected) => {
                let mut lines = vec![format!("清除全部 {} 份本地好友课表？", expected.len())];
                lines.extend(expected.iter().map(deletion_summary));
                self.draw_confirmation(frame, body, footer_height, &lines, theme);
            }
            Screen::Remove(expected) => {
                let lines = [
                    format!("删除好友课表「{}」？", expected.name),
                    deletion_summary(expected),
                ];
                self.draw_confirmation(frame, body, footer_height, &lines, theme);
            }
            Screen::ExportCourse(choices) => draw_export_choices(frame, body, choices, theme),
            Screen::ExportCalendar(selection) => {
                draw_calendar_choices(frame, body, selection, app, theme)
            }
            Screen::ExportCalendarPreview { selection, export } => {
                let [heading, rows] =
                    Layout::vertical([Constraint::Length(1), Constraint::Min(0)]).areas(body);
                let format = match export {
                    calendar_sharing::Export::Timetable(_) => "WTS1",
                    calendar_sharing::Export::Text(_) => "明文日程",
                };
                frame.render_widget(
                    Line::styled(
                        format!("分享预览 · {} 项 · {format}", selection.len()),
                        theme.strong_text(),
                    ),
                    heading,
                );
                draw_scrolling_lines(frame, rows, selection.preview_lines(), &mut self.scroll);
                self.preview_drawn = footer_height > 0 && rows.height > 0 && body.width >= 20;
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
                        "周{} {start}–{end} · {} · {} · {} · 教学周 {:?}",
                        course.weekday,
                        course.name,
                        course.room,
                        course.teacher,
                        course.weeks()
                    )
                });
                draw_scrolling_lines(frame, courses, rows, &mut self.scroll);
                self.preview_drawn = footer_height > 0 && courses.height > 0 && body.width >= 20;
            }
            screen => {
                let (label, detail) = match screen {
                    Screen::ImportFile => (
                        "读取分享文件",
                        "输入 WTS1、WTSZ1 或 WTSZ2 分享文件路径".into(),
                    ),
                    Screen::ImportText => (
                        "粘贴分享文本",
                        "粘贴或输入一行 WTS1、WTSZ1 或 WTSZ2 文本".into(),
                    ),
                    Screen::ImportName(_) => ("填写好友备注", "备注仅保存在本机".into()),
                    Screen::ExportFile(timetable) => (
                        "保存分享文件",
                        format!(
                            "{} · {} 条排课 · 明文文件",
                            timetable.start(),
                            timetable.courses().len()
                        ),
                    ),
                    Screen::ExportTextFile { count, .. } => (
                        "保存日程文本",
                        format!("{count} 项所选日程 · 明文文件 · 北京时间"),
                    ),
                    _ => unreachable!(),
                };
                let details = wrap_text(&detail, body.width, theme.muted_text());
                let detail_height = (details.len() as u16).min(body.height.saturating_sub(2));
                let [heading, input, help] = Layout::vertical([
                    Constraint::Length(1),
                    Constraint::Length(1),
                    Constraint::Length(detail_height),
                ])
                .areas(body);
                frame.render_widget(Line::styled(label, theme.strong_text()), heading);
                if matches!(screen, Screen::ImportText) {
                    frame.render_widget(
                        Paragraph::new(Line::styled(
                            format!("已输入 {} 字节", self.input.len()),
                            theme.primary_text(),
                        ))
                        .block(theme.control_block()),
                        input,
                    );
                } else {
                    self.draw_input(frame, input, theme);
                }
                frame.render_widget(Paragraph::new(details), help);
            }
        }
    }

    fn draw_confirmation(
        &mut self,
        frame: &mut Frame,
        body: Rect,
        footer_height: u16,
        summary: &[String],
        theme: &Theme,
    ) {
        let lines: Vec<_> = summary
            .iter()
            .flat_map(|line| wrap_text(line, body.width, theme.danger_text()))
            .collect();
        let visible = usize::from(body.height);
        let last_page = lines.len().saturating_sub(visible);
        self.scroll = self.scroll.min(last_page);
        self.preview_drawn = footer_height > 0 && self.scroll == last_page && body.width >= 14;
        frame.render_widget(
            Paragraph::new(
                lines
                    .into_iter()
                    .skip(self.scroll)
                    .take(visible)
                    .collect::<Vec<_>>(),
            ),
            body,
        );
    }

    fn mode_tabs(&self, width: u16, theme: &Theme) -> Line<'static> {
        let active = match self.screen {
            Screen::ExportCourse(_)
            | Screen::ExportCalendar(_)
            | Screen::ExportCalendarPreview { .. }
            | Screen::ExportFile(_)
            | Screen::ExportTextFile { .. } => 0,
            Screen::ImportFile
            | Screen::ImportText
            | Screen::ImportName(_)
            | Screen::Preview { .. } => 1,
            Screen::Browse | Screen::Clear(_) | Screen::Remove(_) => 2,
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
                ("i", "导入文件"),
                ("p", "粘贴文本"),
                ("x", "日程选分享"),
                ("d", "删除一份"),
                ("Esc", "返回"),
                ("↑↓", "选好友"),
                ("空格", "显隐"),
                ("←→", "日期"),
                ("PgUp/PgDn", "切周"),
                ("j/k", "滚动课程"),
                ("r", "重读"),
                ("c", "清除全部"),
            ],
            Screen::Clear(_) => &[("y", "确认清除"), ("Esc", "取消"), ("↑↓", "浏览")],
            Screen::Remove(_) => &[("y", "确认删除"), ("Esc", "取消"), ("↑↓", "浏览")],
            Screen::Preview { .. } => &[("y", "确认导入"), ("Esc", "取消"), ("↑↓", "浏览")],
            Screen::ImportFile | Screen::ImportText => {
                &[("Enter", "读取"), ("Esc", "返回"), ("Ctrl+U", "清空")]
            }
            Screen::ImportName(_) => &[("Enter", "预览"), ("Esc", "返回"), ("Ctrl+U", "清空")],
            Screen::ExportCourse(_) => &[
                ("Enter", "预览"),
                ("a", "整学期"),
                ("↑↓", "选择"),
                ("空格", "勾选"),
                ("Esc", "返回"),
            ],
            Screen::ExportCalendar(_) => &[
                ("Enter", "预览"),
                ("空格", "勾选"),
                ("↑↓", "选择"),
                ("←→", "日期"),
                ("PgUp/PgDn", "切周"),
                ("Esc", "返回"),
            ],
            Screen::ExportCalendarPreview { .. } => {
                &[("Enter", "保存文件"), ("↑↓", "浏览"), ("Esc", "修改选择")]
            }
            Screen::ExportFile(_) | Screen::ExportTextFile { .. } => {
                &[("Enter", "保存"), ("Esc", "返回"), ("Ctrl+U", "清空")]
            }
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
            let lines = rows.into_iter().flat_map(|row| {
                let course = row.course;
                let (start, end) = course.time_range();
                let summary = format!(
                    "{start}–{end} · {} · {} · {}",
                    row.source, course.name, course.room
                );
                std::iter::once(summary).chain(period_end_lines(
                    course.start_slot.into(),
                    course.end_slot.into(),
                ))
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

fn deletion_summary(entry: &SharedSchedule) -> String {
    let state = if entry.enabled { "显示" } else { "隐藏" };
    format!(
        "{} · {} · {} 条排课 · {state}",
        entry.name,
        entry.timetable.start(),
        entry.timetable.courses().len(),
    )
}

fn draw_export_choices(frame: &mut Frame, body: Rect, choices: &ExportChoices, theme: &Theme) {
    let [heading, rows] = Layout::vertical([Constraint::Length(1), Constraint::Min(0)]).areas(body);
    frame.render_widget(
        Line::styled(
            format!("选择本人课程 · 已选 {}", choices.selected.len()),
            theme.strong_text(),
        ),
        heading,
    );
    let entries = choices
        .names
        .iter()
        .map(|name| (name.clone(), choices.selected.contains(name)))
        .collect::<Vec<_>>();
    draw_choice_rows(frame, rows, &entries, choices.cursor, theme);
}

fn draw_calendar_choices(
    frame: &mut Frame,
    body: Rect,
    selection: &calendar_sharing::Selection,
    app: &App,
    theme: &Theme,
) {
    let [heading, rows] = Layout::vertical([Constraint::Length(1), Constraint::Min(0)]).areas(body);
    frame.render_widget(
        Line::styled(
            format!("{} · 已选 {} 项", selection.date, selection.len()),
            theme.strong_text(),
        ),
        heading,
    );
    let items = calendar_sharing::entries_on(app, selection.date);
    let entries = items
        .iter()
        .map(|item| (item.label(), selection.is_selected(item)))
        .collect::<Vec<_>>();
    draw_choice_rows(
        frame,
        rows,
        &entries,
        selection.cursor.min(entries.len().saturating_sub(1)),
        theme,
    );
}

fn draw_choice_rows(
    frame: &mut Frame,
    rows: Rect,
    choices: &[(String, bool)],
    cursor: usize,
    theme: &Theme,
) {
    if choices.is_empty() {
        frame.render_widget(Line::styled("暂无可分享日程。", theme.muted_text()), rows);
        return;
    }
    let visible = usize::from(rows.height);
    let first = cursor
        .saturating_sub(visible / 2)
        .min(choices.len().saturating_sub(visible));
    let lines = choices
        .iter()
        .enumerate()
        .skip(first)
        .take(visible)
        .map(|(index, (name, checked))| {
            let focused = index == cursor;
            let checked = *checked;
            let marker = format!(
                "{}{} ",
                if focused { "▶ " } else { "  " },
                if checked { "[x]" } else { "[ ]" }
            );
            let visible_name: String = name
                .chars()
                .filter(|c| !c.is_control() && !matches!(c, '\u{2028}' | '\u{2029}'))
                .collect();
            Line::from(vec![
                Span::raw(marker.clone()),
                Span::raw(truncate_text(
                    &visible_name,
                    rows.width.saturating_sub(Span::raw(marker).width() as u16),
                )),
            ])
            .style(if focused {
                theme.primary_selected().add_modifier(Modifier::BOLD)
            } else if checked {
                theme.primary_text()
            } else {
                Style::default()
            })
        })
        .collect::<Vec<_>>();
    frame.render_widget(Paragraph::new(lines), rows);
}

fn truncate_text(text: &str, width: u16) -> String {
    if width == 0 {
        return String::new();
    }
    let span = Span::raw(text);
    let width = usize::from(width);
    if span.width() <= width {
        return text.to_string();
    }
    let mut value = String::new();
    let mut remaining = width - 1;
    for grapheme in span.styled_graphemes(Style::default()) {
        let size = Span::raw(grapheme.symbol).width();
        if size > remaining {
            break;
        }
        value.push_str(grapheme.symbol);
        remaining -= size;
    }
    value.push('…');
    value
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
                panel.draw(frame, app, &crate::theme::LIGHT);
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
    fn explicit_export_choices_keep_exact_names_and_whole_semester_separate() {
        use where_to_study_lib::models::Course;

        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        let course = |name: &str| Course {
            name: name.into(),
            weekday: 1,
            week_numbers: vec![1, 2],
            ..Course::default()
        };
        app.schedule = Some(ScheduleResponse {
            term_start_date: "2026-09-07".into(),
            courses: vec![
                course("Alpha"),
                course("Alphabeta"),
                course("Beta"),
                Course {
                    event_kind: Some("exam".into()),
                    ..course("Aardvark")
                },
            ],
            ..ScheduleResponse::default()
        });

        panel.key(key(KeyCode::Char('e')), &mut app);
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(panel.screen, Screen::ExportCourse(_)));
        panel.key(key(KeyCode::Char(' ')), &mut app);
        panel.key(key(KeyCode::Down), &mut app);
        panel.key(key(KeyCode::Down), &mut app);
        panel.key(key(KeyCode::Char(' ')), &mut app);
        let choices = rendered_text(&render(&mut panel, &app, 38, 12));
        assert!(choices.contains("[x]Alpha"));
        assert!(choices.contains("[]Alphabeta"));
        assert!(choices.contains("[x]Beta"));
        assert!(!choices.contains("Aardvark"));
        panel.key(key(KeyCode::Enter), &mut app);
        let Screen::ExportFile(timetable) = &panel.screen else {
            panic!("expected selected export")
        };
        assert_eq!(
            timetable
                .courses()
                .iter()
                .map(|course| course.name.as_str())
                .collect::<Vec<_>>(),
            ["Alpha", "Beta"]
        );

        panel.key(key(KeyCode::Esc), &mut app);
        panel.key(key(KeyCode::Char('e')), &mut app);
        panel.key(key(KeyCode::Char(' ')), &mut app);
        panel.key(key(KeyCode::Enter), &mut app);
        let Screen::ExportFile(timetable) = &panel.screen else {
            panic!("expected single class export")
        };
        assert_eq!(timetable.courses().len(), 1);
        assert_eq!(timetable.courses()[0].name, "Alpha");

        panel.key(key(KeyCode::Esc), &mut app);
        panel.key(key(KeyCode::Char('e')), &mut app);
        panel.key(key(KeyCode::Char('a')), &mut app);
        let Screen::ExportFile(timetable) = &panel.screen else {
            panic!("expected whole semester export")
        };
        assert_eq!(timetable.courses().len(), 3);
    }

    #[test]
    fn pasted_share_is_bounded_and_kept_out_of_the_display_until_preview() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        let body = FIXTURE.trim().strip_prefix("WTS1:").unwrap();
        let mut document: serde_json::Value = serde_json::from_str(body).unwrap();
        let rows = document["courses"].as_array_mut().unwrap();
        let row = rows[0].clone();
        rows.resize(64, row);
        let payload = format!("WTS1:{document}\r\n");
        assert!(payload.len() > MAX_FIELD_BYTES);

        panel.paste(&format!("WTS1:{}", "多".repeat(MAX_SHARE_BYTES / 3 + 1)));
        assert!(panel.input.is_empty());
        assert!(panel.input_limit_reached);
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(panel.screen, Screen::ImportText));
        panel.paste(&payload);
        let pending = rendered_text(&render(&mut panel, &app, 40, 10));
        assert!(pending.contains("已输入"));
        assert!(!pending.contains("数学"));
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(panel.screen, Screen::ImportName(_)));
        panel.paste("测试好友");
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(panel.screen, Screen::Preview { .. }));
        let preview = rendered_text(&render(&mut panel, &app, 44, 11));
        assert!(preview.contains("默认隐藏"));
        assert!(preview.contains("64条排课"));
        panel.paste("y");
        assert!(matches!(panel.screen, Screen::Preview { .. }));
        assert!(app.shared_timetables.is_empty());
    }

    #[test]
    fn compressed_share_paste_and_file_import_reach_the_plain_preview() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        let code = include_str!("../../contracts/v1/fixtures/schedule-share-z1.txt").trim();
        let plain = SharedTimetable::decode(FIXTURE).unwrap();
        let oversized = format!("{}{code}\n", " ".repeat(MAX_SHARE_BYTES - code.len()));
        panel.paste(&oversized);
        assert!(panel.input_limit_reached);
        assert!(panel.input.is_empty());
        panel.paste(&format!(" \t{code}\r\n"));
        assert!(matches!(panel.screen, Screen::ImportText));
        let pending = rendered_text(&render(&mut panel, &app, 40, 10));
        assert!(pending.contains("已输入"));
        assert!(!pending.contains(code));
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(&panel.screen, Screen::ImportName(timetable) if *timetable == plain));
        panel.paste("二维码好友");
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(&panel.screen, Screen::Preview { timetable, .. } if *timetable == plain));
        assert!(rendered_text(&render(&mut panel, &app, 44, 11)).contains("默认隐藏"));
        panel.key(key(KeyCode::Esc), &mut app);
        let fixture = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../contracts/v1/fixtures/schedule-share-z1.txt");
        panel.key(key(KeyCode::Char('i')), &mut app);
        panel.paste(fixture.to_str().unwrap());
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(&panel.screen, Screen::ImportName(timetable) if *timetable == plain));
        panel.key(key(KeyCode::Esc), &mut app);
        panel.paste(&format!("{code}="));
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(panel.screen, Screen::ImportText));
        assert!(matches!(panel.notice, Some(Notice::Error(_))));
    }

    #[test]
    fn pasted_plain_json_accepts_the_same_horizontal_whitespace_as_file_import() {
        let payload = FIXTURE.trim().replace("\"start\":", "\t\"start\":");
        let expected = SharedTimetable::read(payload.as_bytes()).unwrap();
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        panel.paste(&payload);
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(&panel.screen, Screen::ImportName(timetable) if *timetable == expected));
    }

    #[test]
    fn compact_share_paste_and_file_import_keep_all_rows() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        let code = include_str!("../../contracts/v1/fixtures/schedule-share-z2-multi.txt").trim();
        let expected = SharedTimetable::decode(include_str!(
            "../../contracts/v1/fixtures/schedule-share-v1-multi.txt"
        ))
        .unwrap();
        let oversized = format!("{}{code}\n", " ".repeat(MAX_SHARE_BYTES - code.len()));
        panel.paste(&oversized);
        assert!(panel.input_limit_reached);
        assert!(panel.input.is_empty());
        panel.paste(&format!(" \t{code}\r\n"));
        assert!(matches!(panel.screen, Screen::ImportText));
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(&panel.screen, Screen::ImportName(timetable) if *timetable == expected));
        panel.paste("二维码好友");
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(
            matches!(&panel.screen, Screen::Preview { timetable, .. } if *timetable == expected)
        );
        assert!(rendered_text(&render(&mut panel, &app, 44, 11)).contains("14条排课"));
        panel.key(key(KeyCode::Esc), &mut app);
        let fixture = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../contracts/v1/fixtures/schedule-share-z2-multi.txt");
        panel.key(key(KeyCode::Char('i')), &mut app);
        panel.paste(fixture.to_str().unwrap());
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(&panel.screen, Screen::ImportName(timetable) if *timetable == expected));
        panel.key(key(KeyCode::Esc), &mut app);
        panel.paste(&format!("{code}="));
        panel.key(key(KeyCode::Enter), &mut app);
        assert!(matches!(panel.screen, Screen::ImportText));
        assert!(matches!(panel.notice, Some(Notice::Error(_))));
    }

    #[test]
    fn single_delete_confirms_the_captured_friend_name_and_can_be_cancelled() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        app.shared_timetables = ["甲", "乙"]
            .into_iter()
            .map(|name| SharedSchedule {
                name: name.into(),
                enabled: false,
                timetable: SharedTimetable::decode(FIXTURE).unwrap(),
            })
            .collect();
        panel.key(key(KeyCode::Down), &mut app);
        panel.key(key(KeyCode::Char('d')), &mut app);
        panel.key(key(KeyCode::Char('y')), &mut app);
        assert!(matches!(&panel.screen, Screen::Remove(entry) if entry.name == "乙"));
        app.shared_timetables.reverse();
        let question = rendered_text(&render(&mut panel, &app, 32, 10));
        assert!(question.contains("删除好友课表「乙」？"));
        assert!(question.contains("y确认删除"));
        panel.paste("y");
        panel.key(key(KeyCode::Esc), &mut app);
        assert!(matches!(panel.screen, Screen::Browse));
        assert_eq!(app.shared_timetables.len(), 2);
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
            if height >= 24 {
                for line in ["每节下课时间", "第1节08:45·课间5分钟", "第2节09:35"] {
                    assert!(visible.contains(line), "{visible}");
                }
            }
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
        assert!(rendered_text(&home).contains("e分享·i导入文件"));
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
        assert!(!panel.preview_drawn);
        for _ in 0..30 {
            panel.key(key(KeyCode::Down), &mut app);
        }
        render(&mut panel, &app, 26, 8);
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
