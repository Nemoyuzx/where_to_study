use crate::{academic::minutes, config::SLOT_TIMES, models::Course};

pub fn course_period_end_lines(course: &Course) -> Vec<String> {
    match course.event_kind.as_deref() {
        None | Some("" | "course") => period_end_lines(course.start_slot, course.end_slot),
        _ => Vec::new(),
    }
}

pub fn period_end_lines(first: usize, last: usize) -> Vec<String> {
    let Some(periods) = SLOT_TIMES
        .get(first..=last)
        .filter(|periods| !periods.is_empty())
    else {
        return Vec::new();
    };

    let mut lines = Vec::with_capacity(periods.len() + 1);
    lines.push("每节下课时间".into());
    for (offset, (_, end)) in periods.iter().enumerate() {
        let mut line = format!("第{}节 {end}", first + offset + 1);
        let gap = periods
            .get(offset + 1)
            .and_then(|(next_start, _)| Some(minutes(next_start)? - minutes(end)?))
            .filter(|gap| *gap > 0);
        if let Some(gap) = gap {
            line.push_str(&format!(" · 课间 {gap} 分钟"));
        }
        lines.push(line);
    }
    lines
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn period_ends_follow_the_timetable_across_breaks_and_to_the_last_period() {
        let mut course = Course {
            start_slot: 0,
            end_slot: 3,
            time_range: "09:00-09:45".into(),
            ..Default::default()
        };
        assert_eq!(
            course_period_end_lines(&course),
            [
                "每节下课时间",
                "第1节 08:45 · 课间 5 分钟",
                "第2节 09:35 · 课间 15 分钟",
                "第3节 10:35 · 课间 5 分钟",
                "第4节 11:25",
            ]
        );
        course.start_slot = 4;
        course.end_slot = 6;
        assert_eq!(
            course_period_end_lines(&course),
            [
                "每节下课时间",
                "第5节 12:15 · 课间 45 分钟",
                "第6节 13:45 · 课间 5 分钟",
                "第7节 14:35",
            ]
        );
        course.start_slot = 13;
        course.end_slot = 13;
        assert_eq!(
            course_period_end_lines(&course),
            ["每节下课时间", "第14节 20:55"]
        );
    }

    #[test]
    fn reversed_out_of_bounds_and_non_lesson_entries_have_no_lines() {
        let mut course = Course::default();
        for (start, end) in [(2, 1), (4, 1), (12, 14), (0, usize::MAX)] {
            course.start_slot = start;
            course.end_slot = end;
            assert!(course_period_end_lines(&course).is_empty());
        }
        course.start_slot = 0;
        course.end_slot = 1;
        for kind in ["exam", "activity", "shared-course"] {
            course.event_kind = Some(kind.into());
            assert!(course_period_end_lines(&course).is_empty());
        }
    }

    #[test]
    fn missing_empty_and_explicit_course_kinds_use_the_same_periods() {
        for kind in [None, Some(""), Some("course")] {
            let course = Course {
                event_kind: kind.map(str::to_owned),
                start_slot: 0,
                end_slot: 1,
                ..Default::default()
            };
            assert_eq!(
                course_period_end_lines(&course),
                ["每节下课时间", "第1节 08:45 · 课间 5 分钟", "第2节 09:35"]
            );
        }
    }
}
