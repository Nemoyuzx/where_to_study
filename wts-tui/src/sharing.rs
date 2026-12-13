use std::fs::File;
use std::path::Path;

use chrono::{Datelike, Duration, NaiveDate};
use crossterm::event::{KeyCode, KeyEvent, KeyModifiers};
use ratatui::widgets::{Borders, Paragraph, Wrap};
use ratatui::Frame;
use where_to_study_lib::config::today_in_app_tz;
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::schedule_share::{selectable_names, SharedTimetable};
use where_to_study_lib::shared_timetables::{courses_on, normalize_name, SharedTimetableStore};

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

pub struct SharingPanel {
    screen: Screen,
    date: NaiveDate,
    selected: usize,
    scroll: u16,
    input: String,
    message: String,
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
            message: String::new(),
            preview_drawn: false,
        }
    }

    pub fn did_draw(&mut self) {
        self.preview_drawn = matches!(self.screen, Screen::Preview { .. } | Screen::Clear);
    }

    pub fn key(&mut self, key: KeyEvent, app: &mut App) -> bool {
        if key.code == KeyCode::Esc {
            if matches!(self.screen, Screen::Browse) {
                return false;
            }
            self.screen = Screen::Browse;
            self.input.clear();
            self.message.clear();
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
                self.screen = Screen::ImportFile;
            }
            KeyCode::Char('c') if !app.shared_timetables.is_empty() => {
                self.preview_drawn = false;
                self.screen = Screen::Clear;
            }
            KeyCode::Char('e') if app.schedule.is_some() => {
                self.input.clear();
                self.screen = Screen::ExportCourse;
            }
            KeyCode::Char('e') => self.message = "先刷新本人课表，再离线导出。".into(),
            KeyCode::Char('r') => match SharedTimetableStore::open().and_then(|store| store.load())
            {
                Ok(entries) => {
                    app.shared_timetables = entries;
                    self.selected = self
                        .selected
                        .min(app.shared_timetables.len().saturating_sub(1));
                    self.message.clear();
                }
                Err(error) => self.message = error.message,
            },
            KeyCode::Char(' ') => {
                if let Some(entry) = app.shared_timetables.get(self.selected) {
                    match SharedTimetableStore::open()
                        .and_then(|store| store.set_enabled(&entry.name, !entry.enabled))
                    {
                        Ok(entries) => {
                            app.shared_timetables = entries;
                            self.message.clear();
                        }
                        Err(error) => self.message = error.message,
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
                self.message = match self.screen {
                    Screen::Preview { .. } => {
                        "已导入好友课表（默认隐藏）。按空格启用选中课表。".into()
                    }
                    Screen::Clear => "已清除全部好友课表。".into(),
                    Screen::ExportFile(_) => "已创建 WTS1 文本文件。".into(),
                    _ => String::new(),
                };
                self.screen = screen;
                self.input.clear();
                self.preview_drawn = false;
                self.scroll = 0;
            }
            Err(error) => self.message = error.message,
        }
    }

    pub fn draw(&self, frame: &mut Frame, app: &App, theme: &Theme) {
        let mut lines = Vec::new();
        if !self.message.is_empty() {
            lines.push(self.message.clone());
        }
        let mut scroll = 0;
        match &self.screen {
            Screen::Browse => {
                lines.push(
                    "Esc 返回 · ↑↓ 选备注 · 空格 显隐 · i 导入 · e 导出 · c 清除 · r 重读".into(),
                );
                let first = self.selected.saturating_sub(3);
                for (index, entry) in app.shared_timetables.iter().enumerate().skip(first).take(5) {
                    let marker = if index == self.selected { '▶' } else { ' ' };
                    let visibility = if entry.enabled { "显示" } else { "隐藏" };
                    lines.push(format!(
                        "{marker} {visibility} · {} · {}",
                        entry.name,
                        entry.timetable.start()
                    ));
                }
                if app.shared_timetables.is_empty() {
                    lines.push("尚未导入好友课表。".into());
                }
                lines.push(format!(
                    "{} · ←→ 日期 · PgUp/PgDn 周 · j/k 浏览课程",
                    self.date
                ));
                let rows = courses_on(&app.shared_timetables, self.date);
                if rows.is_empty() {
                    lines.push("当天没有启用的好友课程。".into());
                }
                let offset = usize::from(self.scroll).min(rows.len().saturating_sub(1));
                for row in rows
                    .into_iter()
                    .skip(offset)
                    .take(usize::from(frame.area().height.max(1)))
                {
                    let (start, end) = row.course.time_range();
                    lines.push(format!(
                        "{start}–{end} · {} · {} · {}",
                        row.source, row.course.name, row.course.room
                    ));
                }
            }
            Screen::ImportFile => lines.push(format!(
                "WTS1 UTF-8 文本文件路径（Enter / Esc）\n> {}",
                self.input
            )),
            Screen::ImportName(_) => lines.push(format!(
                "填写本地好友备注（Enter 预览 / Esc 返回）\n> {}",
                self.input
            )),
            Screen::Clear => lines.push(format!(
                "清除已导入的 {} 份本地好友课表？\ny 确认 · Esc 返回",
                app.shared_timetables.len()
            )),
            Screen::Preview { name, timetable } => {
                lines.push(format!(
                    "y 确认导入（默认隐藏）· Esc 取消 · ↑↓ 浏览\n{name} · 第一周周一 {} · {} 条排课",
                    timetable.start(),
                    timetable.courses().len()
                ));
                for course in timetable.courses() {
                    let (start, end) = course.time_range();
                    lines.push(format!(
                        "周{} {start}–{end} · {} · {} · 周次 {:?}",
                        course.weekday,
                        course.name,
                        course.room,
                        course.weeks()
                    ));
                }
                scroll = self.scroll.min(lines.len().saturating_sub(1) as u16);
            }
            Screen::ExportCourse => {
                lines.push(format!(
                    "输入精确课程名，留空导出本学期全部本人课程（Enter / Esc）\n> {}",
                    self.input
                ));
                if let Some(schedule) = &app.schedule {
                    lines.extend(selectable_names(schedule));
                }
            }
            Screen::ExportFile(_) => lines.push(format!(
                "保存为新的 WTS1 明文文件，已有文件不会覆盖（Enter / Esc）\n> {}",
                self.input
            )),
        }
        frame.render_widget(
            Paragraph::new(lines.join("\n"))
                .wrap(Wrap { trim: false })
                .scroll((scroll, 0))
                .style(theme.strong_text())
                .block(theme.card_block().borders(Borders::ALL).title("好友课表")),
            frame.area(),
        );
    }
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

    const FIXTURE: &str = include_str!("../../contracts/v1/fixtures/schedule-share-v1.txt");

    #[test]
    fn preview_rejects_confirmation_delivered_before_the_terminal_draws() {
        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        panel.screen = Screen::ImportName(SharedTimetable::decode(FIXTURE).unwrap());
        panel.input = "本地备注".into();
        assert!(panel.key(KeyEvent::new(KeyCode::Enter, KeyModifiers::NONE), &mut app));
        assert!(matches!(panel.screen, Screen::Preview { .. }));
        assert!(panel.key(
            KeyEvent::new(KeyCode::Char('y'), KeyModifiers::NONE),
            &mut app
        ));
        assert!(matches!(panel.screen, Screen::Preview { .. }));
        assert!(app.shared_timetables.is_empty());
        assert!(panel.key(KeyEvent::new(KeyCode::Esc, KeyModifiers::NONE), &mut app));
        assert!(matches!(panel.screen, Screen::Browse));
    }

    #[test]
    fn hidden_schedule_stays_in_the_list_without_overlaying_the_date() {
        use ratatui::{backend::TestBackend, Terminal};
        use where_to_study_lib::shared_timetables::SharedSchedule;

        let mut app = App::new(false);
        let mut panel = SharingPanel::new(None);
        panel.date = NaiveDate::from_ymd_opt(2026, 9, 21).unwrap();
        app.shared_timetables.push(SharedSchedule {
            name: "小林".into(),
            enabled: false,
            timetable: SharedTimetable::decode(FIXTURE).unwrap(),
        });

        let draw = |app: &App| {
            let mut terminal = Terminal::new(TestBackend::new(100, 20)).unwrap();
            terminal
                .draw(|frame| panel.draw(frame, app, &crate::theme::LIGHT))
                .unwrap();
            terminal
                .backend()
                .buffer()
                .content()
                .iter()
                .map(|cell| cell.symbol())
                .collect::<String>()
                .replace(' ', "")
        };
        let hidden = draw(&app);
        assert!(hidden.contains("隐藏·小林"));
        assert!(!hidden.contains("数学"));
        app.shared_timetables[0].enabled = true;
        let visible = draw(&app);
        assert!(visible.contains("显示·小林"));
        assert!(visible.contains("小林·数学"));
        app.shared_timetables[0].enabled = false;
        assert!(!draw(&app).contains("数学"));
    }
}
