// 教学日历纯逻辑（与 iOS ScheduleLogicTests 的日历部分对齐）。
import { describe, it, expect } from '@ohos/hypium';
import { DateParts, StrictDates } from '../main/ets/common/StrictDates';
import { Course } from '../main/ets/common/Models';
import {
  CalendarGestureAxis, CalendarMode, CalendarModeInfo, CalendarPageRequest,
  CalendarPageTransitionOffsets, CalendarPageTransitionQueue,
  CalendarPopoverPosition, CalendarTimelineLogic,
  CalendarYearDeadlinePriority, CalendarFormatters, TeachingCalendarLogic
} from '../main/ets/view/calendar/CalendarLogic';
import { AppSection, AppSectionInfo } from '../main/ets/common/AppSection';
import { AppLanguage } from '../main/ets/common/AppLocalization';
import {
  CalendarViewportPreloadController, CalendarViewportPreloadPlan,
  CalendarViewportPreloadPlanner, CalendarViewportPreloadTarget
} from '../main/ets/view/calendar/CalendarViewportPreloadController';
import { MobileCalendarTimelineLayout } from
  '../main/ets/view/calendar/MobileCalendarTimelineView';
import { TeachingCalendarSession } from
  '../main/ets/view/calendar/TeachingCalendarSession';

class CalendarPreloadProbe implements CalendarViewportPreloadTarget {
  calls: number = 0;
  selectedDate: DateParts | null = null;
  selectedDateKeys: string[] = [];
  markerCount: number = 0;
  holidayYears: number[] = [];

  prewarmCalendarViewport(selectedDate: DateParts, markerDays: DateParts[],
    holidayYears: number[]): void {
    this.calls++;
    this.selectedDate = selectedDate;
    this.selectedDateKeys.push(StrictDates.formatDateParts(selectedDate));
    this.markerCount = markerDays.length;
    this.holidayYears = holidayYears;
  }
}

export default function teachingCalendarLogicTest() {
  describe('TeachingCalendarLogicTest', () => {
    it('mobile_page_queue_accumulates_fast_navigation_and_bounds_pending_state', 0, () => {
      const queue: CalendarPageTransitionQueue = new CalendarPageTransitionQueue();
      const start: DateParts = new DateParts(2026, 1, 31);
      const session: TeachingCalendarSession = new TeachingCalendarSession();
      session.selectDate(start);
      const february: DateParts = session.monthNavigationDestination(1);
      const first: CalendarPageRequest = new CalendarPageRequest(1, february, CalendarMode.month,
        true, TeachingCalendarLogic.monthSheetDetailsPosition);
      expect(queue.submit(first)).assertTrue();
      expect(queue.effectiveDate(start).month).assertEqual(2);

      const march: DateParts = session.monthNavigationDestination(1, queue.effectiveDate(start));
      const latest: CalendarPageRequest = new CalendarPageRequest(1, march, CalendarMode.month,
        true, TeachingCalendarLogic.monthSheetDetailsPosition);
      expect(queue.submit(latest)).assertFalse();
      expect(queue.effectiveDate(start).month).assertEqual(3);
      expect(queue.completeActive()?.date.day).assertEqual(31);
      expect(queue.completeActive()).assertNull();

      const april: CalendarPageRequest = new CalendarPageRequest(1,
        new DateParts(2026, 4, 30), CalendarMode.month, true);
      expect(queue.submit(april)).assertTrue();
      const reverse: CalendarPageRequest = new CalendarPageRequest(-1, march, CalendarMode.month,
        true);
      expect(queue.submit(reverse)).assertFalse();
      expect(queue.submit(april)).assertFalse();
      expect(queue.effectiveDate(start).month).assertEqual(4);
      expect(queue.submit(reverse)).assertFalse();
      expect(queue.interrupt()?.date.month).assertEqual(3);
      expect(queue.effectiveDate(start).month).assertEqual(1);
      expect(queue.completeActive()).assertNull();
    });

    it('course_summary_viewport_preserves_full_row_height_at_every_terminal_state', 0, () => {
      // 外层视口收放，内部课程行不能因父视口高度变窄而压缩。
      expect(TeachingCalendarLogic.courseSummaryViewportHeight(0)).assertEqual(0);
      expect(TeachingCalendarLogic.courseSummaryViewportHeight(1)).assertEqual(48);
      expect(TeachingCalendarLogic.courseSummaryViewportHeight(2)).assertEqual(88);
      expect(TeachingCalendarLogic.courseSummaryViewportHeight(4)).assertEqual(168);
      for (let count: number = 1; count < 12; count++) {
        expect(TeachingCalendarLogic.courseSummaryViewportHeight(count + 1) -
          TeachingCalendarLogic.courseSummaryViewportHeight(count)).assertEqual(40);
      }
    });

    it('year_page_identity_preserves_the_grid_when_selecting_another_day', 0, () => {
      const first: DateParts = new DateParts(2026, 1, 1);
      const selected: DateParts = new DateParts(2026, 9, 5);
      expect(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.year, first))
        .assertEqual(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.year, selected));
      expect(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.year, selected))
        .assertEqual(CalendarMode.year + '.2026');
      expect(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.year,
        new DateParts(2027, 1, 1))).assertEqual(CalendarMode.year + '.2027');
      expect(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.month, selected))
        .assertEqual(CalendarMode.month + '.2026-09');
      expect(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.month,
        new DateParts(2026, 9, 30)))
        .assertEqual(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.month, selected));
      expect(TeachingCalendarLogic.mobilePageIdentity(CalendarMode.month,
        new DateParts(2026, 10, 1))).assertEqual(CalendarMode.month + '.2026-10');
      for (const mode of [CalendarMode.day, CalendarMode.week]) {
        expect(TeachingCalendarLogic.mobilePageIdentity(mode, selected))
          .assertEqual(mode + '.2026-09-05');
      }
    });

    it('month_week_index_matches_monday_first_grid_including_leap_years', 0, () => {
      for (const year of [2026, 2028, 2100]) {
        for (let month: number = 1; month <= 12; month++) {
          const first: DateParts = new DateParts(year, month, 1);
          const start: DateParts = StrictDates.addDays(first,
            1 - StrictDates.weekdayMonday1(first));
          for (let index: number = 0; index < 42; index++) {
            const day: DateParts = StrictDates.addDays(start, index);
            if (day.year === year && day.month === month) {
              expect(TeachingCalendarLogic.monthWeekIndex(day)).assertEqual(Math.floor(index / 7));
            }
          }
        }
      }
    });

    it('period_titles_reserve_week_label_for_real_teaching_metadata', 0, () => {
      const date: DateParts = new DateParts(2026, 8, 14);
      expect(TeachingCalendarLogic.periodTitle(date, CalendarMode.day))
        .assertEqual('2026年8月14日');
      expect(TeachingCalendarLogic.periodTitle(date, CalendarMode.week))
        .assertEqual('2026年8月');
      expect(TeachingCalendarLogic.periodTitle(date, CalendarMode.week, true))
        .assertEqual('August 2026');
      expect(TeachingCalendarLogic.periodTitle(date, CalendarMode.month))
        .assertEqual('2026年8月');
      expect(TeachingCalendarLogic.periodTitle(date, CalendarMode.year))
        .assertEqual('2026年');
      const japanese: string = TeachingCalendarLogic.periodTitle(date, CalendarMode.day, AppLanguage.japanese);
      expect(japanese.includes('2026')).assertTrue();
      expect(japanese.includes('14')).assertTrue();
      const december: DateParts = new DateParts(2026, 12, 14);
      expect(CalendarFormatters.summaryDate(december, AppLanguage.english, 320)).assertEqual('Mon, Dec 14');
      expect(CalendarFormatters.summaryDate(december, AppLanguage.simplifiedChinese, 320)).assertEqual('12月14日 周一');
      expect(CalendarFormatters.summaryDate(december, AppLanguage.english, 600))
        .assertEqual(CalendarFormatters.fullDate(december, AppLanguage.english));
      const arabic: string = CalendarFormatters.fullDate(date, AppLanguage.arabic);
      expect(arabic.length > 0).assertTrue();
      expect(arabic === CalendarFormatters.fullDate(date, false)).assertFalse();
    });

    it('moved_date_steps_by_visible_period', 0, () => {
      const date: DateParts = new DateParts(2026, 6, 15);
      expect(TeachingCalendarLogic.movedDate(date, CalendarMode.day, 1).day).assertEqual(16);
      expect(TeachingCalendarLogic.movedDate(date, CalendarMode.week, 1).day).assertEqual(22);
      expect(TeachingCalendarLogic.movedDate(date, CalendarMode.month, 1).month).assertEqual(7);
      expect(TeachingCalendarLogic.movedDate(date, CalendarMode.year, 1).year).assertEqual(2027);
    });

    it('add_months_clamps_to_valid_day', 0, () => {
      const jan31: DateParts = new DateParts(2026, 1, 31);
      const feb: DateParts = TeachingCalendarLogic.addMonths(jan31, 1);
      expect(feb.month).assertEqual(2);
      expect(feb.day).assertEqual(28);
      const march: DateParts = TeachingCalendarLogic.addMonths(feb, 1, 31);
      expect(march.month).assertEqual(3);
      expect(march.day).assertEqual(31);
    });

    it('month_navigation_preserves_explicit_day_anchor_across_short_months', 0, () => {
      const session: TeachingCalendarSession = new TeachingCalendarSession();
      session.selectDate(new DateParts(2026, 1, 31));
      const february: DateParts = session.monthNavigationDestination(1);
      expect(february.month).assertEqual(2);
      expect(february.day).assertEqual(28);
      session.commitMonthNavigation(february);
      const march: DateParts = session.monthNavigationDestination(1);
      expect(march.month).assertEqual(3);
      expect(march.day).assertEqual(31);

      session.selectDate(new DateParts(2026, 3, 15));
      session.commitMonthNavigation(session.monthNavigationDestination(-1));
      expect(session.selectedDate.month).assertEqual(2);
      expect(session.selectedDate.day).assertEqual(15);
    });

    it('rapid_month_navigation_uses_pending_page_without_losing_preferred_day', 0, () => {
      const session: TeachingCalendarSession = new TeachingCalendarSession();
      session.selectDate(new DateParts(2026, 1, 31));
      const pendingFebruary: DateParts = session.monthNavigationDestination(1);
      const pendingMarch: DateParts = session.monthNavigationDestination(1, pendingFebruary);
      expect(pendingFebruary.day).assertEqual(28);
      expect(pendingMarch.month).assertEqual(3);
      expect(pendingMarch.day).assertEqual(31);
      expect(session.selectedDate.month).assertEqual(1);
      session.commitMonthNavigation(pendingMarch);
      expect(session.monthNavigationDestination(-1).day).assertEqual(28);
    });

    it('year_mode_movement_clamps_leap_day', 0, () => {
      // BUG-048：2028-02-29 在年视图跨年必须钳制为 2029-02-28，不得产生非法日期。
      const leapDay: DateParts = new DateParts(2028, 2, 29);
      const moved: DateParts = TeachingCalendarLogic.movedDate(leapDay, CalendarMode.year, 1);
      expect(moved.year).assertEqual(2029);
      expect(moved.month).assertEqual(2);
      expect(moved.day).assertEqual(28);
      expect(StrictDates.parseDateString(StrictDates.formatDateParts(moved)) !== null).assertTrue();
    });

    it('swipe_requires_deliberate_horizontal_gesture', 0, () => {
      expect(TeachingCalendarLogic.swipeDirection(-72, 12, -118)).assertEqual(1);
      expect(TeachingCalendarLogic.swipeDirection(72, 12, 118)).assertEqual(-1);
      expect(TeachingCalendarLogic.swipeDirection(30, 2, 120)).assertNull();
      expect(TeachingCalendarLogic.swipeDirection(80, 70, 120)).assertNull();
      expect(TeachingCalendarLogic.swipeDirection(80, 5, -160)).assertEqual(-1);
      expect(TeachingCalendarLogic.swipeDirection(-80, 5, 160)).assertEqual(1);
      expect(TeachingCalendarLogic.swipeDirection(Number.NaN, 0, 160)).assertNull();
    });

    it('month_gesture_locks_to_the_first_deliberate_axis', 0, () => {
      expect(TeachingCalendarLogic.gestureAxis(4, 5)).assertNull();
      expect(TeachingCalendarLogic.gestureAxis(24, 8))
        .assertEqual(CalendarGestureAxis.horizontal);
      expect(TeachingCalendarLogic.gestureAxis(8, -24))
        .assertEqual(CalendarGestureAxis.vertical);
    });

    it('month_expansion_requires_deliberate_vertical_gesture', 0, () => {
      expect(TeachingCalendarLogic.monthExpansionAction(8, -72)).assertEqual(-1);
      expect(TeachingCalendarLogic.monthExpansionAction(8, 72)).assertEqual(1);
      expect(TeachingCalendarLogic.monthExpansionAction(72, 42)).assertNull();
      expect(TeachingCalendarLogic.monthExpansionAction(12, 30)).assertNull();
    });

    it('month_sheet_only_takes_top_started_detail_pull', 0, () => {
      expect(TeachingCalendarLogic.monthSheetOwnsGesture(80, 2, false)).assertFalse();
      expect(TeachingCalendarLogic.monthSheetOwnsGesture(80, 2, true)).assertTrue();
      expect(TeachingCalendarLogic.monthSheetOwnsGesture(-80, 1, true)).assertTrue();
      expect(TeachingCalendarLogic.monthSheetOwnsGesture(-80, 2, true)).assertFalse();
    });

    it('month_sheet_handle_and_day_selection_match_mobile_three_stop_behavior', 0, () => {
      expect(TeachingCalendarLogic.monthHandleTargetPosition(0)).assertEqual(1);
      expect(TeachingCalendarLogic.monthHandleTargetPosition(1)).assertEqual(0);
      expect(TeachingCalendarLogic.monthHandleTargetPosition(2)).assertEqual(1);
      expect(TeachingCalendarLogic.monthDaySelectionTargetPosition()).assertEqual(1);
      expect(TeachingCalendarLogic.settledMonthSheetPosition(0.7, 0)).assertEqual(1);
      expect(TeachingCalendarLogic.settledMonthSheetPosition(1.3, 0)).assertEqual(1);
      expect(TeachingCalendarLogic.settledMonthSheetPosition(1, -700)).assertEqual(2);
      expect(TeachingCalendarLogic.settledMonthSheetPosition(1, 700)).assertEqual(0);
      expect(TeachingCalendarLogic.monthDetailsCanScrollAtGestureStart(1)).assertFalse();
      expect(TeachingCalendarLogic.monthDetailsCanScrollAtGestureStart(1.99)).assertFalse();
      expect(TeachingCalendarLogic.monthDetailsCanScrollAtGestureStart(2)).assertTrue();

      const session: TeachingCalendarSession = new TeachingCalendarSession();
      session.setMonthSheetPosition(2);
      expect(session.monthSheetPosition).assertEqual(2);
      session.setMonthSheetPosition(3);
      expect(session.monthSheetPosition).assertEqual(2);
      session.setMonthSheetPosition(-1);
      expect(session.monthSheetPosition).assertEqual(0);
    });

    it('month_week_detent_clips_and_translates_an_intact_grid', 0, () => {
      const rowCount: number = 6;
      const rowHeight: number = TeachingCalendarLogic.measuredCollapsedMonthCellHeight(412, 492, 82);
      expect(rowHeight).assertEqual(57);
      expect(TeachingCalendarLogic.monthRowHeight(2, 82, rowHeight)).assertEqual(rowHeight);
      expect(TeachingCalendarLogic.monthGridContentHeight(rowCount, rowHeight))
        .assertEqual(rowCount * rowHeight);
      expect(TeachingCalendarLogic.monthGridViewportHeight(1, rowCount, rowHeight))
        .assertEqual(rowCount * rowHeight);
      expect(TeachingCalendarLogic.monthGridViewportHeight(1.5, rowCount, rowHeight))
        .assertEqual(200);
      expect(TeachingCalendarLogic.monthGridViewportHeight(2, rowCount, rowHeight))
        .assertEqual(rowHeight);
      expect(TeachingCalendarLogic.monthGridTranslationY(1, 3, rowHeight)).assertEqual(0);
      expect(TeachingCalendarLogic.monthGridTranslationY(1.5, 3, rowHeight)).assertEqual(-86);
      expect(TeachingCalendarLogic.monthGridTranslationY(2, 3, rowHeight)).assertEqual(-171);
    });

    it('calendar_navigation_reserve_tracks_actual_global_bounds_and_startup_fallback', 0, () => {
      expect(TeachingCalendarLogic.navigationBottomInset(100, 720, -1, -1, true, 96)).assertEqual(96);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 720, 732, 792, true, 96)).assertEqual(96);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 720, 700, 760, true, 96)).assertEqual(128);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 720, 732, 792, false, 96)).assertEqual(0);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 720, 732, 732, true, 96)).assertEqual(0);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 720, 0, 60, true, 96)).assertEqual(0);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 720, 900, 960, true, 96)).assertEqual(0);
      expect(TeachingCalendarLogic.navigationBottomInset(40, 320, 284, 344, true, 96)).assertEqual(84);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 36, 0, 150, true, 96)).assertEqual(36);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 36, -1, -1, true, 96)).assertEqual(36);
      expect(TeachingCalendarLogic.navigationBottomInset(100, 360, Number.NaN, 320, true, 96)).assertEqual(96);
      expect(TeachingCalendarLogic.navigationBottomInset(100, Number.NaN, 260, 320, true, 96)).assertEqual(0);
    });

    it('compact_calendar_scrolls_the_prelude_when_course_and_status_content_would_hide_the_timeline', 0, () => {
      expect(TeachingCalendarLogic.timelinePreludeScrolls(540, 3, 1, 82)).assertFalse();
      expect(TeachingCalendarLogic.timelinePreludeScrolls(540, 9, 2, 82)).assertTrue();
      expect(TeachingCalendarLogic.timelinePreludeScrolls(218, 1, 1, 46)).assertTrue();
      expect(TeachingCalendarLogic.timelinePreludeScrolls(320, 0, 0, 82)).assertFalse();
      expect(TeachingCalendarLogic.timelinePreludeScrolls(160, 0, 0, 0)).assertTrue();
      expect(TeachingCalendarLogic.usesSingleLineWeekTitle(320)).assertTrue();
      expect(TeachingCalendarLogic.usesSingleLineWeekTitle(560)).assertTrue();
      expect(TeachingCalendarLogic.usesSingleLineWeekTitle(600)).assertFalse();
      expect(TeachingCalendarLogic.usesInlineCalendarHeader(569, 264)).assertTrue();
      expect(TeachingCalendarLogic.usesInlineCalendarHeader(320, 420)).assertFalse();
      expect(TeachingCalendarLogic.usesInlineCalendarHeader(720, 700)).assertFalse();
      expect(TeachingCalendarLogic.defaultCourseSummaryExpanded(320, 510)).assertFalse();
      expect(TeachingCalendarLogic.defaultCourseSummaryExpanded(320, 720)).assertTrue();
      expect(TeachingCalendarLogic.defaultCourseSummaryExpanded(780, 320)).assertFalse();
    });

    it('week_all_day_height_follows_actual_rows_even_on_small_phones', 0, () => {
      expect(TeachingCalendarLogic.weekAgendaHeight(0)).assertEqual(0);
      expect(TeachingCalendarLogic.weekAgendaHeight(1)).assertEqual(26);
      expect(TeachingCalendarLogic.weekAgendaHeight(2)).assertEqual(52);
      expect(TeachingCalendarLogic.weekAgendaHeight(3)).assertEqual(78);
      expect(TeachingCalendarLogic.weekAgendaHeight(6)).assertEqual(78);
      expect(MobileCalendarTimelineLayout.expandedVisibleAllDayEventCount(6)).assertEqual(2);
      expect(MobileCalendarTimelineLayout.expandedHiddenAllDayEventCount(6)).assertEqual(4);
      expect(TeachingCalendarLogic.timelinePreludeScrolls(220, 0, 0, TeachingCalendarLogic.weekAgendaHeight(1))).assertFalse();
      expect(TeachingCalendarLogic.timelinePreludeScrolls(220, 0, 0, TeachingCalendarLogic.weekAgendaHeight(3))).assertTrue();
    });

    it('compact_calendar_popovers_respect_short_height_and_narrow_width', 0, () => {
      const usable: number = 320 - TeachingCalendarLogic.navigationBottomInset(0, 320, 220, 292, true, 96);
      expect(TeachingCalendarLogic.panelLength(212, 360)).assertEqual(180);
      expect(TeachingCalendarLogic.panelLength(360, 300)).assertEqual(300);
      const height: number = TeachingCalendarLogic.panelLength(usable, 540);
      expect(height + 32).assertEqual(usable);
      expect(TeachingCalendarLogic.panelLength(32, 200)).assertEqual(0);
    });

    it('short_month_rows_prioritize_the_date_and_skip_a_detent_without_room_for_details', 0, () => {
      for (const row of [0, 13, 18, 30, 46, 82]) {
        expect(TeachingCalendarLogic.monthDateLabelHeight(row) <= row).assertTrue();
        for (const progress of [0, 0.5, 1]) {
          const top: number = TeachingCalendarLogic.monthCellInset(row, 5);
          const bottom: number = TeachingCalendarLogic.monthCellInset(row,
            TeachingCalendarLogic.interpolateMonthMetric(5, 2, progress));
          const available: number = TeachingCalendarLogic.monthCompactMarkerHeight(row, progress) +
            TeachingCalendarLogic.monthEntryAvailableHeight(row, progress);
          expect(top + bottom + TeachingCalendarLogic.monthDateLabelHeight(row) + available <= row).assertTrue();
        }
      }
      expect(TeachingCalendarLogic.monthDateLabelHeight(13)).assertEqual(13);
      expect(TeachingCalendarLogic.monthCellInset(13, 5)).assertEqual(0);
      expect(TeachingCalendarLogic.monthHasRoomForDetailsDetent(140, 24)).assertFalse();
      expect(TeachingCalendarLogic.monthHasRoomForDetailsDetent(492, 57)).assertTrue();
      expect(TeachingCalendarLogic.monthGridNeedsScroll(13)).assertTrue();
      expect(TeachingCalendarLogic.monthGridNeedsScroll(24)).assertFalse();
      expect(TeachingCalendarLogic.monthDaySelectionTargetPosition(false)).assertEqual(2);
      expect(TeachingCalendarLogic.monthHandleTargetPosition(2, false)).assertEqual(0);
      expect(TeachingCalendarLogic.resolvedMonthDetent(1, 0, false)).assertEqual(2);
      expect(TeachingCalendarLogic.resolvedMonthDetent(1, 2, false)).assertEqual(0);
      expect(TeachingCalendarLogic.resolvedMonthDetent(1, 0, true)).assertEqual(1);
    });

    it('month_uses_an_inline_dot_instead_of_a_clipped_overflow_pill_or_compact_label', 0, () => {
      expect(TeachingCalendarLogic.monthShowsExpandedRows(38, 1)).assertFalse();
      expect(TeachingCalendarLogic.monthUsesInlineMarker(38, 1, true)).assertTrue();
      expect(TeachingCalendarLogic.monthShowsCompactMarker(38, 0)).assertFalse();
      expect(TeachingCalendarLogic.monthUsesInlineMarker(38, 0, true)).assertTrue();
      expect(TeachingCalendarLogic.monthShowsExpandedRows(44, 1)).assertFalse();
      expect(TeachingCalendarLogic.monthShowsExpandedRows(45, 1)).assertTrue();
      expect(TeachingCalendarLogic.monthUsesInlineMarker(45, 1, true)).assertFalse();
      expect(TeachingCalendarLogic.monthShowsCompactMarker(46, 0)).assertTrue();
      expect(TeachingCalendarLogic.monthUsesInlineMarker(46, 0, true)).assertFalse();
      expect(TeachingCalendarLogic.monthUsesInlineMarker(46, 0, false)).assertTrue();
      expect(TeachingCalendarLogic.monthUsesInlineMarker(24, 1, false)).assertTrue();
    });

    it('month_measured_rows_fill_tall_short_and_large_font_header_capacity', 0, () => {
      for (const height of [120, 240, 360, 456, 720, 1020]) {
        for (const header of [26, 74, 132]) {
          const capacity: number = Math.max(height - 96 - header - 8 - 28, 0);
          const row: number = TeachingCalendarLogic.measuredExpandedMonthCellHeight(height, 96, header);
          expect(row * 6 <= capacity).assertTrue();
          expect(capacity - row * 6 < 6).assertTrue();
        }
      }
      expect(TeachingCalendarLogic.measuredExpandedMonthCellHeight(1020, 96, 26)).assertEqual(143);
      expect(TeachingCalendarLogic.measuredExpandedMonthCellHeight(240, 96, 26)).assertEqual(13);
      expect(TeachingCalendarLogic.measuredExpandedMonthCellHeight(36, 36, 132)).assertEqual(0);
    });

    it('month_short_viewport_keeps_all_sheet_stages_inside_the_available_grid', 0, () => {
      for (const expanded of [0, 13, 46, 93, 143]) {
        const compact: number = TeachingCalendarLogic.measuredCollapsedMonthCellHeight(360, expanded * 6, expanded);
        for (const position of [0, 0.001, 0.5, 1, 1.001, 1.5, 2]) {
          const row: number = TeachingCalendarLogic.monthRowHeight(position, expanded, compact);
          const viewport: number = TeachingCalendarLogic.monthGridViewportHeight(position, 6, row);
          expect(viewport <= expanded * 6).assertTrue();
          expect(row >= 0).assertTrue();
        }
        expect(TeachingCalendarLogic.monthGridViewportHeight(1, 6, compact)).assertEqual(compact * 6);
        expect(TeachingCalendarLogic.monthGridViewportHeight(2, 6, compact)).assertEqual(compact);
        expect(TeachingCalendarLogic.monthGridTranslationY(2, 3, compact)).assertEqual(-3 * compact);
      }
    });

    it('month_details_gap_appears_continuously_and_never_exceeds_remaining_height', 0, () => {
      expect(TeachingCalendarLogic.monthDetailsTopGap(0, 100)).assertEqual(0);
      expect(TeachingCalendarLogic.monthDetailsTopGap(0.001, 100)).assertEqual(0.008);
      expect(TeachingCalendarLogic.monthDetailsTopGap(0.5, 100)).assertEqual(4);
      expect(TeachingCalendarLogic.monthDetailsTopGap(1, 100)).assertEqual(8);
      expect(TeachingCalendarLogic.monthDetailsTopGap(2, 3)).assertEqual(3);
      expect(TeachingCalendarLogic.monthDetailsTopGap(0.5, 0)).assertEqual(0);
      expect(TeachingCalendarLogic.monthDetailsTopGap(-1, 100)).assertEqual(0);
    });

    it('month_progress_has_no_geometry_jump_at_expanded_details_or_selected_week_endpoints', 0, () => {
      const expanded: number = 143;
      const compact: number = TeachingCalendarLogic.measuredCollapsedMonthCellHeight(412, expanded * 6, expanded);
      for (const anchor of [0, 1, 2]) {
        const before: number = Math.max(anchor - 0.001, 0);
        const after: number = Math.min(anchor + 0.001, 2);
        const beforeRow: number = TeachingCalendarLogic.monthRowHeight(before, expanded, compact);
        const afterRow: number = TeachingCalendarLogic.monthRowHeight(after, expanded, compact);
        expect(Math.abs(beforeRow - afterRow) <= 1).assertTrue();
        expect(Math.abs(TeachingCalendarLogic.monthGridViewportHeight(before, 6, beforeRow) -
          TeachingCalendarLogic.monthGridViewportHeight(after, 6, afterRow)) <= 1).assertTrue();
        expect(Math.abs(TeachingCalendarLogic.monthGridTranslationY(before, 3, beforeRow) -
          TeachingCalendarLogic.monthGridTranslationY(after, 3, afterRow)) <= 1).assertTrue();
      }
    });

    it('collapsed_month_scales_with_real_column_width_and_keeps_room_for_details', 0, () => {
      const square: number = TeachingCalendarLogic.measuredCollapsedMonthCellHeight(412, 624, 104);
      expect(square).assertEqual(57);
      const fitted: number = TeachingCalendarLogic.measuredCollapsedMonthCellHeight(412, 350, 58);
      expect(fitted).assertEqual(39);
      expect(TeachingCalendarLogic.monthHasRoomForDetailsDetent(350, fitted)).assertTrue();
      expect(350 - TeachingCalendarLogic.monthGridViewportHeight(1, 6, fitted) >= 112).assertTrue();
      const short: number = TeachingCalendarLogic.measuredCollapsedMonthCellHeight(502, 140, 24);
      expect(short).assertEqual(24);
      expect(TeachingCalendarLogic.monthHasRoomForDetailsDetent(140, short)).assertFalse();
      expect(TeachingCalendarLogic.monthRowHeight(1, 104, square)).assertEqual(square);
      expect(TeachingCalendarLogic.monthGridTranslationY(2, 4, square)).assertEqual(-228);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-282, 0, 6 * (104 - square), 5 * square)).assertEqual(1);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-567, 0, 6 * (104 - square), 5 * square)).assertEqual(2);
    });

    it('month_drag_uses_two_measured_physical_segments_across_anchors', 0, () => {
      expect(TeachingCalendarLogic.monthSheetDragPosition(-161.5, 0, 323, 230)).assertEqual(0.5);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-323, 0, 323, 230)).assertEqual(1);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-438, 0, 323, 230)).assertEqual(1.5);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-553, 0, 323, 230)).assertEqual(2);
      expect(TeachingCalendarLogic.monthSheetDragPosition(115, 1.5, 323, 230)).assertEqual(1);
      expect(TeachingCalendarLogic.monthSheetDragPosition(276.5, 1.5, 323, 230)).assertEqual(0.5);
      for (const start of [0, 0.25, 0.75, 1, 1.25, 1.75, 2]) {
        const startDistance: number = Math.min(start, 1) * 323 + Math.max(start - 1, 0) * 230;
        for (const delta of [-600, -300, -25, 0, 25, 300, 600]) {
          const position: number = TeachingCalendarLogic.monthSheetDragPosition(delta, start, 323, 230);
          const distance: number = Math.min(position, 1) * 323 + Math.max(position - 1, 0) * 230;
          expect(Math.abs(distance - Math.min(Math.max(startDistance - delta, 0), 553)) < 0.001).assertTrue();
        }
      }
    });

    it('month_drag_zero_and_nonfinite_travel_remain_bounded', 0, () => {
      expect(TeachingCalendarLogic.monthSheetDragPosition(-100, 0.5, 0, 0)).assertEqual(0.5);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-115, 0, 0, 230)).assertEqual(1.5);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-1, 1, 323, 0)).assertEqual(2);
      expect(TeachingCalendarLogic.monthSheetDragPosition(1, 1, 0, 230)).assertEqual(0);
      expect(TeachingCalendarLogic.monthSheetDragPosition(Number.NaN, 1, 323, 230)).assertEqual(1);
      expect(TeachingCalendarLogic.monthSheetDragPosition(-1, Number.NaN, Number.NaN, 0)).assertEqual(0);
    });

    it('almanac_translated_label_uses_measured_natural_width_not_fixed_badge_width', 0, () => {
      expect(TeachingCalendarLogic.almanacAdviceLabelWidth(300, 80)).assertEqual(92);
      expect(TeachingCalendarLogic.almanacAdviceLabelWidth(300, 12)).assertEqual(24);
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(300, 80, 1)).assertFalse();
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(160, 80, 1)).assertTrue();
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(160, 12, 1)).assertFalse();
    });

    it('almanac_real_available_width_and_font_scale_choose_wrapped_vertical_layout', 0, () => {
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(120, 80, 1)).assertTrue();
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(300, 128, 1.6)).assertTrue();
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(300, 160, 2)).assertTrue();
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(0, 80, 1)).assertTrue();
      expect(TeachingCalendarLogic.almanacAdviceUsesVertical(300, 80, Number.NaN)).assertFalse();
    });

    it('almanac_remeasurement_tracks_new_label_and_never_exceeds_parent_width', 0, () => {
      for (const width of [0, 24, 120, 160, 300]) {
        for (const measuredLabel of [12, 32, 80, 160, 320]) {
          expect(TeachingCalendarLogic.almanacAdviceLabelWidth(width, measuredLabel) <= width).assertTrue();
        }
      }
      expect(TeachingCalendarLogic.almanacAdviceLabelWidth(300, 32)).assertEqual(44);
      expect(TeachingCalendarLogic.almanacAdviceLabelWidth(300, 80)).assertEqual(92);
      expect(TeachingCalendarLogic.almanacAdviceLabelWidth(120, 160)).assertEqual(120);
    });

    it('animated_target_mode_drives_the_compact_date_strip', 0, () => {
      expect(TeachingCalendarLogic.showsCompactDateStrip(CalendarMode.day)).assertTrue();
      expect(TeachingCalendarLogic.showsCompactDateStrip(CalendarMode.week)).assertTrue();
      expect(TeachingCalendarLogic.showsCompactDateStrip(CalendarMode.month)).assertFalse();
      expect(TeachingCalendarLogic.showsCompactDateStrip(CalendarMode.year)).assertFalse();
      expect(TeachingCalendarLogic.showsCompactWeekAxis(CalendarMode.week)).assertTrue();
      expect(TeachingCalendarLogic.showsCompactWeekAxis(CalendarMode.day)).assertFalse();
      expect(TeachingCalendarLogic.showsCompactWeekAxis(CalendarMode.month)).assertFalse();
    });

    it('expanded_month_events_reserve_last_row_for_overflow', 0, () => {
      expect(TeachingCalendarLogic.monthEventLayout(2, 2)[0]).assertEqual(2);
      expect(TeachingCalendarLogic.monthEventLayout(2, 2)[1]).assertEqual(0);
      expect(TeachingCalendarLogic.monthEventLayout(5, 2)[0]).assertEqual(1);
      expect(TeachingCalendarLogic.monthEventLayout(5, 2)[1]).assertEqual(4);
      expect(TeachingCalendarLogic.monthEventLayout(3, 0)[0]).assertEqual(0);
      expect(TeachingCalendarLogic.monthEventLayout(3, 0)[1]).assertEqual(3);
    });

    it('year_course_density_increases_and_stays_below_one', 0, () => {
      expect(TeachingCalendarLogic.yearCourseOpacity(0)).assertEqual(0);
      let previous: number = -1;
      for (const count of [1, 4, 5, 8, 12]) {
        const value: number = TeachingCalendarLogic.yearCourseOpacity(count);
        expect(value > previous).assertTrue();
        previous = value;
      }
      expect(previous < 1).assertTrue();
    });

    it('month_and_year_deadline_border_priority_is_assignment_then_school_then_other', 0, () => {
      expect(TeachingCalendarLogic.yearDeadlinePriority(1, 3, 5))
        .assertEqual(CalendarYearDeadlinePriority.assignment);
      // 月格与年格共用同一优先级；选中态/today 只改变底色或无 DDL 时的回退边框。
      expect(TeachingCalendarLogic.yearDeadlinePriority(4, 0, 0))
        .assertEqual(CalendarYearDeadlinePriority.assignment);
      expect(TeachingCalendarLogic.yearDeadlinePriority(0, 2, 5))
        .assertEqual(CalendarYearDeadlinePriority.schoolNotice);
      expect(TeachingCalendarLogic.yearDeadlinePriority(0, 0, 4))
        .assertEqual(CalendarYearDeadlinePriority.other);
      expect(TeachingCalendarLogic.yearDeadlinePriority(0, 0, 0))
        .assertEqual(CalendarYearDeadlinePriority.none);
      const allKinds: CalendarYearDeadlinePriority[] =
        TeachingCalendarLogic.yearDeadlineBorderLayers(1, 1, 1);
      expect(allKinds.length).assertEqual(2);
      expect(allKinds[0]).assertEqual(CalendarYearDeadlinePriority.assignment);
      expect(allKinds[1]).assertEqual(CalendarYearDeadlinePriority.schoolNotice);
      const schoolAndOther: CalendarYearDeadlinePriority[] =
        TeachingCalendarLogic.yearDeadlineBorderLayers(0, 1, 1);
      expect(schoolAndOther.length).assertEqual(2);
      expect(schoolAndOther[0]).assertEqual(CalendarYearDeadlinePriority.schoolNotice);
      expect(schoolAndOther[1]).assertEqual(CalendarYearDeadlinePriority.other);
      expect(TeachingCalendarLogic.yearDeadlineBorderLayers(0, 0, 0).length).assertEqual(0);
      expect(TeachingCalendarLogic.showsTodayMarker(true)).assertTrue();
      expect(TeachingCalendarLogic.showsTodayMarker(false)).assertFalse();
    });

    it('only_day_and_week_use_all_day_dialogs_while_month_stays_inline', 0, () => {
      expect(TeachingCalendarLogic.allDayDialogTitle(CalendarMode.week, false))
        .assertEqual('周视图全天日程');
      expect(TeachingCalendarLogic.allDayDialogTitle(CalendarMode.day, false)).assertEqual('全天日程');
      expect(TeachingCalendarLogic.allDayDialogTitle(CalendarMode.week, true))
        .assertEqual('Week All-day Events');
      expect(TeachingCalendarLogic.allDayDialogTitle(CalendarMode.week, AppLanguage.traditionalChinese))
        .assertEqual('周視圖全天日程');
      expect(TeachingCalendarLogic.supportsAllDayDialog(CalendarMode.day)).assertTrue();
      expect(TeachingCalendarLogic.supportsAllDayDialog(CalendarMode.week)).assertTrue();
      expect(TeachingCalendarLogic.supportsAllDayDialog(CalendarMode.month)).assertFalse();
      expect(TeachingCalendarLogic.supportsAllDayDialog(CalendarMode.year)).assertFalse();
    });

    it('day_and_week_top_agenda_share_only_the_selected_date', 0, () => {
      const selected: DateParts = new DateParts(2026, 8, 24);
      expect(TeachingCalendarLogic.timelineCourseSummaryDate(CalendarMode.day, selected)
        .equals(selected)).assertTrue();
      expect(TeachingCalendarLogic.timelineCourseSummaryDate(CalendarMode.week, selected)
        .equals(selected)).assertTrue();
      expect(TeachingCalendarLogic.timelineAgendaSortOrder('holiday')).assertEqual(0);
      expect(TeachingCalendarLogic.timelineAgendaSortOrder('assignment')).assertEqual(1);
      expect(TeachingCalendarLogic.timelineAgendaSortOrder('school_notice')).assertEqual(2);
      expect(TeachingCalendarLogic.timelineAgendaSortOrder('public_deadline')).assertEqual(3);
      expect(TeachingCalendarLogic.agendaDialogChangesSelectedDate(CalendarMode.day)).assertTrue();
      expect(TeachingCalendarLogic.agendaDialogChangesSelectedDate(CalendarMode.month)).assertFalse();
      expect(TeachingCalendarLogic.agendaDialogChangesSelectedDate(CalendarMode.week)).assertFalse();
    });

    it('mode_indicator_and_page_share_forward_then_backward_transition_contract', 0, () => {
      expect(TeachingCalendarLogic.pageTransitionDuration).assertEqual(300);
      const forwardModes: CalendarMode[] = CalendarModeInfo.all;
      for (let index = 0; index < forwardModes.length - 1; index++) {
        expect(TeachingCalendarLogic.modeTransitionDirection(
          forwardModes[index], forwardModes[index + 1])).assertEqual(1);
      }
      const backwardModes: CalendarMode[] = CalendarModeInfo.all.slice().reverse();
      for (let index = 0; index < backwardModes.length - 1; index++) {
        expect(TeachingCalendarLogic.modeTransitionDirection(
          backwardModes[index], backwardModes[index + 1])).assertEqual(-1);
      }
      const forwardOffsets: CalendarPageTransitionOffsets =
        TeachingCalendarLogic.pageTransitionOffsets(1, 320);
      expect(forwardOffsets.incomingStartX).assertEqual(320);
      expect(forwardOffsets.outgoingEndX).assertEqual(-320);
      const backwardOffsets: CalendarPageTransitionOffsets =
        TeachingCalendarLogic.pageTransitionOffsets(-1, 320);
      expect(backwardOffsets.incomingStartX).assertEqual(-320);
      expect(backwardOffsets.outgoingEndX).assertEqual(320);
    });

    it('favorite_management_hides_only_the_phone_navigation', 0, () => {
      expect(AppSectionInfo.showsPhoneNavigation(AppSection.settings, true)).assertFalse();
      expect(AppSectionInfo.showsPhoneNavigation(AppSection.settings, false)).assertTrue();
      expect(AppSectionInfo.showsPhoneNavigation(AppSection.calendar, true)).assertTrue();
    });

    it('expanded_month_grid_reserves_chips_for_courses_only', 0, () => {
      expect(TeachingCalendarLogic.expandedMonthGridShowsChip('course')).assertTrue();
      expect(TeachingCalendarLogic.expandedMonthGridShowsChip('holiday')).assertFalse();
      expect(TeachingCalendarLogic.expandedMonthGridShowsChip('assignment')).assertFalse();
      expect(TeachingCalendarLogic.expandedMonthGridShowsChip('school_notice')).assertFalse();
      expect(TeachingCalendarLogic.expandedMonthGridShowsChip('public_deadline')).assertFalse();
    });

    it('expanded_all_day_cards_show_time_and_route_link_or_details', 0, () => {
      expect(TeachingCalendarLogic.allDayTimeLabel('2026-08-24T23:59:00+08:00'))
        .assertEqual('23:59');
      expect(TeachingCalendarLogic.allDayTimeLabel('2026-08-24 08:05:00'))
        .assertEqual('08:05');
      expect(TeachingCalendarLogic.allDayTimeLabel('', 'All-day')).assertEqual('All-day');
      expect(TeachingCalendarLogic.allDayCardAction('https://example.com/event'))
        .assertEqual('link');
      expect(TeachingCalendarLogic.allDayCardAction(null)).assertEqual('details');
    });

    it('expanded_year_detail_has_a_bounded_scrollable_viewport', 0, () => {
      expect(TeachingCalendarLogic.expandedYearDetailScrollHeight(300)).assertEqual(240);
      expect(TeachingCalendarLogic.expandedYearDetailScrollHeight(700)).assertEqual(364);
      expect(TeachingCalendarLogic.expandedYearDetailScrollHeight(1200)).assertEqual(420);
      expect(TeachingCalendarLogic.expandedYearDetailPanelHeight(300)).assertEqual(268);
      expect(TeachingCalendarLogic.expandedYearDetailPanelHeight(700)).assertEqual(472);
      expect(TeachingCalendarLogic.expandedYearDetailPanelHeight(1200)).assertEqual(528);
    });

    it('expanded_year_detail_stays_near_its_anchor_and_clamps_to_viewport', 0, () => {
      const below: CalendarPopoverPosition = TeachingCalendarLogic.expandedYearDetailPosition(
        220, 120, 1200, 800, 320, 472);
      expect(below.x).assertEqual(60);
      expect(below.y).assertEqual(130);

      const right: CalendarPopoverPosition = TeachingCalendarLogic.expandedYearDetailPosition(
        1180, 120, 1200, 800, 320, 472);
      expect(right.x).assertEqual(864);
      expect(right.y).assertEqual(130);

      const above: CalendarPopoverPosition = TeachingCalendarLogic.expandedYearDetailPosition(
        620, 760, 1200, 800, 320, 472);
      expect(above.x).assertEqual(460);
      expect(above.y).assertEqual(278);

      const clamped: CalendarPopoverPosition = TeachingCalendarLogic.expandedYearDetailPosition(
        4, 150, 760, 300, 320, 268);
      expect(clamped.x).assertEqual(16);
      expect(clamped.y).assertEqual(16);
      expect(clamped.y + 268).assertEqual(284);
    });

    it('calendar_viewport_preloader_caches_current_and_adjacent_months', 0, () => {
      const selected: DateParts = new DateParts(2026, 1, 31);
      const month: CalendarViewportPreloadPlan =
        CalendarViewportPreloadPlanner.plan(CalendarMode.month, selected);
      expect(month.markerDays.length).assertEqual(42);
      expect(month.holidayYears.includes(2026)).assertTrue();
      const year: CalendarViewportPreloadPlan =
        CalendarViewportPreloadPlanner.plan(CalendarMode.year, selected);
      expect(year.markerDays.length).assertEqual(365);

      const controller: CalendarViewportPreloadController =
        new CalendarViewportPreloadController(8);
      const probe: CalendarPreloadProbe = new CalendarPreloadProbe();
      const session: TeachingCalendarSession = new TeachingCalendarSession();
      session.selectDate(selected);
      const firstWindow: DateParts[] = [session.selectedDate,
        session.monthNavigationDestination(-1), session.monthNavigationDestination(1)];
      for (const date of firstWindow) {
        controller.prewarm(probe, CalendarMode.month, date);
      }
      expect(probe.calls).assertEqual(3);
      expect(probe.markerCount).assertEqual(42);
      expect(probe.selectedDateKeys.includes('2025-12-31')).assertTrue();
      expect(probe.selectedDateKeys.includes('2026-01-31')).assertTrue();
      expect(probe.selectedDateKeys.includes('2026-02-28')).assertTrue();

      session.commitMonthNavigation(session.monthNavigationDestination(1));
      const committedWindow: DateParts[] = [session.selectedDate,
        session.monthNavigationDestination(-1), session.monthNavigationDestination(1)];
      for (const date of committedWindow) {
        controller.prewarm(probe, CalendarMode.month, date);
      }
      // 2 月提交后，1/2 月都已预热，只新增恢复锚点的 3 月 31 日。
      expect(probe.calls).assertEqual(4);
      expect(probe.selectedDateKeys.includes('2026-03-31')).assertTrue();

      for (const date of committedWindow) {
        controller.prewarm(probe, CalendarMode.month, date, true);
      }
      // 来源开关变化时 refresh 仍强制重跑当前与两个相邻月。
      expect(probe.calls).assertEqual(7);

      const bounded: CalendarViewportPreloadController =
        new CalendarViewportPreloadController(2);
      const boundedProbe: CalendarPreloadProbe = new CalendarPreloadProbe();
      bounded.prewarm(boundedProbe, CalendarMode.month, new DateParts(2026, 1, 1));
      bounded.prewarm(boundedProbe, CalendarMode.month, new DateParts(2026, 2, 1));
      bounded.prewarm(boundedProbe, CalendarMode.month, new DateParts(2026, 3, 1));
      bounded.prewarm(boundedProbe, CalendarMode.month, new DateParts(2026, 1, 1));
      expect(boundedProbe.calls).assertEqual(4);
    });

    it('week_column_selection_stays_behind_course_pointer_targets', 0, () => {
      expect(MobileCalendarTimelineLayout.columnSelectionLayerZ <
        MobileCalendarTimelineLayout.courseBlockLayerZ).assertTrue();
      expect(MobileCalendarTimelineLayout.columnTapSelectsDay(false)).assertTrue();
      expect(MobileCalendarTimelineLayout.columnTapSelectsDay(true)).assertFalse();
    });

    it('expanded_tablet_week_matches_macos_timeline_metrics', 0, () => {
      expect(MobileCalendarTimelineLayout.expandedHourAxisWidth).assertEqual(52);
      expect(MobileCalendarTimelineLayout.expandedSlotAxisWidth).assertEqual(104);
      expect(MobileCalendarTimelineLayout.expandedAxisWidth()).assertEqual(156);
      expect(MobileCalendarTimelineLayout.expandedHourHeight).assertEqual(64);
      expect(MobileCalendarTimelineLayout.expandedHeaderHeight).assertEqual(72);
      expect(MobileCalendarTimelineLayout.expandedMinimumDayWidth).assertEqual(118);
      expect(MobileCalendarTimelineLayout.fittedDayWidth(1050, 7)).assertEqual(150);
      expect(MobileCalendarTimelineLayout.fittedDayWidth(700, 7) * 7).assertEqual(700);
      expect(MobileCalendarTimelineLayout.expandedAllDayRowCount(0)).assertEqual(0);
      expect(MobileCalendarTimelineLayout.expandedAllDayRowCount(2)).assertEqual(2);
      expect(MobileCalendarTimelineLayout.expandedAllDayRowCount(4)).assertEqual(3);
      expect(MobileCalendarTimelineLayout.expandedVisibleAllDayEventCount(3)).assertEqual(3);
      expect(MobileCalendarTimelineLayout.expandedVisibleAllDayEventCount(4)).assertEqual(2);
      expect(MobileCalendarTimelineLayout.expandedHiddenAllDayEventCount(4)).assertEqual(2);
      expect(MobileCalendarTimelineLayout.expandedDayHeaderTitle(
        new DateParts(2026, 8, 31), false)).assertEqual('8/31 周一');
      expect(MobileCalendarTimelineLayout.expandedDayHeaderTitle(
        new DateParts(2026, 8, 31), true)).assertEqual('8/31 Mon');
    });

    it('timeline_course_title_leaves_room_for_wrapped_time', 0, () => {
      // A 38vp phone week card with two 10vp time lines, 4vp padding and 1vp gap.
      expect(MobileCalendarTimelineLayout.courseTitleLineLimit(38, 12, 25)).assertEqual(1);
      expect(MobileCalendarTimelineLayout.courseTitleLineLimit(48, 12, 25)).assertEqual(1);
      expect(MobileCalendarTimelineLayout.courseTitleLineLimit(49, 12, 25)).assertEqual(2);
      expect(MobileCalendarTimelineLayout.courseTitleLineLimit(68, 12, 31)).assertEqual(3);
      expect(MobileCalendarTimelineLayout.courseTitleLineLimit(120, 12, 31)).assertEqual(3);
    });

    it('timeline_minute_and_metadata_helpers', 0, () => {
      expect(CalendarTimelineLogic.minuteOf('09:50')).assertEqual(9 * 60 + 50);
      expect(CalendarTimelineLogic.minuteOf('24:00')).assertNull();
      expect(CalendarTimelineLogic.position(7 * 60 + 59)).assertEqual(0);
      expect(CalendarTimelineLogic.position(15 * 60)).assertEqual(0.5);
      expect(CalendarTimelineLogic.position(22 * 60 + 1)).assertEqual(1);
      const course: Course = new Course('m', '数据挖掘', '徐思雅', '教三楼-3-335', '1-16',
        [1], [], 1, 2, 4, '3-5节', '09:50-12:15');
      expect(CalendarTimelineLogic.courseMetadata(course))
        .assertEqual('教三楼-3-335 · 教师：徐思雅');
      expect(CalendarTimelineLogic.courseMetadata(course, 'Instructor: '))
        .assertEqual('教三楼-3-335 · Instructor: 徐思雅');
      const nonHourly: number[] = CalendarTimelineLogic.nonHourlyCourseBoundaryMinutes();
      expect(nonHourly.includes(13 * 60 + 45)).assertTrue();
      expect(nonHourly.includes(13 * 60)).assertFalse();
      expect(nonHourly.includes(8 * 60 + 45)).assertTrue();
    });
  });
}
