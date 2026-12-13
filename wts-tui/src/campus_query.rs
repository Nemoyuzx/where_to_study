use std::{sync::mpsc, thread};

use chrono::{Days, NaiveDate, NaiveDateTime, NaiveTime, Timelike};
use crossterm::event::{KeyCode, KeyEvent, KeyModifiers};
use where_to_study_lib::campus_info::{self, CampusServiceHours, ClassroomForecast};
use where_to_study_lib::config::{now_in_app_clock, today_in_app_tz, Campus, CAMPUSES, SLOT_TIMES};

use crate::app::{App, QuerySection};
use crate::{block_on, Message};

pub struct CampusQuery<T> {
    campus: usize,
    day_offset: u64,
    pub search: String,
    pub result: Option<T>,
    pub error: Option<String>,
    sequence: u64,
    pending: Option<u64>,
}

impl<T> Default for CampusQuery<T> {
    fn default() -> Self {
        Self {
            campus: 0,
            day_offset: 0,
            search: String::new(),
            result: None,
            error: None,
            sequence: 0,
            pending: None,
        }
    }
}

impl<T> CampusQuery<T> {
    pub fn campus(&self) -> Campus {
        CAMPUSES[self.campus]
    }

    pub fn date(&self) -> NaiveDate {
        self.date_from(today_in_app_tz())
    }

    fn date_from(&self, today: NaiveDate) -> NaiveDate {
        today + Days::new(self.day_offset)
    }

    pub fn loading(&self) -> bool {
        self.pending == Some(self.sequence)
    }

    fn invalidate(&mut self) {
        self.sequence = self.sequence.wrapping_add(1);
        self.result = None;
        self.error = None;
    }

    fn start(&mut self) -> u64 {
        self.sequence = self.sequence.wrapping_add(1);
        self.pending = Some(self.sequence);
        self.sequence
    }

    pub fn finish(&mut self, id: u64, result: Result<T, String>) {
        if self.pending != Some(id) {
            return;
        }
        self.pending = None;
        if self.sequence != id {
            return;
        }
        match result {
            Ok(result) => {
                self.result = Some(result);
                self.error = None;
            }
            Err(error) => self.error = Some(error),
        }
    }

    fn adjust(&mut self, key: KeyCode, max_days: u64) -> bool {
        let next = match key {
            KeyCode::Char('c') => {
                self.campus = (self.campus + 1) % CAMPUSES.len();
                self.invalidate();
                return true;
            }
            KeyCode::Char('[') => self.day_offset.saturating_sub(1),
            KeyCode::Char(']') => (self.day_offset + 1).min(max_days),
            _ => return false,
        };
        if next != self.day_offset {
            self.day_offset = next;
            self.invalidate();
        }
        true
    }
}

pub enum CampusEdit {
    Search,
    Time(String),
}

#[derive(Default)]
pub struct CampusQueries {
    pub service: CampusQuery<CampusServiceHours>,
    pub forecast: CampusQuery<ClassroomForecast>,
    pub edit: Option<CampusEdit>,
    pub time: Option<String>,
    pub open_only: bool,
    pub slot: Option<u8>,
    today: Option<NaiveDate>,
    last_service_minute: Option<NaiveDateTime>,
}

impl CampusQueries {
    fn search_mut(&mut self, section: QuerySection) -> &mut String {
        match section {
            QuerySection::ServiceHours => &mut self.service.search,
            _ => &mut self.forecast.search,
        }
    }

    fn set_time(&mut self, time: Option<String>) {
        if time != self.time {
            self.time = time;
            self.service.invalidate();
            self.last_service_minute = None;
        }
    }

    fn observe_day(&mut self, current: NaiveDate) {
        if self
            .today
            .replace(current)
            .is_some_and(|previous| previous != current)
        {
            self.service.invalidate();
            self.forecast.invalidate();
            self.last_service_minute = None;
        }
    }

    fn service_needs_clock_update(&self, minute: NaiveDateTime) -> bool {
        self.time.is_none()
            && self.service.pending.is_none()
            && self.service.error.is_none()
            && self
                .last_service_minute
                .is_some_and(|previous| previous != minute)
    }
}

fn shanghai_minute() -> NaiveDateTime {
    let now = now_in_app_clock();
    now.date_naive()
        .and_hms_opt(now.hour(), now.minute(), 0)
        .unwrap()
}

pub fn tick(app: &mut App, tx: &mpsc::Sender<Message>) {
    let minute = shanghai_minute();
    let queries = &mut app.campus_queries;
    queries.observe_day(minute.date());
    if app.selected_tab_index == 4
        && app.query_section == QuerySection::ServiceHours
        && queries.service_needs_clock_update(minute)
    {
        start_service(queries, minute, false, tx);
    }
}

fn start_service(
    queries: &mut CampusQueries,
    minute: NaiveDateTime,
    refresh: bool,
    tx: &mpsc::Sender<Message>,
) {
    let id = queries.service.start();
    queries.last_service_minute = Some(minute);
    let campus = queries.service.campus().id;
    let date = queries.service.date_from(minute.date()).to_string();
    let time = queries
        .time
        .clone()
        .unwrap_or_else(|| minute.format("%H:%M").to_string());
    let tx = tx.clone();
    thread::spawn(move || {
        let result = if refresh {
            block_on(campus_info::refresh_campus_service_hours(
                campus,
                Some(&date),
                Some(&time),
            ))
        } else {
            block_on(campus_info::fetch_campus_service_hours(
                campus,
                Some(&date),
                Some(&time),
            ))
        };
        let _ = tx.send(Message::ServiceHours { id, result });
    });
}

pub fn handle_key(app: &mut App, key: KeyEvent, tx: &mpsc::Sender<Message>) {
    let section = app.query_section;
    let queries = &mut app.campus_queries;
    if let Some(edit) = queries.edit.take() {
        match edit {
            CampusEdit::Search => {
                let search = queries.search_mut(section);
                match key.code {
                    KeyCode::Esc | KeyCode::Enter => return,
                    KeyCode::Backspace => {
                        search.pop();
                    }
                    KeyCode::Char(ch)
                        if !key
                            .modifiers
                            .intersects(KeyModifiers::CONTROL | KeyModifiers::ALT)
                            && search.chars().count() < 120 =>
                    {
                        search.push(ch)
                    }
                    _ => {}
                }
                app.query_scroll = 0;
                queries.edit = Some(CampusEdit::Search);
            }
            CampusEdit::Time(mut input) => {
                match key.code {
                    KeyCode::Esc => {
                        app.clear_error();
                        return;
                    }
                    KeyCode::Enter => {
                        if input.is_empty() {
                            queries.set_time(None);
                            app.query_scroll = 0;
                            app.clear_error();
                            return;
                        }
                        if NaiveTime::parse_from_str(&input, "%H:%M")
                            .is_ok_and(|time| time.format("%H:%M").to_string() == input)
                        {
                            queries.set_time(Some(input));
                            app.query_scroll = 0;
                            app.clear_error();
                            return;
                        }
                        queries.edit = Some(CampusEdit::Time(input));
                        app.set_error("请输入 HH:MM 格式的北京时间，例如 12:30。".into());
                        return;
                    }
                    KeyCode::Backspace => {
                        input.pop();
                    }
                    KeyCode::Char(ch @ ('0'..='9' | ':')) if input.len() < 5 => input.push(ch),
                    _ => {}
                }
                queries.edit = Some(CampusEdit::Time(input));
            }
        }
        return;
    }
    let service = section == QuerySection::ServiceHours;
    match key.code {
        KeyCode::Up => app.query_scroll = app.query_scroll.saturating_sub(1),
        KeyCode::Down => app.query_scroll = app.query_scroll.saturating_add(1),
        KeyCode::PageUp => app.query_scroll = app.query_scroll.saturating_sub(8),
        KeyCode::PageDown => app.query_scroll = app.query_scroll.saturating_add(8),
        KeyCode::Char('r') => {
            let (busy, loading) = if service {
                (queries.service.pending.is_some(), queries.service.loading())
            } else {
                (
                    queries.forecast.pending.is_some(),
                    queries.forecast.loading(),
                )
            };
            if busy {
                if !loading {
                    app.set_status("上次查询正在收尾，稍后可按 r 查询当前条件。".into());
                }
                return;
            }
            app.query_scroll = 0;
            let minute = shanghai_minute();
            queries.observe_day(minute.date());
            if service {
                start_service(queries, minute, true, tx);
            } else {
                let id = queries.forecast.start();
                let campus = queries.forecast.campus().id;
                let date = queries.forecast.date_from(minute.date()).to_string();
                let tx = tx.clone();
                thread::spawn(move || {
                    let result =
                        block_on(campus_info::fetch_classroom_forecast(campus, Some(&date)));
                    let _ = tx.send(Message::Forecast { id, result });
                });
            }
        }
        KeyCode::Char('/') => queries.edit = Some(CampusEdit::Search),
        KeyCode::Char('x') => {
            queries.search_mut(section).clear();
            app.query_scroll = 0;
        }
        KeyCode::Char('t') if service => {
            queries.edit = Some(CampusEdit::Time(queries.time.clone().unwrap_or_default()));
        }
        KeyCode::Char('o') if service => {
            queries.open_only = !queries.open_only;
            app.query_scroll = 0;
        }
        KeyCode::Char('t' | 'T') if !service => {
            let count = SLOT_TIMES.len() as u8;
            let value = queries.slot.map_or(0, |slot| slot + 1);
            let step = if key.code == KeyCode::Char('t') {
                1
            } else {
                count
            };
            queries.slot = ((value + step) % (count + 1)).checked_sub(1);
            app.query_scroll = 0;
        }
        code => {
            let changed = if service {
                queries.service.adjust(code, 6)
            } else {
                queries.forecast.adjust(code, 7)
            };
            if changed {
                app.query_scroll = 0;
                if service && queries.service.result.is_none() && !queries.service.loading() {
                    queries.last_service_minute = None;
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn midnight_invalidates_data_and_discards_the_previous_dates_in_flight_response() {
        let mut queries = CampusQueries::default();
        let today = NaiveDate::from_ymd_opt(2026, 12, 14).unwrap();
        let tomorrow = today.succ_opt().unwrap();
        queries.observe_day(today);
        let old = queries.forecast.start();
        queries.last_service_minute = today.and_hms_opt(23, 59, 0);
        queries.observe_day(tomorrow);
        assert_eq!(queries.forecast.date_from(tomorrow), tomorrow);
        assert!(queries.last_service_minute.is_none());
        assert!(!queries.forecast.loading());
        assert!(queries.forecast.pending.is_some());
        queries.forecast.finish(old, Err("旧日期错误".into()));
        assert!(queries.forecast.pending.is_none());
        assert!(queries.forecast.error.is_none());
    }

    #[test]
    fn current_time_updates_at_most_once_per_minute_and_selected_time_stays_fixed() {
        let mut queries = CampusQueries::default();
        let today = NaiveDate::from_ymd_opt(2026, 12, 14).unwrap();
        let last = today.and_hms_opt(11, 59, 0).unwrap();
        let next = today.and_hms_opt(12, 0, 0).unwrap();
        queries.observe_day(today);
        assert!(!queries.service_needs_clock_update(next));
        queries.last_service_minute = Some(last);
        assert!(!queries.service_needs_clock_update(last));
        assert!(queries.service_needs_clock_update(next));
        let pending = queries.service.start();
        assert!(!queries.service_needs_clock_update(next));
        queries.set_time(Some("12:30".into()));
        queries.service.finish(pending, Err("旧时段错误".into()));
        assert!(queries.service.error.is_none());
        assert!(!queries.service_needs_clock_update(next));
    }
}
