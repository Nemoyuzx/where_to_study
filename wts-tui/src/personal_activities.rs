use crate::{app::App, theme::Theme};
use chrono::{Duration, NaiveDate};
use crossterm::event::{KeyCode, KeyEvent, KeyModifiers};
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::text::Line;
use ratatui::widgets::{Borders, List, ListItem, ListState, Paragraph, Wrap};
use ratatui::Frame;
use where_to_study_lib::config::today_in_app_tz;
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::personal_activities::{
    parse_date, ActivityFields, PersonalActivity, PersonalActivityStore,
};

const LABELS: [&str; 6] = [
    "活动名称",
    "日期 YYYY-MM-DD",
    "开始 HH:mm",
    "结束 HH:mm",
    "地点",
    "备注",
];

fn store(app: &App) -> ServiceResult<&PersonalActivityStore> {
    app.personal_activity_store
        .as_ref()
        .ok_or_else(|| ServiceError::new("无法确定个人活动目录。"))
}

pub fn reload(app: &mut App) {
    match store(app).and_then(PersonalActivityStore::load) {
        Ok(entries) => {
            app.personal_activities = entries;
            app.personal_activity_error = None;
        }
        Err(error) => {
            app.personal_activities.clear();
            app.personal_activity_error = Some(error.message);
        }
    }
}

fn entries_on(app: &App, date: NaiveDate) -> impl Iterator<Item = &PersonalActivity> {
    let date = date.to_string();
    app.personal_activities
        .iter()
        .filter(move |entry| entry.fields.date == date)
}

pub struct Panel {
    date: NaiveDate,
    selected: usize,
    screen: Screen,
    notice: Option<(bool, String)>,
}

enum Screen {
    List,
    Detail(u16),
    Form(Box<Form>),
    Confirm(Confirmation),
}

enum Confirmation {
    Delete(PersonalActivity),
    Clear(Vec<PersonalActivity>),
    ClearUnreadable,
}

impl Confirmation {
    fn prompt(&self) -> String {
        match self {
            Self::Delete(entry) => format!(
                "删除 {} 的个人活动「{}」？",
                entry.fields.date, entry.fields.title
            ),
            Self::Clear(entries) => format!("清除本机的全部个人活动（{} 项）？", entries.len()),
            Self::ClearUnreadable => "清除无法读取的本地个人活动文件？".into(),
        }
    }

    fn apply(&self, store: &PersonalActivityStore) -> ServiceResult<Vec<PersonalActivity>> {
        match self {
            Self::Delete(entry) => store.remove_confirmed(entry),
            Self::Clear(entries) => store.clear_confirmed(entries).map(|()| Vec::new()),
            Self::ClearUnreadable => store.clear_unreadable_confirmed().map(|()| Vec::new()),
        }
    }
}

impl Panel {
    pub fn open(date: NaiveDate, adding: bool) -> Self {
        Self {
            date,
            selected: 0,
            screen: if adding {
                Form::open(date, None)
            } else {
                Screen::List
            },
            notice: None,
        }
    }

    pub fn paste(&mut self, text: &str) -> bool {
        let Screen::Form(form) = &mut self.screen else {
            return false;
        };
        form.paste(text);
        true
    }

    pub fn key(&mut self, app: &mut App, key: KeyEvent) -> bool {
        match &mut self.screen {
            Screen::Form(form) => match key.code {
                KeyCode::Esc => {
                    self.notice = None;
                    self.screen = Screen::List;
                }
                KeyCode::Enter if key.modifiers != KeyModifiers::ALT => match form.save(app) {
                    Ok((entry, entries)) => {
                        app.personal_activities = entries;
                        app.personal_activity_error = None;
                        self.date = parse_date(&entry.fields.date).unwrap_or(self.date);
                        self.selected = entries_on(app, self.date)
                            .position(|item| item.id == entry.id)
                            .unwrap_or(0);
                        self.notice = Some((false, "个人活动已保存。".into()));
                        self.screen = Screen::List;
                    }
                    Err(error) => self.notice = Some((true, error.message)),
                },
                _ => form.key(key),
            },
            Screen::Confirm(confirmation) => match key.code {
                KeyCode::Char('y' | 'Y') if !key.modifiers.contains(KeyModifiers::CONTROL) => {
                    self.notice = Some(
                        match store(app).and_then(|store| confirmation.apply(store)) {
                            Ok(entries) => {
                                app.personal_activities = entries;
                                app.personal_activity_error = None;
                                (false, "已删除本地个人活动。".into())
                            }
                            Err(error) => {
                                reload(app);
                                (true, error.message)
                            }
                        },
                    );
                    self.selected = self
                        .selected
                        .min(entries_on(app, self.date).count().saturating_sub(1));
                    self.screen = Screen::List;
                }
                KeyCode::Esc | KeyCode::Char('n' | 'N') => self.screen = Screen::List,
                _ => {}
            },
            Screen::Detail(scroll) => match key.code {
                KeyCode::Esc | KeyCode::Enter => self.screen = Screen::List,
                KeyCode::Up => *scroll = scroll.saturating_sub(1),
                KeyCode::Down => *scroll = scroll.saturating_add(1),
                KeyCode::PageUp => *scroll = scroll.saturating_sub(5),
                KeyCode::PageDown => *scroll = scroll.saturating_add(5),
                _ => {}
            },
            Screen::List => return self.list_key(app, key.code),
        }
        true
    }

    fn list_key(&mut self, app: &mut App, key: KeyCode) -> bool {
        self.notice = None;
        match key {
            KeyCode::Esc => return false,
            KeyCode::Up => self.selected = self.selected.saturating_sub(1),
            KeyCode::Down => {
                self.selected =
                    (self.selected + 1).min(entries_on(app, self.date).count().saturating_sub(1));
            }
            KeyCode::Left | KeyCode::Right | KeyCode::PageUp | KeyCode::PageDown => {
                let days = match key {
                    KeyCode::Left => -1,
                    KeyCode::Right => 1,
                    KeyCode::PageUp => -7,
                    _ => 7,
                };
                if let Some(date) = self.date.checked_add_signed(Duration::days(days)) {
                    self.date = date;
                }
                self.selected = 0;
            }
            KeyCode::Char('t') => {
                self.date = today_in_app_tz();
                self.selected = 0;
            }
            KeyCode::Char('a') => self.screen = Form::open(self.date, None),
            KeyCode::Char('r') => {
                reload(app);
                self.selected = self
                    .selected
                    .min(entries_on(app, self.date).count().saturating_sub(1));
            }
            KeyCode::Char('c') => {
                let confirmation = if app.personal_activity_error.is_some() {
                    Confirmation::ClearUnreadable
                } else {
                    Confirmation::Clear(app.personal_activities.clone())
                };
                self.screen = Screen::Confirm(confirmation);
            }
            KeyCode::Enter | KeyCode::Char('e' | 'd') => {
                if let Some(entry) = entries_on(app, self.date).nth(self.selected) {
                    self.screen = match key {
                        KeyCode::Enter => Screen::Detail(0),
                        KeyCode::Char('e') => Form::open(self.date, Some(entry.clone())),
                        _ => Screen::Confirm(Confirmation::Delete(entry.clone())),
                    };
                }
            }
            _ => {}
        }
        true
    }

    pub fn draw(&self, frame: &mut Frame, area: Rect, app: &App, theme: &Theme) {
        let [header, body, footer] = Layout::vertical([
            Constraint::Length(3),
            Constraint::Min(0),
            Constraint::Length(5),
        ])
        .areas(area);
        let title = match &self.screen {
            Screen::Form(form) if form.original.is_some() => "编辑个人活动".into(),
            Screen::Form(_) => "新增个人活动".into(),
            _ => format!("个人活动 · {}", self.date),
        };
        frame.render_widget(
            Paragraph::new(title)
                .style(theme.strong_text())
                .block(theme.card_block().borders(Borders::ALL)),
            header,
        );
        let help = match &self.screen {
            Screen::Form(form) => {
                form.draw(frame, body, theme);
                "Tab/↑↓ 切换字段 · Ctrl+U 清空 · Enter 保存 · Esc 取消\n时间均为北京时间，两项都留空表示全天 · 备注 Alt+Enter 换行"
            }
            Screen::Detail(scroll) => {
                if let Some(entry) = entries_on(app, self.date).nth(self.selected) {
                    let fields = &entry.fields;
                    let text = format!(
                        "{} · {}\n{}\n地点：{}\n备注：{}",
                        fields.date,
                        fields.time_label(),
                        fields.title,
                        fields.location.as_deref().unwrap_or("未填写"),
                        fields.notes.as_deref().unwrap_or("未填写")
                    );
                    frame.render_widget(
                        Paragraph::new(text)
                            .wrap(Wrap { trim: false })
                            .scroll((*scroll, 0))
                            .block(theme.card_block().borders(Borders::ALL)),
                        body,
                    );
                }
                "↑↓ / PgUp PgDn 浏览 · Esc 返回"
            }
            Screen::Confirm(confirmation) => {
                frame.render_widget(
                    Paragraph::new(confirmation.prompt())
                        .wrap(Wrap { trim: false })
                        .block(theme.card_block().borders(Borders::ALL)),
                    body,
                );
                "y 确认 · n/Esc 取消"
            }
            Screen::List => {
                self.draw_list(frame, body, app, theme);
                "←→ 切换日期 · PgUp/PgDn 切换周 · ↑↓ 选择 · Enter 详情\na 新增 · e 编辑 · d 删除 · c 清除全部 · t 今天 · r 重读 · Esc 返回"
            }
        };
        let mut lines = Vec::new();
        if let Some((is_error, message)) = &self.notice {
            lines.push(Line::styled(
                message.as_str(),
                if *is_error {
                    theme.danger_text()
                } else {
                    theme.strong_text()
                },
            ));
        }
        lines.extend(help.lines().map(Line::from));
        frame.render_widget(
            Paragraph::new(lines)
                .wrap(Wrap { trim: false })
                .block(theme.card_block().borders(Borders::ALL)),
            footer,
        );
    }

    fn draw_list(&self, frame: &mut Frame, body: Rect, app: &App, theme: &Theme) {
        let rows: Vec<_> = entries_on(app, self.date)
            .map(|entry| {
                ListItem::new(format!(
                    "{} · {}",
                    entry.fields.time_label(),
                    entry.fields.title
                ))
            })
            .collect();
        if rows.is_empty() {
            let message = app
                .personal_activity_error
                .as_deref()
                .unwrap_or("当天没有个人活动。");
            frame.render_widget(
                Paragraph::new(message)
                    .wrap(Wrap { trim: false })
                    .block(theme.card_block().borders(Borders::ALL)),
                body,
            );
            return;
        }
        let mut state = ListState::default().with_selected(Some(self.selected));
        frame.render_stateful_widget(
            List::new(rows)
                .highlight_style(theme.primary_selected())
                .highlight_symbol("▶ ")
                .block(theme.card_block().borders(Borders::ALL)),
            body,
            &mut state,
        );
    }
}

struct Form {
    original: Option<PersonalActivity>,
    input: [String; 6],
    field: usize,
    cursor: usize,
}

impl Form {
    fn open(date: NaiveDate, original: Option<PersonalActivity>) -> Screen {
        let fields = original.as_ref().map_or_else(
            || ActivityFields {
                date: date.to_string(),
                ..ActivityFields::default()
            },
            |entry| entry.fields.clone(),
        );
        let cursor = fields.title.len();
        Screen::Form(Box::new(Self {
            original,
            input: [
                fields.title,
                fields.date,
                fields.start.unwrap_or_default(),
                fields.end.unwrap_or_default(),
                fields.location.unwrap_or_default(),
                fields.notes.unwrap_or_default(),
            ],
            field: 0,
            cursor,
        }))
    }

    fn save(&self, app: &App) -> ServiceResult<(PersonalActivity, Vec<PersonalActivity>)> {
        let [title, date, start, end, location, notes] = self.input.clone();
        let fields = ActivityFields {
            title,
            date,
            start: Some(start),
            end: Some(end),
            location: Some(location),
            notes: Some(notes),
        };
        let store = store(app)?;
        match &self.original {
            Some(original) => store.edit_confirmed(original, fields),
            None => store.add(fields),
        }
    }

    fn key(&mut self, key: KeyEvent) {
        let value = &mut self.input[self.field];
        match key.code {
            KeyCode::Tab | KeyCode::Down => self.focus(1),
            KeyCode::BackTab | KeyCode::Up => self.focus(LABELS.len() - 1),
            KeyCode::Home => self.cursor = 0,
            KeyCode::End => self.cursor = value.len(),
            KeyCode::Left => self.cursor = self.previous(),
            KeyCode::Right => self.cursor = self.next(),
            KeyCode::Backspace => {
                let previous = self.previous();
                self.input[self.field].replace_range(previous..self.cursor, "");
                self.cursor = previous;
            }
            KeyCode::Delete => {
                let next = self.next();
                self.input[self.field].replace_range(self.cursor..next, "");
            }
            KeyCode::Char('u') if key.modifiers == KeyModifiers::CONTROL => {
                value.clear();
                self.cursor = 0;
            }
            KeyCode::Enter if self.field == 5 && key.modifiers == KeyModifiers::ALT => {
                self.insert("\n")
            }
            KeyCode::Char(ch)
                if !ch.is_control() && (key.modifiers - KeyModifiers::SHIFT).is_empty() =>
            {
                self.insert(ch.encode_utf8(&mut [0_u8; 4]));
            }
            _ => {}
        }
    }

    fn paste(&mut self, text: &str) {
        let text = text.replace("\r\n", "\n").replace('\r', "\n");
        let text: String = text
            .chars()
            .filter(|ch| !ch.is_control() || (self.field == 5 && matches!(ch, '\n' | '\t')))
            .collect();
        self.insert(&text);
    }

    fn focus(&mut self, offset: usize) {
        self.field = (self.field + offset) % LABELS.len();
        self.cursor = self.input[self.field].len();
    }

    fn previous(&self) -> usize {
        self.input[self.field][..self.cursor]
            .char_indices()
            .next_back()
            .map_or(0, |(offset, _)| offset)
    }

    fn next(&self) -> usize {
        self.cursor
            + self.input[self.field][self.cursor..]
                .chars()
                .next()
                .map_or(0, char::len_utf8)
    }

    fn insert(&mut self, value: &str) {
        self.input[self.field].insert_str(self.cursor, value);
        self.cursor += value.len();
    }

    fn draw(&self, frame: &mut Frame, body: Rect, theme: &Theme) {
        let lines: Vec<_> = self
            .input
            .iter()
            .enumerate()
            .map(|(index, value)| {
                let label = LABELS[index];
                if self.field == index {
                    let (left, right) = value.split_at(self.cursor);
                    let visible = usize::from(body.width.saturating_sub(20)) / 2;
                    let start = left
                        .char_indices()
                        .rev()
                        .nth(visible.saturating_sub(1))
                        .map_or(0, |(index, _)| index);
                    Line::styled(
                        format!(
                            "{label}：{}│{}",
                            left[start..].replace('\n', "↵"),
                            right.replace('\n', "↵")
                        ),
                        theme.primary_selected(),
                    )
                } else {
                    Line::from(format!("{label}：{}", value.replace('\n', "↵")))
                }
            })
            .collect();
        frame.render_widget(
            Paragraph::new(lines)
                .scroll((
                    (self.field as u16).saturating_sub(body.height.saturating_sub(3)),
                    0,
                ))
                .block(theme.card_block().borders(Borders::ALL)),
            body,
        );
    }
}
