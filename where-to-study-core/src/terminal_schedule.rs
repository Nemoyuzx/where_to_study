use crate::{config::SLOT_TIMES, models::Course};

pub fn course_period_ends_label(course: &Course) -> Option<String> {
    match course.event_kind.as_deref() {
        None | Some("" | "course") => period_ends_label(course.start_slot, course.end_slot),
        _ => None,
    }
}

pub fn period_ends_label(first: usize, last: usize) -> Option<String> {
    if first >= last {
        return None;
    }
    let periods = SLOT_TIMES.get(first..=last)?;
    let ends = periods
        .iter()
        .enumerate()
        .map(|(offset, (_, end))| format!("第{}节 {end}", first + offset + 1))
        .collect::<Vec<_>>()
        .join(" · ");
    Some(format!("每节下课时间 · {ends}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn period_ends_follow_the_timetable_across_breaks_and_to_the_last_period() {
        let mut course = Course {
            start_slot: 4,
            end_slot: 6,
            time_range: "09:00-09:45".into(),
            ..Default::default()
        };
        assert_eq!(
            course_period_ends_label(&course).as_deref(),
            Some("每节下课时间 · 第5节 12:15 · 第6节 13:45 · 第7节 14:35")
        );
        course.start_slot = 12;
        course.end_slot = 13;
        assert_eq!(
            course_period_ends_label(&course).as_deref(),
            Some("每节下课时间 · 第13节 20:05 · 第14节 20:55")
        );
    }

    #[test]
    fn single_reversed_out_of_bounds_and_non_lesson_entries_have_no_label() {
        let mut course = Course::default();
        for (start, end) in [(0, 0), (2, 1), (12, 14), (0, usize::MAX)] {
            course.start_slot = start;
            course.end_slot = end;
            assert!(course_period_ends_label(&course).is_none());
        }
        course.start_slot = 0;
        course.end_slot = 1;
        for kind in ["exam", "activity", "shared-course"] {
            course.event_kind = Some(kind.into());
            assert!(course_period_ends_label(&course).is_none());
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
                course_period_ends_label(&course).as_deref(),
                Some("每节下课时间 · 第1节 08:45 · 第2节 09:35")
            );
        }
    }
}
