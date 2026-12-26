use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::time::{Duration, Instant};

use crate::cloud_sync::CloudSync;
use crate::color_theme::{ColorTheme, ThemeEditor};
use chrono::{Datelike, NaiveDate};
use where_to_study_lib::academic::{self, ExamSchedule, GradeReport, GradeTerms};
use where_to_study_lib::classrooms::{merge_classroom_snapshots, ClassroomOrigin};
use where_to_study_lib::config::{now_in_app_clock, today_in_app_tz};
use where_to_study_lib::error::ServiceResult;
use where_to_study_lib::models::{
    ClassroomStatus, ClassroomsCacheResponse, ClassroomsResponse, Course, HolidaysResponse,
    ImportantEventItem, ImportantEventsResponse, ScheduleResponse, ShuttleBusResponse,
};
use where_to_study_lib::personal_activities::{PersonalActivity, PersonalActivityStore};
use where_to_study_lib::public_queries::{
    first_remaining_classroom_slot, ImportantEventFilter, ImportantEventSourceFilter,
};
use zeroize::Zeroizing;

const TERM_VALIDITY_WEEKS: i64 = 26;
const CLASSROOM_RETRY_DELAY: Duration = Duration::from_secs(30);

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ClassroomRequest {
    pub id: u64,
    pub campus_id: String,
    pub day: NaiveDate,
}

struct ClassroomError {
    message: String,
    occurred_at: Instant,
}

pub enum Tab {
    Home,
    Schedule,
    Planner,
    Calendar,
    Query,
    Settings,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QuerySection {
    Shuttle,
    Events,
    Grades,
    Exams,
    Assignments,
    ServiceHours,
    Forecast,
}

impl QuerySection {
    pub const ORDER: [Self; 7] = [
        Self::Shuttle,
        Self::Events,
        Self::Grades,
        Self::Exams,
        Self::Assignments,
        Self::ServiceHours,
        Self::Forecast,
    ];

    pub fn is_campus(self) -> bool {
        matches!(self, Self::ServiceHours | Self::Forecast)
    }
}

pub struct App {
    pub tab: Tab,
    pub selected_tab_index: usize,
    pub schedule: Option<ScheduleResponse>,
    pub raw_schedule: Option<ScheduleResponse>,
    schedule_owner: Option<(String, String)>,
    pub course_deletions: Vec<where_to_study_lib::course_deletions::CourseDeletion>,
    pub course_deletion_path: Option<std::path::PathBuf>,
    pub account_scope: String,
    pub course_manager: Option<crate::course_manager::CourseManager>,
    pub sharing_panel: Option<crate::sharing::SharingPanel>,
    pub shared_timetables: Vec<where_to_study_lib::shared_timetables::SharedSchedule>,
    pub classrooms: Option<ClassroomsCacheResponse>,
    pub holidays: BTreeMap<i32, HolidaysResponse>,
    pub holiday_requests: BTreeSet<i32>,
    pub status_message: Option<String>,
    pub error_message: Option<String>,
    pub loading: bool,
    pub theme_dark: bool,
    pub color_theme: ColorTheme,
    pub theme_editor: Option<ThemeEditor>,
    pub theme_path: Option<std::path::PathBuf>,
    pub campus_id: String,
    pub selected_buildings: Vec<String>,
    pub available_buildings: Vec<String>,
    pub building_cursor: usize,
    pub room_scroll: usize,
    pub selected_slots: Vec<usize>,
    pub all_slots_selected: bool,
    pub planner_skip_past: bool,
    pub planner_personal_free_only: bool,
    pub calendar_month: NaiveDate,
    pub calendar_focus: Option<NaiveDate>,
    pub custom_calendar: crate::custom_calendar::CustomCalendar,
    pub personal_activity_store: Option<PersonalActivityStore>,
    pub personal_activities: Vec<PersonalActivity>,
    pub personal_activity_error: Option<String>,
    pub personal_activity_panel: Option<crate::personal_activities::Panel>,
    pub login_account: String,
    pub login_password: Zeroizing<String>,
    pub teaching_cloud_password: Zeroizing<String>,
    pub has_teaching_cloud_password: bool,
    pub use_academic_password: bool,
    pub settings_focus: usize,
    pub settings_editing: bool,
    pub credentials_saved: bool,
    pub saved_account: String,
    pub credentials_changing: bool,
    pub grade_terms: Option<GradeTerms>,
    pub grade_term: Option<String>,
    pub grade_record_type: String,
    pub grades: Option<GradeReport>,
    pub grade_error: Option<String>,
    pub grade_cursor: usize,
    pub query_exams: Option<ExamSchedule>,
    pub exam_error: Option<String>,
    pub daily_panel: Option<crate::daily_panel::DailyPanel>,
    pub cloud: CloudSync,
    pub home_agenda_scroll: usize,
    pub calendar_agenda_scroll: usize,
    pub schedule_view: crate::ui::schedule::ScheduleView,
    grade_cache: VecDeque<GradeReport>,
    pub query_section: QuerySection,
    pub shuttle: Option<ShuttleBusResponse>,
    pub important_events: Option<ImportantEventsResponse>,
    pub favorite_events: Vec<ImportantEventItem>,
    pub query_search: String,
    pub query_search_editing: bool,
    pub query_event_type: Option<String>,
    pub query_category: Option<String>,
    pub query_source: ImportantEventSourceFilter,
    pub query_include_ended: bool,
    pub query_favorites_only: bool,
    pub query_event_cursor: usize,
    pub query_scroll: usize,
    pub campus_queries: crate::campus_query::CampusQueries,
    request_sequence: u64,
    pending_schedule: Option<u64>,
    pending_classrooms: BTreeMap<String, ClassroomRequest>,
    classroom_day: NaiveDate,
    classroom_visit: Option<String>,
    classroom_origins: BTreeMap<String, ClassroomOrigin>,
    classroom_errors: BTreeMap<String, ClassroomError>,
    pending_shuttle: Option<u64>,
    pending_events: Option<u64>,
    pending_grades: Option<u64>,
    pending_exams: Option<u64>,
    pending_assignments: Option<u64>,
}

impl App {
    pub fn new(theme_dark: bool) -> Self {
        let today = today_in_app_tz();
        Self {
            tab: Tab::Home,
            selected_tab_index: 0,
            schedule: None,
            raw_schedule: None,
            schedule_owner: None,
            course_deletions: vec![],
            course_deletion_path: None,
            account_scope: String::new(),
            course_manager: None,
            sharing_panel: None,
            shared_timetables: Vec::new(),
            classrooms: None,
            holidays: BTreeMap::new(),
            holiday_requests: BTreeSet::new(),
            status_message: None,
            error_message: None,
            loading: false,
            theme_dark,
            color_theme: ColorTheme::default(),
            theme_editor: None,
            theme_path: crate::color_theme::config_path(),
            campus_id: "01".to_string(),
            selected_buildings: Vec::new(),
            available_buildings: Vec::new(),
            building_cursor: 0,
            room_scroll: 0,
            selected_slots: (0..14).collect(),
            all_slots_selected: true,
            planner_skip_past: false,
            planner_personal_free_only: false,
            calendar_month: NaiveDate::from_ymd_opt(today.year(), today.month(), 1)
                .unwrap_or(today),
            calendar_focus: None,
            custom_calendar: crate::custom_calendar::CustomCalendar::default(),
            personal_activity_store: PersonalActivityStore::open().ok(),
            personal_activities: Vec::new(),
            personal_activity_error: None,
            personal_activity_panel: None,
            login_account: String::new(),
            login_password: Zeroizing::new(String::new()),
            teaching_cloud_password: Zeroizing::new(String::new()),
            has_teaching_cloud_password: false,
            use_academic_password: false,
            settings_focus: 0,
            settings_editing: false,
            credentials_saved: false,
            saved_account: String::new(),
            credentials_changing: false,
            grade_terms: None,
            grade_term: None,
            grade_record_type: "1".into(),
            grades: None,
            grade_error: None,
            grade_cursor: 0,
            query_exams: None,
            exam_error: None,
            daily_panel: None,
            cloud: CloudSync::default(),
            home_agenda_scroll: 0,
            calendar_agenda_scroll: 0,
            schedule_view: Default::default(),
            grade_cache: VecDeque::new(),
            query_section: QuerySection::Shuttle,
            shuttle: None,
            important_events: None,
            favorite_events: Vec::new(),
            query_search: String::new(),
            query_search_editing: false,
            query_event_type: None,
            query_category: None,
            query_source: ImportantEventSourceFilter::All,
            query_include_ended: false,
            query_favorites_only: false,
            query_event_cursor: 0,
            query_scroll: 0,
            campus_queries: Default::default(),
            request_sequence: 0,
            pending_schedule: None,
            pending_classrooms: BTreeMap::new(),
            classroom_day: today,
            classroom_visit: None,
            classroom_origins: BTreeMap::new(),
            classroom_errors: BTreeMap::new(),
            pending_shuttle: None,
            pending_events: None,
            pending_grades: None,
            pending_exams: None,
            pending_assignments: None,
        }
    }

    pub fn set_error(&mut self, message: String) {
        self.status_message = None;
        self.error_message = Some(message);
    }

    pub fn calendar_date(&self) -> NaiveDate {
        let date = self.calendar_focus.unwrap_or_else(today_in_app_tz);
        if date.year() == self.calendar_month.year() && date.month() == self.calendar_month.month()
        {
            date
        } else {
            self.calendar_month
        }
    }

    pub fn set_raw_schedule(&mut self, mut schedule: ScheduleResponse) {
        if schedule.exam_schedule.as_ref().is_some_and(|exams| {
            self.saved_account.is_empty()
                || exams.account_key != academic::account_key(&self.saved_account)
                || exams.term_id != schedule.term_id
        }) {
            schedule.exam_schedule = None;
        }
        academic::merge_exam_fallback(&mut schedule, self.raw_schedule.as_ref());
        self.query_exams = schedule.exam_schedule.clone();
        self.raw_schedule = Some(schedule);
        self.schedule_owner = Some((self.saved_account.clone(), self.account_scope.clone()));
        self.recompute_schedule();
    }

    pub fn recompute_schedule(&mut self) {
        self.schedule = self
            .raw_schedule
            .as_ref()
            .map(|raw| where_to_study_lib::course_deletions::apply(raw, &self.course_deletions));
        self.room_scroll = 0;
    }

    pub fn clear_account_data(&mut self) {
        self.invalidate_data_requests();
        self.schedule = None;
        self.raw_schedule = None;
        self.schedule_owner = None;
        self.clear_classrooms();
        self.course_deletions.clear();
        self.course_deletion_path = None;
        self.account_scope.clear();
        self.course_manager = None;
        self.sharing_panel = None;
    }

    pub fn clear_error(&mut self) {
        self.error_message = None;
    }

    pub fn set_status(&mut self, message: String) {
        self.error_message = None;
        self.status_message = Some(message);
    }

    pub fn schedule_week_on(&self, date: NaiveDate) -> Option<i64> {
        let schedule = self.schedule.as_ref()?;
        let term_start = NaiveDate::parse_from_str(&schedule.term_start_date, "%Y-%m-%d").ok()?;
        let elapsed_days = (date - term_start).num_days();
        if !(0..TERM_VALIDITY_WEEKS * 7).contains(&elapsed_days) {
            return None;
        }
        Some(elapsed_days.div_euclid(7) + 1)
    }

    pub fn current_week(&self) -> Option<i64> {
        self.schedule_week_on(today_in_app_tz())
    }

    pub fn today_courses(&self) -> Vec<&Course> {
        self.courses_on(today_in_app_tz())
    }

    pub fn courses_on(&self, date: NaiveDate) -> Vec<&Course> {
        let Some(schedule) = self.schedule.as_ref() else {
            return vec![];
        };
        let Ok(start) = NaiveDate::parse_from_str(&schedule.term_start_date, "%Y-%m-%d") else {
            return vec![];
        };
        let includes_lessons = self.schedule_week_on(date).is_some();
        let mut courses: Vec<&Course> = schedule
            .courses
            .iter()
            .filter(|course| {
                (includes_lessons || academic::is_exam(course))
                    && academic::occurs_on(course, date, start)
            })
            .collect();
        courses.sort_by(|a, b| {
            academic::course_minutes(a)
                .cmp(&academic::course_minutes(b))
                .then(a.name.cmp(&b.name))
        });
        courses
    }

    pub fn exam_agenda(&self, first: NaiveDate, days: i64) -> Vec<String> {
        let mut lines = Vec::new();
        let Some(exams) = self
            .schedule
            .as_ref()
            .and_then(|s| s.exam_schedule.as_ref())
        else {
            return lines;
        };
        let mut items: Vec<_> = exams
            .items
            .iter()
            .filter(|exam| {
                NaiveDate::parse_from_str(&exam.date, "%Y-%m-%d")
                    .is_ok_and(|date| date >= first && date < first + chrono::Duration::days(days))
            })
            .collect();
        items.sort_by_key(|exam| (&exam.date, &exam.start_time, &exam.name));
        for exam in items {
            let mut time = if academic::exam_minutes(&exam.start_time, &exam.end_time).is_some() {
                format!("{}-{}", exam.start_time, exam.end_time)
            } else {
                "无时间".into()
            };
            let note = academic::exam_arrangement_note(exam);
            if !note.is_empty() {
                time.push_str(" · ");
                time.push_str(note);
            }
            lines.push(format!(
                "{} · {} {} · {} · {}",
                if exams.status == "stale" {
                    "考试（旧缓存）"
                } else {
                    "考试"
                },
                exam.date,
                time,
                exam.name,
                exam.room
            ));
        }
        lines
    }

    pub fn grade_term_label(&self) -> String {
        match self.grade_term.as_deref() {
            None => "学校当前学期".into(),
            Some("") => "全部学期".into(),
            Some(id) => self
                .grade_terms
                .as_ref()
                .and_then(|terms| terms.terms.iter().find(|term| term.id == id))
                .map(|term| term.name.clone())
                .unwrap_or_else(|| id.into()),
        }
    }

    pub fn grade_type_label(&self) -> &'static str {
        match self.grade_record_type.as_str() {
            "1" => "最好成绩",
            "0" => "首次成绩",
            _ => "全部记录",
        }
    }

    pub fn cycle_grade_term(&mut self) {
        let Some(terms) = &self.grade_terms else {
            return;
        };
        let mut ids = vec![String::new()];
        ids.extend(terms.terms.iter().map(|term| term.id.clone()));
        let current = ids
            .iter()
            .position(|id| Some(id) == self.grade_term.as_ref())
            .unwrap_or(0);
        self.grade_term = Some(ids[(current + 1) % ids.len()].clone());
        self.grade_cursor = 0;
    }

    pub fn move_grade_cursor(&mut self, delta: isize) {
        let maximum = self
            .grades
            .as_ref()
            .map_or(0, |report| report.items.len().saturating_sub(1));
        self.grade_cursor =
            (self.grade_cursor as isize + delta).clamp(0, maximum as isize) as usize;
    }

    pub fn grades_loading(&self) -> bool {
        self.pending_grades.is_some()
    }

    pub fn restore_grade_cache(&mut self) -> bool {
        let Some(term) = self.grade_term.as_ref() else {
            return false;
        };
        let report = self
            .grade_cache
            .iter()
            .find(|report| report.term_id == *term && report.record_type == self.grade_record_type)
            .cloned();
        if let Some(report) = report {
            self.pending_grades = None;
            self.grades = Some(report);
            self.grade_error = None;
            self.sync_loading();
            return true;
        }
        false
    }

    pub fn start_grade_request(&mut self) -> u64 {
        let request_id = self.next_request_id();
        self.pending_grades = Some(request_id);
        if self.grades.as_ref().is_some_and(|report| {
            Some(&report.term_id) != self.grade_term.as_ref()
                || report.record_type != self.grade_record_type
        }) {
            self.grades = None;
        }
        self.grade_error = None;
        self.sync_loading();
        request_id
    }

    pub fn finish_grade_request(
        &mut self,
        request_id: u64,
        result: Result<(Option<GradeTerms>, GradeReport), String>,
    ) -> bool {
        if self.pending_grades != Some(request_id) {
            return false;
        }
        self.pending_grades = None;
        match result {
            Ok((terms, report)) => {
                if let Some(terms) = terms {
                    self.grade_terms = Some(terms);
                }
                if self.grade_term.is_none() {
                    self.grade_term = Some(report.term_id.clone());
                }
                self.grade_cache.retain(|old| {
                    old.term_id != report.term_id || old.record_type != report.record_type
                });
                self.grade_cache.push_back(report.clone());
                while self.grade_cache.len() > 12 {
                    self.grade_cache.pop_front();
                }
                self.grade_cursor = self.grade_cursor.min(report.items.len().saturating_sub(1));
                self.grades = Some(report);
                self.grade_error = None;
            }
            Err(error) => self.grade_error = Some(error),
        }
        self.sync_loading();
        true
    }

    pub fn planner_first_slot(&self) -> usize {
        if self.planner_skip_past {
            first_remaining_classroom_slot(now_in_app_clock().time())
        } else {
            0
        }
    }

    pub fn planner_classrooms_on(&self, date: NaiveDate) -> Option<&ClassroomsResponse> {
        let day = date.to_string();
        self.classrooms
            .as_ref()
            .filter(|cache| cache.target_date == day)?
            .campuses
            .iter()
            .find(|campus| campus.campus_id == self.campus_id && campus.target_date == day)
    }

    pub fn planner_classroom_origin(&self, date: NaiveDate) -> Option<ClassroomOrigin> {
        self.planner_classrooms_on(date)?;
        self.classroom_origins.get(&self.campus_id).copied()
    }

    pub fn planner_classroom_error(&self, date: NaiveDate) -> Option<&str> {
        (date == self.classroom_day)
            .then(|| self.classroom_errors.get(&self.campus_id))
            .flatten()
            .map(|error| error.message.as_str())
    }

    pub fn planner_classrooms_loading(&self, date: NaiveDate) -> bool {
        date == self.classroom_day
            && (self.pending_classrooms.contains_key(&self.campus_id)
                || (!self.credentials_saved && !self.pending_classrooms.is_empty()))
    }

    pub fn clear_classrooms(&mut self) {
        self.pending_classrooms.clear();
        self.classroom_origins.clear();
        self.classroom_errors.clear();
        self.classroom_visit = None;
        self.classrooms = None;
        self.available_buildings.clear();
        self.selected_buildings.clear();
        self.building_cursor = 0;
        self.room_scroll = 0;
    }

    pub fn synchronize_classroom_day(&mut self, date: NaiveDate) -> bool {
        if self.classroom_day == date {
            return false;
        }
        self.clear_classrooms();
        self.classroom_day = date;
        true
    }

    pub fn planner_busy_slots(&self, date: NaiveDate) -> Option<BTreeSet<usize>> {
        let (owner, scope) = self.schedule_owner.as_ref()?;
        if !self.planner_personal_free_only
            || !self.credentials_saved
            || self.credentials_changing
            || owner != &self.saved_account
            || scope != &self.account_scope
        {
            return None;
        }
        let courses = self.courses_on(date);
        if self.schedule_week_on(date).is_none()
            && !courses.iter().any(|course| academic::is_exam(course))
        {
            return None;
        }
        // This uses the account-owned schedule only. Imported timetables and
        // their calendar overlays are independent of the planner.
        Some(
            courses
                .into_iter()
                .filter(|course| course.event_kind.as_deref() != Some("shared-course"))
                .flat_map(academic::busy_slots)
                .collect(),
        )
    }

    pub fn planner_selected_slots(
        &self,
        first_slot: usize,
        busy: Option<&BTreeSet<usize>>,
    ) -> Vec<usize> {
        self.selected_slots
            .iter()
            .copied()
            .filter(|slot| *slot >= first_slot && busy.is_none_or(|busy| !busy.contains(slot)))
            .collect()
    }

    pub fn matching_rooms(&self, date: NaiveDate, first_slot: usize) -> Vec<&ClassroomStatus> {
        let Some(campus) = self.planner_classrooms_on(date) else {
            return vec![];
        };
        let busy = self.planner_busy_slots(date);
        let selected = self.planner_selected_slots(first_slot, busy.as_ref());
        if selected.is_empty()
            && (busy.is_some() || (!self.all_slots_selected && !self.selected_slots.is_empty()))
        {
            return Vec::new();
        }
        let require_all = busy.is_some() || !self.all_slots_selected;
        let mut rooms: Vec<_> = campus
            .rooms
            .iter()
            .filter(|room| self.selected_buildings.contains(&room.building))
            .filter(|room| {
                (first_slot == 0 || room.available_slots.iter().any(|&slot| slot >= first_slot))
                    && (!require_all
                        || selected
                            .iter()
                            .all(|slot| room.available_slots.contains(slot)))
            })
            .collect();
        rooms.sort_by(|a, b| a.building.cmp(&b.building).then(a.room.cmp(&b.room)));
        rooms
    }

    pub fn building_names(&self, date: NaiveDate) -> Vec<String> {
        let mut names: Vec<String> = self
            .planner_classrooms_on(date)
            .map(|campus| {
                campus
                    .rooms
                    .iter()
                    .map(|room| room.building.clone())
                    .collect()
            })
            .unwrap_or_default();
        names.sort();
        names.dedup();
        names
    }

    pub fn select_classroom_campus(&mut self, campus_id: &str, date: NaiveDate) {
        self.synchronize_classroom_day(date);
        if self.campus_id == campus_id {
            return;
        }
        self.campus_id = campus_id.to_string();
        self.classroom_visit = None;
        self.available_buildings = self.building_names(date);
        self.building_cursor = 0;
        self.select_all_buildings();
    }

    fn update_classroom_buildings(&mut self, date: NaiveDate) {
        let all_selected = self.selected_buildings == self.available_buildings;
        self.available_buildings = self.building_names(date);
        if all_selected {
            self.selected_buildings = self.available_buildings.clone();
        } else {
            self.selected_buildings
                .retain(|building| self.available_buildings.contains(building));
        }
        self.building_cursor = self
            .building_cursor
            .min(self.available_buildings.len().saturating_sub(1));
    }

    pub fn select_all_buildings(&mut self) {
        self.selected_buildings = self.available_buildings.clone();
        self.building_cursor = self
            .building_cursor
            .min(self.available_buildings.len().saturating_sub(1));
        self.room_scroll = 0;
    }

    pub fn toggle_current_building(&mut self) {
        let Some(building) = self.available_buildings.get(self.building_cursor).cloned() else {
            return;
        };
        if let Some(index) = self
            .selected_buildings
            .iter()
            .position(|selected| selected == &building)
        {
            self.selected_buildings.remove(index);
        } else {
            self.selected_buildings.push(building);
            self.selected_buildings.sort();
        }
        self.room_scroll = 0;
    }

    pub fn move_building_cursor(&mut self, delta: isize) {
        let max = self.available_buildings.len().saturating_sub(1) as isize;
        self.building_cursor = (self.building_cursor as isize + delta).clamp(0, max) as usize;
    }

    pub fn holiday_on(&self, date: NaiveDate) -> Option<(&'static str, String)> {
        let date_str = date.format("%Y-%m-%d").to_string();
        self.holidays
            .get(&date.year())?
            .items
            .iter()
            .find(|item| item.date == date_str)
            .map(|item| {
                let kind = if item.kind == "holiday" { "休" } else { "班" };
                (kind, item.name.clone())
            })
    }

    pub fn request_holidays_for(&mut self, year: i32) -> bool {
        if self.holidays.contains_key(&year) || self.holiday_requests.contains(&year) {
            return false;
        }
        self.holiday_requests.insert(year);
        true
    }

    pub fn finish_holidays(&mut self, year: i32, response: Option<HolidaysResponse>) {
        self.holiday_requests.remove(&year);
        if let Some(response) = response {
            self.holidays.insert(year, response);
        }
    }

    pub fn start_schedule_request(&mut self) -> u64 {
        let request_id = self.next_request_id();
        self.pending_schedule = Some(request_id);
        self.sync_loading();
        request_id
    }

    pub fn start_classrooms_request(
        &mut self,
        date: NaiveDate,
        force: bool,
        now: Instant,
    ) -> Option<ClassroomRequest> {
        self.synchronize_classroom_day(date);
        if self.credentials_changing || self.planner_classrooms_loading(date) {
            return None;
        }
        if !force
            && (self.planner_classrooms_on(date).is_some()
                || self
                    .classroom_errors
                    .get(&self.campus_id)
                    .is_some_and(|error| {
                        now.saturating_duration_since(error.occurred_at) < CLASSROOM_RETRY_DELAY
                    }))
        {
            return None;
        }
        let request = ClassroomRequest {
            id: self.next_request_id(),
            campus_id: self.campus_id.clone(),
            day: date,
        };
        self.classroom_errors.remove(&self.campus_id);
        self.pending_classrooms
            .insert(self.campus_id.clone(), request.clone());
        Some(request)
    }

    pub fn next_automatic_classroom_request(
        &mut self,
        date: NaiveDate,
        now: Instant,
    ) -> Option<ClassroomRequest> {
        self.synchronize_classroom_day(date);
        if self.selected_tab_index != 2 || self.credentials_changing {
            self.classroom_visit = None;
            return None;
        }
        if self.classroom_visit.as_deref() == Some(self.campus_id.as_str()) {
            return None;
        }
        // Anonymous requests already cover both campuses. Wait for the current request
        // to publish before deciding whether a newly selected campus needs a request.
        if !self.credentials_saved
            && !self.pending_classrooms.is_empty()
            && !self.pending_classrooms.contains_key(&self.campus_id)
        {
            return None;
        }
        self.classroom_visit = Some(self.campus_id.clone());
        self.start_classrooms_request(date, false, now)
    }

    pub fn finish_schedule_request(&mut self, request_id: u64) -> bool {
        if self.pending_schedule != Some(request_id) {
            return false;
        }
        self.pending_schedule = None;
        self.sync_loading();
        true
    }

    pub fn finish_classrooms_request(
        &mut self,
        request: ClassroomRequest,
        result: ServiceResult<(ClassroomsCacheResponse, ClassroomOrigin)>,
        date: NaiveDate,
        now: Instant,
    ) -> bool {
        self.synchronize_classroom_day(date);
        if self.pending_classrooms.get(&request.campus_id) != Some(&request) || request.day != date
        {
            return false;
        }
        self.pending_classrooms.remove(&request.campus_id);
        let day = date.to_string();
        let (cache, origin) = match result {
            Ok((cache, origin))
                if cache.target_date == day
                    && cache.campuses.iter().any(|campus| {
                        campus.campus_id == request.campus_id && campus.target_date == day
                    }) =>
            {
                (cache, origin)
            }
            Ok(_) => {
                self.classroom_errors.insert(
                    request.campus_id,
                    ClassroomError {
                        message: "返回的空教室数据缺少所查询校区或日期不符。".into(),
                        occurred_at: now,
                    },
                );
                return true;
            }
            Err(error) => {
                self.classroom_errors.insert(
                    request.campus_id,
                    ClassroomError {
                        message: error.message,
                        occurred_at: now,
                    },
                );
                return true;
            }
        };
        let fetched_times: BTreeMap<_, _> = cache
            .campuses
            .iter()
            .filter(|campus| campus.target_date == day)
            .map(|campus| (campus.campus_id.clone(), campus.fetched_at.clone()))
            .collect();
        let merged = merge_classroom_snapshots(self.classrooms.as_ref(), cache);
        // The shared merge keeps the freshest record and prefers the new record on
        // equal timestamps, so its per-campus source follows the retained record.
        let mut selected_updated = false;
        for campus in &merged.campuses {
            if fetched_times.get(&campus.campus_id) == Some(&campus.fetched_at) {
                self.classroom_origins
                    .insert(campus.campus_id.clone(), origin);
                self.classroom_errors.remove(&campus.campus_id);
                selected_updated |= campus.campus_id == self.campus_id;
            }
        }
        self.classrooms = Some(merged);
        if selected_updated {
            self.update_classroom_buildings(date);
        }
        true
    }

    pub fn start_shuttle_request(&mut self) -> u64 {
        let request_id = self.next_request_id();
        self.pending_shuttle = Some(request_id);
        self.sync_loading();
        request_id
    }

    pub fn start_events_request(&mut self) -> u64 {
        let request_id = self.next_request_id();
        self.pending_events = Some(request_id);
        self.sync_loading();
        request_id
    }

    pub fn finish_shuttle_request(&mut self, request_id: u64) -> bool {
        if self.pending_shuttle != Some(request_id) {
            return false;
        }
        self.pending_shuttle = None;
        self.sync_loading();
        true
    }

    pub fn finish_events_request(&mut self, request_id: u64) -> bool {
        if self.pending_events != Some(request_id) {
            return false;
        }
        self.pending_events = None;
        self.sync_loading();
        true
    }

    pub fn invalidate_data_requests(&mut self) {
        self.pending_exams = None;
        self.pending_assignments = None;
        self.query_exams = None;
        self.exam_error = None;
        self.cloud.clear_owner();
        self.home_agenda_scroll = 0;
        self.calendar_agenda_scroll = 0;
        self.pending_grades = None;
        self.grades = None;
        self.grade_terms = None;
        self.grade_term = None;
        self.grade_cursor = 0;
        self.grade_error = None;
        self.grade_cache.clear();
        self.pending_schedule = None;
        self.pending_classrooms.clear();
        self.classroom_visit = None;
        self.classroom_errors.clear();
        self.pending_shuttle = None;
        self.pending_events = None;
        self.sync_loading();
    }

    fn next_request_id(&mut self) -> u64 {
        self.request_sequence = self.request_sequence.wrapping_add(1).max(1);
        self.request_sequence
    }

    fn sync_loading(&mut self) {
        self.loading = self.pending_schedule.is_some()
            || self.pending_shuttle.is_some()
            || self.pending_events.is_some();
        self.loading |= self.pending_grades.is_some()
            || self.pending_exams.is_some()
            || self.pending_assignments.is_some();
    }

    pub fn private_query_loading(&self, section: QuerySection) -> bool {
        match section {
            QuerySection::Exams => self.pending_exams.is_some(),
            QuerySection::Assignments => self.pending_assignments.is_some(),
            _ => false,
        }
    }

    pub fn start_exam_request(&mut self) -> u64 {
        let id = self.next_request_id();
        self.pending_exams = Some(id);
        self.exam_error = None;
        self.sync_loading();
        id
    }

    pub fn finish_exam_request(&mut self, id: u64, result: Result<ExamSchedule, String>) -> bool {
        if self.pending_exams != Some(id) {
            return false;
        }
        self.pending_exams = None;
        match result {
            Ok(exams) => {
                if let Some(schedule) = self
                    .raw_schedule
                    .as_mut()
                    .filter(|schedule| schedule.term_id == exams.term_id)
                {
                    schedule.exam_schedule = Some(exams.clone());
                }
                self.query_exams = Some(exams);
                self.recompute_schedule();
            }
            Err(error) => self.exam_error = Some(error),
        }
        self.sync_loading();
        true
    }

    pub fn start_assignment_request(&mut self) -> u64 {
        let id = self.next_request_id();
        self.pending_assignments = Some(id);
        self.sync_loading();
        id
    }

    pub fn finish_assignment_request(
        &mut self,
        id: u64,
        result: where_to_study_lib::error::ServiceResult<
            where_to_study_lib::assignments::CloudCatalogue,
        >,
    ) -> bool {
        if !self.take_assignment_request(id) {
            return false;
        }
        self.cloud.apply(result, std::time::Instant::now());
        true
    }

    pub fn revoke_assignment_request(&mut self, id: u64) -> bool {
        if !self.take_assignment_request(id) {
            return false;
        }
        self.cloud.revoke_credentials();
        true
    }

    fn take_assignment_request(&mut self, id: u64) -> bool {
        if self.pending_assignments != Some(id) {
            return false;
        }
        self.pending_assignments = None;
        self.home_agenda_scroll = 0;
        self.calendar_agenda_scroll = 0;
        self.sync_loading();
        true
    }

    pub fn all_query_events(&self) -> Vec<ImportantEventItem> {
        where_to_study_lib::public_queries::merge_live_and_favorite_events(
            self.important_events
                .as_ref()
                .map(|response| response.items.as_slice())
                .unwrap_or_default(),
            &self.favorite_events,
        )
    }

    pub fn event_types(&self) -> Vec<String> {
        where_to_study_lib::public_queries::available_event_types(&self.all_query_events())
    }

    pub fn event_categories(&self) -> Vec<String> {
        let items = self.all_query_events();
        let scoped = where_to_study_lib::public_queries::filter_important_events(
            &items,
            &self.favorite_events,
            &ImportantEventFilter {
                query: String::new(),
                event_type: self.query_event_type.clone(),
                category: None,
                source: self.query_source,
                include_ended: self.query_include_ended,
                favorites_only: self.query_favorites_only,
            },
            chrono::Utc::now(),
        );
        where_to_study_lib::public_queries::available_event_categories(&scoped)
    }

    pub fn visible_query_events(&self) -> Vec<ImportantEventItem> {
        where_to_study_lib::public_queries::filter_important_events(
            &self.all_query_events(),
            &self.favorite_events,
            &ImportantEventFilter {
                query: self.query_search.clone(),
                event_type: self.query_event_type.clone(),
                category: self.query_category.clone(),
                source: self.query_source,
                include_ended: self.query_include_ended,
                favorites_only: self.query_favorites_only,
            },
            chrono::Utc::now(),
        )
    }

    pub fn selected_query_event(&self) -> Option<ImportantEventItem> {
        self.visible_query_events()
            .get(self.query_event_cursor)
            .cloned()
    }

    pub fn clamp_query_cursor(&mut self) {
        let length = self.visible_query_events().len();
        self.query_event_cursor = self.query_event_cursor.min(length.saturating_sub(1));
        self.query_scroll = self.query_scroll.min(self.query_event_cursor);
    }

    pub fn move_query_cursor(&mut self, delta: isize) {
        let maximum = self.visible_query_events().len().saturating_sub(1) as isize;
        self.query_event_cursor =
            (self.query_event_cursor as isize + delta).clamp(0, maximum) as usize;
        if self.query_event_cursor < self.query_scroll {
            self.query_scroll = self.query_event_cursor;
        } else if self.query_event_cursor >= self.query_scroll.saturating_add(12) {
            self.query_scroll = self.query_event_cursor.saturating_sub(11);
        }
    }

    pub fn cycle_query_event_type(&mut self) {
        let options = self.event_types();
        self.query_event_type = cycle_optional(&options, self.query_event_type.as_deref());
        self.query_category = None;
        self.query_event_cursor = 0;
        self.query_scroll = 0;
    }

    pub fn cycle_query_category(&mut self) {
        let options = self.event_categories();
        self.query_category = cycle_optional(&options, self.query_category.as_deref());
        self.query_event_cursor = 0;
        self.query_scroll = 0;
    }

    pub fn cycle_query_source(&mut self) {
        self.query_source = match self.query_source {
            ImportantEventSourceFilter::All => ImportantEventSourceFilter::Public,
            ImportantEventSourceFilter::Public => ImportantEventSourceFilter::School,
            ImportantEventSourceFilter::School => ImportantEventSourceFilter::All,
        };
        self.query_category = None;
        self.query_event_cursor = 0;
        self.query_scroll = 0;
    }

    pub fn normalize_query_filters(&mut self) {
        let types = self.event_types();
        if self
            .query_event_type
            .as_ref()
            .is_some_and(|selected| !types.contains(selected))
        {
            self.query_event_type = None;
        }
        let categories = self.event_categories();
        if self
            .query_category
            .as_ref()
            .is_some_and(|selected| !categories.contains(selected))
        {
            self.query_category = None;
        }
        self.clamp_query_cursor();
    }

    pub fn is_favorite(&self, item: &ImportantEventItem) -> bool {
        let key = where_to_study_lib::public_queries::favorite_key(item);
        self.favorite_events
            .iter()
            .any(|favorite| where_to_study_lib::public_queries::favorite_key(favorite) == key)
    }

    pub fn toggle_selected_event_favorite(
        &mut self,
    ) -> where_to_study_lib::error::ServiceResult<bool> {
        let item = self.selected_query_event().ok_or_else(|| {
            where_to_study_lib::error::ServiceError::new("当前没有可收藏的事件。")
        })?;
        let wanted = !self.is_favorite(&item);
        let (favorites, _) =
            where_to_study_lib::public_queries::try_set_favorite_event(&item, wanted)?;
        self.favorite_events = favorites;
        Ok(wanted)
    }
}

fn cycle_optional(options: &[String], current: Option<&str>) -> Option<String> {
    if options.is_empty() {
        return None;
    }
    match current.and_then(|current| options.iter().position(|value| value == current)) {
        None => Some(options[0].clone()),
        Some(index) if index + 1 < options.len() => Some(options[index + 1].clone()),
        Some(_) => None,
    }
}

pub const TAB_LABELS: [&str; 6] = ["概览", "课表", "空教室", "日历", "查询", "设置"];

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clearing_an_account_closes_a_pending_share_from_the_old_timetable() {
        let mut app = App::new(false);
        app.sharing_panel = Some(crate::sharing::SharingPanel::new(None));
        app.clear_account_data();
        assert!(app.sharing_panel.is_none());
    }

    #[test]
    fn grade_requests_cache_by_term_and_type_and_ignore_invalidated_results() {
        let mut app = App::new(false);
        let old = app.start_grade_request();
        app.grade_term = Some("synthetic-term".into());
        let current = app.start_grade_request();
        let report = GradeReport {
            term_id: "synthetic-term".into(),
            record_type: "1".into(),
            ..Default::default()
        };
        assert!(!app.finish_grade_request(old, Ok((None, report.clone()))));
        assert!(app.finish_grade_request(current, Ok((None, report.clone()))));
        assert!(app.restore_grade_cache());
        app.grade_record_type = "0".into();
        assert!(!app.restore_grade_cache());
        let pending = app.start_grade_request();
        app.invalidate_data_requests();
        assert!(!app.finish_grade_request(pending, Ok((None, report))));
        assert!(app.grades.is_none());
        assert!(app.grade_cache.is_empty());
        assert!(!app.grades_loading());
    }

    #[test]
    fn grades_empty_and_error_remain_distinct_and_cache_is_bounded() {
        let mut app = App::new(false);
        for index in 0..16 {
            app.grade_term = Some(format!("synthetic-{index}"));
            let request = app.start_grade_request();
            app.finish_grade_request(
                request,
                Ok((
                    None,
                    GradeReport {
                        term_id: format!("synthetic-{index}"),
                        record_type: "1".into(),
                        ..Default::default()
                    },
                )),
            );
        }
        assert_eq!(app.grade_cache.len(), 12);
        let request = app.start_grade_request();
        app.finish_grade_request(request, Err("合成查询失败".into()));
        assert_eq!(app.grade_error.as_deref(), Some("合成查询失败"));
        assert!(app.grades.as_ref().unwrap().items.is_empty());
        let request = app.start_grade_request();
        app.finish_grade_request(request, Ok((None, GradeReport::default())));
        assert!(app.grade_error.is_none());
    }

    #[test]
    fn exams_use_actual_dates_preserve_raw_courses_and_only_reuse_same_owner_cache() {
        use where_to_study_lib::academic::{ExamArrangement, ExamSchedule};
        let mut app = App::new(false);
        app.saved_account = "synthetic-account".into();
        let mut raw = sample_schedule();
        raw.exam_schedule = Some(ExamSchedule {
            term_id: raw.term_id.clone(),
            account_key: academic::account_key(&app.saved_account),
            status: "fresh".into(),
            items: vec![
                ExamArrangement {
                    id: "exam-known".into(),
                    name: "合成冲突考试".into(),
                    date: "2026-03-02".into(),
                    start_time: "09:50".into(),
                    end_time: "10:30".into(),
                    time_text: "2026-03-02 09:50-10:30 · 另行通知".into(),
                    ..Default::default()
                },
                ExamArrangement {
                    id: "exam-late".into(),
                    name: "合成晚间考试".into(),
                    date: "2026-09-01".into(),
                    start_time: "22:05".into(),
                    end_time: "23:00".into(),
                    ..Default::default()
                },
                ExamArrangement {
                    id: "exam-pending".into(),
                    name: "合成待定考试".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        });
        app.set_raw_schedule(raw.clone());
        let monday = NaiveDate::from_ymd_opt(2026, 3, 2).unwrap();
        assert_eq!(app.raw_schedule.as_ref().unwrap().courses.len(), 2);
        assert!(!app
            .courses_on(monday)
            .iter()
            .any(|course| course.id == "c1"));
        assert_eq!(app.courses_on(monday + chrono::Duration::days(7)).len(), 2);
        let late_day = NaiveDate::from_ymd_opt(2026, 9, 1).unwrap();
        assert_eq!(app.schedule_week_on(late_day), None);
        assert_eq!(app.courses_on(late_day).len(), 1);
        assert_eq!(
            academic::course_minutes(app.courses_on(late_day)[0]),
            Some((1325, 1380))
        );
        let agenda = app.exam_agenda(monday, 7).join("\n");
        assert!(agenda.contains("合成冲突考试"));
        assert!(agenda.contains("2026-03-02 09:50-10:30 · 另行通知"));
        assert_eq!(agenda.matches("2026-03-02").count(), 1);
        assert_eq!(agenda.matches("09:50-10:30").count(), 1);
        assert!(!agenda.contains("日期待定") && !agenda.contains("合成待定考试"));
        assert!(app
            .query_exams
            .as_ref()
            .unwrap()
            .items
            .iter()
            .any(|exam| exam.date.is_empty()));
        raw.exam_schedule.as_mut().unwrap().status = "failed".into();
        raw.exam_schedule.as_mut().unwrap().items.clear();
        app.set_raw_schedule(raw.clone());
        assert_eq!(
            app.raw_schedule
                .as_ref()
                .unwrap()
                .exam_schedule
                .as_ref()
                .unwrap()
                .status,
            "stale"
        );
        raw.exam_schedule.as_mut().unwrap().account_key = academic::account_key("other-owner");
        app.set_raw_schedule(raw);
        assert!(app.raw_schedule.as_ref().unwrap().exam_schedule.is_none());
    }

    fn sample_schedule() -> ScheduleResponse {
        ScheduleResponse {
            term_id: "2025-2026-2".to_string(),
            term_start_date: "2026-03-02".to_string(),
            fetched_at: "2026-01-01T00:00:00+08:00".to_string(),
            courses: vec![
                Course {
                    source_course_id: String::new(),
                    id: "c2".to_string(),
                    name: "神经网络".to_string(),
                    teacher: "示例教师".to_string(),
                    room: "教3-539".to_string(),
                    week_text: "1-2".to_string(),
                    week_numbers: vec![1, 2],
                    exam_week_numbers: vec![],
                    weekday: 1,
                    start_slot: 7,
                    end_slot: 8,
                    section_text: "8-9节".to_string(),
                    time_range: "14:45-16:25".to_string(),
                    ..Default::default()
                },
                Course {
                    source_course_id: String::new(),
                    id: "c1".to_string(),
                    name: "数据挖掘".to_string(),
                    teacher: "示例教师".to_string(),
                    room: "教3-335".to_string(),
                    week_text: "1-2".to_string(),
                    week_numbers: vec![1, 2],
                    exam_week_numbers: vec![],
                    weekday: 1,
                    start_slot: 2,
                    end_slot: 4,
                    section_text: "3-5节".to_string(),
                    time_range: "09:50-12:15".to_string(),
                    ..Default::default()
                },
            ],
            exam_schedule: None,
        }
    }

    fn sample_classrooms() -> ClassroomsCacheResponse {
        ClassroomsCacheResponse {
            cache_version: 2,
            target_date: "2026-01-01".to_string(),
            fetched_at: "2026-01-01T00:00:00+08:00".to_string(),
            realtime: true,
            provider: "test".to_string(),
            campuses: vec![where_to_study_lib::models::ClassroomsResponse {
                campus_id: "01".to_string(),
                campus_name: "西土城".to_string(),
                target_date: "2026-01-01".to_string(),
                fetched_at: "2026-01-01T00:00:00+08:00".to_string(),
                realtime: true,
                provider: "test".to_string(),
                rooms: vec![
                    ClassroomStatus {
                        id: "r1".to_string(),
                        building: "教1".to_string(),
                        room: "101".to_string(),
                        name: "教1-101".to_string(),
                        size: Some(80),
                        r#type: String::new(),
                        available_slots: vec![0, 1, 2],
                        source: "test".to_string(),
                    },
                    ClassroomStatus {
                        id: "r2".to_string(),
                        building: "教2".to_string(),
                        room: "201".to_string(),
                        name: "教2-201".to_string(),
                        size: Some(60),
                        r#type: String::new(),
                        available_slots: vec![0, 5],
                        source: "test".to_string(),
                    },
                ],
            }],
        }
    }

    fn classroom_snapshot(date: NaiveDate, campus_id: &str, hour: u8) -> ClassroomsCacheResponse {
        let mut snapshot = sample_classrooms();
        snapshot.target_date = date.to_string();
        snapshot.fetched_at = format!("{date}T{hour:02}:00:00+08:00");
        let campus = &mut snapshot.campuses[0];
        campus.target_date = snapshot.target_date.clone();
        campus.fetched_at = snapshot.fetched_at.clone();
        campus.campus_id = campus_id.into();
        campus.rooms[0].building = format!("教学楼-{campus_id}");
        snapshot
    }

    #[test]
    fn planner_loads_missing_signed_in_campuses_once_and_keeps_newer_data_and_source() {
        let mut app = App::new(false);
        let day = today_in_app_tz();
        let now = Instant::now();
        app.credentials_saved = true;
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        app.selected_tab_index = 2;
        let west = app.next_automatic_classroom_request(day, now).unwrap();
        assert_eq!(west.campus_id, "01");
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        app.select_classroom_campus("04", day);
        let east = app.next_automatic_classroom_request(day, now).unwrap();
        assert_eq!(east.campus_id, "04");
        app.select_classroom_campus("01", day);
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        assert!(app.planner_classrooms_loading(day));

        let fresh_east = classroom_snapshot(day, "04", 12);
        assert!(app.finish_classrooms_request(
            east,
            Ok((fresh_east.clone(), ClassroomOrigin::University)),
            day,
            now
        ));
        assert!(app.planner_classrooms_on(day).is_none());
        assert!(app.available_buildings.is_empty());
        let mut fallback = classroom_snapshot(day, "01", 10);
        fallback
            .campuses
            .push(classroom_snapshot(day, "04", 10).campuses.remove(0));
        assert!(app.finish_classrooms_request(
            west,
            Ok((fallback, ClassroomOrigin::PublicSite)),
            day,
            now
        ));
        assert_eq!(
            app.planner_classroom_origin(day),
            Some(ClassroomOrigin::PublicSite)
        );
        assert_eq!(app.planner_classrooms_on(day).unwrap().campus_id, "01");
        assert!(app.selected_buildings.contains(&"教学楼-01".into()));

        app.select_classroom_campus("04", day);
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        assert_eq!(
            app.planner_classroom_origin(day),
            Some(ClassroomOrigin::University)
        );
        assert_eq!(
            app.planner_classrooms_on(day).unwrap().fetched_at,
            fresh_east.fetched_at
        );
        assert!(app.selected_buildings.contains(&"教学楼-04".into()));
        let manual = app.start_classrooms_request(day, true, now).unwrap();
        assert_eq!(manual.campus_id, "04");
        assert!(app.start_classrooms_request(day, true, now).is_none());
        app.select_classroom_campus("01", day);
        assert!(!app.planner_classrooms_loading(day));
        assert!(app.finish_classrooms_request(
            manual,
            Err(where_to_study_lib::error::ServiceError::new("offline")),
            day,
            now
        ));
        assert!(app.planner_classroom_error(day).is_none());
        assert_eq!(
            app.planner_classroom_origin(day),
            Some(ClassroomOrigin::PublicSite)
        );
        app.select_classroom_campus("04", day);
        assert_eq!(app.planner_classroom_error(day), Some("offline"));
        assert_eq!(
            app.planner_classrooms_on(day).unwrap().fetched_at,
            fresh_east.fetched_at
        );
    }

    #[test]
    fn guest_waits_for_the_full_snapshot_and_drops_results_after_day_or_account_changes() {
        let mut app = App::new(false);
        let day = today_in_app_tz();
        let now = Instant::now();
        app.selected_tab_index = 2;
        let request = app.next_automatic_classroom_request(day, now).unwrap();
        app.select_classroom_campus("04", day);
        assert!(app.planner_classrooms_loading(day));
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        let mut snapshot = classroom_snapshot(day, "01", 11);
        snapshot
            .campuses
            .push(classroom_snapshot(day, "04", 11).campuses.remove(0));
        assert!(app.finish_classrooms_request(
            request,
            Ok((snapshot, ClassroomOrigin::PublicSite)),
            day,
            now
        ));
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        assert_eq!(
            app.planner_classroom_origin(day),
            Some(ClassroomOrigin::PublicSite)
        );
        let previous_day = app.start_classrooms_request(day, true, now).unwrap();
        let tomorrow = day.succ_opt().unwrap();
        let after_midnight = app.next_automatic_classroom_request(tomorrow, now).unwrap();
        assert_eq!(after_midnight.campus_id, "04");
        assert!(app.planner_classrooms_on(tomorrow).is_none());
        assert!(!app.finish_classrooms_request(
            previous_day,
            Ok((
                classroom_snapshot(day, "04", 12),
                ClassroomOrigin::PublicSite
            )),
            tomorrow,
            now
        ));
        app.clear_account_data();
        assert!(!app.finish_classrooms_request(
            after_midnight,
            Ok((
                classroom_snapshot(tomorrow, "04", 12),
                ClassroomOrigin::University
            )),
            tomorrow,
            now
        ));
        assert!(app.planner_classrooms_on(tomorrow).is_none());
        assert!(app
            .next_automatic_classroom_request(tomorrow, now)
            .is_some());
    }

    #[test]
    fn missing_campus_automatic_failure_is_throttled_but_manual_refresh_retries() {
        let mut app = App::new(false);
        let day = today_in_app_tz();
        let now = Instant::now();
        app.selected_tab_index = 2;
        app.credentials_saved = true;
        let failed = app.next_automatic_classroom_request(day, now).unwrap();
        assert!(app.finish_classrooms_request(
            failed,
            Err(where_to_study_lib::error::ServiceError::new("offline")),
            day,
            now
        ));
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        app.select_classroom_campus("04", day);
        assert!(app.next_automatic_classroom_request(day, now).is_some());
        app.select_classroom_campus("01", day);
        assert!(app.next_automatic_classroom_request(day, now).is_none());
        assert!(app.start_classrooms_request(day, true, now).is_some());
    }

    #[test]
    fn schedule_week_rejects_dates_outside_the_term() {
        let mut app = App::new(false);
        app.schedule = Some(sample_schedule());
        assert_eq!(
            app.schedule_week_on(NaiveDate::from_ymd_opt(2026, 3, 2).unwrap()),
            Some(1)
        );
        assert_eq!(
            app.schedule_week_on(NaiveDate::from_ymd_opt(2026, 3, 1).unwrap()),
            None
        );
        assert_eq!(
            app.schedule_week_on(NaiveDate::from_ymd_opt(2026, 8, 31).unwrap()),
            None
        );
    }

    #[test]
    fn courses_on_sorts_by_start_slot() {
        let mut app = App::new(false);
        app.schedule = Some(sample_schedule());
        let courses = app.courses_on(NaiveDate::from_ymd_opt(2026, 3, 2).unwrap());
        assert_eq!(courses.len(), 2);
        assert_eq!(courses[0].name, "数据挖掘");
        assert_eq!(courses[1].name, "神经网络");
    }

    #[test]
    fn matching_rooms_requires_explicit_buildings_and_slots() {
        let mut app = App::new(false);
        let date = NaiveDate::from_ymd_opt(2026, 1, 1).unwrap();
        app.classrooms = Some(sample_classrooms());
        app.available_buildings = app.building_names(date);
        assert!(app.matching_rooms(date, 0).is_empty());

        app.select_all_buildings();
        assert_eq!(app.matching_rooms(date, 0).len(), 2);

        app.selected_buildings = vec!["教1".to_string()];
        assert_eq!(app.matching_rooms(date, 0).len(), 1);

        app.selected_buildings = app.available_buildings.clone();
        app.all_slots_selected = false;
        app.selected_slots = vec![0, 1];
        assert_eq!(app.matching_rooms(date, 0).len(), 1);
        assert_eq!(app.matching_rooms(date, 0)[0].room, "101");
        assert_eq!(app.matching_rooms(date, 1)[0].room, "101");
        assert!(app.matching_rooms(date, 2).is_empty());
    }

    #[test]
    fn personal_slot_filter_combines_local_courses_and_exam_intervals_and_recomputes_daily() {
        use where_to_study_lib::academic::ExamArrangement;

        let date = NaiveDate::from_ymd_opt(2026, 3, 2).unwrap();
        let mut app = App::new(false);
        let mut rooms = sample_classrooms();
        rooms.target_date = date.to_string();
        rooms.campuses[0].target_date = date.to_string();
        app.classrooms = Some(rooms);
        app.available_buildings = app.building_names(date);
        app.select_all_buildings();
        app.planner_personal_free_only = true;
        assert!(app.planner_busy_slots(date).is_none());
        assert_eq!(app.matching_rooms(date, 0).len(), 2);

        app.credentials_saved = true;
        app.saved_account = "personal".into();
        app.account_scope = "scope-a".into();
        let mut schedule = sample_schedule();
        let mut projected_friend = schedule.courses[0].clone();
        projected_friend.start_slot = 5;
        projected_friend.end_slot = 5;
        projected_friend.event_kind = Some("shared-course".into());
        schedule.courses.push(projected_friend);
        schedule.exam_schedule = Some(ExamSchedule {
            term_id: schedule.term_id.clone(),
            account_key: academic::account_key(&app.saved_account),
            status: "fresh".into(),
            items: vec![ExamArrangement {
                id: "exam".into(),
                name: "个人考试".into(),
                date: date.to_string(),
                start_time: "08:35".into(),
                end_time: "08:55".into(),
                ..Default::default()
            }],
            ..Default::default()
        });
        app.set_raw_schedule(schedule);
        use where_to_study_lib::{
            schedule_share::SharedTimetable, shared_timetables::SharedSchedule,
        };
        let timetable = SharedTimetable::decode(
            r#"WTS1:{"v":1,"start":"2026-03-02","courses":[{"n":"好友课","t":"","r":"","d":1,"s":5,"e":5,"w":[1]}]}"#,
        ).unwrap();
        app.shared_timetables.push(SharedSchedule {
            name: "好友".into(),
            enabled: true,
            timetable,
        });
        let busy = app.planner_busy_slots(date).unwrap();
        assert_eq!(busy, BTreeSet::from([0, 1, 2, 3, 4, 7, 8]));
        assert_eq!(
            app.planner_selected_slots(0, Some(&busy)),
            [5, 6, 9, 10, 11, 12, 13]
        );
        assert!(app.matching_rooms(date, 0).is_empty());

        app.selected_slots = vec![0, 1, 2, 5];
        app.all_slots_selected = false;
        assert_eq!(app.matching_rooms(date, 0)[0].room, "201");
        assert!(app.matching_rooms(date, 6).is_empty());
        app.selected_slots = vec![0];
        assert!(app.matching_rooms(date, 0).is_empty());

        let tomorrow = date.succ_opt().unwrap();
        assert_eq!(app.planner_busy_slots(tomorrow), Some(BTreeSet::new()));
        assert!(
            app.matching_rooms(tomorrow, 0).is_empty(),
            "yesterday's rooms are not today's"
        );
        app.classrooms.as_mut().unwrap().target_date = tomorrow.to_string();
        app.classrooms.as_mut().unwrap().campuses[0].target_date = tomorrow.to_string();
        assert_eq!(app.matching_rooms(tomorrow, 0).len(), 2);
    }

    #[test]
    fn personal_slots_wait_for_the_current_account_scope_without_excluding_rooms() {
        let date = NaiveDate::from_ymd_opt(2026, 3, 2).unwrap();
        let mut app = App::new(false);
        let mut rooms = sample_classrooms();
        rooms.target_date = date.to_string();
        rooms.campuses[0].target_date = date.to_string();
        app.classrooms = Some(rooms);
        app.available_buildings = app.building_names(date);
        app.select_all_buildings();
        app.selected_slots = vec![2];
        app.all_slots_selected = false;
        app.planner_personal_free_only = true;
        app.credentials_saved = true;
        app.saved_account = "first".into();
        app.account_scope = "scope-a".into();
        app.set_raw_schedule(sample_schedule());
        assert!(app.matching_rooms(date, 0).is_empty());

        app.credentials_changing = true;
        assert!(app.planner_busy_slots(date).is_none());
        assert_eq!(app.matching_rooms(date, 0)[0].room, "101");

        app.credentials_changing = false;
        app.account_scope = "scope-b".into();
        assert!(app.planner_busy_slots(date).is_none());
        assert_eq!(app.matching_rooms(date, 0)[0].room, "101");

        app.saved_account = "second".into();
        app.clear_account_data();
        assert!(app.planner_busy_slots(date).is_none());
        assert!(app.matching_rooms(date, 0).is_empty());
    }

    #[test]
    fn stale_request_responses_are_ignored() {
        let mut app = App::new(false);
        let first = app.start_schedule_request();
        let second = app.start_schedule_request();
        assert!(!app.finish_schedule_request(first));
        assert!(app.loading);
        assert!(app.finish_schedule_request(second));
        assert!(!app.loading);
    }

    #[test]
    fn building_toggle_selects_only_the_current_entry() {
        let mut app = App::new(false);
        app.available_buildings = vec!["教1".to_string(), "教2".to_string()];
        app.select_all_buildings();
        app.building_cursor = 1;
        app.toggle_current_building();
        assert_eq!(app.selected_buildings, vec!["教1".to_string()]);
    }

    #[test]
    fn success_and_error_messages_are_mutually_exclusive() {
        let mut app = App::new(false);
        app.set_error("请输入密码。".to_string());
        assert_eq!(app.error_message.as_deref(), Some("请输入密码。"));
        assert!(app.status_message.is_none());

        app.set_status("凭据已保存到本地文件".to_string());
        assert!(app.error_message.is_none());
        assert_eq!(app.status_message.as_deref(), Some("凭据已保存到本地文件"));

        app.set_error("网络错误".to_string());
        assert_eq!(app.error_message.as_deref(), Some("网络错误"));
        assert!(app.status_message.is_none());
    }

    fn sample_event(id: &str, deadline: &str, category: &str) -> ImportantEventItem {
        ImportantEventItem {
            id: id.to_string(),
            name: format!("事件 {id}"),
            event_type: "conference".to_string(),
            source_type: "contest_ddl".to_string(),
            primary_deadline: deadline.to_string(),
            deadline_label: Some("提交截止".to_string()),
            organizer: Some("组织方".to_string()),
            official_url: None,
            source_name: Some("Contest DDL".to_string()),
            source_url: None,
            categories: vec![category.to_string()],
            tags: Vec::new(),
            level: None,
            location: None,
            status: None,
            description: None,
            eligibility: None,
            notes: None,
            region: None,
            mode: None,
            published_at: None,
            stale: false,
            archived: false,
        }
    }

    #[test]
    fn query_filters_derive_real_categories_and_default_to_upcoming() {
        let mut app = App::new(false);
        app.important_events = Some(ImportantEventsResponse {
            fetched_at: "2026-08-31T00:00:00+08:00".to_string(),
            source: "fixture".to_string(),
            used_backup: false,
            items: vec![
                sample_event("future", "2099-09-01T12:00:00+08:00", "人工智能"),
                sample_event("past", "2020-01-01T12:00:00+08:00", "系统"),
            ],
        });
        assert_eq!(app.event_categories(), ["人工智能"]);
        assert_eq!(app.visible_query_events().len(), 1);
        app.query_include_ended = true;
        assert_eq!(app.event_categories(), ["人工智能", "系统"]);
        assert_eq!(app.visible_query_events().len(), 2);
        app.query_category = Some("系统".to_string());
        assert_eq!(app.visible_query_events()[0].id, "past");
    }

    #[test]
    fn query_categories_follow_type_and_reset_when_filters_change() {
        let mut contest = sample_event("contest", "2099-09-01T12:00:00+08:00", "程序设计");
        contest.event_type = "competition".to_string();
        let conference = sample_event("conference", "2099-09-02T12:00:00+08:00", "人工智能");
        let mut app = App::new(false);
        app.important_events = Some(ImportantEventsResponse {
            fetched_at: "2026-08-31T00:00:00+08:00".to_string(),
            source: "fixture".to_string(),
            used_backup: false,
            items: vec![contest, conference],
        });
        app.query_event_type = Some("conference".to_string());
        assert_eq!(app.event_categories(), ["人工智能"]);
        app.query_category = Some("人工智能".to_string());
        app.cycle_query_event_type();
        assert!(app.query_category.is_none());
        app.query_event_type = Some("journal_special_issue".to_string());
        app.query_category = Some("不存在".to_string());
        app.normalize_query_filters();
        assert!(app.query_event_type.is_none());
        assert!(app.query_category.is_none());
    }

    #[test]
    fn query_request_ids_keep_network_results_independent_from_view_switching() {
        let mut app = App::new(false);
        let shuttle = app.start_shuttle_request();
        let events = app.start_events_request();
        app.query_section = QuerySection::Events;
        assert!(app.finish_shuttle_request(shuttle));
        assert!(app.loading);
        assert!(app.finish_events_request(events));
        assert!(!app.loading);
    }

    #[test]
    fn outdated_private_query_results_cannot_republish_after_credential_change() {
        let mut app = App::new(false);
        use crate::cloud_sync::sample_catalogue;
        use where_to_study_lib::error::ServiceError;
        use where_to_study_lib::models::AssignmentDeadlineItem;

        let item = AssignmentDeadlineItem {
            course_id: None,
            id: "synthetic".into(),
            title: "课程作业示例".into(),
            course_name: Some("示例课程".into()),
            deadline: "2026-09-20 18:00:00".into(),
            status: Some("未提交".into()),
        };
        let first = app.start_assignment_request();
        assert!(app.finish_assignment_request(first, Ok(sample_catalogue(vec![item]))));
        let retry = app.start_assignment_request();
        assert!(app.finish_assignment_request(retry, Err(ServiceError::new("offline"))));
        assert!(app.cloud.catalogue.is_some());
        assert!(app.cloud.error.is_some());
        let exam = app.start_exam_request();
        assert!(app.finish_exam_request(exam, Ok(ExamSchedule::default())));
        let pending = app.start_assignment_request();
        let pending_exam = app.start_exam_request();
        app.invalidate_data_requests();
        assert!(!app.finish_assignment_request(pending, Ok(sample_catalogue(vec![]))));
        assert!(!app.finish_exam_request(pending_exam, Ok(ExamSchedule::default())));
        assert!(app.cloud.catalogue.is_none());
        assert!(app.query_exams.is_none());
        assert!(!app.loading);
    }

    #[test]
    fn a_retired_request_cannot_revoke_a_new_credential_owner() {
        use crate::cloud_sync::sample_catalogue;

        let mut app = App::new(false);
        let retired = app.start_assignment_request();
        app.invalidate_data_requests();
        let active = app.start_assignment_request();
        assert!(!app.revoke_assignment_request(retired));
        assert!(app.private_query_loading(QuerySection::Assignments));
        assert!(app.finish_assignment_request(active, Ok(sample_catalogue(vec![]))));
        assert!(app.cloud.catalogue.is_some());

        let unreadable = app.start_assignment_request();
        assert!(app.revoke_assignment_request(unreadable));
        assert!(!app.private_query_loading(QuerySection::Assignments));
        assert!(app.cloud.catalogue.is_none());
    }

    #[test]
    fn successful_empty_assignments_replace_previous_results() {
        let mut app = App::new(false);
        use crate::cloud_sync::sample_catalogue;
        use where_to_study_lib::models::AssignmentDeadlineItem;
        app.cloud.catalogue = Some(sample_catalogue(vec![AssignmentDeadlineItem {
            course_id: None,
            id: "old".into(),
            title: "old".into(),
            course_name: None,
            deadline: "2026-09-20 18:00:00".into(),
            status: None,
        }]));
        let request = app.start_assignment_request();
        assert!(app.finish_assignment_request(request, Ok(sample_catalogue(vec![]))));
        assert!(app.cloud.catalogue.as_ref().unwrap().assignments.is_empty());
    }
}
