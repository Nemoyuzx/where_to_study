// 今日课程卡片数据层测试：课程过滤 + 阶段/高亮/上下文 + 绑定数据（行/空态）。
// 与 Android TodayCourseWidgetLogicTest / Apple TodayCourseWidgetDataTests 对齐。
import { describe, it, expect } from '@ohos/hypium';
import { DateParts } from '../main/ets/common/StrictDates';
import { Course, ScheduleSnapshot } from '../main/ets/common/Models';
import {
  TodayCourseWidgetData, WidgetArchive, WidgetArchiveCourse,
  WidgetCoursePreferences, CoursePhase
} from '../main/ets/widget/TodayCourseWidgetData';
import { AppLanguage } from '../main/ets/common/AppLocalization';
import { WidgetCardContent } from '../main/ets/widget/WidgetCardContent';

function course(id: string, name: string, room: string, timeRange: string,
  weekday: number, weeks: number[], startSlot: number,
  sectionText: string = '1-2节'): WidgetArchiveCourse {
  return new WidgetArchiveCourse(id, name, '测试教师', room, sectionText, timeRange,
    weekday, weeks, [], startSlot);
}

function archive(): WidgetArchive {
  const courses: WidgetArchiveCourse[] = [
    course('c1', '高等数学', '教一-101', '08:00-09:35', 1, [1, 2, 3], 0),
    course('c2', '大学英语', '教二-202', '10:10-11:45', 1, [1, 2, 3], 2, '3-4节'),
    course('c3', '物理实验', '实验楼-301', '14:00-15:40', 2, [1, 2, 3], 5),
    course('c4', '数据结构', '教三-303', '16:00-17:35', 1, [2], 7),
  ];
  return new WidgetArchive('2026-03-02', '2026-03-02T00:00:00Z', courses);
}

export default function todayCourseWidgetDataTest() {
  describe('TodayCourseWidgetDataTest', () => {
    it('refresh_plans_school_boundaries_and_leaves_quota_for_periodic_fallback', 0, () => {
      const midnight: number = Date.UTC(2026, 2, 1, 16);
      expect(TodayCourseWidgetData.nextRefreshMinutes(midnight)).assertNull();
      expect(TodayCourseWidgetData.nextRefreshMinutes(midnight - 7 * 60000)).assertEqual(7);
      expect(TodayCourseWidgetData.nextRefreshMinutes(midnight - 1)).assertEqual(5);
      const fullDay = new WidgetArchive('2026-03-02', 'fixture', [
        course('all', '全天连堂', '', '08:00-20:55', 1, [1], 0, '1-14节'),
        new WidgetArchiveCourse('exam', '考试', '', '', '考试', '21:12-21:43', 1, [1], [], -1, 'exam')
      ]);
      expect(TodayCourseWidgetData.nextRefreshMinutes(midnight + (8 * 60 + 33) * 60000, fullDay)).assertEqual(12);
      expect(TodayCourseWidgetData.nextRefreshMinutes(midnight + (8 * 60 + 44) * 60000, fullDay)).assertEqual(5);
      expect(TodayCourseWidgetData.nextRefreshMinutes(midnight + (8 * 60 + 45) * 60000, fullDay)).assertEqual(5);
      for (const initialMinute of [0, 1, 4, 15, 29, 89]) {
        let now: number = midnight + initialMinute * 60000;
        let requested: number = 0;
        while (now < midnight + 86400000) {
          const minutes: number | null = TodayCourseWidgetData.nextRefreshMinutes(now, fullDay);
          if (minutes !== null) {
            expect(minutes >= 5 && minutes <= TodayCourseWidgetData.periodicRefreshMinutes).assertTrue();
            requested++;
          }
          now += (minutes ?? TodayCourseWidgetData.periodicRefreshMinutes) * 60000;
        }
        expect(requested + 16 <= 50).assertTrue();
      }
    });
    it('courses_on_filters_by_weekday_and_week', 0, () => {
      // 2026-03-02 是周一（第一周）。
      const mondayWeek1: DateParts = new DateParts(2026, 3, 2);
      const result: WidgetArchiveCourse[] = TodayCourseWidgetData.coursesOn(mondayWeek1, archive());
      expect(result.length).assertEqual(2);
      expect(result[0].name).assertEqual('高等数学');
      expect(result[1].name).assertEqual('大学英语');
      const mondayWeek2: DateParts = new DateParts(2026, 3, 9);
      const week2: WidgetArchiveCourse[] = TodayCourseWidgetData.coursesOn(mondayWeek2, archive());
      expect(week2.length).assertEqual(3);
      expect(week2[2].name).assertEqual('数据结构');
    });

    it('course_phase_detects_upcoming_in_progress_finished', 0, () => {
      const c: WidgetArchiveCourse = course('c', '高数', '教一-101', '08:00-09:35', 1, [1], 0);
      expect(TodayCourseWidgetData.coursePhase(c, new DateParts(2026, 3, 2), 7 * 60))
        .assertEqual(CoursePhase.upcoming);
      expect(TodayCourseWidgetData.coursePhase(c, new DateParts(2026, 3, 2), 8 * 60 + 30))
        .assertEqual(CoursePhase.inProgress);
      expect(TodayCourseWidgetData.coursePhase(c, new DateParts(2026, 3, 2), 10 * 60))
        .assertEqual(CoursePhase.finished);
    });

    it('old_and_new_archives_switch_status_at_actual_beijing_period_boundaries', 0, () => {
      const modern = TodayCourseWidgetData.scheduleToArchive(new ScheduleSnapshot('test', '2026-03-02', 'fixture', [
        new Course('math', '高等数学', '', '', '', [1], [], 1, 0, 1, '1-2节', '08:00-09:35')
      ]));
      for (const source of [archive(), modern]) {
        const expected: string[] = ['进行中 · 08:45 下课', '课间 · 08:50 继续',
          '课间 · 08:50 继续', '进行中 · 09:35 下课', '进行中 · 09:35 下课'];
        const minutes: number[] = [44, 45, 49, 50, 94];
        for (let i: number = 0; i < minutes.length; i++) {
          const instant: number = Date.UTC(2026, 2, 2, 0, minutes[i]);
          const data = TodayCourseWidgetData.bindingAtEpoch(source, new WidgetCoursePreferences(), 4, instant);
          expect(data['statusText']).assertEqual(expected[i]);
          expect(data['course1Highlighted']).assertEqual(true);
          expect(String(data['course1Details']).startsWith('08:00-09:35')).assertTrue();
          expect(data['course1PeriodEnds']).assertEqual('每节下课时间 · 08:45 · 09:35');
        }
      }
      const after = TodayCourseWidgetData.bindingAtEpoch(modern, new WidgetCoursePreferences(), 4,
        Date.UTC(2026, 2, 2, 1, 35));
      expect(after['statusText']).assertEqual('今日课程已结束');
    });

    it('period_breaks_use_real_lunch_gap_and_yield_to_overlapping_instruction', 0, () => {
      const lunch = course('lunch', '午间课程', '', '11:30–13:45', 1, [1], 4, '5-6节');
      const other = course('other', '重叠课程', '', '12:25-12:55', 1, [1], 4);
      const minute: number = 12 * 60 + 45;
      expect(TodayCourseWidgetData.statusSummary([lunch], minute)).assertEqual('课间 · 13:00 继续');
      expect(TodayCourseWidgetData.highlightedCourse([lunch, other], minute)?.id).assertEqual('other');
      expect(TodayCourseWidgetData.statusSummary([lunch, other], minute)).assertEqual('进行中 · 12:55 下课');
    });

    it('exam_single_and_unverified_archive_times_never_invent_breaks', 0, () => {
      const exam = new WidgetArchiveCourse('exam', '考试', '', '', '考试', '08:00-09:35', 1, [1], [], 0, 'exam', 1);
      const single = course('single', '单节', '', '08:00-08:45', 1, [1], 0, '1节');
      const unknown = course('unknown', '未排时课程', '', ':00-09:35', 1, [1], 0);
      const mismatch = new WidgetArchiveCourse('legacy', '旧数据', '', '', '1-2节', '08:00-09:35', 1, [1], [], 0,
        '', 2);
      const date = new DateParts(2026, 3, 2);
      expect(TodayCourseWidgetData.coursePhase(exam, date, 8 * 60 + 45)).assertEqual(CoursePhase.inProgress);
      expect(TodayCourseWidgetData.coursePhase(single, date, 8 * 60 + 45)).assertEqual(CoursePhase.finished);
      expect(TodayCourseWidgetData.coursePhase(unknown, date, 8 * 60 + 45)).assertEqual(CoursePhase.timePending);
      expect(TodayCourseWidgetData.coursePhase(mismatch, date, 8 * 60 + 45)).assertEqual(CoursePhase.inProgress);
      expect(TodayCourseWidgetData.statusSummary([unknown], 14 * 60)).assertEqual('');
      expect(TodayCourseWidgetData.binding(new WidgetArchive('2026-03-02', 'fixture', [single]),
        new WidgetCoursePreferences(), date, 8 * 60 + 30, 4)['course1PeriodEnds']).assertEqual('');
    });

    it('visible_rows_keep_current_break_and_next_courses_after_the_daily_limit', 0, () => {
      const source = new WidgetArchive('2026-03-02', 'fixture', [
        course('early', '早课', '', '08:00-08:45', 1, [1], 0),
        course('late', '连堂课程', '', '10:40-12:15', 1, [1], 3),
        course('tomorrow', '明天的课程', '', '08:00-09:35', 2, [1], 0)
      ]);
      const date = new DateParts(2026, 3, 2);
      const prefs = new WidgetCoursePreferences(true, true, 1);
      for (const minute of [10 * 60, 11 * 60, 11 * 60 + 25]) {
        const data = TodayCourseWidgetData.binding(source, prefs, date, minute, 2);
        expect(String(data['course1Name']).includes('连堂课程')).assertTrue();
        expect(data['course1Highlighted']).assertEqual(true);
        expect(data['course1PeriodEnds']).assertEqual('');
        expect(data['todayCountText']).assertEqual('2 门');
        expect(data['moreHint']).assertEqual('另有 1 门课程');
        expect(data['tomorrowShownCount']).assertEqual(0);
      }
      const wide = TodayCourseWidgetData.binding(source, new WidgetCoursePreferences(true, true, 3), date, 11 * 60 + 25, 4);
      expect(wide['course1Name']).assertEqual('早课');
      expect(wide['course2Name']).assertEqual('课间 · 连堂课程');
      expect(wide['course3Name']).assertEqual('明天的课程');
      expect(wide['course3Highlighted']).assertEqual(false);
    });

    it('binding_produces_context_status_and_highlighted_rows', 0, () => {
      const today: DateParts = new DateParts(2026, 3, 2);
      const data: Record<string, Object> = TodayCourseWidgetData.binding(
        archive(), new WidgetCoursePreferences(), today, 8 * 60 + 30);
      expect(data['todayTitle']).assertEqual('今日课程');
      expect(data['todayCountText']).assertEqual('2 门');
      expect(String(data['dateContext'])).assertEqual('3月2日 · 周一 · 第1周');
      expect(String(data['statusText'])).assertEqual('进行中 · 08:45 下课');
      // 高等数学（08:00-09:35）正在进行中 -> 高亮 + 前缀
      expect(String(data['course1Name'])).assertEqual('进行中 · 高等数学');
      expect(data['course1Highlighted']).assertEqual(true);
      expect(String(data['course2Name'])).assertEqual('大学英语');
      expect(data['course2Highlighted']).assertEqual(false);
      expect(String(data['course2Details'])).assertEqual('10:10-11:45 · 3-4节 · 地点：教二-202 · 教师：测试教师');
      expect(String(data['course3Name'])).assertEqual('物理实验');
      expect(data['course3Highlighted']).assertEqual(false);
      expect(String(data['course3Group'])).assertEqual('明日课程');
    });

    it('binding_respects_course_limit_and_shows_more_hint', 0, () => {
      const today: DateParts = new DateParts(2026, 3, 9); // 第 2 周周一：3 门课
      const data: Record<string, Object> = TodayCourseWidgetData.binding(
        archive(), new WidgetCoursePreferences(true, true, 2), today, 9 * 60);
      expect(String(data['course2Name'])).assertEqual('大学英语');
      expect(String(data['course3Name'])).assertEqual('');
      expect(String(data['moreHint'])).assertEqual('另有 1 门课程');
    });

    it('binding_empty_state_without_archive', 0, () => {
      const data: Record<string, Object> = TodayCourseWidgetData.binding(
        null, new WidgetCoursePreferences(), new DateParts(2026, 3, 2), 9 * 60);
      expect(String(data['emptyGlyph'])).assertEqual('↻');
      expect(String(data['emptyText'])).assertEqual('打开应用获取个人课表');
      expect(data['statusText']).assertEqual('');
      expect(String(data['course1Name'])).assertEqual('');
      expect(String(data['todayCountText'])).assertEqual('');
    });

    it('binding_empty_state_on_course_free_day', 0, () => {
      const data: Record<string, Object> = TodayCourseWidgetData.binding(
        archive(), new WidgetCoursePreferences(), new DateParts(2026, 3, 4), 9 * 60);
      expect(String(data['emptyGlyph'])).assertEqual('✓');
      expect(String(data['emptyText'])).assertEqual('今日无课');
      expect(String(data['statusText'])).assertEqual('今天可以自由安排');
    });

    it('binding_localizes_static_widget_copy_without_touching_course_names', 0, () => {
      const data: Record<string, Object> = TodayCourseWidgetData.binding(
        archive(), new WidgetCoursePreferences(true, true, 4, AppLanguage.english),
        new DateParts(2026, 3, 2), 8 * 60 + 30);
      expect(String(data['todayTitle'])).assertEqual('Today\'s Courses');
      expect(String(data['dateContext'])).assertEqual('3/2 · Mon · Week 1');
      expect(String(data['course1Name'])).assertEqual('In progress · 高等数学');
    });

    it('traditional_chinese_widget_copy_keeps_raw_course_names_and_beijing_week_order', 0, () => {
      const data: Record<string, Object> = TodayCourseWidgetData.binding(
        archive(), new WidgetCoursePreferences(true, true, 4, AppLanguage.traditionalChinese),
        new DateParts(2026, 3, 2), 8 * 60 + 30);
      expect(String(data['todayTitle'])).assertEqual('今日課程');
      expect(String(data['dateContext'])).assertEqual('3/2 · 週一 · 第1週');
      expect(String(data['statusText'])).assertEqual('進行中 · 08:45 下課');
      expect(String(data['course1Name'])).assertEqual('進行中 · 高等数学');
      expect(String(data['course3Group'])).assertEqual('明日課程');
    });

    it('preview_archive_contains_sample_courses', 0, () => {
      const preview: WidgetArchive = TodayCourseWidgetData.previewArchive();
      expect(preview.courses.length).assertEqual(5);
      expect(preview.courses[0].name).assertEqual('高等数学');
    });

    it('only_one_row_has_a_phase_prefix_and_nonhighlighted_exams_keep_the_exam_label', 0, () => {
      const archive = new WidgetArchive('2026-03-02', 'fixture', [
        course('course', '早课', '', '08:00-09:35', 1, [1], 0),
        course('later', '晚课', '', '15:40-16:25', 1, [1], 8),
        new WidgetArchiveCourse('test', '笔试', '', '', '考试', '10:00-11:00', 1, [1], [], 2, 'exam')
      ]);
      const data = TodayCourseWidgetData.binding(archive, new WidgetCoursePreferences(),
        new DateParts(2026, 3, 2), 8 * 60 + 46, 4);
      expect(data['course1Name']).assertEqual('课间 · 早课');
      expect(data['course2Name']).assertEqual('考试 · 笔试');
      expect(data['course3Name']).assertEqual('晚课');
      expect(data['course1Highlighted']).assertEqual(true);
      expect(data['course2Highlighted']).assertEqual(false);
      expect(data['course3Highlighted']).assertEqual(false);
    });

    it('settings_preview_uses_the_same_fixed_sample_break_for_small_and_large_cards', 0, () => {
      const now: number = Date.UTC(2026, 2, 2, 9, 0);
      for (const dimension of [2, 3, 4]) {
        const data = TodayCourseWidgetData.previewBinding(new WidgetCoursePreferences(), dimension, now);
        expect(data['statusText']).assertEqual('课间 · 08:50 继续');
        expect(data['course1Name']).assertEqual('课间 · 高等数学');
        expect(data['course1PeriodEnds']).assertEqual(dimension === 2 ? '' : '每节下课时间 · 08:45 · 09:35');
        const card = data['card'] as WidgetCardContent;
        expect(card.dimension).assertEqual(dimension);
        expect(card.date.includes('公历')).assertTrue();
        expect(card.date.includes('教学')).assertTrue();
        expect(card.todayRows[0].title).assertEqual('高等数学');
        expect(card.todayRows[0].phase).assertEqual('课间');
        expect(card.todayRows[0].time).assertEqual('08:00-09:35');
        expect(card.todayRows[0].details).assertEqual(dimension === 2 ? '教2-101' : '1-2节 · 地点：教2-101 · 教师：示例教师');
        expect(card.todayRows[1].phase).assertEqual('');
        expect(card.todayRows[1].periodEnds.length > 0).assertEqual(dimension !== 2);
        expect(card.date.includes(dimension === 2 ? '教学8周' : '第8教学周')).assertTrue();
        expect(card.todayRows.length).assertEqual(2);
        expect(card.tomorrowTitle).assertEqual(dimension === 4 ? '明日课程' : '');
        expect(card.tomorrowRows.length).assertEqual(dimension === 4 ? 2 : 0);
        if (dimension === 4) {
          expect(card.tomorrowRows[0].title).assertEqual('计算机网络');
          expect(card.tomorrowRows[1].title).assertEqual('神经网络与深度学习');
          for (const row of card.tomorrowRows) {
            expect(row.phase).assertEqual('');
            expect(row.periodEnds).assertEqual('');
          }
        }
      }
    });

    it('wide_widget_reserves_space_for_overflow_and_tomorrow_before_period_lines', 0, () => {
      const prefs = new WidgetCoursePreferences(true, true, 6);
      const full = TodayCourseWidgetData.binding(archive(), prefs, new DateParts(2026, 3, 9), 510, 3);
      const card = full['card'] as WidgetCardContent;
      expect(card.todayRows.length).assertEqual(2);
      expect(card.hint).assertEqual('另有 1 门课程');
      expect(card.todayRows[0].periodEnds).assertEqual('');
      const mixed = new WidgetArchive('2026-03-02', 'fixture', [
        course('a', '实验 · A', '教一', '08:00-09:35', 1, [1], 0),
        course('b', '实验 · B', '教二', '08:00-09:35', 2, [1], 0)
      ]);
      const twoDays = TodayCourseWidgetData.binding(mixed, prefs, new DateParts(2026, 3, 2), 510, 3);
      const mixedCard = twoDays['card'] as WidgetCardContent;
      const rows = mixedCard.todayRows;
      expect(rows.length).assertEqual(1);
      expect(mixedCard.tomorrowRows.length).assertEqual(1);
      expect(rows[0].title).assertEqual('实验 · A');
      expect(rows[0].inProgress).assertTrue();
      expect(rows[0].periodEnds).assertEqual('');
      expect(mixedCard.tomorrowTitle).assertEqual('明日课程');
      expect(mixedCard.tomorrowRows[0].title).assertEqual('实验 · B');
      expect(mixedCard.tomorrowRows[0].phase).assertEqual('');
    });

    it('small_dimensions_are_equal_height_and_never_displace_today', 0, () => {
      for (const dimension of [2, 3]) {
        const data = TodayCourseWidgetData.binding(archive(), new WidgetCoursePreferences(true, true, 6),
          new DateParts(2026, 3, 9), 9 * 60, dimension);
        expect(data['todayShownCount']).assertEqual(2);
        expect(data['tomorrowShownCount']).assertEqual(0);
        expect(data['tomorrowTitle']).assertEqual('');
        expect(data['course3Name']).assertEqual('');
        expect(data['moreHint']).assertEqual('另有 1 门课程');
      }
      expect(TodayCourseWidgetData.capacityForDimension(4)).assertEqual(6);
      expect(TodayCourseWidgetData.capacityForDimension(Number.NaN)).assertEqual(2);
    });

    it('tomorrow_fills_spare_rows_and_total_respects_user_limit', 0, () => {
      const data = TodayCourseWidgetData.binding(archive(), new WidgetCoursePreferences(true, true, 3),
        new DateParts(2026, 3, 2), 14 * 60, 4);
      expect(data['todayShownCount']).assertEqual(2);
      expect(data['tomorrowShownCount']).assertEqual(1);
      expect(data['course3Name']).assertEqual('物理实验');
      expect(data['course3Highlighted']).assertEqual(false);
      expect(data['course4Name']).assertEqual('');
      expect(data['statusText']).assertEqual('今日课程已结束');
    });

    it('course_free_sunday_shows_monday_of_the_next_teaching_week', 0, () => {
      const data = TodayCourseWidgetData.binding(archive(), new WidgetCoursePreferences(true, true, 6),
        new DateParts(2026, 3, 8), 8 * 60 + 30, 2);
      expect(data['todayShownCount']).assertEqual(0);
      expect(data['tomorrowShownCount']).assertEqual(1);
      expect(data['emptyText']).assertEqual('今日无课');
      expect(data['course1Name']).assertEqual('高等数学');
      expect(data['course1Highlighted']).assertEqual(false);
      expect(data['course1Group']).assertEqual('明日课程');
      expect(data['statusText']).assertEqual('今天可以自由安排');
    });

    it('empty_today_and_tomorrow_group_are_independent_at_every_size', 0, () => {
      const date = new DateParts(2026, 3, 8);
      for (const dimension of [2, 3, 4]) {
        for (const limit of [1, 6]) {
          const prefs = new WidgetCoursePreferences(true, true, limit);
          const card = TodayCourseWidgetData.binding(archive(), prefs, date, 510, dimension)['card'] as WidgetCardContent;
          expect(card.count).assertEqual('');
          expect(card.todayRows.length).assertEqual(0);
          expect(card.empty).assertEqual('今日无课');
          expect(card.tomorrowTitle).assertEqual('明日课程');
          expect(card.tomorrowRows.length).assertEqual(dimension === 4 && limit > 1 ? 3 : 1);
          expect(card.tomorrowRows[0].title).assertEqual('高等数学');
          expect(card.tomorrowRows[0].time).assertEqual('08:00-09:35');
          expect(card.tomorrowRows[0].phase).assertEqual('');
          expect(card.tomorrowRows[0].periodEnds).assertEqual('');
        }
      }
    });

    it('six_real_courses_preserve_count_and_both_groups_across_limits_and_visibility_settings', 0, () => {
      const day = new DateParts(2026, 3, 2);
      const source = TodayCourseWidgetData.previewArchive(day);
      source.courses.push(course('late', '晚课', '教二', '18:30-20:05', 2, [8], 11, '12-13节'));
      for (const limit of [1, 2, 3, 4, 5, 6]) {
        const prefs = new WidgetCoursePreferences(false, true, limit);
        const card = TodayCourseWidgetData.binding(source, prefs, day, 526, 4)['card'] as WidgetCardContent;
        expect(card.count).assertEqual('2 门');
        expect(card.todayRows.length).assertEqual(Math.min(2, limit));
        expect(card.tomorrowRows.length).assertEqual(Math.max(0, limit - 2));
        expect(card.tomorrowTitle).assertEqual(limit > 2 ? '明日课程' : '');
        expect(card.todayRows[0].phase).assertEqual('课间');
        for (const row of card.todayRows.concat(card.tomorrowRows)) {
          expect(row.time.length > 0).assertTrue();
          expect(row.details.includes('教师：')).assertTrue();
          expect(row.details.includes('地点：')).assertFalse();
        }
        if (limit === 6) {
          expect(card.tomorrowRows[3].title).assertEqual('晚课');
          expect(card.tomorrowRows[3].phase).assertEqual('');
        }
      }
    });

    it('beijing_midnight_rotates_tomorrow_to_today_across_year', 0, () => {
      const yearArchive = new WidgetArchive('2026-12-28', 'cached', [
        course('dec', '年末课程', '教一', '08:00-09:35', 4, [1], 0),
        course('jan', '新年课程', '教二', '08:00-09:35', 5, [1], 0)
      ]);
      const midnight: number = Date.UTC(2026, 11, 31, 16);
      const before = TodayCourseWidgetData.bindingAtEpoch(yearArchive, new WidgetCoursePreferences(), 2,
        midnight - 1);
      expect(before['course1Name']).assertEqual('年末课程');
      expect(before['course2Name']).assertEqual('新年课程');
      expect(before['course2Group']).assertEqual('明日课程');
      expect(before['course2Highlighted']).assertEqual(false);
      const after = TodayCourseWidgetData.bindingAtEpoch(yearArchive, new WidgetCoursePreferences(), 2,
        midnight);
      expect(after['course1Name']).assertEqual('下一节 · 新年课程');
      expect(after['course2Name']).assertEqual('');
      expect(after['tomorrowTitle']).assertEqual('');
      expect(TodayCourseWidgetData.minutesUntilBeijingMidnight(midnight - 1)).assertEqual(1);
      expect(TodayCourseWidgetData.minutesUntilBeijingMidnight(midnight)).assertEqual(1440);
    });

    it('preview_and_english_groups_share_real_capacity_and_week_rollover', 0, () => {
      const sunday = new DateParts(2026, 5, 31);
      const preview = TodayCourseWidgetData.previewArchive(sunday);
      for (const dimension of [2, 3, 4]) {
        const data = TodayCourseWidgetData.binding(preview,
          new WidgetCoursePreferences(false, false, 6, AppLanguage.english), sunday, 9 * 60, dimension);
        expect(data['todayShownCount']).assertEqual(2);
        expect(data['tomorrowShownCount']).assertEqual(dimension === 4 ? 3 : 0);
        expect(data['course2Group']).assertEqual('');
        if (dimension === 4) {
          expect(String(data['course3Group'])).assertEqual("Tomorrow's Courses");
          expect(data['course3Name']).assertEqual('计算机网络');
          expect(data['course3Highlighted']).assertEqual(false);
        } else {
          expect(data['course3Group']).assertEqual('');
        }
        expect(data['course2Name']).assertEqual('数据挖掘');
        expect(data['course2Highlighted']).assertEqual(false);
        expect(String(data['course2Details']).includes('示例教师')).assertFalse();
      }
    });
  });
}
