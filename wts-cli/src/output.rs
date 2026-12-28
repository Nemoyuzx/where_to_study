use chrono::{Datelike, Duration, NaiveDate};
use where_to_study_lib::academic::{self, GradeReport};
use where_to_study_lib::error::ServiceResult;
use where_to_study_lib::models::{ClassroomsResponse, Course, HolidaysResponse, ScheduleResponse};
use where_to_study_lib::public_queries::{TodayShuttlePresentation, TodayShuttleRoute};
use where_to_study_lib::terminal_schedule::course_period_end_lines;

const WEEKDAY_LABELS: [&str; 7] = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];

fn occurs_in_display_term(course: &Course, date: NaiveDate, start: NaiveDate) -> bool {
    academic::occurs_on(course, date, start)
        && (academic::is_exam(course)
            || (0..crate::commands::TERM_VALIDITY_WEEKS * 7).contains(&(date - start).num_days()))
}

pub fn day_courses(schedule: &ScheduleResponse, date: NaiveDate) -> Vec<&Course> {
    let Ok(start) = NaiveDate::parse_from_str(&schedule.term_start_date, "%Y-%m-%d") else {
        return vec![];
    };
    let mut courses: Vec<&Course> = schedule
        .courses
        .iter()
        .filter(|course| occurs_in_display_term(course, date, start))
        .collect();
    sort_day_courses(&mut courses);
    courses
}

pub(crate) fn week_courses(
    schedule: &ScheduleResponse,
    monday: NaiveDate,
) -> [(NaiveDate, Vec<&Course>); 7] {
    let mut days =
        std::array::from_fn(|offset| (monday + Duration::days(offset as i64), Vec::new()));
    let Ok(term_start) = NaiveDate::parse_from_str(&schedule.term_start_date, "%Y-%m-%d") else {
        return days;
    };
    let first_weekday = i64::from(monday.weekday().number_from_monday());
    for course in &schedule.courses {
        if academic::is_exam(course) {
            // Exams use their exact date, independent of the stored recurring weekday.
            if let Some((_, courses)) = days
                .iter_mut()
                .find(|(day, _)| academic::occurs_on(course, *day, term_start))
            {
                courses.push(course);
            }
        } else if (1..=7).contains(&course.weekday) {
            let offset = (course.weekday - first_weekday).rem_euclid(7) as usize;
            let (day, courses) = &mut days[offset];
            if occurs_in_display_term(course, *day, term_start) {
                courses.push(course);
            }
        }
    }
    for (_, courses) in &mut days {
        sort_day_courses(courses);
    }
    days
}

fn sort_day_courses(courses: &mut [&Course]) {
    courses.sort_by_cached_key(|&course| (academic::course_minutes(course), course.name.as_str()));
}

pub fn course_time(course: &Course) -> String {
    match academic::course_minutes(course) {
        Some((start, end)) => format!(
            "{:02}:{:02}-{:02}:{:02}",
            start / 60,
            start % 60,
            end / 60,
            end % 60
        ),
        None if academic::is_exam(course) => "无时间".into(),
        None => "全天 · 时间待定".into(),
    }
}

fn schedule_course_text(course: &Course, indent: &str, include_teacher: bool) -> String {
    let kind = if academic::is_exam(course) {
        "考试 · "
    } else {
        ""
    };
    let room = if course.room.is_empty() {
        "地点未标注"
    } else {
        &course.room
    };
    let mut text = format!(
        "{indent}{kind}{}  {}  {room}",
        course.name,
        course_time(course)
    );
    if include_teacher {
        text.push_str("  ");
        text.push_str(&course.teacher);
    }
    for line in course_period_end_lines(course) {
        text.push('\n');
        text.push_str(indent);
        text.push_str("  ");
        text.push_str(&line);
    }
    text
}

pub fn exam_status(schedule: &ScheduleResponse) -> String {
    match &schedule.exam_schedule {
        None => "尚未获取考试安排。".into(),
        Some(exams) => {
            let state = match exams.status.as_str() {
                "failed" => "考试安排获取失败",
                "stale" => "考试安排为旧缓存",
                _ if exams.items.is_empty() => "暂无考试安排",
                _ => "考试安排已同步",
            };
            let message = if matches!(exams.status.as_str(), "failed" | "stale") {
                &exams.message
            } else {
                ""
            };
            format!("{state}。{message}")
        }
    }
}

pub fn exam_arrangement_time(exam: &academic::ExamArrangement) -> String {
    let timed = academic::exam_minutes(&exam.start_time, &exam.end_time).is_some();
    let note = academic::exam_arrangement_note(exam);
    let mut time = if timed {
        format!("{}-{}", exam.start_time, exam.end_time)
    } else {
        "无时间".into()
    };
    if !note.is_empty() {
        time.push_str(" · ");
        time.push_str(note);
    }
    let date = if exam.date.is_empty() && timed {
        "日期待定"
    } else {
        &exam.date
    };
    if date.is_empty() {
        time
    } else {
        format!("{date}  {time}")
    }
}

pub fn grade_report_text(report: &GradeReport) -> String {
    let term = if report.term_id.is_empty() {
        "全部学期"
    } else {
        &report.term_id
    };
    let records = match report.record_type.as_str() {
        "1" => "最好成绩",
        "0" => "首次成绩",
        _ => "全部记录",
    };
    let mut lines = vec![format!(
        "{term} · {records} · {} 条成绩",
        report.items.len()
    )];
    if !report.average_grade_point.is_empty() {
        lines.push(format!("平均学分绩点：{}", report.average_grade_point));
    }
    if report.items.is_empty() {
        lines.push("暂无已公布成绩；可使用 --all-terms 查看全部学期。".into());
    }
    for item in &report.items {
        lines.push(format!(
            "{}  成绩：{}  学分：{}  {}",
            item.name,
            if item.score.is_empty() {
                "未公布"
            } else {
                &item.score
            },
            if item.credits.is_empty() {
                "未公布"
            } else {
                &item.credits
            },
            item.semester_name
        ));
        let details = [
            &item.course_code,
            &item.course_attribute,
            &item.course_nature,
            &item.exam_nature,
            &item.grade_status,
        ]
        .into_iter()
        .filter(|value| !value.is_empty())
        .cloned()
        .collect::<Vec<_>>();
        if !details.is_empty() {
            lines.push(format!("  {}", details.join(" · ")));
        }
    }
    lines.join("\n")
}

pub fn print_schedule_day(
    schedule: &ScheduleResponse,
    date: NaiveDate,
    week: i64,
) -> ServiceResult<()> {
    let weekday = WEEKDAY_LABELS[date.weekday().num_days_from_monday() as usize];
    let courses = day_courses(schedule, date);
    println!(
        "{} {} · 公历第 {} 周 · {} · {} 项安排",
        date.format("%Y-%m-%d"),
        weekday,
        date.iso_week().week(),
        if week > 0 {
            format!("教学第 {week} 周")
        } else {
            "教学周范围外".into()
        },
        courses.len()
    );
    println!(
        "学期 {}（第一周周一 {}）",
        schedule.term_id, schedule.term_start_date
    );
    println!("{}", exam_status(schedule));
    if courses.is_empty() {
        println!("今天没有课程。");
        return Ok(());
    }
    for course in &courses {
        println!("{}", schedule_course_text(course, "  ", true));
    }
    Ok(())
}

pub fn print_schedule_week(
    schedule: &ScheduleResponse,
    date: NaiveDate,
    week: i64,
) -> ServiceResult<()> {
    let monday = date
        .checked_sub_days(chrono::Days::new(
            date.weekday().num_days_from_monday() as u64
        ))
        .unwrap_or(date);
    println!(
        "公历第 {} 周 · {}（{} 起）",
        monday.iso_week().week(),
        if week > 0 {
            format!("教学第 {week} 周")
        } else {
            "教学周范围外".into()
        },
        monday.format("%Y-%m-%d")
    );
    println!("{}", exam_status(schedule));
    for (offset, (day, courses)) in week_courses(schedule, monday).into_iter().enumerate() {
        let weekday = WEEKDAY_LABELS[offset];
        if courses.is_empty() {
            println!("  {} {}：无课", day.format("%m-%d"), weekday);
            continue;
        }
        println!("  {} {}：", day.format("%m-%d"), weekday);
        for course in &courses {
            println!("{}", schedule_course_text(course, "    ", false));
        }
    }
    Ok(())
}

pub fn print_classrooms(
    campus: &ClassroomsResponse,
    rooms: &[&where_to_study_lib::models::ClassroomStatus],
    slot_filter: Option<&[usize]>,
    first_slot: usize,
) -> ServiceResult<()> {
    println!(
        "{} · {} · {} · 数据源 {}",
        campus.campus_name, campus.target_date, campus.fetched_at, campus.provider
    );
    let filter_note = match slot_filter {
        Some([]) => "（所选节次均已结束）".into(),
        Some(slots) => format!(
            "（筛选节次：{}）",
            slots
                .iter()
                .map(|slot| (slot + 1).to_string())
                .collect::<Vec<_>>()
                .join(",")
        ),
        None => String::new(),
    };
    println!("匹配教室 {} 间{filter_note}", rooms.len());
    if rooms.is_empty() {
        return Ok(());
    }
    let mut current_building = String::new();
    for room in rooms {
        if room.building != current_building {
            current_building = room.building.clone();
            println!("  [{}]", current_building);
        }
        let size = room
            .size
            .map(|s| format!("{s}座"))
            .unwrap_or_else(|| "座位未知".to_string());
        let slots = room
            .available_slots
            .iter()
            .filter(|&&slot| slot >= first_slot)
            .map(|slot| (slot + 1).to_string())
            .collect::<Vec<_>>()
            .join(",");
        println!(
            "    {}-{}  {size}  空闲节次: {slots}",
            room.building, room.room
        );
    }
    Ok(())
}

pub fn print_holidays(response: &HolidaysResponse, cached: bool) -> ServiceResult<()> {
    if response.items.is_empty() {
        println!(
            "{} 年节假日数据暂不可用，可能尚未发布，请稍后重试。",
            response.year
        );
        return Ok(());
    }
    println!(
        "{} 年节假日（{}，来源 {}）",
        response.year, response.fetched_at, response.source
    );
    if cached {
        println!("线上更新暂不可用，显示最近一次成功获取的本地缓存。");
    }
    let mut holiday_dates: Vec<&where_to_study_lib::models::HolidayItem> = response
        .items
        .iter()
        .filter(|item| item.kind == "holiday")
        .collect();
    holiday_dates.sort_by(|a, b| a.date.cmp(&b.date));
    let mut workdays: Vec<&where_to_study_lib::models::HolidayItem> = response
        .items
        .iter()
        .filter(|item| item.kind == "workday")
        .collect();
    workdays.sort_by(|a, b| a.date.cmp(&b.date));
    println!("放假：");
    for item in &holiday_dates {
        println!("  {} {}", item.date, item.name);
    }
    println!("调休上班：");
    if workdays.is_empty() {
        println!("  （无）");
    }
    for item in &workdays {
        println!("  {} {}", item.date, item.name);
    }
    Ok(())
}

fn print_shuttle_route(route: &TodayShuttleRoute, reference_only: bool) {
    println!("  {} → {} · {}", route.from, route.to, route.period_label);
    if route.departures.is_empty() {
        println!(
            "    {}",
            if reference_only {
                "周表未列出该日班次"
            } else {
                "今日无发车安排"
            }
        );
        return;
    }
    for departure in &route.departures {
        let marker = if reference_only {
            "时刻参考"
        } else if departure.next {
            "下一班"
        } else if departure.departed {
            "已发车"
        } else {
            "待发车"
        };
        println!(
            "    {}  {}×{}  {marker}",
            departure.time, departure.vehicle, departure.count
        );
    }
}

pub fn print_shuttle(
    response: &where_to_study_lib::models::ShuttleBusResponse,
    today: &TodayShuttlePresentation,
    reference_only: bool,
) -> ServiceResult<()> {
    println!("{} · {}", today.date, today.status);
    if let Some(next) = &today.next_departure {
        println!("{next}");
    }
    if today.stale {
        println!("提示：服务当前返回缓存数据，请以学校通知为准。");
    }
    if let Some(title) = &today.notice_title {
        println!("生效通知：{title}");
    }
    for route in &today.routes {
        print_shuttle_route(route, reference_only);
    }
    if !today.stops.is_empty() {
        println!("发车地点：");
        for stop in &today.stops {
            println!("  {}：{}", stop.campus, stop.location);
        }
    }
    println!(
        "第三方来源：{} · 生成于 {}\n{}",
        response.source.name, response.generated_at, response.source.page_url
    );
    Ok(())
}

pub fn print_important_events(
    items: &[where_to_study_lib::models::ImportantEventItem],
    favorites: &[where_to_study_lib::models::ImportantEventItem],
    source: &str,
    fetched_at: Option<&str>,
) -> ServiceResult<()> {
    let favorite_keys: std::collections::HashSet<String> = favorites
        .iter()
        .map(where_to_study_lib::public_queries::favorite_key)
        .collect();
    println!(
        "重要事件 {} 项 · 默认按 DDL 升序{}",
        items.len(),
        fetched_at
            .map(|value| format!(" · 数据时间 {value}"))
            .unwrap_or_default()
    );
    for item in items {
        let key = where_to_study_lib::public_queries::favorite_key(item);
        let favorite = if favorite_keys.contains(&key) {
            "★"
        } else {
            "☆"
        };
        let source_label = if item.source_type == "school_notice" {
            "校内"
        } else {
            "公开"
        };
        println!(
            "{favorite} {}  [{} · {}] {}",
            item.primary_deadline, source_label, item.event_type, item.name
        );
        if !item.categories.is_empty() {
            println!("    分类：{}", item.categories.join(" / "));
        }
        println!("    favorite_key: {key}");
    }
    if items.is_empty() {
        println!("没有符合条件的事件。");
    }
    println!("第三方来源：{source}\n显示数据仅供参考，请以实际情况为准。");
    Ok(())
}

#[cfg(test)]
mod academic_tests {
    use super::*;
    use where_to_study_lib::academic::GradeItem;

    #[test]
    fn day_and_week_text_show_lesson_period_ends_and_actual_breaks() {
        let mut course = Course {
            name: "数学".into(),
            room: "教1".into(),
            teacher: "张老师".into(),
            start_slot: 0,
            end_slot: 1,
            ..Default::default()
        };
        assert_eq!(
            schedule_course_text(&course, "  ", true),
            "  数学  08:00-09:35  教1  张老师\n    每节下课时间\n    第1节 08:45 · 课间 5 分钟\n    第2节 09:35"
        );
        assert_eq!(
            schedule_course_text(&course, "    ", false),
            "    数学  08:00-09:35  教1\n      每节下课时间\n      第1节 08:45 · 课间 5 分钟\n      第2节 09:35"
        );
        course.end_slot = 0;
        assert_eq!(
            schedule_course_text(&course, "  ", true),
            "  数学  08:00-08:45  教1  张老师\n    每节下课时间\n    第1节 08:45"
        );
        course.end_slot = 1;
        course.event_kind = Some("exam".into());
        course.start_time = Some("08:20".into());
        course.end_time = Some("10:10".into());
        assert_eq!(
            schedule_course_text(&course, "  ", true),
            "  考试 · 数学  08:20-10:10  教1  张老师"
        );
    }

    #[test]
    fn week_courses_matches_daily_views_for_dates_exams_and_ordering() {
        let lesson = |id: &str, weekday: i64, week: i64, start_slot: usize| Course {
            id: id.into(),
            name: id.into(),
            weekday,
            week_numbers: vec![week],
            start_slot,
            end_slot: start_slot,
            ..Default::default()
        };
        let schedule = ScheduleResponse {
            term_start_date: "2026-09-01".into(),
            courses: vec![
                lesson("late", 2, 1, 6),
                lesson("before-term", 1, 1, 0),
                lesson("early", 2, 1, 0),
                lesson("next-tuesday", 2, 2, 0),
                lesson("invalid-weekday", i64::MIN, 1, 0),
                Course {
                    event_kind: Some("exam".into()),
                    event_date: Some("2026-08-31".into()),
                    ..lesson("monday-exam", 5, 1, 0)
                },
            ],
            ..Default::default()
        };
        let monday = NaiveDate::from_ymd_opt(2026, 8, 31).unwrap();
        let week = week_courses(&schedule, monday);
        let ids = |courses: &[&Course]| -> Vec<String> {
            courses.iter().map(|course| course.id.clone()).collect()
        };
        assert_eq!(ids(&week[0].1), ["monday-exam"]);
        assert_eq!(ids(&week[1].1), ["early", "late"]);
        for (date, courses) in week {
            assert_eq!(ids(&courses), ids(&day_courses(&schedule, date)));
        }
    }

    #[test]
    fn date_views_exclude_recurring_lessons_beyond_the_term_but_keep_exams() {
        let start = NaiveDate::from_ymd_opt(2026, 3, 2).unwrap();
        let date = start + Duration::weeks(26);
        let schedule = ScheduleResponse {
            term_start_date: start.to_string(),
            courses: vec![
                Course {
                    id: "outside-lesson".into(),
                    weekday: 1,
                    week_numbers: vec![27],
                    ..Default::default()
                },
                Course {
                    id: "dated-exam".into(),
                    event_kind: Some("exam".into()),
                    event_date: Some(date.to_string()),
                    ..Default::default()
                },
            ],
            ..Default::default()
        };
        assert_eq!(
            day_courses(&schedule, date)
                .iter()
                .map(|course| course.id.as_str())
                .collect::<Vec<_>>(),
            ["dated-exam"]
        );
        assert_eq!(
            week_courses(&schedule, date)[0]
                .1
                .iter()
                .map(|course| course.id.as_str())
                .collect::<Vec<_>>(),
            ["dated-exam"]
        );
    }

    #[test]
    fn grade_output_preserves_zero_qualitative_missing_and_school_gpa() {
        let mut report = GradeReport {
            items: vec![
                GradeItem {
                    name: "合成零分".into(),
                    score: "0".into(),
                    credits: "0".into(),
                    semester_name: "合成学期".into(),
                    ..Default::default()
                },
                GradeItem {
                    name: "合成文字".into(),
                    score: "优秀".into(),
                    ..Default::default()
                },
                GradeItem {
                    name: "合成未公布".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        };
        let text = grade_report_text(&report);
        assert!(text.contains("成绩：0  学分：0"));
        assert!(text.contains("成绩：优秀"));
        assert!(text.contains("成绩：未公布"));
        assert!(text.contains("合成学期"));
        assert!(!text.contains("平均学分绩点"));
        report.average_grade_point = "0".into();
        assert!(grade_report_text(&report).contains("平均学分绩点：0"));
    }
}
