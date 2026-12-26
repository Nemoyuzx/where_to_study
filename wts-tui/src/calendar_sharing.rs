use crate::app::App;
use chrono::{DateTime, NaiveDate, NaiveDateTime};
use std::collections::BTreeMap;
use where_to_study_lib::academic;
use where_to_study_lib::config::now_in_app_clock;
use where_to_study_lib::error::{ServiceError, ServiceResult};
use where_to_study_lib::schedule_share::{
    is_shareable, CourseOccurrence, SharedTimetable, MAX_SHARE_BYTES,
};

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum EntryKey {
    Course(CourseOccurrence),
    Exam(NaiveDate, String, String, String),
    Assignment(NaiveDate, String, Option<String>, String, String),
    Custom(NaiveDate, String, String, String),
    Personal(NaiveDate, String),
}

#[derive(Clone)]
pub struct CalendarEntry {
    key: EntryKey,
    pub date: NaiveDate,
    pub time: String,
    pub title: String,
    detail: String,
    slots: Option<(usize, usize)>,
}

impl CalendarEntry {
    fn kind(&self) -> &'static str {
        match self.key {
            EntryKey::Course(_) => "课程",
            EntryKey::Exam(..) => "考试",
            EntryKey::Assignment(..) => "作业截止",
            EntryKey::Custom(..) => "自定义日程",
            EntryKey::Personal(..) => "个人活动",
        }
    }

    pub fn label(&self) -> String {
        let label = format!("{} · {} · {}", self.time, self.kind(), self.title);
        if self.detail.is_empty() {
            label
        } else {
            format!("{label} · {}", self.detail)
        }
    }

    fn share_line(&self) -> String {
        if matches!(self.key, EntryKey::Personal(..)) {
            return format!("{} {} · {}", self.date, self.time, strip_links(&self.title));
        }
        format!(
            "{} {} · {} · {}",
            self.date,
            self.time,
            self.kind(),
            strip_links(&self.title)
        )
    }

    fn time_sort_key(&self) -> &str {
        if self.time == "全天" {
            ""
        } else {
            &self.time
        }
    }
}

fn clean(value: &str) -> String {
    value
        .chars()
        .filter_map(|c| {
            if matches!(
                c,
                '\u{00ad}' | '\u{061c}' | '\u{180e}' | '\u{200b}'..='\u{200f}'
                    | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{2064}'
                    | '\u{2066}'..='\u{206f}' | '\u{feff}'
            ) {
                None
            } else if c.is_control() || matches!(c, '\u{2028}' | '\u{2029}') {
                Some(' ')
            } else {
                Some(c)
            }
        })
        .collect::<String>()
        .trim()
        .to_owned()
}

fn strip_links(value: &str) -> String {
    let mut remaining = value;
    let mut result = String::new();
    while let Some(first) = remaining.chars().next() {
        let scheme_end = remaining
            .bytes()
            .take_while(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'+' | b'.' | b'-'))
            .count();
        let uri = first.is_ascii_alphabetic() && remaining[scheme_end..].starts_with("://");
        let prefix = ["www.", "mailto:", "tel:"].iter().any(|prefix| {
            remaining
                .get(..prefix.len())
                .is_some_and(|actual| actual.eq_ignore_ascii_case(prefix))
        });
        if uri || prefix {
            let end = remaining
                .find(char::is_whitespace)
                .unwrap_or(remaining.len());
            remaining = &remaining[end..];
        } else {
            result.push(first);
            remaining = &remaining[first.len_utf8()..];
        }
    }
    result.trim().to_owned()
}

fn range(start: i64, end: i64) -> String {
    format!(
        "{:02}:{:02}-{:02}:{:02}",
        start / 60,
        start % 60,
        end / 60,
        end % 60
    )
}

pub fn entries_on(app: &App, date: NaiveDate) -> Vec<CalendarEntry> {
    let mut entries = Vec::new();
    for course in app
        .courses_on(date)
        .into_iter()
        .filter(|course| is_shareable(course))
    {
        if course.id.trim().is_empty() {
            continue;
        }
        let Some((start, end)) = academic::course_minutes(course) else {
            continue;
        };
        let detail = [clean(&course.teacher), clean(&course.room)]
            .into_iter()
            .filter(|value| !value.is_empty())
            .collect::<Vec<_>>()
            .join(" · ");
        entries.push(CalendarEntry {
            key: EntryKey::Course(CourseOccurrence {
                date,
                course_id: course.id.clone(),
            }),
            date,
            time: range(start, end),
            title: clean(&course.name),
            detail,
            slots: Some((course.start_slot, course.end_slot)),
        });
    }
    if let Some(snapshot) = app
        .query_exams
        .as_ref()
        .or_else(|| app.schedule.as_ref()?.exam_schedule.as_ref())
        .filter(|snapshot| matches!(snapshot.status.as_str(), "fresh" | "stale"))
    {
        for exam in snapshot
            .items
            .iter()
            .filter(|exam| exam.date == date.to_string())
        {
            let time = academic::exam_minutes(&exam.start_time, &exam.end_time)
                .map_or_else(|| "无时间".into(), |(start, end)| range(start, end));
            entries.push(CalendarEntry {
                key: EntryKey::Exam(date, exam.id.clone(), time.clone(), exam.name.clone()),
                date,
                time,
                title: clean(&exam.name),
                detail: String::new(),
                slots: None,
            });
        }
    }
    for item in app.cloud.deadlines(date, date) {
        let Ok(deadline) = NaiveDateTime::parse_from_str(&item.deadline, "%Y-%m-%d %H:%M:%S%.f")
        else {
            continue;
        };
        entries.push(CalendarEntry {
            key: EntryKey::Assignment(
                date,
                item.id.clone(),
                item.course_id.clone(),
                item.deadline.clone(),
                item.title.clone(),
            ),
            date,
            time: deadline.format("%H:%M:%S%.f").to_string(),
            title: clean(&item.title),
            detail: String::new(),
            slots: None,
        });
    }
    if let Some(response) = &app.custom_calendar.response {
        for item in &response.items {
            let Ok(deadline) = DateTime::parse_from_rfc3339(&item.primary_deadline) else {
                continue;
            };
            let deadline = deadline.with_timezone(&now_in_app_clock().timezone());
            if deadline.date_naive() != date {
                continue;
            }
            entries.push(CalendarEntry {
                key: EntryKey::Custom(
                    date,
                    item.id.clone(),
                    item.primary_deadline.clone(),
                    item.name.clone(),
                ),
                date,
                time: deadline.format("%H:%M:%S%.f").to_string(),
                title: clean(&item.name),
                detail: String::new(),
                slots: None,
            });
        }
    }
    let date_key = date.to_string();
    entries.extend(
        app.personal_activities
            .iter()
            .filter(|entry| entry.fields.date == date_key)
            .map(|entry| CalendarEntry {
                key: EntryKey::Personal(date, entry.id.clone()),
                date,
                time: entry.fields.time_label(),
                title: clean(&entry.fields.title),
                detail: String::new(),
                slots: None,
            }),
    );
    entries.retain(|item| !item.title.is_empty());
    entries.sort_by(|a, b| {
        (a.time_sort_key(), a.kind(), &a.title, &a.key).cmp(&(
            b.time_sort_key(),
            b.kind(),
            &b.title,
            &b.key,
        ))
    });
    entries
}

#[derive(Clone)]
pub struct Selection {
    pub date: NaiveDate,
    pub cursor: usize,
    selected: BTreeMap<EntryKey, CalendarEntry>,
}

#[derive(Clone)]
pub enum Export {
    Timetable(SharedTimetable),
    Text(String),
}

impl Selection {
    pub fn new(app: &App, date: NaiveDate, slot: Option<usize>) -> Self {
        let cursor = slot
            .and_then(|slot| {
                entries_on(app, date).iter().position(|entry| {
                    entry
                        .slots
                        .is_some_and(|(first, last)| (first..=last).contains(&slot))
                })
            })
            .unwrap_or(0);
        Self {
            date,
            cursor,
            selected: BTreeMap::new(),
        }
    }

    pub fn len(&self) -> usize {
        self.selected.len()
    }
    pub fn is_selected(&self, entry: &CalendarEntry) -> bool {
        self.selected.contains_key(&entry.key)
    }

    pub fn toggle(&mut self, entry: CalendarEntry) {
        if self.selected.remove(&entry.key).is_none() {
            self.selected.insert(entry.key.clone(), entry);
        }
    }

    fn ordered(&self) -> Vec<&CalendarEntry> {
        let mut entries: Vec<_> = self.selected.values().collect();
        entries.sort_by(|a, b| {
            (a.date, a.time_sort_key(), a.kind(), &a.title, &a.key).cmp(&(
                b.date,
                b.time_sort_key(),
                b.kind(),
                &b.title,
                &b.key,
            ))
        });
        entries
    }

    pub fn preview_lines(&self) -> Vec<String> {
        self.ordered()
            .into_iter()
            .map(CalendarEntry::share_line)
            .collect()
    }

    pub fn export(&self, app: &App) -> ServiceResult<Export> {
        if self.selected.is_empty() {
            return Err(ServiceError::new("请至少勾选一项日程。"));
        }
        let courses: Option<Vec<_>> = self
            .selected
            .keys()
            .map(|key| match key {
                EntryKey::Course(occurrence) => Some(occurrence.clone()),
                _ => None,
            })
            .collect();
        if let Some(courses) = courses {
            let schedule = app
                .schedule
                .as_ref()
                .ok_or_else(|| ServiceError::new("没有本人课表。"))?;
            return SharedTimetable::from_occurrences(schedule, &courses).map(Export::Timetable);
        }
        let text = format!("所选日程（北京时间）\n{}", self.preview_lines().join("\n"));
        if text.len() > MAX_SHARE_BYTES {
            return Err(ServiceError::new("所选日程文本超过 128 KiB，请减少选择。"));
        }
        Ok(Export::Text(text))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crossterm::event::{KeyCode, KeyEvent, KeyModifiers};
    use ratatui::{backend::TestBackend, Terminal};
    use where_to_study_lib::academic::{ExamArrangement, ExamSchedule};
    use where_to_study_lib::models::{
        AssignmentDeadlineItem, Course, DeadlineCalendarResponse, DeadlineItem, ScheduleResponse,
    };
    use where_to_study_lib::shared_timetables::SharedSchedule;

    pub(crate) fn fixture() -> App {
        let row = |id: &str, name: &str, slot| Course {
            id: id.into(),
            name: name.into(),
            teacher: "私人教师".into(),
            room: "私人教室".into(),
            weekday: 1,
            start_slot: slot,
            end_slot: slot,
            week_numbers: vec![1, 2, 3],
            ..Default::default()
        };
        let mut app = App::new(false);
        app.schedule = Some(ScheduleResponse {
            term_start_date: "2026-09-07".into(),
            courses: vec![
                row("private-course-id", "数学", 0),
                row("unselected-id", "未选课程", 2),
            ],
            ..Default::default()
        });
        app.query_exams = Some(ExamSchedule {
            status: "fresh".into(),
            items: vec![ExamArrangement {
                id: "private-exam-id".into(),
                name: "合成考试".into(),
                date: "2026-09-07".into(),
                start_time: "10:15".into(),
                end_time: "12:00".into(),
                room: "私人考场".into(),
                seat: "私人座号".into(),
                time_text: "私人考试原文".into(),
            }],
            ..Default::default()
        });
        app.cloud.catalogue = Some(crate::cloud_sync::sample_catalogue(vec![
            AssignmentDeadlineItem {
                id: "private-assignment-id".into(),
                course_id: Some("private-assignment-course-id".into()),
                title: "合成作业".into(),
                course_name: Some("私人作业课程".into()),
                deadline: "2026-09-07 18:13:04".into(),
                status: Some("未提交".into()),
            },
        ]));
        app.custom_calendar.response = Some(DeadlineCalendarResponse {
            start_date: "2026-09-01".into(),
            end_date: "2026-09-30".into(),
            fetched_at: String::new(),
            source: "private-source".into(),
            used_backup: false,
            items: vec![DeadlineItem {
                id: "private-custom-id".into(),
                name: "合成自定义".into(),
                event_type: "custom".into(),
                source_type: "custom".into(),
                primary_deadline: "2026-09-06T17:30:00Z".into(),
                organizer: Some("私人组织".into()),
                official_url: Some("https://private.example".into()),
                source_name: None,
                source_url: Some("https://private.example/feed".into()),
            }],
        });
        app.shared_timetables.push(SharedSchedule {
            name: "隐私好友".into(),
            enabled: true,
            timetable: SharedTimetable::decode(include_str!(
                "../../contracts/v1/fixtures/schedule-share-v1.txt"
            ))
            .unwrap(),
        });
        app
    }

    #[test]
    fn mixed_selection_is_readable_and_whitelists_only_selected_public_fields() {
        let app = fixture();
        let date = NaiveDate::from_ymd_opt(2026, 9, 7).unwrap();
        let entries = entries_on(&app, date);
        assert_eq!(entries.len(), 5);
        let mut selection = Selection::new(&app, date, None);
        for entry in entries
            .into_iter()
            .filter(|entry| entry.title != "未选课程")
        {
            selection.toggle(entry);
        }
        let Export::Text(text) = selection.export(&app).unwrap() else {
            panic!("mixed selections use text")
        };
        for expected in [
            "2026-09-07 08:00-08:45 · 课程 · 数学",
            "2026-09-07 10:15-12:00 · 考试 · 合成考试",
            "2026-09-07 18:13:04 · 作业截止 · 合成作业",
            "2026-09-07 01:30:00 · 自定义日程 · 合成自定义",
        ] {
            assert!(text.contains(expected), "{text}");
        }
        for forbidden in [
            "私人",
            "private",
            "未提交",
            "未选课程",
            "隐私好友",
            "https://",
            "WTS1:",
        ] {
            assert!(!text.contains(forbidden), "{text}");
        }
        assert_eq!(text.lines().count(), 5);
    }

    #[test]
    fn personal_activities_share_only_date_time_and_name_in_a_mixed_selection() {
        use where_to_study_lib::personal_activities::{ActivityFields, PersonalActivity};

        let mut app = fixture();
        let date = NaiveDate::from_ymd_opt(2026, 9, 7).unwrap();
        app.personal_activities.push(PersonalActivity {
            id: "personal-private-id".into(),
            fields: ActivityFields {
                title: "公开活动名".into(),
                date: date.to_string(),
                start: Some("15:30".into()),
                end: Some("16:30".into()),
                location: Some("私人活动地点".into()),
                notes: Some("私人活动备注".into()),
            },
        });
        let mut selection = Selection::new(&app, date, None);
        for entry in entries_on(&app, date)
            .into_iter()
            .filter(|entry| matches!(&entry.key, EntryKey::Personal(..)) || entry.title == "数学")
        {
            selection.toggle(entry);
        }
        let Export::Text(text) = selection.export(&app).unwrap() else {
            panic!("a personal activity must produce readable text")
        };
        assert_eq!(
            text.lines().collect::<Vec<_>>(),
            [
                "所选日程（北京时间）",
                "2026-09-07 08:00-08:45 · 课程 · 数学",
                "2026-09-07 15:30–16:30 · 公开活动名",
            ]
        );
        assert!(entries_on(&app, date.succ_opt().unwrap())
            .into_iter()
            .all(|entry| !matches!(entry.key, EntryKey::Personal(..))));
    }

    #[test]
    fn readable_share_removes_links_inside_titles_and_nonprinting_controls() {
        let mut app = fixture();
        let exam = &mut app.query_exams.as_mut().unwrap().items[0];
        exam.name = "合成考试\u{061c}\u{202e}请见https://private.example/doc MAILTO:private@example.org tel:+861234 WWW.example.org fTp://example.org \u{200b}ht\u{200e}tps://private.example/hidden\n截止\u{001b}".into();
        let date = NaiveDate::from_ymd_opt(2026, 9, 7).unwrap();
        let entry = entries_on(&app, date)
            .into_iter()
            .find(|entry| entry.kind() == "考试")
            .unwrap();
        let mut selection = Selection::new(&app, date, None);
        selection.toggle(entry);
        let Export::Text(text) = selection.export(&app).unwrap() else {
            panic!("exams use readable text")
        };
        assert!(text.contains("合成考试请见") && text.contains("截止"));
        for removed in [
            "https://", "MAILTO:", "tel:", "WWW.", "fTp://", "private", "\u{061c}", "\u{202e}",
            "\u{200b}", "\u{200e}", "\u{001b}",
        ] {
            assert!(!text.contains(removed), "{text:?}");
        }
        assert_eq!(text.lines().count(), 2);
    }

    #[test]
    fn same_course_selected_on_two_days_exports_only_the_two_weeks() {
        let app = fixture();
        let date = NaiveDate::from_ymd_opt(2026, 9, 7).unwrap();
        let mut selection = Selection::new(&app, date, Some(0));
        assert_eq!(entries_on(&app, date)[selection.cursor].title, "数学");
        for date in [date, date + chrono::Duration::weeks(2)] {
            selection.toggle(
                entries_on(&app, date)
                    .into_iter()
                    .find(|entry| entry.title == "数学")
                    .unwrap(),
            );
        }
        let Export::Timetable(timetable) = selection.export(&app).unwrap() else {
            panic!("course-only selections use WTS1")
        };
        assert_eq!(timetable.courses().len(), 1);
        assert_eq!(timetable.courses()[0].weeks(), [1, 3]);
        assert_eq!(selection.len(), 2);
    }

    #[test]
    fn repeated_custom_identifier_with_distinct_times_selects_the_exact_entry() {
        let mut app = fixture();
        let response = app.custom_calendar.response.as_mut().unwrap();
        let mut other = response.items[0].clone();
        other.primary_deadline = "2026-09-07T23:30:00+08:00".into();
        other.name = "另一个同ID日程".into();
        response.items.push(other);
        let date = NaiveDate::from_ymd_opt(2026, 9, 7).unwrap();
        let mut selection = Selection::new(&app, date, None);
        let entries = entries_on(&app, date);
        let chosen = entries
            .iter()
            .find(|entry| entry.title == "另一个同ID日程")
            .unwrap();
        let earlier = entries
            .iter()
            .find(|entry| entry.title == "合成自定义")
            .unwrap();
        selection.toggle(chosen.clone());
        assert!(!selection.is_selected(earlier));
        let Export::Text(text) = selection.export(&app).unwrap() else {
            panic!()
        };
        assert!(text.contains("23:30:00 · 自定义日程 · 另一个同ID日程"));
        assert!(!text.contains("合成自定义"));
    }

    #[test]
    fn keyboard_selection_previews_and_saves_mixed_text_and_dated_wts1() {
        let mut app = fixture();
        let date = NaiveDate::from_ymd_opt(2026, 9, 7).unwrap();
        let key = |code| KeyEvent::new(code, KeyModifiers::NONE);
        let render = |panel: &mut crate::sharing::SharingPanel, app: &App| {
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
        let directory = crate::color_theme::tests::TestDirectory::new();
        let mut panel = crate::sharing::SharingPanel::choose_calendar(&app, date, Some(0));
        panel.key(key(KeyCode::Char(' ')), &mut app); // mathematics, focused from the grid
        panel.key(key(KeyCode::Down), &mut app);
        panel.key(key(KeyCode::Down), &mut app);
        panel.key(key(KeyCode::Char(' ')), &mut app); // exam, skipping other lesson
        panel.key(key(KeyCode::Down), &mut app);
        panel.key(key(KeyCode::Char(' ')), &mut app); // assignment
        for _ in 0..4 {
            panel.key(key(KeyCode::Up), &mut app);
        }
        panel.key(key(KeyCode::Char(' ')), &mut app); // custom event
        panel.key(key(KeyCode::Enter), &mut app);
        let preview = render(&mut panel, &app);
        assert!(
            preview.contains("分享预览")
                && preview.contains("合成考试")
                && preview.contains("合成作业")
                && preview.contains("合成自定义")
        );
        assert!(
            !preview.contains("私人座号")
                && !preview.contains("未提交")
                && !preview.contains("未选课程")
        );
        panel.key(key(KeyCode::Esc), &mut app);
        assert!(render(&mut panel, &app).contains("已选4项"));
        panel.key(key(KeyCode::Enter), &mut app);
        render(&mut panel, &app);
        panel.key(key(KeyCode::Enter), &mut app);
        let mixed_path = directory.0.join("mixed.txt");
        panel.paste(mixed_path.to_str().unwrap());
        panel.key(key(KeyCode::Enter), &mut app);
        let mixed = std::fs::read_to_string(&mixed_path).unwrap();
        assert_eq!(mixed.lines().count(), 5);
        assert!(
            mixed.contains("合成考试")
                && mixed.contains("合成作业")
                && mixed.contains("合成自定义")
        );
        assert!(!mixed.contains("私人") && !mixed.starts_with("WTS1:"));

        let mut panel = crate::sharing::SharingPanel::choose_calendar(&app, date, Some(0));
        panel.key(key(KeyCode::Char(' ')), &mut app);
        panel.key(key(KeyCode::PageDown), &mut app);
        panel.key(key(KeyCode::PageDown), &mut app);
        panel.key(key(KeyCode::Char(' ')), &mut app);
        panel.key(key(KeyCode::Enter), &mut app);
        let preview = render(&mut panel, &app);
        assert!(preview.contains("2026-09-07") && preview.contains("2026-09-21"));
        panel.key(key(KeyCode::Enter), &mut app);
        let course_path = directory.0.join("courses.txt");
        panel.paste(course_path.to_str().unwrap());
        panel.key(key(KeyCode::Enter), &mut app);
        let timetable = SharedTimetable::read(std::fs::File::open(course_path).unwrap()).unwrap();
        assert_eq!(timetable.courses().len(), 1);
        assert_eq!(timetable.courses()[0].weeks(), [1, 3]);
    }
}
