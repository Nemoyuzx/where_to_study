mod app;
mod calendar_sharing;
mod campus_query;
mod cloud_sync;
mod color_theme;
mod course_manager;
mod custom_calendar;
mod daily_panel;
mod file_credentials;
mod holiday_calendar;
mod personal_activities;
mod sharing;
mod theme;
mod ui;

use std::io::{self, Stdout};
use std::panic;
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

use app::{App, ClassroomRequest, QuerySection, Tab, TAB_LABELS};
use chrono::{Datelike, NaiveDate};
use crossterm::cursor::Show;
use crossterm::event::{
    self, DisableBracketedPaste, EnableBracketedPaste, Event, KeyCode, KeyEvent, KeyEventKind,
    KeyModifiers,
};
use crossterm::execute;
use crossterm::terminal::{
    disable_raw_mode, enable_raw_mode, EnterAlternateScreen, LeaveAlternateScreen,
};
use file_credentials::Credentials;
use ratatui::{backend::CrosstermBackend, Terminal};
use theme::Theme;
use where_to_study_lib::classrooms::{self, ClassroomOrigin};
use where_to_study_lib::config::today_in_app_tz;
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::public_queries::terminal_holidays;
use zeroize::{Zeroize, Zeroizing};

type AppTerminal = Terminal<CrosstermBackend<Stdout>>;

fn block_on<T>(future: impl std::future::Future<Output = T>) -> T {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("failed to build tokio runtime")
        .block_on(future)
}

enum Message {
    Schedule {
        request_id: u64,
        result: ServiceResult<where_to_study_lib::models::ScheduleResponse>,
    },
    Classrooms {
        request: ClassroomRequest,
        result: ServiceResult<(
            where_to_study_lib::models::ClassroomsCacheResponse,
            ClassroomOrigin,
        )>,
    },
    Holidays {
        year: i32,
        response: Option<where_to_study_lib::models::HolidaysResponse>,
    },
    Shuttle {
        request_id: u64,
        result: ServiceResult<where_to_study_lib::models::ShuttleBusResponse>,
    },
    CustomCalendar {
        request_id: u64,
        result: ServiceResult<where_to_study_lib::models::DeadlineCalendarResponse>,
    },
    ImportantEvents {
        request_id: u64,
        result: ServiceResult<where_to_study_lib::models::ImportantEventsResponse>,
    },
    ServiceHours {
        id: u64,
        result: Result<where_to_study_lib::campus_info::CampusServiceHours, String>,
    },
    Forecast {
        id: u64,
        result: Result<where_to_study_lib::campus_info::ClassroomForecast, String>,
    },
    Grades {
        request_id: u64,
        result: Result<
            (
                Option<where_to_study_lib::academic::GradeTerms>,
                where_to_study_lib::academic::GradeReport,
            ),
            String,
        >,
    },
    Exams {
        request_id: u64,
        result: Result<where_to_study_lib::academic::ExamSchedule, String>,
    },
    Assignments {
        request_id: u64,
        result: Option<ServiceResult<where_to_study_lib::assignments::CloudCatalogue>>,
    },
    CredentialsSaved(Result<(String, String, bool), String>),
    CredentialsCleared(Result<(), String>),
}

struct TerminalSession {
    terminal: AppTerminal,
}

impl TerminalSession {
    fn new() -> io::Result<Self> {
        enable_raw_mode()?;
        let mut stdout = io::stdout();
        if let Err(error) = execute!(stdout, EnterAlternateScreen, EnableBracketedPaste) {
            restore_terminal();
            return Err(error);
        }
        let backend = CrosstermBackend::new(stdout);
        match Terminal::new(backend) {
            Ok(terminal) => Ok(Self { terminal }),
            Err(error) => {
                restore_terminal();
                Err(error)
            }
        }
    }
}

impl Drop for TerminalSession {
    fn drop(&mut self) {
        let _ = disable_raw_mode();
        let _ = execute!(
            self.terminal.backend_mut(),
            DisableBracketedPaste,
            LeaveAlternateScreen,
            Show
        );
        let _ = self.terminal.show_cursor();
    }
}

fn restore_terminal() {
    let _ = disable_raw_mode();
    let _ = execute!(
        io::stdout(),
        DisableBracketedPaste,
        LeaveAlternateScreen,
        Show
    );
}

fn install_terminal_recovery() -> io::Result<()> {
    let default_hook = panic::take_hook();
    panic::set_hook(Box::new(move |info| {
        restore_terminal();
        default_hook(info);
    }));
    ctrlc::set_handler(|| {
        restore_terminal();
        std::process::exit(130);
    })
    .map_err(io::Error::other)
}

fn main() -> io::Result<()> {
    if handle_meta_args() {
        return Ok(());
    }
    install_terminal_recovery()?;

    let theme_dark = theme::prefers_dark();
    let mut app = App::new(theme_dark);
    if let Some(path) = &app.theme_path {
        match color_theme::load(path) {
            Ok(selection) => app.color_theme = selection,
            Err(error) => app.set_error(format!(
                "无法读取颜色主题 / Unable to load color theme: {error}"
            )),
        }
    }
    match file_credentials::load() {
        Ok(Some(credentials)) => {
            app.credentials_saved =
                !credentials.account.trim().is_empty() && !credentials.password.is_empty();
            app.saved_account = credentials.account.clone();
            app.login_account = credentials.account.trim().to_string();
            app.has_teaching_cloud_password = credentials
                .teaching_cloud_password
                .as_ref()
                .is_some_and(|value| !value.is_empty());
            load_course_deletions(&mut app, &credentials.account_scope);
        }
        Ok(None) => {}
        Err(error) => app.set_error(error.message),
    }
    match where_to_study_lib::public_queries::load_favorite_events() {
        Ok(favorites) => app.favorite_events = favorites,
        Err(error) => app.set_error(error.message),
    }
    match where_to_study_lib::shared_timetables::SharedTimetableStore::open()
        .and_then(|store| store.load())
    {
        Ok(entries) => app.shared_timetables = entries,
        Err(error) => app.set_error(error.message),
    }

    personal_activities::reload(&mut app);
    let (tx, rx) = mpsc::channel::<Message>();
    refresh_events(&mut app, &tx, false);

    let mut session = TerminalSession::new()?;
    let result = run(&mut session.terminal, &mut app, &rx, &tx);
    drop(session);

    if let Err(error) = result {
        eprintln!("错误：{error}");
        return Err(error);
    }
    Ok(())
}

fn handle_meta_args() -> bool {
    let mut args = std::env::args().skip(1);
    match args.next().as_deref() {
        Some("--version" | "-V") => {
            println!("where-to-study-tui {}", env!("CARGO_PKG_VERSION"));
            true
        }
        Some("--help" | "-h") => {
            println!(
                "Where To Study TUI\n\n用法: where-to-study-tui\n\n快捷键说明见 wts-tui/README.md"
            );
            true
        }
        Some(argument) => {
            eprintln!("未知参数：{argument}。使用 --help 查看用法。");
            true
        }
        None => false,
    }
}

pub fn date_today_label() -> String {
    let today = today_in_app_tz();
    let weekday = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        [today.weekday().num_days_from_monday() as usize];
    format!("{} {}", today.format("%Y-%m-%d"), weekday)
}

fn ensure_holidays(
    app: &mut App,
    tx: &mpsc::Sender<Message>,
    year: i32,
    now: Instant,
    force: bool,
) -> bool {
    if !app.holidays.start(year, now, force) {
        return false;
    }
    let tx = tx.clone();
    thread::spawn(move || {
        let response = block_on(terminal_holidays::refresh(year)).ok();
        let _ = tx.send(Message::Holidays { year, response });
    });
    true
}

fn prefetch_holidays(
    app: &mut App,
    tx: &mpsc::Sender<Message>,
    day: NaiveDate,
    now: Instant,
) -> bool {
    let year = day.year();
    let current = ensure_holidays(app, tx, year, now, false);
    let next = ensure_holidays(app, tx, year + 1, now, false);
    let viewed = app.calendar_month.year();
    let visible = matches!(app.tab, Tab::Calendar)
        && viewed != year
        && viewed != year + 1
        && ensure_holidays(app, tx, viewed, now, false);
    current || next || visible
}

fn follow_calendar_day(app: &mut App, previous: NaiveDate, day: NaiveDate) {
    if let (Some(previous_month), Some(month)) = (previous.with_day(1), day.with_day(1)) {
        if previous_month != month
            && app.calendar_month == previous_month
            && app.calendar_focus.is_none()
        {
            set_calendar_month(app, month);
        }
    }
}

#[derive(Default)]
struct TerminalRedraw {
    pending: bool,
    clock: Option<(i64, bool)>,
}

impl TerminalRedraw {
    fn take(&mut self, now_seconds: i64, showing_event_deadlines: bool) -> bool {
        // Events may expire on any second. The other views show time to the minute.
        let time = if showing_event_deadlines {
            now_seconds
        } else {
            now_seconds.div_euclid(60)
        };
        let clock = (time, showing_event_deadlines);
        let clock_changed = self.clock.replace(clock) != Some(clock);
        std::mem::take(&mut self.pending) || clock_changed
    }
}

fn run(
    terminal: &mut AppTerminal,
    app: &mut App,
    rx: &mpsc::Receiver<Message>,
    tx: &mpsc::Sender<Message>,
) -> io::Result<()> {
    let mut redraw = TerminalRedraw::default();
    let mut previous_day = today_in_app_tz();
    loop {
        let day = today_in_app_tz();
        if day != previous_day {
            follow_calendar_day(app, previous_day, day);
            previous_day = day;
        }
        redraw.pending |= prefetch_holidays(app, tx, day, Instant::now());
        redraw.pending |= app.synchronize_classroom_day(day);
        if let Some(request) = app.next_automatic_classroom_request(day, Instant::now()) {
            dispatch_classroom_request(app, tx, request);
            redraw.pending = true;
        }
        campus_query::tick(app, tx);
        if app.credentials_saved
            && !app.credentials_changing
            && !app.private_query_loading(QuerySection::Assignments)
            && app.cloud.due(std::time::Instant::now())
        {
            refresh_assignments(app, tx, false);
            redraw.pending = true;
        }
        let showing_event_deadlines =
            matches!(app.tab, Tab::Query) && app.query_section == QuerySection::Events;
        if let Some(panel) = &mut app.daily_panel {
            redraw.pending |= panel.poll();
        }
        if redraw.take(chrono::Utc::now().timestamp(), showing_event_deadlines) {
            let theme = current_theme(app);
            terminal.draw(|frame| ui::draw(frame, app, &theme))?;
        }
        if event::poll(Duration::from_millis(120))? {
            loop {
                match event::read()? {
                    Event::Key(key) if key.kind == KeyEventKind::Press => {
                        redraw.pending = true;
                        if handle_key(app, key, tx) {
                            return Ok(());
                        }
                    }
                    Event::Paste(text) => {
                        let text = Zeroizing::new(text);
                        redraw.pending |= handle_paste(app, &text, tx);
                    }
                    Event::Resize(_, _) | Event::FocusGained => redraw.pending = true,
                    _ => {}
                }
                if !event::poll(Duration::ZERO)? {
                    break;
                }
            }
        }

        while let Ok(message) = rx.try_recv() {
            redraw.pending = true;
            match message {
                Message::Schedule { request_id, result } => {
                    if !app.finish_schedule_request(request_id) {
                        continue;
                    }
                    match result {
                        Ok(schedule) => {
                            app.set_raw_schedule(schedule);
                            app.set_status("课表已刷新".to_string());
                        }
                        Err(error) => app.set_error(error.message),
                    }
                }
                Message::Classrooms { request, result } => {
                    app.finish_classrooms_request(
                        request,
                        result,
                        today_in_app_tz(),
                        Instant::now(),
                    );
                }
                Message::Holidays { year, response } => {
                    app.holidays.finish(year, response, Instant::now())
                }
                Message::Shuttle { request_id, result } => {
                    if !app.finish_shuttle_request(request_id) {
                        continue;
                    }
                    match result {
                        Ok(response) => {
                            app.shuttle = Some(response);
                            app.set_status("班车信息已刷新".to_string());
                        }
                        Err(error) => app.set_error(error.message),
                    }
                }
                Message::CustomCalendar { request_id, result } => {
                    app.custom_calendar.finish(request_id, result);
                }
                Message::ImportantEvents { request_id, result } => {
                    if !app.finish_events_request(request_id) {
                        continue;
                    }
                    match result {
                        Ok(response) => {
                            app.important_events = Some(response);
                            app.normalize_query_filters();
                            app.set_status("重要事件已刷新".to_string());
                        }
                        Err(error) if !app.favorite_events.is_empty() => app.set_error(format!(
                            "远程重要事件不可用；仍可查看 {} 项本地收藏：{}",
                            app.favorite_events.len(),
                            error.message
                        )),
                        Err(error) => app.set_error(error.message),
                    }
                }
                Message::ServiceHours { id, result } => {
                    app.campus_queries.service.finish(id, result)
                }
                Message::Forecast { id, result } => app.campus_queries.forecast.finish(id, result),
                Message::CredentialsSaved(result) => match result {
                    Ok((account, scope, has_cloud_password)) => {
                        app.credentials_changing = false;
                        if app.saved_account.trim() != account.trim() || app.account_scope != scope
                        {
                            app.clear_account_data();
                        }
                        app.invalidate_data_requests();
                        app.credentials_saved = true;
                        app.saved_account = account;
                        app.login_password.clear();
                        app.teaching_cloud_password.clear();
                        app.use_academic_password = false;
                        app.has_teaching_cloud_password = has_cloud_password;
                        app.settings_editing = false;
                        app.set_status("凭据已保存到本地文件".to_string());
                        load_course_deletions(app, &scope);
                    }
                    Err(message) => {
                        app.credentials_changing = false;
                        app.set_error(message);
                    }
                },
                Message::CredentialsCleared(result) => match result {
                    Ok(()) => {
                        app.credentials_changing = false;
                        app.clear_account_data();
                        app.credentials_saved = false;
                        app.saved_account.clear();
                        app.login_password.clear();
                        app.teaching_cloud_password.clear();
                        app.has_teaching_cloud_password = false;
                        app.use_academic_password = false;
                        app.set_status("已退出登录".to_string());
                    }
                    Err(message) => {
                        app.credentials_changing = false;
                        app.set_error(message);
                    }
                },
                Message::Grades { request_id, result } => {
                    app.finish_grade_request(request_id, result);
                }
                Message::Exams { request_id, result } => {
                    app.finish_exam_request(request_id, result);
                }
                Message::Assignments { request_id, result } => {
                    if let Some(result) = result {
                        app.finish_assignment_request(request_id, result);
                    } else if app.revoke_assignment_request(request_id) {
                        where_to_study_lib::assignments::clear_cache();
                    }
                }
            }
        }
    }
}

fn current_theme(app: &App) -> Theme {
    app.theme_editor
        .as_ref()
        .map(|editor| &editor.selection)
        .unwrap_or(&app.color_theme)
        .palette(app.theme_dark)
}

fn handle_paste(app: &mut App, text: &str, tx: &mpsc::Sender<Message>) -> bool {
    if let Some(panel) = &mut app.personal_activity_panel {
        return panel.paste(text);
    }
    if let Some(panel) = &mut app.sharing_panel {
        panel.paste(text);
        return true;
    }
    if app.course_manager.is_some() {
        return false;
    }
    let editing = app
        .theme_editor
        .as_ref()
        .is_some_and(|editor| editor.focus > 0)
        || (app.selected_tab_index == 5 && app.settings_editing)
        || (app.selected_tab_index == 4
            && (app.query_search_editing || app.campus_queries.edit.is_some()));
    if editing {
        for ch in text.chars().filter(|character| !character.is_control()) {
            handle_key(
                app,
                KeyEvent::new(KeyCode::Char(ch), KeyModifiers::NONE),
                tx,
            );
        }
    }
    editing
}

fn handle_key(app: &mut App, key: KeyEvent, tx: &mpsc::Sender<Message>) -> bool {
    if let Some(mut panel) = app.personal_activity_panel.take() {
        if panel.key(app, key) {
            app.personal_activity_panel = Some(panel);
        }
        return false;
    }
    if let Some(panel) = &mut app.daily_panel {
        if !panel.key(key) {
            app.daily_panel = None;
        }
        return false;
    }
    if (app.sharing_panel.is_some() || app.course_manager.is_some())
        && app.credentials_saved
        && !app.credentials_changing
    {
        if let Err(error) = reconcile_account(app, require_credentials()) {
            app.set_error(error.message);
        }
        // Changed or removed credentials close the old account's pending edits and shares.
        if app.sharing_panel.is_none() && app.course_manager.is_none() {
            return false;
        }
    }
    if let Some(mut panel) = app.sharing_panel.take() {
        if panel.key(key, app) {
            app.sharing_panel = Some(panel);
        }
        return false;
    }
    if app.course_manager.is_some() {
        course_manager::handle_key(app, key);
        return false;
    }
    if let Some(editor) = &mut app.theme_editor {
        match editor.handle_key(key) {
            color_theme::EditorAction::None => {}
            color_theme::EditorAction::Cancel => app.theme_editor = None,
            color_theme::EditorAction::Save(selection) => {
                let result = app
                    .theme_path
                    .as_deref()
                    .ok_or_else(|| {
                        io::Error::other("无法确定设置目录 / Settings directory unavailable")
                    })
                    .and_then(|path| color_theme::save(path, &selection));
                match result {
                    Ok(()) => {
                        app.color_theme = selection;
                        app.theme_editor = None;
                        app.set_status("颜色主题已保存 / Color theme saved".into());
                    }
                    Err(error) => editor.error = Some(format!("无法保存 / Save failed: {error}")),
                }
            }
        }
        return false;
    }
    if app.selected_tab_index == 5 && app.settings_editing {
        return handle_settings_input(app, key, tx);
    }
    if app.selected_tab_index == 4
        && (app.query_search_editing || app.campus_queries.edit.is_some())
    {
        return handle_query_key(app, key, tx);
    }

    match key.code {
        KeyCode::Char('w') if key.modifiers.is_empty() => {
            app.daily_panel = Some(daily_panel::DailyPanel::open(&app.campus_id));
            return false;
        }
        KeyCode::Char('q') if key.modifiers.is_empty() => return true,
        KeyCode::Tab | KeyCode::BackTab => {
            let offset = if key.code == KeyCode::BackTab {
                TAB_LABELS.len() - 1
            } else {
                1
            };
            let next = (app.selected_tab_index + offset) % TAB_LABELS.len();
            activate_tab(app, next, tx);
            return false;
        }
        KeyCode::Char(ch @ '1'..='6')
            if key.modifiers == KeyModifiers::ALT
                || (key.modifiers.is_empty() && app.selected_tab_index != 2) =>
        {
            activate_tab(app, ch.to_digit(10).unwrap_or(1) as usize - 1, tx);
            return false;
        }
        _ => {}
    }

    if app.selected_tab_index == 4 {
        return handle_query_key(app, key, tx);
    }
    if app.selected_tab_index == 1 && app.schedule_view.key(key, today_in_app_tz()) {
        return false;
    }

    match key.code {
        KeyCode::Left | KeyCode::Right | KeyCode::Up | KeyCode::Down
            if app.selected_tab_index == 3 && key.modifiers == KeyModifiers::SHIFT =>
        {
            let days = match key.code {
                KeyCode::Left => -1,
                KeyCode::Right => 1,
                KeyCode::Up => -7,
                _ => 7,
            };
            if let Some(date) = app
                .calendar_date()
                .checked_add_signed(chrono::Duration::days(days))
            {
                set_calendar_month(app, date.with_day(1).unwrap_or(date));
                app.calendar_focus = Some(date);
                ensure_holidays(app, tx, date.year(), Instant::now(), false);
            }
        }
        KeyCode::Char(ch @ ('a' | 'v'))
            if app.selected_tab_index == 3 && key.modifiers.is_empty() =>
        {
            personal_activities::reload(app);
            app.personal_activity_panel = Some(personal_activities::Panel::open(
                app.calendar_date(),
                ch == 'a',
            ));
        }
        KeyCode::Up | KeyCode::Down | KeyCode::PageUp | KeyCode::PageDown
            if matches!(app.selected_tab_index, 0 | 3) =>
        {
            let offset = match key.code {
                KeyCode::Up => -1,
                KeyCode::Down => 1,
                KeyCode::PageUp => -5,
                _ => 5,
            };
            let scroll = if app.selected_tab_index == 0 {
                &mut app.home_agenda_scroll
            } else {
                &mut app.calendar_agenda_scroll
            };
            *scroll = scroll.saturating_add_signed(offset);
        }
        KeyCode::Char('m') if matches!(app.selected_tab_index, 0 | 1 | 3 | 5) => {
            if app.credentials_saved && !app.credentials_changing {
                match reconcile_account(app, require_credentials()) {
                    Ok(credentials) => load_course_deletions(app, &credentials.account_scope),
                    Err(error) => app.set_error(error.message),
                }
            }
            app.course_manager = Some(course_manager::CourseManager::new());
        }
        KeyCode::Char('s')
            if matches!(app.selected_tab_index, 1 | 3) && key.modifiers.is_empty() =>
        {
            if app.credentials_saved && !app.credentials_changing {
                if let Err(error) = reconcile_account(app, require_credentials()) {
                    app.set_error(error.message);
                }
            }
            personal_activities::reload(app);
            app.sharing_panel = Some(if app.selected_tab_index == 1 {
                sharing::SharingPanel::new_at(app.schedule_view.selected_date(today_in_app_tz()))
            } else if app.calendar_focus.is_some() {
                sharing::SharingPanel::new_at(app.calendar_date())
            } else {
                sharing::SharingPanel::new(Some(app.calendar_month))
            });
        }
        KeyCode::Char('x')
            if matches!(app.selected_tab_index, 0 | 1 | 3) && key.modifiers.is_empty() =>
        {
            if app.credentials_changing {
                app.set_error("账号正在更新，请稍后分享。".into());
                return false;
            }
            if app.credentials_saved && !app.credentials_changing {
                if let Err(error) = reconcile_account(app, require_credentials()) {
                    app.set_error(error.message);
                }
            }
            let today = today_in_app_tz();
            let date = match app.selected_tab_index {
                1 => app.schedule_view.selected_date(today),
                3 => app.calendar_date(),
                _ => today,
            };
            personal_activities::reload(app);
            let slot = (app.selected_tab_index == 1).then(|| app.schedule_view.selected_slot());
            app.sharing_panel = Some(sharing::SharingPanel::choose_calendar(app, date, slot));
        }
        KeyCode::Char('u') if app.selected_tab_index == 3 && key.modifiers.is_empty() => {
            refresh_custom_calendar(app, tx);
        }
        KeyCode::Char('u') if app.selected_tab_index == 5 => {
            app.use_academic_password = true;
            app.teaching_cloud_password.clear();
            app.set_status("保存设置后，教学云平台将改用教务密码".into());
        }
        KeyCode::Char('t') if app.selected_tab_index == 5 => {
            app.theme_editor = Some(color_theme::ThemeEditor::new(&app.color_theme));
        }
        KeyCode::Char('r') if key.modifiers.is_empty() => {
            app.clear_error();
            match app.selected_tab_index {
                0 | 1 | 3 => {
                    if app.selected_tab_index == 0 {
                        let year = today_in_app_tz().year();
                        let now = Instant::now();
                        ensure_holidays(app, tx, year, now, true);
                        ensure_holidays(app, tx, year + 1, now, true);
                    } else if app.selected_tab_index == 3 {
                        ensure_holidays(app, tx, app.calendar_month.year(), Instant::now(), true);
                    }
                    refresh_schedule(app, tx);
                    if app.credentials_saved && app.cloud.has_requested() {
                        refresh_assignments(app, tx, false);
                    }
                    if app.selected_tab_index == 3 {
                        personal_activities::reload(app);
                        refresh_events(app, tx, true);
                    }
                }
                2 => refresh_classrooms(app, tx),
                _ => app.set_status("设置页没有需要刷新的远程数据".to_string()),
            }
        }
        KeyCode::Char('l') if key.modifiers.is_empty() => {
            login_with_form(app, tx, require_credentials)
        }
        KeyCode::Char('o') if key.modifiers.is_empty() => clear_credentials(app, tx),
        KeyCode::Char(ch) if app.selected_tab_index == 2 && key.modifiers.is_empty() => {
            if let Some(slot) = slot_key_index(ch) {
                let first_slot = app.planner_first_slot();
                toggle_slot(app, slot, first_slot);
            } else {
                match ch {
                    'a' => {
                        app.all_slots_selected = true;
                        app.selected_slots = (0..14).collect();
                        app.room_scroll = 0;
                    }
                    'c' => {
                        app.all_slots_selected = false;
                        app.selected_slots.clear();
                        app.room_scroll = 0;
                    }
                    'f' => {
                        app.planner_personal_free_only = !app.planner_personal_free_only;
                        app.room_scroll = 0;
                    }
                    'p' => {
                        app.planner_skip_past = !app.planner_skip_past;
                        app.room_scroll = 0;
                    }
                    _ => {}
                }
            }
        }
        KeyCode::Char('e') if app.selected_tab_index == 5 => {
            app.settings_editing = true;
        }
        KeyCode::Enter if app.selected_tab_index == 5 => {
            app.settings_editing = true;
        }
        KeyCode::Char(' ') => match app.selected_tab_index {
            2 => app.toggle_current_building(),
            3 => {
                let today = today_in_app_tz();
                app.calendar_focus = None;
                app.calendar_agenda_scroll = 0;
                let month = chrono::NaiveDate::from_ymd_opt(today.year(), today.month(), 1)
                    .unwrap_or(today);
                set_calendar_month(app, month);
                ensure_holidays(app, tx, today.year(), Instant::now(), false);
            }
            _ => {}
        },
        KeyCode::Up => match app.selected_tab_index {
            2 => app.move_building_cursor(-1),
            5 => app.settings_focus = app.settings_focus.saturating_sub(1),
            _ => {}
        },
        KeyCode::Down => match app.selected_tab_index {
            2 => app.move_building_cursor(1),
            5 => app.settings_focus = (app.settings_focus + 1).min(2),
            _ => {}
        },
        KeyCode::PageUp if app.selected_tab_index == 2 => {
            app.room_scroll = app.room_scroll.saturating_sub(5);
        }
        KeyCode::PageDown if app.selected_tab_index == 2 => {
            app.room_scroll = app.room_scroll.saturating_add(5);
        }
        KeyCode::Left => match app.selected_tab_index {
            2 => switch_campus(app, "01"),
            3 => shift_calendar_month(app, tx, -1),
            _ => {}
        },
        KeyCode::Right => match app.selected_tab_index {
            2 => switch_campus(app, "04"),
            3 => shift_calendar_month(app, tx, 1),
            _ => {}
        },
        _ => {}
    }
    false
}

fn handle_query_key(app: &mut App, key: KeyEvent, tx: &mpsc::Sender<Message>) -> bool {
    if app.query_section.is_campus()
        && (app.campus_queries.edit.is_some()
            || !matches!(key.code, KeyCode::Left | KeyCode::Right))
    {
        campus_query::handle_key(app, key, tx);
        return false;
    }
    if app.query_search_editing {
        match key.code {
            KeyCode::Esc | KeyCode::Enter => app.query_search_editing = false,
            KeyCode::Backspace => {
                app.query_search.pop();
                app.query_event_cursor = 0;
                app.query_scroll = 0;
            }
            KeyCode::Char(ch) if !key.modifiers.contains(KeyModifiers::CONTROL) => {
                app.query_search.push(ch);
                app.query_event_cursor = 0;
                app.query_scroll = 0;
            }
            _ => {}
        }
        return false;
    }

    match key.code {
        KeyCode::Left | KeyCode::Right => {
            let sections = QuerySection::ORDER;
            let offset = if key.code == KeyCode::Left {
                sections.len() - 1
            } else {
                1
            };
            app.query_section = sections[(app.query_section as usize + offset) % sections.len()];
            app.query_scroll = 0;
        }
        KeyCode::Char('r') => match app.query_section {
            QuerySection::Shuttle => {
                ensure_holidays(app, tx, today_in_app_tz().year(), Instant::now(), true);
                refresh_shuttle(app, tx, true);
            }
            QuerySection::Events => refresh_events(app, tx, true),
            QuerySection::Grades => refresh_grades(app, tx, true),
            QuerySection::Exams => refresh_exams(app, tx),
            QuerySection::Assignments => refresh_assignments(app, tx, true),
            QuerySection::ServiceHours | QuerySection::Forecast => {}
        },
        KeyCode::Char('c') if app.query_section == QuerySection::Assignments => {
            app.cloud.show_courses = !app.cloud.show_courses;
            app.query_scroll = 0;
        }
        KeyCode::Char('n') if app.query_section == QuerySection::Assignments => {
            app.cloud.mark_read()
        }
        KeyCode::Char('a') if app.query_section == QuerySection::Assignments => {
            app.cloud.toggle_automatic();
            app.set_status(if app.cloud.automatic_enabled() {
                "已开启教学云自动刷新。".into()
            } else {
                "已关闭教学云自动刷新。".into()
            });
        }
        KeyCode::Up if app.query_section == QuerySection::Grades => app.move_grade_cursor(-1),
        KeyCode::Down if app.query_section == QuerySection::Grades => app.move_grade_cursor(1),
        KeyCode::PageUp if app.query_section == QuerySection::Grades => app.move_grade_cursor(-10),
        KeyCode::PageDown if app.query_section == QuerySection::Grades => app.move_grade_cursor(10),
        KeyCode::Char('t') if app.query_section == QuerySection::Grades => {
            app.cycle_grade_term();
            refresh_grades(app, tx, false);
        }
        KeyCode::Char('p') if app.query_section == QuerySection::Grades => {
            app.grade_record_type = match app.grade_record_type.as_str() {
                "1" => "0",
                "0" => "",
                _ => "1",
            }
            .into();
            app.grade_cursor = 0;
            refresh_grades(app, tx, false);
        }
        KeyCode::Char('a') if app.query_section == QuerySection::Grades => {
            app.grade_term = Some(String::new());
            app.grade_cursor = 0;
            refresh_grades(app, tx, false);
        }
        KeyCode::Char('s')
            if matches!(
                app.query_section,
                QuerySection::Grades | QuerySection::Exams | QuerySection::Assignments
            ) =>
        {
            activate_tab(app, 5, tx)
        }
        KeyCode::Up if app.query_section == QuerySection::Events => app.move_query_cursor(-1),
        KeyCode::Down if app.query_section == QuerySection::Events => app.move_query_cursor(1),
        KeyCode::PageUp if app.query_section == QuerySection::Events => app.move_query_cursor(-10),
        KeyCode::PageDown if app.query_section == QuerySection::Events => app.move_query_cursor(10),
        KeyCode::Up
            if matches!(
                app.query_section,
                QuerySection::Shuttle | QuerySection::Exams | QuerySection::Assignments
            ) =>
        {
            app.query_scroll = app.query_scroll.saturating_sub(1)
        }
        KeyCode::Down
            if matches!(
                app.query_section,
                QuerySection::Shuttle | QuerySection::Exams | QuerySection::Assignments
            ) =>
        {
            app.query_scroll = app.query_scroll.saturating_add(1)
        }
        KeyCode::PageUp
            if matches!(
                app.query_section,
                QuerySection::Shuttle | QuerySection::Exams | QuerySection::Assignments
            ) =>
        {
            app.query_scroll = app.query_scroll.saturating_sub(8)
        }
        KeyCode::PageDown
            if matches!(
                app.query_section,
                QuerySection::Shuttle | QuerySection::Exams | QuerySection::Assignments
            ) =>
        {
            app.query_scroll = app.query_scroll.saturating_add(8)
        }
        KeyCode::Char('/') if app.query_section == QuerySection::Events => {
            app.query_search_editing = true
        }
        KeyCode::Char('x') if app.query_section == QuerySection::Events => {
            app.query_search.clear();
            app.query_event_cursor = 0;
            app.query_scroll = 0;
        }
        KeyCode::Char('t') if app.query_section == QuerySection::Events => {
            app.cycle_query_event_type()
        }
        KeyCode::Char('c') if app.query_section == QuerySection::Events => {
            app.cycle_query_category()
        }
        KeyCode::Char('p') if app.query_section == QuerySection::Events => app.cycle_query_source(),
        KeyCode::Char('e') if app.query_section == QuerySection::Events => {
            app.query_include_ended = !app.query_include_ended;
            app.normalize_query_filters();
        }
        KeyCode::Char('v') if app.query_section == QuerySection::Events => {
            app.query_favorites_only = !app.query_favorites_only;
            app.normalize_query_filters();
        }
        KeyCode::Char('f') if app.query_section == QuerySection::Events => {
            match app.toggle_selected_event_favorite() {
                Ok(true) => app.set_status("已收藏重要事件，本地快照已保存".to_string()),
                Ok(false) => app.set_status("已取消收藏重要事件".to_string()),
                Err(error) => app.set_error(error.message),
            }
            app.normalize_query_filters();
        }
        _ => {}
    }
    false
}

fn ensure_query_loaded(app: &mut App, tx: &mpsc::Sender<Message>) {
    app.settings_editing = false;
    app.query_search_editing = false;
    app.campus_queries.edit = None;
    app.query_scroll = 0;
    if app.shuttle.is_none() {
        refresh_shuttle(app, tx, false);
    }
    if app.important_events.is_none() {
        refresh_events(app, tx, false);
    }
}

fn private_query_credentials(app: &mut App, section: QuerySection) -> Option<Credentials> {
    if app.credentials_changing || app.private_query_loading(section) {
        return None;
    }
    let credentials = match reconcile_account(app, require_credentials()) {
        Ok(credentials) => credentials,
        Err(_) => {
            let error = Some("请先到设置页保存账号和密码（s）。".into());
            if section == QuerySection::Exams {
                app.exam_error = error;
            } else {
                app.cloud.error = error;
            }
            return None;
        }
    };
    Some(credentials)
}

fn refresh_exams(app: &mut App, tx: &mpsc::Sender<Message>) {
    let Some(credentials) = private_query_credentials(app, QuerySection::Exams) else {
        return;
    };
    let request_id = app.start_exam_request();
    let tx = tx.clone();
    thread::spawn(move || {
        let result = block_on(async {
            let exams = where_to_study_lib::academic::fetch_exams(
                &credentials.account,
                &credentials.password,
                None,
            )
            .await?;
            academic_credentials_unchanged(&credentials)?;
            Ok::<_, ServiceError>(exams)
        })
        .map_err(|_| "考试获取失败，请重试或检查账号设置。".to_string());
        let _ = tx.send(Message::Exams { request_id, result });
    });
}

fn refresh_assignments(app: &mut App, tx: &mpsc::Sender<Message>, authorize_owner: bool) {
    use where_to_study_lib::assignments;

    let had_owner = app.cloud.has_requested();
    let Some(credentials) = private_query_credentials(app, QuerySection::Assignments) else {
        if had_owner && !app.cloud.has_requested() {
            assignments::clear_cache();
        }
        return;
    };
    let (cache_scope, new_owner) = match app.cloud.authorize_request(&credentials, authorize_owner)
    {
        Ok(Some(scope)) => scope,
        Ok(None) => {
            if had_owner {
                assignments::clear_cache();
            }
            return;
        }
        Err(error) => {
            app.cloud.error = Some(error.message);
            return;
        }
    };
    if new_owner {
        assignments::clear_cache();
    }
    let revision = assignments::credential_revision();
    let request_id = app.start_assignment_request();
    let tx = tx.clone();
    thread::spawn(move || {
        let result = if assignment_credentials_unchanged(&credentials) {
            let result = block_on(assignments::fetch_catalogue(
                &credentials.account,
                credentials.assignment_password(),
                &cache_scope,
                revision,
                true,
            ));
            assignment_credentials_unchanged(&credentials).then_some(result)
        } else {
            None
        };
        let _ = tx.send(Message::Assignments { request_id, result });
    });
}

fn assignment_credentials_unchanged(expected: &Credentials) -> bool {
    require_credentials().is_ok_and(|current| {
        academic_identity_matches(&current, expected)
            && current.teaching_cloud_password == expected.teaching_cloud_password
    })
}

fn academic_credentials_unchanged(expected: &Credentials) -> ServiceResult<()> {
    let current = require_credentials()?;
    if !academic_identity_matches(&current, expected) {
        return Err(ServiceError::new("查询期间凭据已改变，请重新查询。"));
    }
    Ok(())
}

fn academic_identity_matches(left: &Credentials, right: &Credentials) -> bool {
    left.account == right.account
        && left.password == right.password
        && left.account_scope == right.account_scope
}

fn begin_credential_change(app: &mut App) {
    classrooms::clear_session();
    where_to_study_lib::assignments::clear_cache();
    app.invalidate_data_requests();
    app.clear_classrooms();
    app.credentials_changing = true;
}

fn reconcile_account(
    app: &mut App,
    result: ServiceResult<Credentials>,
) -> ServiceResult<Credentials> {
    match result {
        Ok(credentials) => {
            if !app.credentials_saved
                || app.saved_account != credentials.account
                || app.account_scope != credentials.account_scope
            {
                classrooms::clear_session();
                where_to_study_lib::assignments::clear_cache();
                app.clear_account_data();
                app.saved_account = credentials.account.clone();
                app.credentials_saved = true;
                load_course_deletions(app, &credentials.account_scope);
            }
            app.has_teaching_cloud_password = credentials
                .teaching_cloud_password
                .as_ref()
                .is_some_and(|value| !value.is_empty());
            Ok(credentials)
        }
        Err(error) => {
            if app.credentials_saved {
                classrooms::clear_session();
                where_to_study_lib::assignments::clear_cache();
            }
            app.clear_account_data();
            app.credentials_saved = false;
            app.saved_account.clear();
            app.has_teaching_cloud_password = false;
            Err(error)
        }
    }
}

fn refresh_grades(app: &mut App, tx: &mpsc::Sender<Message>, force: bool) {
    if app.credentials_changing {
        return;
    }
    let credentials = match reconcile_account(app, require_credentials()) {
        Ok(credentials) => credentials,
        Err(_) => {
            app.grade_error = Some("请先到设置页保存教务账号和密码（s）。".into());
            return;
        }
    };
    if !force && app.restore_grade_cache() {
        return;
    }
    let request_id = app.start_grade_request();
    let terms_needed = force || app.grade_terms.is_none();
    let query = where_to_study_lib::academic::GradeRequest {
        term_id: app.grade_term.clone(),
        record_type: Some(app.grade_record_type.clone()),
    };
    let tx = tx.clone();
    thread::spawn(move || {
        let result = block_on(async {
            let terms = if terms_needed {
                Some(
                    where_to_study_lib::academic::fetch_terms(
                        &credentials.account,
                        &credentials.password,
                    )
                    .await?,
                )
            } else {
                None
            };
            let mut query = query;
            if query.term_id.is_none() {
                query.term_id = terms.as_ref().map(|terms| terms.current_term_id.clone());
            }
            let grades = where_to_study_lib::academic::fetch_grades(
                &credentials.account,
                &credentials.password,
                &query,
            )
            .await?;
            academic_credentials_unchanged(&credentials)?;
            Ok::<_, ServiceError>((terms, grades))
        })
        .map_err(|_| "成绩查询失败或登录状态已改变，请按 r 重试。".to_string());
        let _ = tx.send(Message::Grades { request_id, result });
    });
}

fn refresh_shuttle(app: &mut App, tx: &mpsc::Sender<Message>, force: bool) {
    let request_id = app.start_shuttle_request();
    let tx = tx.clone();
    thread::spawn(move || {
        let result = if force {
            block_on(where_to_study_lib::public_queries::refresh_shuttle_bus())
        } else {
            block_on(where_to_study_lib::public_queries::fetch_shuttle_bus())
        };
        let _ = tx.send(Message::Shuttle { request_id, result });
    });
}

fn refresh_events(app: &mut App, tx: &mpsc::Sender<Message>, force: bool) {
    let request_id = app.start_events_request();
    let tx = tx.clone();
    thread::spawn(move || {
        let result = if force {
            block_on(where_to_study_lib::public_queries::refresh_important_events())
        } else {
            block_on(where_to_study_lib::public_queries::fetch_important_events())
        };
        let _ = tx.send(Message::ImportantEvents { request_id, result });
    });
}

fn handle_settings_input(app: &mut App, key: KeyEvent, tx: &mpsc::Sender<Message>) -> bool {
    match key.code {
        KeyCode::Esc => app.settings_editing = false,
        KeyCode::Tab => app.settings_focus = (app.settings_focus + 1) % 3,
        KeyCode::Up => app.settings_focus = app.settings_focus.saturating_sub(1),
        KeyCode::Down => app.settings_focus = (app.settings_focus + 1).min(2),
        KeyCode::Enter if app.settings_focus < 2 => app.settings_focus += 1,
        KeyCode::Enter => login_with_form(app, tx, require_credentials),
        KeyCode::Backspace if app.settings_focus == 0 => {
            app.login_account.pop();
            app.teaching_cloud_password.clear();
            app.use_academic_password = false;
        }
        KeyCode::Backspace if app.settings_focus == 1 => {
            app.login_password.pop();
        }
        KeyCode::Backspace => {
            app.teaching_cloud_password.pop();
        }
        KeyCode::Char(ch) if !key.modifiers.contains(KeyModifiers::CONTROL) => {
            if app.settings_focus == 0 {
                app.login_account.push(ch);
                app.teaching_cloud_password.clear();
                app.use_academic_password = false;
            } else if app.settings_focus == 1 {
                app.login_password.push(ch);
            } else {
                app.teaching_cloud_password.push(ch);
                app.use_academic_password = false;
            }
        }
        _ => {}
    }
    false
}

fn slot_key_index(ch: char) -> Option<usize> {
    match ch {
        '1'..='9' => Some(ch.to_digit(10)? as usize - 1),
        '0' => Some(9),
        '-' => Some(10),
        '=' => Some(11),
        '[' => Some(12),
        ']' => Some(13),
        _ => None,
    }
}

fn switch_campus(app: &mut App, campus_id: &str) {
    app.select_classroom_campus(campus_id, today_in_app_tz());
}

fn shift_calendar_month(app: &mut App, tx: &mpsc::Sender<Message>, delta: i32) {
    let month = app.calendar_month;
    let zero_based = month.year() * 12 + month.month0() as i32 + delta;
    let year = zero_based.div_euclid(12);
    let month_number = zero_based.rem_euclid(12) as u32 + 1;
    if let Some(next) = chrono::NaiveDate::from_ymd_opt(year, month_number, 1) {
        set_calendar_month(app, next);
        ensure_holidays(app, tx, year, Instant::now(), false);
    }
}

fn set_calendar_month(app: &mut App, month: chrono::NaiveDate) {
    if app.calendar_month != month {
        app.custom_calendar.clear();
        app.calendar_month = month;
        app.calendar_focus = None;
    }
    app.calendar_agenda_scroll = 0;
}

fn refresh_custom_calendar(app: &mut App, tx: &mpsc::Sender<Message>) {
    let start = app.calendar_month;
    let Some(end) = start
        .checked_add_months(chrono::Months::new(1))
        .and_then(|date| date.pred_opt())
    else {
        return;
    };
    let Some(request_id) = app.custom_calendar.begin() else {
        return;
    };
    app.calendar_agenda_scroll = 0;
    let tx = tx.clone();
    std::thread::spawn(move || {
        let result = block_on(where_to_study_lib::custom_calendar::fetch(
            &start.to_string(),
            &end.to_string(),
        ));
        let _ = tx.send(Message::CustomCalendar { request_id, result });
    });
}

fn toggle_slot(app: &mut App, slot: usize, first_slot: usize) {
    if slot < first_slot {
        app.set_status("该节次已结束。".into());
        return;
    }
    if app
        .planner_busy_slots(today_in_app_tz())
        .is_some_and(|busy| busy.contains(&slot))
    {
        app.set_status("该节次被个人课表占用。".into());
        return;
    }
    app.all_slots_selected = false;
    if let Some(index) = app
        .selected_slots
        .iter()
        .position(|selected| *selected == slot)
    {
        app.selected_slots.remove(index);
    } else {
        app.selected_slots.push(slot);
        app.selected_slots.sort_unstable();
    }
    if app.selected_slots.len() == 14 {
        app.all_slots_selected = true;
    }
    app.room_scroll = 0;
}

fn login_with_form(
    app: &mut App,
    tx: &mpsc::Sender<Message>,
    load_saved: impl FnOnce() -> ServiceResult<Credentials>,
) {
    if app.credentials_changing {
        return;
    }
    let account = app.login_account.trim().to_string();
    if account.is_empty() {
        app.set_error("请输入账号。".to_string());
        return;
    }
    if app.login_password.is_empty() && app.credentials_saved {
        if let Err(error) = reconcile_account(app, load_saved()) {
            app.set_error(error.message);
            return;
        }
    }
    if app.login_password.is_empty() {
        if app.credentials_saved && app.saved_account.trim() == account {
            if app.teaching_cloud_password.is_empty()
                && !app.use_academic_password
                && where_to_study_lib::scoped_cache::is_valid_account_scope(&app.account_scope)
            {
                app.settings_editing = false;
                app.set_status("已沿用本地保存的密码".to_string());
                return;
            }
        } else {
            app.set_error("请输入密码。".to_string());
            return;
        }
    }

    app.clear_error();
    begin_credential_change(app);
    let password = Zeroizing::new(std::mem::take(&mut *app.login_password));
    let cloud_password = Zeroizing::new(std::mem::take(&mut *app.teaching_cloud_password));
    let use_academic_password = app.use_academic_password;
    app.settings_editing = false;
    let tx = tx.clone();
    thread::spawn(move || {
        let result = save_credentials(account, password, cloud_password, use_academic_password)
            .map_err(|error| error.message);
        let _ = tx.send(Message::CredentialsSaved(result));
    });
}

fn save_credentials(
    account: String,
    password: Zeroizing<String>,
    cloud_password: Zeroizing<String>,
    use_academic_password: bool,
) -> ServiceResult<(String, String, bool)> {
    let existing = file_credentials::load()?;
    let credentials = credentials_for_edit(
        existing.as_ref(),
        account,
        password,
        cloud_password,
        use_academic_password,
    )?;
    file_credentials::save(&credentials)?;
    where_to_study_lib::assignments::clear_cache();
    Ok((
        credentials.account.clone(),
        credentials.account_scope.clone(),
        credentials
            .teaching_cloud_password
            .as_ref()
            .is_some_and(|value| !value.is_empty()),
    ))
}

fn credentials_for_edit(
    existing: Option<&Credentials>,
    account: String,
    mut password: Zeroizing<String>,
    mut cloud_password: Zeroizing<String>,
    use_academic_password: bool,
) -> ServiceResult<Credentials> {
    let same_account = existing.filter(|saved| saved.account.trim() == account.trim());
    let account_scope = existing
        .filter(|credentials| credentials.account.trim() == account)
        .map(|credentials| credentials.account_scope.as_str())
        .filter(|scope| where_to_study_lib::scoped_cache::is_valid_account_scope(scope))
        .map(str::to_string)
        .map(Ok)
        .unwrap_or_else(where_to_study_lib::scoped_cache::new_account_scope)?;

    if password.is_empty() {
        let saved = same_account
            .filter(|saved| !saved.password.is_empty())
            .ok_or_else(|| ServiceError::new("更换账号时请输入教务密码。"))?;
        *password = saved.password.clone();
    }
    let teaching_cloud_password = if use_academic_password {
        None
    } else if !cloud_password.is_empty() {
        Some(std::mem::take(&mut *cloud_password))
    } else {
        same_account.and_then(|saved| saved.teaching_cloud_password.clone())
    };
    Ok(Credentials {
        account: account.clone(),
        password: std::mem::take(&mut *password),
        teaching_cloud_password,
        account_scope,
    })
}

fn load_course_deletions(app: &mut App, scope: &str) {
    app.account_scope = scope.to_string();
    app.course_deletions.clear();
    app.course_deletion_path = None;
    if !where_to_study_lib::scoped_cache::is_valid_account_scope(scope) {
        return;
    }
    let result = file_credentials::course_deletion_path(scope).and_then(|path| {
        where_to_study_lib::course_deletions::load(&path, scope).map(|records| (path, records))
    });
    match result {
        Ok((path, records)) => {
            app.course_deletion_path = Some(path);
            app.course_deletions = records;
            app.recompute_schedule();
        }
        Err(error) => app.set_error(error.message),
    }
}

fn clear_credentials(app: &mut App, tx: &mpsc::Sender<Message>) {
    if app.credentials_changing {
        return;
    }
    begin_credential_change(app);
    app.settings_editing = false;
    let tx = tx.clone();
    thread::spawn(move || {
        let result = file_credentials::clear().map_err(|error| error.message);
        if result.is_ok() {
            where_to_study_lib::assignments::clear_cache();
        }
        let _ = tx.send(Message::CredentialsCleared(result));
    });
}

fn refresh_schedule(app: &mut App, tx: &mpsc::Sender<Message>) {
    if app.credentials_changing {
        return;
    }
    let credentials = match reconcile_account(app, require_credentials()) {
        Ok(credentials) => credentials,
        Err(error) => {
            app.set_error(error.message);
            return;
        }
    };
    if where_to_study_lib::scoped_cache::is_valid_account_scope(&app.account_scope) {
        load_course_deletions(app, &credentials.account_scope);
        if app.course_deletion_path.is_none() {
            app.set_error("本地课程删除记录不可用，请检查文件后重新保存账号。".into());
            return;
        }
    }
    let request_id = app.start_schedule_request();
    let tx = tx.clone();
    thread::spawn(move || {
        let mut request = where_to_study_lib::models::ScheduleRequest {
            account: Some(credentials.account.clone()),
            password: Some(credentials.password.clone()),
            term_id: None,
            term_start_date: None,
            automatic_term_detection_enabled: None,
        };
        let result = block_on(where_to_study_lib::schedule::fetch_schedule(&request))
            .and_then(|schedule| academic_credentials_unchanged(&credentials).map(|_| schedule));
        if let Some(password) = request.password.as_mut() {
            password.zeroize();
        }
        let _ = tx.send(Message::Schedule { request_id, result });
    });
}

fn refresh_classrooms(app: &mut App, tx: &mpsc::Sender<Message>) {
    if let Some(request) = app.start_classrooms_request(today_in_app_tz(), true, Instant::now()) {
        dispatch_classroom_request(app, tx, request);
    }
}

fn dispatch_classroom_request(app: &App, tx: &mpsc::Sender<Message>, request: ClassroomRequest) {
    let session_epoch = classrooms::session_epoch();
    let owner = app
        .credentials_saved
        .then(|| (app.saved_account.clone(), app.account_scope.clone()));
    let tx = tx.clone();
    thread::spawn(move || {
        let result = (|| {
            let credentials = classroom_credentials(owner.as_ref())?;
            let payload = where_to_study_lib::credential_store::classrooms_request(
                request.campus_id.clone(),
                request.day,
                credentials.clone(),
            );
            let fetched = block_on(classrooms::fetch_all_classrooms_with_origin_at(
                session_epoch,
                &payload,
            ));
            let current = classroom_credentials(owner.as_ref())?;
            let same_identity = match (credentials.as_ref(), current.as_ref()) {
                (Some(before), Some(after)) => academic_identity_matches(before, after),
                (None, None) => true,
                _ => false,
            };
            if !same_identity || classrooms::session_epoch() != session_epoch {
                return Err(ServiceError::new("查询期间凭据已改变，请重新查询。"));
            }
            fetched
        })();
        let _ = tx.send(Message::Classrooms { request, result });
    });
}

fn classroom_credentials(owner: Option<&(String, String)>) -> ServiceResult<Option<Credentials>> {
    // If there is no active saved account, a missing or unreadable store still
    // permits anonymous lookup, without sending any saved credentials.
    let saved = match file_credentials::load() {
        Ok(saved) => saved,
        Err(_) if owner.is_none() => None,
        Err(error) => return Err(error),
    }
    .filter(|credentials| {
        !credentials.account.trim().is_empty() && !credentials.password.is_empty()
    });
    match (saved, owner) {
        (Some(credentials), Some((account, scope)))
            if credentials.account == *account && credentials.account_scope == *scope =>
        {
            Ok(Some(credentials))
        }
        (None, None) => Ok(None),
        _ => Err(ServiceError::new("已保存的教务凭据已改变，请重新查询。")),
    }
}

fn require_credentials() -> ServiceResult<Credentials> {
    let Some(credentials) = file_credentials::load()? else {
        return Err(ServiceError::new(
            "尚未保存凭据，请先在设置页输入账号和密码。",
        ));
    };
    if credentials.account.trim().is_empty() || credentials.password.is_empty() {
        return Err(ServiceError::new(
            "已保存的凭据不完整，请在设置页重新输入。",
        ));
    }
    Ok(credentials)
}

fn switch_tab(app: &mut App, index: usize) {
    app.settings_editing = false;
    app.selected_tab_index = index;
    app.tab = match index {
        0 => Tab::Home,
        1 => Tab::Schedule,
        2 => Tab::Planner,
        3 => Tab::Calendar,
        4 => Tab::Query,
        _ => Tab::Settings,
    };
}

fn activate_tab(app: &mut App, index: usize, tx: &mpsc::Sender<Message>) {
    switch_tab(app, index);
    if index == 3 {
        personal_activities::reload(app);
    } else if index == 4 {
        ensure_query_loaded(app, tx);
    }
}

#[cfg(test)]
mod tests {
    fn temporary_password(label: &str) -> String {
        static SEED: std::sync::OnceLock<String> = std::sync::OnceLock::new();
        let seed = SEED.get_or_init(|| {
            let mut bytes = [0_u8; 16];
            getrandom::fill(&mut bytes).expect("generate isolated synthetic test seed");
            bytes.iter().map(|byte| format!("{byte:02x}")).collect()
        });
        format!("synthetic-{label}-{seed}")
    }

    use super::*;

    #[test]
    fn assignment_automatic_toggle_does_not_request_credentials_or_spawn_work() {
        let mut app = App::new(false);
        let (tx, rx) = mpsc::channel();
        switch_tab(&mut app, 4);
        app.query_section = QuerySection::Assignments;
        assert!(!app.cloud.has_requested());
        assert!(app.cloud.automatic_enabled());
        handle_key(&mut app, key(KeyCode::Char('a')), &tx);
        assert!(!app.cloud.automatic_enabled());
        handle_key(&mut app, key(KeyCode::Char('a')), &tx);
        assert!(app.cloud.automatic_enabled());
        assert!(!app.cloud.has_requested());
        assert!(rx.try_recv().is_err());
    }

    #[test]
    fn manual_assignment_refresh_joins_the_pending_catalogue() {
        let mut app = App::new(false);
        let (tx, rx) = mpsc::channel();
        let pending = app.start_assignment_request();
        refresh_assignments(&mut app, &tx, true);
        assert!(rx.try_recv().is_err());
        assert!(
            app.finish_assignment_request(pending, Ok(cloud_sync::sample_catalogue(Vec::new())))
        );
    }

    #[test]
    fn bracketed_paste_only_edits_focused_text() {
        let mut app = App::new(false);
        let (tx, rx) = mpsc::channel();
        assert!(!handle_paste(&mut app, "q3r", &tx));
        assert_eq!(app.selected_tab_index, 0);
        switch_tab(&mut app, 5);
        app.settings_editing = true;
        app.settings_focus = 1;
        assert!(handle_paste(&mut app, "rq\n42", &tx));
        assert_eq!(app.login_password.as_str(), "rq42");
        assert!(rx.try_recv().is_err());
    }

    #[test]
    fn calendar_activities_can_be_created_viewed_edited_and_removed_offline() {
        use where_to_study_lib::personal_activities::PersonalActivityStore;

        let mut app = App::new(false);
        let (tx, rx) = mpsc::channel();
        let folder = std::env::temp_dir().join(temporary_password("activities"));
        let path = folder.join("activities.json");
        app.personal_activity_store = Some(PersonalActivityStore::at(path.clone()));
        switch_tab(&mut app, 3);
        app.calendar_month = chrono::NaiveDate::from_ymd_opt(2026, 9, 1).unwrap();
        app.holidays.start(2026, Instant::now(), true);
        handle_key(
            &mut app,
            KeyEvent::new(KeyCode::Right, KeyModifiers::SHIFT),
            &tx,
        );
        handle_key(&mut app, key(KeyCode::Char('a')), &tx);
        assert!(handle_paste(&mut app, "读书会", &tx));
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        let entry = &app.personal_activities[0];
        assert_eq!(entry.fields.date, "2026-09-02");
        assert_eq!(entry.fields.title, "读书会");

        handle_key(&mut app, key(KeyCode::Esc), &tx);
        let mut terminal =
            ratatui::Terminal::new(ratatui::backend::TestBackend::new(100, 24)).unwrap();
        fn rendered(
            terminal: &mut ratatui::Terminal<ratatui::backend::TestBackend>,
            app: &mut App,
        ) -> String {
            terminal
                .draw(|frame| ui::draw(frame, app, &theme::LIGHT))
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
        let calendar = rendered(&mut terminal, &mut app);
        assert!(calendar.contains("2·个1"));
        assert!(calendar.contains("读书会"));

        handle_key(&mut app, key(KeyCode::Char('v')), &tx);
        handle_key(&mut app, key(KeyCode::Char('e')), &tx);
        handle_key(
            &mut app,
            KeyEvent::new(KeyCode::Char('u'), KeyModifiers::CONTROL),
            &tx,
        );
        assert!(handle_paste(&mut app, "报告会", &tx));
        for _ in 0..4 {
            handle_key(&mut app, key(KeyCode::Tab), &tx);
        }
        assert!(handle_paste(&mut app, "图书馆", &tx));
        handle_key(&mut app, key(KeyCode::Tab), &tx);
        assert!(handle_paste(&mut app, "带书\n第二行", &tx));
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        let details = rendered(&mut terminal, &mut app);
        for text in ["报告会", "图书馆", "带书", "第二行"] {
            assert!(details.contains(text), "{details}");
        }
        handle_key(&mut app, key(KeyCode::Esc), &tx);
        app.clear_account_data();
        assert_eq!(
            app.personal_activities,
            PersonalActivityStore::at(path.clone()).load().unwrap()
        );
        handle_key(&mut app, key(KeyCode::Char('d')), &tx);
        handle_key(&mut app, key(KeyCode::Char('n')), &tx);
        assert_eq!(app.personal_activities.len(), 1);
        handle_key(&mut app, key(KeyCode::Char('d')), &tx);
        handle_key(&mut app, key(KeyCode::Char('y')), &tx);
        assert!(app.personal_activities.is_empty());
        assert!(!path.exists());

        PersonalActivityStore::at(path.clone())
            .add(where_to_study_lib::personal_activities::ActivityFields {
                title: "另一日活动".into(),
                date: "2026-09-03".into(),
                ..Default::default()
            })
            .unwrap();
        handle_key(&mut app, key(KeyCode::Char('r')), &tx);
        handle_key(&mut app, key(KeyCode::Char('c')), &tx);
        handle_key(&mut app, key(KeyCode::Char('y')), &tx);
        assert!(!path.exists());
        assert!(app.personal_activities.is_empty());
        assert!(rx.try_recv().is_err());
        std::fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn calendar_share_shortcut_starts_from_the_actual_selected_week_day_and_period() {
        let mut app = App::new(false);
        let (tx, _rx) = mpsc::channel();
        switch_tab(&mut app, 1);
        handle_key(&mut app, key(KeyCode::Right), &tx);
        handle_key(&mut app, key(KeyCode::Down), &tx);
        handle_key(&mut app, key(KeyCode::Down), &tx);
        let date = app.schedule_view.selected_date(today_in_app_tz());
        let monday =
            date - chrono::Duration::days(i64::from(date.weekday().num_days_from_monday()));
        let row = |id: &str, name: &str, slot| where_to_study_lib::models::Course {
            id: id.into(),
            name: name.into(),
            weekday: i64::from(date.weekday().number_from_monday()),
            start_slot: slot,
            end_slot: slot,
            week_numbers: vec![1],
            ..Default::default()
        };
        app.schedule = Some(where_to_study_lib::models::ScheduleResponse {
            term_start_date: monday.to_string(),
            courses: vec![
                row("earlier", "不应选中", 0),
                row("focused", "已定位课程", 2),
            ],
            ..Default::default()
        });
        handle_key(&mut app, key(KeyCode::Char('x')), &tx);
        assert!(app.sharing_panel.is_some());
        handle_key(&mut app, key(KeyCode::Char(' ')), &tx);
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        let mut terminal = Terminal::new(ratatui::backend::TestBackend::new(100, 20)).unwrap();
        terminal
            .draw(|frame| ui::draw(frame, &mut app, &theme::LIGHT))
            .unwrap();
        let text = terminal
            .backend()
            .buffer()
            .content()
            .iter()
            .map(|cell| cell.symbol())
            .collect::<String>()
            .replace(' ', "");
        assert!(text.contains(&date.to_string()) && text.contains("已定位课程"));
        assert!(!text.contains("不应选中"));
    }

    #[test]
    fn missing_external_credentials_revoke_cached_personal_data_and_pending_shares() {
        let mut app = App::new(false);
        app.credentials_saved = true;
        app.saved_account = "synthetic-account".into();
        app.has_teaching_cloud_password = true;
        app.set_raw_schedule(where_to_study_lib::models::ScheduleResponse::default());
        app.sharing_panel = Some(crate::sharing::SharingPanel::new(None));
        app.shared_timetables
            .push(where_to_study_lib::shared_timetables::SharedSchedule {
                name: "好友".into(),
                enabled: true,
                timetable: where_to_study_lib::schedule_share::SharedTimetable::decode(
                    include_str!("../../contracts/v1/fixtures/schedule-share-v1.txt"),
                )
                .unwrap(),
            });
        assert!(
            reconcile_account(&mut app, Err(ServiceError::new("missing credentials"))).is_err()
        );
        assert!(app.schedule.is_none() && app.raw_schedule.is_none());
        assert!(app.sharing_panel.is_none());
        assert!(
            !app.credentials_saved
                && app.saved_account.is_empty()
                && !app.has_teaching_cloud_password
        );
        assert_eq!(app.shared_timetables.len(), 1);
    }

    #[test]
    fn redraw_waits_for_clock_or_dirty_state_when_terminal_is_idle() {
        let mut redraw = TerminalRedraw::default();
        // The event loop polls every 120ms. Simulate an idle minute without sleeping.
        let idle_frames = (0..500)
            .filter(|tick| redraw.take(tick * 120 / 1000, false))
            .count();
        assert_eq!(idle_frames, 1);
        assert!(redraw.take(60, false));
        assert!(!redraw.take(60, false));
        redraw.pending = true;
        assert!(redraw.take(60, false));
        assert!(!redraw.take(60, false));

        assert!(redraw.take(60, true));
        assert!(!redraw.take(60, true));
        assert!(redraw.take(61, true));
        assert!(redraw.take(61, false));
    }

    #[test]
    fn academic_password_change_cancels_grades_even_when_cloud_password_is_unchanged() {
        let saved = Credentials {
            account: "synthetic-account".into(),
            password: temporary_password("old"),
            teaching_cloud_password: Some(temporary_password("cloud")),
            account_scope: "fixture-scope".into(),
        };
        let mut changed = saved.clone();
        changed.password = temporary_password("new");
        assert_eq!(
            saved.teaching_cloud_password,
            changed.teaching_cloud_password
        );
        assert!(!academic_identity_matches(&saved, &changed));
        let mut app = App::new(false);
        let report = where_to_study_lib::academic::GradeReport::default();
        let first = app.start_grade_request();
        app.finish_grade_request(first, Ok((None, report.clone())));
        let pending = app.start_grade_request();
        begin_credential_change(&mut app);
        assert!(app.grades.is_none());
        assert!(app.credentials_changing);
        assert!(!app.finish_grade_request(pending, Ok((None, report))));
    }

    fn key(code: KeyCode) -> KeyEvent {
        KeyEvent::new(code, KeyModifiers::NONE)
    }

    #[test]
    fn settings_input_does_not_trigger_global_shortcuts() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 5);
        app.settings_editing = true;
        assert!(!handle_key(&mut app, key(KeyCode::Char('q')), &tx));
        assert_eq!(app.login_account, "q");
        assert!(!handle_key(&mut app, key(KeyCode::Char('o')), &tx));
        assert_eq!(app.login_account, "qo");
    }

    #[test]
    fn theme_input_preview_save_restore_and_relaunch_are_isolated_from_account_and_network() {
        let directory = color_theme::tests::TestDirectory::new();
        let credentials_path = directory.0.join("credentials.json");
        std::fs::write(&credentials_path, "unrelated-local-data").unwrap();
        let (tx, rx) = mpsc::channel();
        let mut app = App::new(false);
        app.theme_path = Some(directory.path());
        switch_tab(&mut app, 5);
        app.login_account = "unchanged-account".into();
        app.room_scroll = 12;
        app.query_search = "unchanged-filter".into();
        let month = app.calendar_month;
        handle_key(&mut app, key(KeyCode::Char('t')), &tx);
        assert!(app.theme_editor.is_some());
        handle_key(&mut app, key(KeyCode::Right), &tx);
        assert_eq!(app.theme_editor.as_ref().unwrap().selection.preset, "ocean");
        assert_eq!(app.color_theme.preset, "default");
        assert_ne!(current_theme(&app), theme::LIGHT);
        for ch in ['q', 'l', 'o', 'r', '6'] {
            assert!(!handle_key(&mut app, key(KeyCode::Char(ch)), &tx));
        }
        handle_key(&mut app, key(KeyCode::Tab), &tx);
        handle_key(
            &mut app,
            KeyEvent::new(KeyCode::Char('u'), KeyModifiers::CONTROL),
            &tx,
        );
        for ch in "123456".chars() {
            handle_key(&mut app, key(KeyCode::Char(ch)), &tx);
        }
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        assert!(app.theme_editor.is_none());
        assert_eq!(app.color_theme.preset, "custom");
        assert_eq!(app.color_theme.primary, "#123456");
        assert_eq!(
            color_theme::load(&directory.path()).unwrap(),
            app.color_theme
        );
        handle_key(&mut app, key(KeyCode::Char('t')), &tx);
        handle_key(&mut app, key(KeyCode::F(2)), &tx);
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        let reloaded = color_theme::load(&directory.path()).unwrap();
        assert_eq!(reloaded.preset, "default");
        assert_eq!(reloaded.primary, "#123456");
        assert_eq!(current_theme(&app), theme::LIGHT);
        assert_eq!(app.selected_tab_index, 5);
        assert_eq!(app.calendar_month, month);
        assert_eq!(app.room_scroll, 12);
        assert_eq!(app.query_search, "unchanged-filter");
        assert_eq!(app.login_account, "unchanged-account");
        assert!(!app.loading);
        assert_eq!(
            std::fs::read_to_string(credentials_path).unwrap(),
            "unrelated-local-data"
        );
        assert!(matches!(rx.try_recv(), Err(mpsc::TryRecvError::Empty)));
    }

    #[test]
    fn theme_cancel_and_failed_save_preserve_saved_selection() {
        let directory = color_theme::tests::TestDirectory::new();
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        app.theme_path = Some(directory.0.clone()); // A directory cannot be replaced by theme.json.
        switch_tab(&mut app, 5);
        handle_key(&mut app, key(KeyCode::Char('t')), &tx);
        handle_key(&mut app, key(KeyCode::Right), &tx);
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        assert!(app
            .theme_editor
            .as_ref()
            .unwrap()
            .error
            .as_ref()
            .unwrap()
            .contains("Save failed"));
        assert_eq!(app.color_theme.preset, "default");
        handle_key(&mut app, key(KeyCode::Esc), &tx);
        assert!(app.theme_editor.is_none());
        assert_eq!(current_theme(&app), theme::LIGHT);
        assert_eq!(app.selected_tab_index, 5);
        assert_eq!(std::fs::read_dir(&directory.0).unwrap().count(), 0);
    }

    #[test]
    fn typing_t_in_the_account_field_does_not_open_the_theme_panel() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 5);
        app.settings_editing = true;
        handle_key(&mut app, key(KeyCode::Char('t')), &tx);
        assert_eq!(app.login_account, "t");
        assert!(app.theme_editor.is_none());
    }

    #[test]
    fn all_fourteen_slot_shortcuts_are_reachable() {
        let keys = [
            '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-', '=', '[', ']',
        ];
        let slots: Vec<usize> = keys.into_iter().filter_map(slot_key_index).collect();
        assert_eq!(slots, (0..14).collect::<Vec<_>>());
    }

    #[test]
    fn planner_digits_filter_slots_and_tab_still_navigates() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 2);
        handle_key(&mut app, key(KeyCode::Char('c')), &tx);
        for (index, digit) in ('1'..='6').enumerate() {
            assert!(!handle_key(&mut app, key(KeyCode::Char(digit)), &tx));
            assert_eq!(app.selected_tab_index, 2);
            assert_eq!(app.selected_slots, (0..=index).collect::<Vec<_>>());
        }
        assert!(!handle_key(&mut app, key(KeyCode::Tab), &tx));
        assert_eq!(app.selected_tab_index, 3);
        assert!(!handle_key(&mut app, key(KeyCode::BackTab), &tx));
        assert_eq!(app.selected_tab_index, 2);
        let shortcut = KeyEvent::new(KeyCode::Char('1'), KeyModifiers::ALT);
        assert!(!handle_key(&mut app, shortcut, &tx));
        assert_eq!(app.selected_tab_index, 0);
    }

    #[test]
    fn personal_slot_shortcut_is_local_and_does_not_change_the_selected_periods() {
        let (tx, rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 2);
        app.selected_slots = vec![1, 3];
        app.all_slots_selected = false;

        for expected in [true, false] {
            assert!(!handle_key(&mut app, key(KeyCode::Char('f')), &tx));
            assert_eq!(app.planner_personal_free_only, expected);
            assert_eq!(app.selected_slots, [1, 3]);
            assert!(app.planner_busy_slots(today_in_app_tz()).is_none());
            assert!(rx.try_recv().is_err());
            assert!(!app.loading);
        }
    }

    #[test]
    fn past_period_shortcut_toggles_today_classroom_filters() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 2);
        for expected in [true, false] {
            assert!(!handle_key(&mut app, key(KeyCode::Char('p')), &tx));
            assert_eq!(app.planner_skip_past, expected);
        }

        switch_tab(&mut app, 4);
        app.query_section = QuerySection::Forecast;
        for expected in [true, false] {
            assert!(!handle_key(&mut app, key(KeyCode::Char('p')), &tx));
            assert_eq!(app.campus_queries.forecast_skip_past, expected);
        }
    }

    #[test]
    fn planner_keeps_current_period_selectable_and_reenables_expired_periods() {
        let mut app = App::new(false);
        app.selected_slots.clear();
        app.all_slots_selected = false;
        toggle_slot(&mut app, 0, 1);
        assert!(app.selected_slots.is_empty());
        toggle_slot(&mut app, 1, 1);
        assert_eq!(app.selected_slots, [1]);
        toggle_slot(&mut app, 0, 0);
        assert_eq!(app.selected_slots, [0, 1]);
    }

    #[test]
    fn month_shift_crosses_year_boundary() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        app.calendar_month = chrono::NaiveDate::from_ymd_opt(2026, 1, 1).unwrap();
        shift_calendar_month(&mut app, &tx, -1);
        assert_eq!(
            app.calendar_month,
            chrono::NaiveDate::from_ymd_opt(2025, 12, 1).unwrap()
        );
        assert!(app.holidays.loading(2025) || app.holidays.response(2025).is_some());
    }

    #[test]
    fn calendar_follows_the_beijing_year_boundary_without_resetting_a_chosen_date() {
        let utc = chrono::DateTime::parse_from_rfc3339("2026-12-31T16:00:00Z").unwrap();
        let local_tz = where_to_study_lib::config::now_in_app_clock().timezone();
        let january = utc.with_timezone(&local_tz).date_naive();
        let december = january.pred_opt().unwrap();
        assert_eq!(january.to_string(), "2027-01-01");
        let mut app = App::new(false);
        app.calendar_month = december.with_day(1).unwrap();
        app.calendar_focus = Some(december);
        follow_calendar_day(&mut app, december, january);
        assert_eq!(app.calendar_month.month(), 12);
        app.calendar_focus = None;
        follow_calendar_day(&mut app, december, january);
        assert_eq!(app.calendar_month, january);
    }

    #[test]
    fn saved_credentials_allow_the_password_field_to_remain_empty() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        app.login_account = "2023000000".to_string();
        app.saved_account = "2023000000".to_string();
        app.credentials_saved = true;
        app.account_scope = where_to_study_lib::scoped_cache::new_account_scope().unwrap();
        app.settings_editing = true;

        let saved = Credentials {
            account: app.saved_account.clone(),
            password: temporary_password("saved"),
            teaching_cloud_password: None,
            account_scope: app.account_scope.clone(),
        };
        login_with_form(&mut app, &tx, || Ok(saved));

        assert!(!app.settings_editing);
        assert!(app.error_message.is_none());
        assert_eq!(app.status_message.as_deref(), Some("已沿用本地保存的密码"));
    }

    #[test]
    fn cloud_password_edits_preserve_academic_password_and_isolate_accounts() {
        let academic = temporary_password("academic");
        let cloud = temporary_password("cloud");
        let new_cloud = temporary_password("new-cloud");
        let saved = Credentials {
            account: "a".into(),
            password: academic.clone(),
            teaching_cloud_password: Some(cloud),
            account_scope: where_to_study_lib::scoped_cache::new_account_scope().unwrap(),
        };
        let edited = credentials_for_edit(
            Some(&saved),
            "a".into(),
            Zeroizing::new(String::new()),
            Zeroizing::new(new_cloud.clone()),
            false,
        )
        .unwrap();
        assert_eq!(edited.password, academic);
        assert_eq!(edited.assignment_password(), new_cloud);
        assert_eq!(edited.account_scope, saved.account_scope);
        let fallback = credentials_for_edit(
            Some(&saved),
            "a".into(),
            Zeroizing::new(String::new()),
            Zeroizing::new(String::new()),
            true,
        )
        .unwrap();
        assert_eq!(fallback.assignment_password(), academic);
        assert!(fallback.teaching_cloud_password.is_none());
        let changed = credentials_for_edit(
            Some(&saved),
            "b".into(),
            Zeroizing::new(temporary_password("new-academic")),
            Zeroizing::new(String::new()),
            false,
        )
        .unwrap();
        assert!(changed.teaching_cloud_password.is_none());
        assert_ne!(changed.account_scope, saved.account_scope);
    }

    #[test]
    fn account_field_edit_discards_unsaved_cloud_password_and_uses_three_fields() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        app.selected_tab_index = 5;
        app.settings_editing = true;
        app.teaching_cloud_password.push_str("draft");
        handle_key(&mut app, key(KeyCode::Char('a')), &tx);
        assert!(app.teaching_cloud_password.is_empty());
        handle_key(&mut app, key(KeyCode::Tab), &tx);
        handle_key(&mut app, key(KeyCode::Tab), &tx);
        assert_eq!(app.settings_focus, 2);
        handle_key(&mut app, key(KeyCode::Char('x')), &tx);
        assert_eq!(&*app.teaching_cloud_password, "x");
    }

    #[test]
    fn query_is_a_primary_tab_between_calendar_and_settings() {
        let mut app = App::new(false);
        switch_tab(&mut app, 3);
        assert!(matches!(app.tab, Tab::Calendar));
        switch_tab(&mut app, 4);
        assert!(matches!(app.tab, Tab::Query));
        switch_tab(&mut app, 5);
        assert!(matches!(app.tab, Tab::Settings));
    }

    #[test]
    fn query_shortcuts_switch_sections_and_toggle_filters_without_global_tabs() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 4);
        app.query_section = QuerySection::Shuttle;
        assert!(!handle_key(&mut app, key(KeyCode::Right), &tx));
        assert_eq!(app.query_section, QuerySection::Events);
        assert_eq!(app.selected_tab_index, 4);
        assert!(!handle_key(&mut app, key(KeyCode::Char('e')), &tx));
        assert!(app.query_include_ended);
        assert!(!handle_key(&mut app, key(KeyCode::Char('/')), &tx));
        assert!(app.query_search_editing);
        assert!(!handle_key(&mut app, key(KeyCode::Char('A')), &tx));
        assert_eq!(app.query_search, "A");
        app.query_search_editing = false;
        assert!(!handle_key(&mut app, key(KeyCode::Char('6')), &tx));
        assert!(matches!(app.tab, Tab::Settings));
        assert_eq!(app.selected_tab_index, 5);
    }

    #[test]
    fn query_tabs_switch_without_starting_requests_or_loading_credentials() {
        let (tx, rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 4);
        for section in [
            QuerySection::Events,
            QuerySection::Grades,
            QuerySection::Exams,
            QuerySection::Assignments,
            QuerySection::ServiceHours,
            QuerySection::Forecast,
            QuerySection::Shuttle,
        ] {
            handle_query_key(&mut app, key(KeyCode::Right), &tx);
            assert_eq!(app.query_section, section);
            assert!(!app.loading);
            assert!(
                app.grade_error.is_none() && app.exam_error.is_none() && app.cloud.error.is_none()
            );
        }
        handle_query_key(&mut app, key(KeyCode::Left), &tx);
        assert_eq!(app.query_section, QuerySection::Forecast);
        assert!(rx.try_recv().is_err());
    }

    #[test]
    fn campus_filters_use_separate_sections_and_keep_digits_out_of_global_navigation() {
        let (tx, _rx) = mpsc::channel();
        let mut app = App::new(false);
        switch_tab(&mut app, 4);
        app.query_section = QuerySection::ServiceHours;
        handle_key(&mut app, key(KeyCode::Char('c')), &tx);
        let today = app.campus_queries.service.date();
        for _ in 0..8 {
            handle_key(&mut app, key(KeyCode::Char(']')), &tx);
        }
        assert_eq!(
            app.campus_queries.service.date(),
            today + chrono::Days::new(6)
        );
        assert_eq!(app.campus_queries.service.campus().id, "04");
        handle_key(&mut app, key(KeyCode::Char('t')), &tx);
        for ch in "12:30".chars() {
            handle_key(&mut app, key(KeyCode::Char(ch)), &tx);
        }
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        assert_eq!(app.selected_tab_index, 4);
        assert_eq!(app.campus_queries.time.as_deref(), Some("12:30"));
        handle_key(&mut app, key(KeyCode::Right), &tx);
        assert_eq!(app.query_section, QuerySection::Forecast);
        assert_eq!(app.campus_queries.forecast.campus().id, "01");
        for _ in 0..8 {
            handle_key(&mut app, key(KeyCode::Char(']')), &tx);
        }
        let last_visible_day = (0..=campus_query::LAST_FORECAST_DAY)
            .rev()
            .find(|&offset| campus_query::forecast_day_available(today, offset))
            .unwrap();
        assert_eq!(app.campus_queries.forecast.day_offset(), last_visible_day);
        handle_key(&mut app, key(KeyCode::Char('t')), &tx);
        assert_eq!(app.campus_queries.slot, Some(0));
        handle_key(&mut app, key(KeyCode::Char('/')), &tx);
        handle_key(&mut app, key(KeyCode::Char('1')), &tx);
        handle_key(&mut app, key(KeyCode::Enter), &tx);
        assert_eq!(app.selected_tab_index, 4);
        assert_eq!(app.campus_queries.forecast.search, "1");
        assert!(app.campus_queries.service.search.is_empty());
    }
}
