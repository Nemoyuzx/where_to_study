use std::{sync::mpsc, thread};

use chrono::NaiveDate;
use crossterm::event::{KeyCode, KeyEvent};
use ratatui::layout::{Constraint, Layout};
use ratatui::style::Style;
use ratatui::text::{Line, Span};
use ratatui::widgets::{Borders, Paragraph};
use ratatui::Frame;
use where_to_study_lib::config::{normalize_campus_id, today_in_app_tz, CAMPUSES};
use where_to_study_lib::daily_info;
use where_to_study_lib::error::ServiceResult;
use where_to_study_lib::models::{
    AlmanacRequest, AlmanacResponse, WeatherRequest, WeatherResponse,
};

use crate::{block_on, theme::Theme};

enum DailyResult {
    Weather {
        date: NaiveDate,
        campus: usize,
        result: ServiceResult<WeatherResponse>,
    },
    Almanac {
        date: NaiveDate,
        result: ServiceResult<AlmanacResponse>,
    },
}

struct Resource<T> {
    value: Option<T>,
    loading: bool,
    failed: bool,
}

impl<T> Default for Resource<T> {
    fn default() -> Self {
        Self {
            value: None,
            loading: false,
            failed: false,
        }
    }
}

impl<T> Resource<T> {
    fn begin(&mut self, force: bool) -> bool {
        if self.loading || (!force && (self.value.is_some() || self.failed)) {
            return false;
        }
        self.loading = true;
        self.failed = false;
        true
    }

    fn finish(&mut self, value: Option<T>) {
        self.loading = false;
        self.failed = value.is_none();
        if let Some(value) = value {
            self.value = Some(value);
        }
    }

    fn status_line(&self, label: &str, theme: &Theme) -> Option<Line<'static>> {
        if self.loading {
            return Some(Line::styled(
                format!("正在更新{label}…"),
                theme.muted_text(),
            ));
        }
        if self.failed {
            let suffix = if self.value.is_some() {
                "更新失败，保留上次结果"
            } else {
                "暂不可用，按 r 重试"
            };
            return Some(Line::styled(
                format!("{label}{suffix}"),
                theme.danger_text(),
            ));
        }
        None
    }
}

pub struct DailyPanel {
    campus: usize,
    date: NaiveDate,
    weather: [Resource<WeatherResponse>; CAMPUSES.len()],
    almanac: Resource<AlmanacResponse>,
    sender: mpsc::Sender<DailyResult>,
    receiver: mpsc::Receiver<DailyResult>,
    scroll: usize,
    max_scroll: usize,
    page_size: usize,
}

impl DailyPanel {
    pub fn open(campus_id: &str) -> Self {
        let mut panel = Self::new(campus_id, today_in_app_tz());
        panel.refresh(false);
        panel
    }

    fn new(campus_id: &str, date: NaiveDate) -> Self {
        let (sender, receiver) = mpsc::channel();
        let id = normalize_campus_id(Some(campus_id));
        Self {
            campus: CAMPUSES
                .iter()
                .position(|campus| campus.id == id)
                .unwrap_or(0),
            date,
            weather: Default::default(),
            almanac: Resource::default(),
            sender,
            receiver,
            scroll: 0,
            max_scroll: 0,
            page_size: 1,
        }
    }

    pub fn poll(&mut self) -> bool {
        let today = today_in_app_tz();
        let mut changed = today != self.date;
        if changed {
            self.date = today;
            self.weather = Default::default();
            self.almanac = Resource::default();
            self.scroll = 0;
            self.refresh(false);
        }
        while let Ok(message) = self.receiver.try_recv() {
            changed |= self.apply(message);
        }
        changed
    }

    fn apply(&mut self, message: DailyResult) -> bool {
        match message {
            DailyResult::Weather {
                date,
                campus,
                result,
            } if date == self.date => {
                self.weather[campus].finish(
                    result
                        .ok()
                        .filter(|value| value.campus_id == CAMPUSES[campus].id),
                );
                campus == self.campus
            }
            DailyResult::Almanac { date, result } if date == self.date => {
                self.almanac
                    .finish(result.ok().filter(|value| value.date == date.to_string()));
                true
            }
            _ => false,
        }
    }

    fn refresh(&mut self, force: bool) {
        let date = self.date;
        let campus = self.campus;
        if self.weather[campus].begin(force) {
            let sender = self.sender.clone();
            let worker = thread::Builder::new()
                .name("campus-weather".into())
                .spawn(move || {
                    let request = WeatherRequest {
                        campus_id: CAMPUSES[campus].id.into(),
                    };
                    let result = block_on(daily_info::fetch_weather(&request));
                    let _ = sender.send(DailyResult::Weather {
                        date,
                        campus,
                        result,
                    });
                });
            if worker.is_err() {
                self.weather[campus].finish(None);
            }
        }
        if self.almanac.begin(force) {
            let sender = self.sender.clone();
            let worker = thread::Builder::new()
                .name("campus-almanac".into())
                .spawn(move || {
                    let request = AlmanacRequest {
                        date: date.to_string(),
                    };
                    let result = block_on(daily_info::fetch_almanac(&request));
                    let _ = sender.send(DailyResult::Almanac { date, result });
                });
            if worker.is_err() {
                self.almanac.finish(None);
            }
        }
    }

    pub fn key(&mut self, key: KeyEvent) -> bool {
        if !key.modifiers.is_empty() {
            return true;
        }
        match key.code {
            KeyCode::Esc => return false,
            KeyCode::Left | KeyCode::Right => {
                let step = if key.code == KeyCode::Left {
                    CAMPUSES.len() - 1
                } else {
                    1
                };
                self.campus = (self.campus + step) % CAMPUSES.len();
                self.scroll = 0;
                self.refresh(false);
            }
            KeyCode::Char('r') => self.refresh(true),
            KeyCode::Up => self.scroll = self.scroll.saturating_sub(1),
            KeyCode::Down => self.scroll = self.scroll.saturating_add(1).min(self.max_scroll),
            KeyCode::PageUp => self.scroll = self.scroll.saturating_sub(self.page_size),
            KeyCode::PageDown => {
                self.scroll = self
                    .scroll
                    .saturating_add(self.page_size)
                    .min(self.max_scroll)
            }
            KeyCode::Home => self.scroll = 0,
            KeyCode::End => self.scroll = self.max_scroll,
            _ => {}
        }
        true
    }

    pub fn draw(&mut self, frame: &mut Frame, theme: &Theme) {
        let area = frame.area();
        let mut card = theme.card_block();
        if area.width >= 24 && area.height >= 6 {
            card = card.borders(Borders::ALL);
        }
        let inner = card.inner(area);
        frame.render_widget(card, area);
        let [title, body, footer] = Layout::vertical([
            Constraint::Length(1),
            Constraint::Min(0),
            Constraint::Length(1),
        ])
        .areas(inner);
        frame.render_widget(Line::styled("校园天气与黄历", theme.strong_text()), title);
        frame.render_widget(
            Line::styled("Esc 返回 · ←/→ 校区 · r 刷新 · ↑↓ 滚动", theme.muted_text()),
            footer,
        );

        let mut lines = vec![Line::styled(
            format!("{} · {} 北京时间", CAMPUSES[self.campus].name, self.date),
            theme.muted_text(),
        )];
        self.weather_lines(&mut lines, theme);
        lines.push(Line::default());
        self.almanac_lines(&mut lines, theme);

        let wrapped = wrap_lines(&lines, body.width);
        self.page_size = usize::from(body.height).max(1);
        self.max_scroll = wrapped.len().saturating_sub(self.page_size);
        self.scroll = self.scroll.min(self.max_scroll);
        frame.render_widget(
            Paragraph::new(
                wrapped
                    .into_iter()
                    .skip(self.scroll)
                    .take(self.page_size)
                    .collect::<Vec<_>>(),
            ),
            body,
        );
    }

    fn weather_lines(&self, lines: &mut Vec<Line<'static>>, theme: &Theme) {
        lines.push(Line::styled("天气", theme.primary_text()));
        let weather = &self.weather[self.campus];
        if let Some(value) = &weather.value {
            lines.push(Line::styled(
                format!(
                    "{} · {} {}°C",
                    display(&value.district),
                    display(&value.current_weather),
                    value.current_temperature
                ),
                theme.strong_text(),
            ));
            for day in &value.days {
                let rain = day
                    .precipitation_probability
                    .map(|value| format!(" · 降水 {value}%"))
                    .unwrap_or_default();
                lines.push(Line::from(format!(
                    "{} {} · 白天 {} / 夜间 {} · {}～{}°C{rain}",
                    display(&day.date),
                    display(&day.weekday),
                    display(&day.weather_day),
                    display(&day.weather_night),
                    day.temp_min,
                    day.temp_max,
                )));
            }
            lines.push(Line::styled(
                format!(
                    "{} · 来源 {}",
                    display(&value.report_time),
                    display(&value.source)
                ),
                theme.muted_text(),
            ));
        }
        lines.extend(weather.status_line("天气", theme));
    }

    fn almanac_lines(&self, lines: &mut Vec<Line<'static>>, theme: &Theme) {
        lines.push(Line::styled("黄历", theme.primary_text()));
        if let Some(value) = &self.almanac.value {
            lines.push(Line::styled(
                format!(
                    "{} · 农历 {} · 生肖{}",
                    display(&value.weekday),
                    display(&value.lunar_date),
                    display(&value.zodiac)
                ),
                theme.strong_text(),
            ));
            lines.push(Line::from(format!(
                "干支 · {}年 {}月 {}日",
                display(&value.ganzhi_year),
                display(&value.ganzhi_month),
                display(&value.ganzhi_day)
            )));
            let calendar_labels = [
                value.solar_term.as_deref(),
                value.lunar_festival.as_deref(),
                value.solar_festival.as_deref(),
            ]
            .into_iter()
            .flatten()
            .map(display)
            .filter(|part| !part.is_empty())
            .collect::<Vec<_>>();
            if !calendar_labels.is_empty() {
                lines.push(Line::from(calendar_labels.join(" · ")));
            }
            if let Some(yi) = &value.yi {
                lines.push(Line::from(format!("宜 · {}", display(yi))));
            }
            if let Some(ji) = &value.ji {
                lines.push(Line::from(format!("忌 · {}", display(ji))));
            }
            lines.push(Line::styled(
                format!("来源 {}", display(&value.source)),
                theme.muted_text(),
            ));
        }
        lines.extend(self.almanac.status_line("黄历", theme));
    }
}

fn display(value: &str) -> String {
    let text = value
        .chars()
        .map(|ch| if ch.is_control() { ' ' } else { ch })
        .collect::<String>();
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn wrap_lines(lines: &[Line<'static>], width: u16) -> Vec<Line<'static>> {
    let mut wrapped = Vec::new();
    let width = usize::from(width);
    if width == 0 {
        return wrapped;
    }
    for line in lines {
        let mut text = String::new();
        let mut columns = 0;
        for glyph in line.styled_graphemes(Style::default()) {
            let used = Span::raw(glyph.symbol).width();
            if used > width {
                continue;
            }
            if columns + used > width {
                wrapped.push(Line::styled(std::mem::take(&mut text), line.style));
                columns = 0;
            }
            text.push_str(glyph.symbol);
            columns += used;
        }
        wrapped.push(Line::styled(text, line.style));
    }
    wrapped
}

#[cfg(test)]
mod tests {
    use super::*;
    use crossterm::event::KeyModifiers;
    use ratatui::{backend::TestBackend, Terminal};
    use where_to_study_lib::models::WeatherDay;

    fn today() -> NaiveDate {
        NaiveDate::from_ymd_opt(2026, 12, 16).unwrap()
    }

    fn weather(campus: usize) -> WeatherResponse {
        WeatherResponse {
            campus_id: CAMPUSES[campus].id.into(),
            campus_name: CAMPUSES[campus].name.into(),
            district: if campus == 0 {
                "海淀区"
            } else {
                "昌平区"
            }
            .into(),
            current_weather: "多云".into(),
            current_temperature: 8,
            report_time: "8 分钟前发布".into(),
            source: "https://uapis.cn".into(),
            days: vec![WeatherDay {
                date: today().to_string(),
                weekday: "周三".into(),
                weather_day: "多云".into(),
                weather_night: "晴".into(),
                temp_max: 8,
                temp_min: -2,
                precipitation_probability: Some(20),
            }],
        }
    }

    fn almanac(date: NaiveDate) -> AlmanacResponse {
        AlmanacResponse {
            date: date.to_string(),
            weekday: "周三".into(),
            lunar_date: "冬月初八".into(),
            ganzhi_year: "丙午".into(),
            ganzhi_month: "庚子".into(),
            ganzhi_day: "丁巳".into(),
            zodiac: "马".into(),
            solar_term: None,
            lunar_festival: None,
            solar_festival: None,
            yi: Some("读书".into()),
            ji: None,
            source: "https://uapis.cn".into(),
        }
    }

    #[test]
    fn requests_are_deduplicated_and_a_retry_retains_prior_data() {
        let mut resource = Resource::default();
        assert!(resource.begin(false));
        assert!(!resource.begin(true));
        resource.finish(Some(1));
        assert!(!resource.begin(false));
        assert!(resource.begin(true));
        resource.finish(None);
        assert_eq!(resource.value, Some(1));
        assert!(resource.failed);
        assert!(!resource.begin(false));
        assert!(resource.begin(true));
    }

    #[test]
    fn responses_are_scoped_to_a_date_and_campus() {
        let date = today();
        let mut panel = DailyPanel::new("04", date);
        assert!(!panel.apply(DailyResult::Weather {
            date,
            campus: 0,
            result: Ok(weather(0)),
        }));
        assert!(panel.weather[0].value.is_some());
        assert!(panel.weather[1].value.is_none());
        let yesterday = date.pred_opt().unwrap();
        assert!(!panel.apply(DailyResult::Almanac {
            date: yesterday,
            result: Ok(almanac(yesterday)),
        }));
        assert!(panel.almanac.value.is_none());
        assert!(panel.apply(DailyResult::Weather {
            date,
            campus: 1,
            result: Ok(weather(1)),
        }));
        assert_eq!(panel.weather[1].value.as_ref().unwrap().district, "昌平区");
    }

    #[test]
    fn renders_themed_weather_and_almanac_and_scrolls_on_short_terminals() {
        let date = today();
        let mut panel = DailyPanel::new("04", date);
        panel.apply(DailyResult::Weather {
            date,
            campus: 1,
            result: Ok(weather(1)),
        });
        panel.apply(DailyResult::Almanac {
            date,
            result: Ok(almanac(date)),
        });
        let theme = &crate::theme::DARK;
        let mut terminal = Terminal::new(TestBackend::new(36, 10)).unwrap();
        terminal.draw(|frame| panel.draw(frame, theme)).unwrap();
        let top = terminal.backend().buffer().content();
        assert!(top
            .iter()
            .any(|cell| cell.symbol() == "天" && cell.fg == theme.primary));
        assert!(panel.max_scroll > 0);
        assert!(panel.key(KeyEvent::new(KeyCode::End, KeyModifiers::NONE)));
        terminal.draw(|frame| panel.draw(frame, theme)).unwrap();
        let buffer = terminal.backend().buffer();
        let visible: String = buffer
            .content()
            .chunks(usize::from(buffer.area.width))
            .map(|row| {
                let mut visible_row = String::new();
                let mut x = 0;
                while x < row.len() {
                    let symbol = row[x].symbol();
                    visible_row.push_str(symbol);
                    // A wide glyph covers the following buffer cell on a real terminal.
                    x += Span::raw(symbol).width().max(1);
                }
                visible_row
            })
            .collect();
        assert!(visible.replace(' ', "").contains("读书"), "{visible:?}");
        assert!(!visible.contains('忌'));
        assert!(!panel.key(KeyEvent::new(KeyCode::Esc, KeyModifiers::NONE)));
        assert_eq!(display("华北\x1b\n 多云"), "华北 多云");
    }
}
