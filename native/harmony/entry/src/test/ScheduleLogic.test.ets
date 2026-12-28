// 与 iOS 端 ScheduleLogicTests 的核心断言对齐。
import { describe, it, expect } from '@ohos/hypium';
import { Course, ClassroomDefaults, SlotMetadata } from '../main/ets/common/Models';
import { CoursePeriodEnd, ScheduleLogic } from '../main/ets/common/ScheduleLogic';
import { StrictDates, DateParts } from '../main/ets/common/StrictDates';
import { CourseBreakAxisLayout, CourseBreakAxisMarker } from '../main/ets/view/calendar/CourseBreakAxisLayout';

function course(weekday: number, startSlot: number, endSlot: number, weeks: number[]): Course {
  return new Course('c', '测试课程', '测试教师', '主楼-101', '1-18', weeks, [],
    weekday, startSlot, endSlot, '1-2节', '08:00-09:35');
}

export default function scheduleLogicTest() {
  describe('ScheduleLogicTest', () => {
    it('week_number_uses_term_start_date', 0, () => {
      const start: DateParts = new DateParts(2026, 3, 2);
      expect(ScheduleLogic.weekNumber(StrictDates.addDays(start, 14), start)).assertEqual(3);
      expect(ScheduleLogic.weekNumber(StrictDates.addDays(start, -1), start)).assertEqual(0);
      expect(ScheduleLogic.weekNumber(start, start)).assertEqual(1);
    });

    it('busy_slots_include_every_slot_covered_by_courses', 0, () => {
      const start: DateParts = new DateParts(2026, 3, 2);
      const result: Set<number> = ScheduleLogic.busySlots(
        start, start, [course(1, 2, 4, [1])]);
      expect(result.size).assertEqual(3);
      expect(result.has(2)).assertTrue();
      expect(result.has(3)).assertTrue();
      expect(result.has(4)).assertTrue();
    });

    it('courses_on_filters_by_weekday_and_week', 0, () => {
      const start: DateParts = new DateParts(2026, 3, 2);
      const monday: Course[] = ScheduleLogic.coursesOn(
        start, start, [course(1, 0, 1, [1]), course(2, 0, 1, [1])]);
      expect(monday.length).assertEqual(1);
    });

    it('classroom_defaults_expose_every_original_building', 0, () => {
      expect(ClassroomDefaults.buildings('01').join(',')).assertEqual('教1,教2,教3,教4,主楼');
      expect(ClassroomDefaults.buildings('04').join(','))
        .assertEqual('综合教学楼N,综合教学楼S,教学实验综合楼N,教学实验综合楼S,智慧教学楼');
      expect(ClassroomDefaults.buildings('unknown').length).assertEqual(0);
    });

    it('slot_metadata_keeps_fourteen_periods', 0, () => {
      expect(SlotMetadata.defaults.length).assertEqual(14);
      expect(SlotMetadata.defaults[0].start).assertEqual('08:00');
      expect(SlotMetadata.defaults[13].end).assertEqual('20:55');
    });

    it('course_period_ends_use_the_school_timetable_and_include_the_last_period', 0, () => {
      const ends: CoursePeriodEnd[] = ScheduleLogic.coursePeriodEnds(course(1, 1, 3, [1]));
      expect(ends.map((end: CoursePeriodEnd): string => end.label + ' ' + end.time).join(','))
        .assertEqual('2 09:35,3 10:35,4 11:25');
      expect(ends[0].minute).assertEqual(9 * 60 + 35);
      const custom: SlotMetadata[] = [new SlotMetadata(0, '1', '08:00', '08:30'),
        new SlotMetadata(1, '2', '08:40', '09:25')];
      expect(ScheduleLogic.coursePeriodEnds(course(1, 0, 1, [1]), custom)[0].time).assertEqual('08:30');
      const shared: Course = new Course('shared', '好友课程', '', '', '', [], [], 1, 11, 12,
        '12-13节', '18:30-20:05', '', 'shared-course', '2026-03-02');
      expect(ScheduleLogic.coursePeriodEnds(shared).map((end: CoursePeriodEnd): string => end.time).join(','))
        .assertEqual('19:15,20:05');
    });

    it('course_period_ends_measure_the_real_breaks_and_use_no_break_after_the_last_period', 0, () => {
      const ends: CoursePeriodEnd[] = ScheduleLogic.coursePeriodEnds(course(1, 0, 3, [1]));
      expect(ends.map((end: CoursePeriodEnd): number => end.breakMinutes ?? -1).join(',')).assertEqual('5,15,5,-1');
      const lunch: CoursePeriodEnd[] = ScheduleLogic.coursePeriodEnds(course(1, 4, 5, [1]));
      expect(lunch[0].breakMinutes).assertEqual(45);
      expect(lunch[1].breakMinutes === null).assertTrue();
      const single: CoursePeriodEnd[] = ScheduleLogic.coursePeriodEnds(course(1, 3, 3, [1]));
      expect(single.length).assertEqual(1);
      expect(single[0].time).assertEqual('11:25');
      expect(single[0].breakMinutes === null).assertTrue();
      expect(ScheduleLogic.courseBreakMinutes(course(1, 3, 3, [1])).length).assertEqual(0);
      expect(ScheduleLogic.courseBreakMinutes(course(1, 0, 3, [1])).join(',')).assertEqual('525,575,635');
      const consecutive: SlotMetadata[] = [new SlotMetadata(0, '1', '08:00', '08:45'),
        new SlotMetadata(1, '2', '08:45', '09:30')];
      expect(ScheduleLogic.coursePeriodEnds(course(1, 0, 1, [1]), consecutive)[0].breakMinutes === null).assertTrue();
    });

    it('course_period_ends_skip_non_courses_and_invalid_slots', 0, () => {
      expect(ScheduleLogic.coursePeriodEnds(course(1, 4, 2, [1])).length).assertEqual(0);
      expect(ScheduleLogic.coursePeriodEnds(course(1, -1, 1, [1])).length).assertEqual(0);
      expect(ScheduleLogic.coursePeriodEnds(course(1, 0, 1.5, [1])).length).assertEqual(0);
      expect(ScheduleLogic.coursePeriodEnds(course(1, 0, 14, [1])).length).assertEqual(0);
      const invalid: SlotMetadata[] = [new SlotMetadata(0, '1', '08:00', '08:45'),
        new SlotMetadata(1, '2', '08:30', '09:15')];
      expect(ScheduleLogic.coursePeriodEnds(course(1, 0, 1, [1]), invalid).length).assertEqual(0);
      expect(ScheduleLogic.coursePeriodEnds(course(1, 0, 1, [1]), new Array<SlotMetadata>(2)).length).assertEqual(0);
      const exam: Course = new Course('exam', '测试考试', '', '', '', [], [], 1, 0, 1,
        '', '08:00-09:35', '', 'exam', '2026-03-02', '08:00', '09:35');
      const deadline: Course = new Course('deadline', '测试截止', '', '', '', [], [], 1, 0, 1,
        '', '08:00-09:35', '', 'assignment');
      expect(ScheduleLogic.coursePeriodEnds(exam).length).assertEqual(0);
      expect(ScheduleLogic.coursePeriodEnds(deadline).length).assertEqual(0);
      expect(ScheduleLogic.courseBreakMinutes(exam).length).assertEqual(0);
    });

    it('break_axis_keeps_unique_ticks_and_moves_digits_clear_of_the_clock_and_hours', 0, () => {
      for (const hourHeight of [64, 72]) {
        const axisStart: number = 480;
        const axisEnd: number = 1320;
        const bodyHeight: number = 14 * hourHeight;
        const sameTime: CourseBreakAxisMarker[] = CourseBreakAxisLayout.markers([575, 525, 525, 475], axisStart,
          axisEnd, hourHeight, bodyHeight, 525);
        expect(sameTime.map((marker: CourseBreakAxisMarker): number => marker.minute).join(',')).assertEqual('525,575');
        expect(sameTime[0].tickY).assertEqual(45 / 60 * hourHeight);
        expect(sameTime[0].labelY === null).assertTrue();

        const clockBefore: number = 523;
        const clockY: number = (clockBefore - axisStart) / 60 * hourHeight;
        const adjacent: CourseBreakAxisMarker[] = CourseBreakAxisLayout.markers([525], axisStart, axisEnd,
          hourHeight, bodyHeight, clockBefore);
        expect(adjacent[0].tickY).assertEqual(sameTime[0].tickY);
        expect(adjacent[0].labelY).assertEqual(clockY + 18);
        expect(CourseBreakAxisLayout.hourLabelObscured(hourHeight, adjacent, clockY)).assertTrue();
        expect(CourseBreakAxisLayout.hourLabelObscured(2 * hourHeight, adjacent, clockY)).assertFalse();

        const clockAfter: number = 527;
        const lowerClockY: number = (clockAfter - axisStart) / 60 * hourHeight;
        const preceding: CourseBreakAxisMarker[] = CourseBreakAxisLayout.markers([525], axisStart, axisEnd,
          hourHeight, bodyHeight, clockAfter);
        expect(preceding[0].labelY).assertEqual(lowerClockY - 18);
        expect(CourseBreakAxisLayout.labelCenter(0, CourseBreakAxisLayout.clockHeight, bodyHeight)).assertEqual(9);
      }
    });
  });
}
