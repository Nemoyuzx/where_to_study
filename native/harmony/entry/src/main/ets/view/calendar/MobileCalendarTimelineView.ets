// 移动端日历时间线，以原生 Android CalendarTimelineView.kt 为基准。
// 08:00–22:00，每小时 72vp，共 1008vp；左侧小时轴 + 网格线 + 课程块 +
// 当前时间红线。用普通组件定位代替 Canvas，避免画布 API 的平台差异。
import { Course, SlotMetadata } from '../../common/Models';
import { ScheduleLogic } from '../../common/ScheduleLogic';
import { PersonalActivity } from '../../common/PersonalActivity';
import { DateParts, StrictDates } from '../../common/StrictDates';
import { AppTheme } from '../../common/AppTheme';
import { CalendarTypography } from '../../common/CalendarTypography';
import { AppLanguage } from '../../common/AppLocalization';
import { AppModel } from '../../model/AppModel';
import { CalendarCourseSelection, CalendarSelectionEntry, CalendarSelectionKind } from '../../common/CalendarCourseSelection';
import { DeviceState } from '../../common/DeviceState';
import { CalendarFormatters, CalendarTimelineActivity, CalendarTimelineDay, CalendarTimelineLogic, CalendarTimelineSharedPlacement } from './CalendarLogic';
import { CalendarCourseworkItem, CalendarDeadlineMoment, CalendarDeadlineBadge, CalendarDeadlineMoments } from './CalendarCourseworkProjection';
import { SharedCalendarBlock, SharedCalendarCourse, SharedCalendarProjection } from './SharedCalendarProjection';
import { SharedCalendarCourseList } from './SharedCalendarCourseList';
import { CourseBreakAxisLayout, CourseBreakAxisMarker } from './CourseBreakAxisLayout';
import { CoursePeriodEndList } from './CoursePeriodEndList';
import { CoursePeriodGuideView } from './CoursePeriodGuideView';

export class MobileCalendarTimelineLayout {
  static readonly startMinute: number = 8 * 60;
  static readonly endMinute: number = 22 * 60;
  static readonly hourHeight: number = 72;
  static readonly axisWidth: number = 48;
  static readonly compactAxisLineStub: number = 6;
  static readonly columnSelectionLayerZ: number = 1;
  static readonly courseBlockLayerZ: number = 3;
  static readonly activityMinimumHeight: number = 20;
  static readonly activityVerticalInset: number = 1;
  static readonly expandedHourAxisWidth: number = 52;
  static readonly expandedSlotAxisWidth: number = 104;
  static readonly expandedAxisWidthValue: number =
    MobileCalendarTimelineLayout.expandedHourAxisWidth +
    MobileCalendarTimelineLayout.expandedSlotAxisWidth;
  static readonly expandedHourHeight: number = 64;
  static readonly expandedHeaderHeight: number = 72;
  static readonly expandedAllDayRowHeight: number = 22;
  static readonly expandedMaximumAllDayRows: number = 3;
  static readonly expandedMinimumDayWidth: number = 118;
  static readonly timelineHeight: number =
    (MobileCalendarTimelineLayout.endMinute - MobileCalendarTimelineLayout.startMinute) / 60 *
    MobileCalendarTimelineLayout.hourHeight;

  static hours(): number[] {
    const result: number[] = [];
    for (let hour = 8; hour <= 22; hour++) {
      result.push(hour);
    }
    return result;
  }

  static timeBounds(days: CalendarTimelineDay[]): number[] {
    let start: number = MobileCalendarTimelineLayout.startMinute;
    let end: number = MobileCalendarTimelineLayout.endMinute;
    for (const day of days) {
      for (const course of day.courses) {
        if (ScheduleLogic.hasTime(course)) {
          start = Math.min(start, Math.floor((ScheduleLogic.startMinute(course) ?? start) / 60) * 60);
          end = Math.max(end, Math.ceil((ScheduleLogic.endMinute(course) ?? end) / 60) * 60);
        }
      }
      for (const activity of day.timedActivities) {
        start = Math.min(start, Math.floor(activity.startMinute / 60) * 60);
        end = Math.max(end, Math.ceil(activity.endMinute / 60) * 60);
      }
      for (const block of day.sharedBlocks) {
        start = Math.min(start, Math.floor(block.startMinute / 60) * 60);
        end = Math.max(end, Math.ceil(block.endMinute / 60) * 60);
      }
    }
    return [start, end];
  }

  static activityFooterHeight(days: CalendarTimelineDay[], endMinute: number, hourHeight: number): number {
    let footerHeight: number = 0;
    for (const day of days) {
      const lastActivity: CalendarTimelineActivity | undefined = day.timedActivities[day.timedActivities.length - 1];
      if (lastActivity !== undefined) {
        const heightUntilAxisEnd: number = (endMinute - lastActivity.startMinute) / 60 * hourHeight;
        footerHeight = Math.max(footerHeight, MobileCalendarTimelineLayout.activityMinimumHeight +
          MobileCalendarTimelineLayout.activityVerticalInset - heightUntilAxisEnd);
      }
    }
    return Math.ceil(footerHeight);
  }

  static yPosition(minute: number): number {
    const clamped: number = Math.min(Math.max(minute, MobileCalendarTimelineLayout.startMinute),
      MobileCalendarTimelineLayout.endMinute);
    return (clamped - MobileCalendarTimelineLayout.startMinute) / 60 *
      MobileCalendarTimelineLayout.hourHeight;
  }

  static initialVisibleHour(currentHour: number, includesToday: boolean): number {
    return 8;
  }

  static columnTapSelectsDay(insideCourseBlock: boolean): boolean {
    return !insideCourseBlock;
  }

  static expandedAxisWidth(): number {
    return MobileCalendarTimelineLayout.expandedAxisWidthValue;
  }

  // 周视图没有独立的横向滚动同步层，七个日期列必须共同平分真实视口，
  // 否则强制最小列宽会把星期日裁出右边界。
  static fittedDayWidth(viewportWidth: number, dayCount: number): number {
    return Math.max(viewportWidth, 1) / Math.max(dayCount, 1);
  }

  static courseTitleLineLimit(height: number, lineHeight: number, reservedHeight: number): number {
    return Math.max(1, Math.min(3, Math.floor((height - reservedHeight) / lineHeight)));
  }

  static expandedAllDayRowCount(maximumEventCount: number): number {
    return Math.min(Math.max(Math.floor(maximumEventCount), 0),
      MobileCalendarTimelineLayout.expandedMaximumAllDayRows);
  }

  static expandedVisibleAllDayEventCount(eventCount: number): number {
    const count: number = Math.max(Math.floor(eventCount), 0);
    return count <= MobileCalendarTimelineLayout.expandedMaximumAllDayRows ? count :
      MobileCalendarTimelineLayout.expandedMaximumAllDayRows - 1;
  }

  static expandedHiddenAllDayEventCount(eventCount: number): number {
    return Math.max(Math.floor(eventCount) -
      MobileCalendarTimelineLayout.expandedVisibleAllDayEventCount(eventCount), 0);
  }

  static expandedDayHeaderTitle(day: DateParts, language: AppLanguage | boolean): string {
    return day.month.toString() + '/' + day.day.toString() + ' ' +
      CalendarFormatters.weekdayLabel(day, language);
  }

}

// macOS CalendarTimelineView 的无状态日期头。PC 把它与全天行固定在纵向
// Scroll 上方，三段共享同一日期区宽度，不重复创建时间刷新定时器。
@ComponentV2
export struct ExpandedCalendarTimelineDayHeaderView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param days: CalendarTimelineDay[] = [];
  @Param selectedDate: DateParts = StrictDates.todayParts();
  @Param dayAreaWidth: number = 700;
  @Event onSelectDay: (day: DateParts) => void = () => {
  };

  private dayWidthValue(): number {
    return MobileCalendarTimelineLayout.fittedDayWidth(
      this.dayAreaWidth, Math.max(this.days.length, 1));
  }

  private sharedCountOn(date: DateParts): number {
    return this.days.find((item: CalendarTimelineDay) => item.date.equals(date))?.sharedCourses.length ?? 0;
  }

  build() {
    Row({ space: 0 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Row({ space: 0 }) {
          Text(this.model.text('整点'))
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.secondaryText())
            .textAlign(TextAlign.Center)
            .width(MobileCalendarTimelineLayout.expandedHourAxisWidth)
          Text(this.model.text('课程节次'))
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.secondaryText())
            .textAlign(TextAlign.Center)
            .width(MobileCalendarTimelineLayout.expandedSlotAxisWidth)
        }
        .width(MobileCalendarTimelineLayout.expandedAxisWidth())
        .height(MobileCalendarTimelineLayout.expandedHeaderHeight)
        .justifyContent(FlexAlign.Center)
        Divider()
          .vertical(true)
          .strokeWidth(1)
          .color(AppTheme.border())
          .height(MobileCalendarTimelineLayout.expandedHeaderHeight)
          .position({ x: MobileCalendarTimelineLayout.expandedHourAxisWidth, y: 0 })
      }
      .width(MobileCalendarTimelineLayout.expandedAxisWidth())
      .height(MobileCalendarTimelineLayout.expandedHeaderHeight)
      .backgroundColor(AppTheme.background())
      .border({ width: { bottom: 1, right: 1 }, color: AppTheme.border() })
      .id('calendar.expanded.timeline-axis-header')

      ForEach(this.days, (day: CalendarTimelineDay, index: number) => {
        Column({ space: 5 }) {
          Text(MobileCalendarTimelineLayout.expandedDayHeaderTitle(day.date, this.model.resolvedLanguage()))
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(day.date.equals(this.selectedDate) ? AppTheme.onPrimary() : AppTheme.text())
            .maxLines(1)
          Text(day.courses.length === 0 && this.sharedCountOn(day.date) > 0 ?
            SharedCalendarProjection.noPersonalClasses(this.model.resolvedLanguage()) :
            this.model.text(day.courses.length === 0 ? '无课' : day.courses.length.toString() + ' 门课'))
            .fontSize(10)
            .fontColor(day.date.equals(this.selectedDate) ? AppTheme.onPrimary() :
              (day.courses.length > 0 ? AppTheme.primary() : AppTheme.secondaryText()))
            .maxLines(1)
          if (this.sharedCountOn(day.date) > 0) {
            Text(SharedCalendarProjection.countLabel(this.sharedCountOn(day.date),
              this.model.resolvedLanguage()))
              .fontSize(10)
              .fontColor(day.date.equals(this.selectedDate) ? AppTheme.onPrimary() : AppTheme.secondaryText())
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (day.date.equals(StrictDates.todayParts())) {
            Column()
              .width('calc(100% - 12vp)')
              .height(3)
              .backgroundColor(AppTheme.nowIndicator())
              .position({ x: 6, y: MobileCalendarTimelineLayout.expandedHeaderHeight - 3 })
          }
        }
        .width(this.dayWidthValue())
        .height(MobileCalendarTimelineLayout.expandedHeaderHeight)
        .padding({ left: 4, right: 4 })
        .justifyContent(FlexAlign.Center)
        .border({ width: { left: 1, bottom: 1 }, color: AppTheme.border() })
        .backgroundColor(day.date.equals(this.selectedDate) ?
          AppTheme.selectedDate() : AppTheme.background())
        .id('calendar.expanded.day-header.' + index.toString())
        .onClick(() => {
          this.onSelectDay(day.date);
        })
      }, (day: CalendarTimelineDay) => 'expanded-day-head.' +
        StrictDates.formatDateParts(day.date))
    }
    .width('100%')
    .height(MobileCalendarTimelineLayout.expandedHeaderHeight)
  }
}

export class CoursePlacement {
  readonly course: Course;
  readonly track: number;
  readonly breakMinutes: number[];

  constructor(course: Course, track: number) {
    this.course = course;
    this.track = track;
    this.breakMinutes = ScheduleLogic.courseBreakMinutes(course);
  }
}

@ComponentV2
export struct MobileCalendarTimelineView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param days: CalendarTimelineDay[] = [];
  @Param selectedDate: DateParts = StrictDates.todayParts();
  @Param showsWeekColumns: boolean = false;
  // 宽屏（平板/PC）形态直接使用 macOS CalendarTimelineView 的轴和小时规格。
  @Param expanded: boolean = false;
  // 宽屏父级为日期头、全天行和主体测量一次共同的日期区宽度；0 表示手机端自测。
  @Param fixedDayAreaWidth: number = 0;
  // 各天课程布局缓存（BUG-046 修复）：由父组件在构造 days 时一次算好。
  @Param placements: Map<string, CoursePlacement[]> = new Map<string, CoursePlacement[]>();
  @Param coursework: Map<string, CalendarCourseworkItem[]> = new Map<string, CalendarCourseworkItem[]>();
  @Param sharedInteractionEnabled: boolean = true;
  @Param courseSelection: CalendarCourseSelection = new CalendarCourseSelection();
  @Event onEditActivity: (activity: PersonalActivity) => void = () => {};
  @Event onOpenCoursework: (item: CalendarCourseworkItem, day: DateParts) => void = () => {};
  @Event onMoreCoursework: (items: CalendarCourseworkItem[], day: DateParts) => void = () => {};
  @Event onSelectDay: (day: DateParts) => void = () => {
  };
  @Local nowEpochMs: number = Date.now();
  @Local viewportWidth: number = 300;
  @Local sharedDetailsVisible: boolean = false;
  @Local sharedDetailsEntries: SharedCalendarCourse[] = [];
  @Local sharedDetailsDate: DateParts = StrictDates.todayParts();
  @Local courseDetails: Course | null = null;
  private readonly isPc: boolean = DeviceState.isPc2in1();
  private scroller: Scroller = new Scroller();
  private timerId: number = -1;
  private viewVisible: boolean = true;
  private axisStartMinute(): number {
    return this.timeBounds()[0];
  }

  private axisEndMinute(): number {
    return this.timeBounds()[1];
  }

  private moments(day: CalendarTimelineDay): CalendarDeadlineMoment[] {
    return CalendarDeadlineMoments.groups(this.dayKey(day), this.coursework.get(this.dayKey(day)) ?? []);
  }

  private timeBounds(): number[] {
    let bounds: number[] = MobileCalendarTimelineLayout.timeBounds(this.days);
    for (const day of this.days) { bounds = CalendarDeadlineMoments.bounds(bounds, this.moments(day)); }
    return bounds;
  }

  private badges(day: CalendarTimelineDay): CalendarDeadlineBadge[] {
    return CalendarDeadlineMoments.badges(this.moments(day), this.axisStartMinute(), this.bodyHeight(), this.hourHeight(),
      this.placementsOf(day).map((placement: CoursePlacement): number =>
        this.yPos(ScheduleLogic.startMinute(placement.course) ?? this.axisStartMinute())).concat(
        day.sharedBlocks.map((block: SharedCalendarBlock): number => this.yPos(block.startMinute))).concat(
        day.timedActivities.map((placement: CalendarTimelineActivity): number => this.yPos(placement.startMinute))));
  }

  private hours(): number[] {
    const result: number[] = [];
    for (let hour: number = this.axisStartMinute() / 60; hour <= this.axisEndMinute() / 60; hour++) {
      result.push(hour);
    }
    return result;
  }

  @Computed
  get axisBreakMarkers(): CourseBreakAxisMarker[] {
    const minutes: number[] = [];
    for (const day of this.days) {
      for (const placement of this.placementsOf(day)) {
        for (const minute of placement.breakMinutes) { minutes.push(minute); }
      }
      for (const block of day.sharedBlocks) {
        for (const minute of block.breakMinutes) { minutes.push(minute); }
      }
    }
    return CourseBreakAxisLayout.markers(minutes, this.axisStartMinute(), this.axisEndMinute(),
      this.hourHeight(), this.bodyHeight(), this.isNowVisible() ? this.shanghaiMinuteOfDay() : null);
  }

  aboutToAppear(): void {
    this.startTimerIfNeeded();
  }

  aboutToDisappear(): void {
    this.stopTimer();
  }

  @Monitor('days')
  onTimelineDaysChanged(): void {
    if (!this.sharedDetailsVisible) { return; }
    const selected: Course | null = this.courseDetails;
    if (selected !== null) {
      const current: Course | undefined = this.days.find((day: CalendarTimelineDay) =>
        day.date.equals(this.sharedDetailsDate))?.courses.find((course: Course) =>
        course.id === selected.id && course.startSlot === selected.startSlot && course.endSlot === selected.endSlot);
      if (current === undefined) { this.sharedDetailsVisible = false; }
      else { this.courseDetails = current; }
      return;
    }
    const displayed: Set<string> = new Set<string>(
      this.sharedDetailsEntries.map((entry: SharedCalendarCourse) => entry.id));
    const current: SharedCalendarCourse[] = this.sharedCoursesOn(this.sharedDetailsDate)
      .filter((entry: SharedCalendarCourse) => displayed.has(entry.id));
    if (current.length === 0) { this.sharedDetailsVisible = false; }
    this.sharedDetailsEntries = current;
  }

  // BUG-052 修复：标签页不可见时暂停 30 秒刷新定时器，避免后台空转。
  private startTimerIfNeeded(): void {
    if (this.timerId >= 0 || !this.viewVisible) {
      return;
    }
    this.timerId = setInterval(() => {
      this.nowEpochMs = Date.now();
    }, 30000);
  }

  private stopTimer(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private placementsOf(day: CalendarTimelineDay): CoursePlacement[] {
    return this.placements.get(this.dayKey(day)) ?? [];
  }

  private dayCount(): number {
    return Math.max(this.days.length, 1);
  }

  private dayWidthValue(): number {
    return MobileCalendarTimelineLayout.fittedDayWidth(this.viewportWidthValue(), this.dayCount());
  }

  private axisWidth(): number {
    if (!this.expanded) {
      return MobileCalendarTimelineLayout.axisWidth;
    }
    return MobileCalendarTimelineLayout.expandedAxisWidth();
  }

  private hourAxisWidth(): number {
    return this.expanded ? MobileCalendarTimelineLayout.expandedHourAxisWidth : 48;
  }

  private slotAxisWidth(): number {
    if (!this.expanded) {
      return 0;
    }
    return MobileCalendarTimelineLayout.expandedSlotAxisWidth;
  }

  private hourHeight(): number {
    if (!this.expanded) {
      return MobileCalendarTimelineLayout.hourHeight;
    }
    return MobileCalendarTimelineLayout.expandedHourHeight;
  }

  private bodyHeight(): number {
    const bounds: number[] = this.timeBounds();
    const hourHeight: number = this.hourHeight();
    return (bounds[1] - bounds[0]) / 60 * hourHeight +
      MobileCalendarTimelineLayout.activityFooterHeight(this.days, bounds[1], hourHeight);
  }

  private totalHeight(): number {
    return this.bodyHeight() + (this.showSelectedSharedAction() ? 36 : 0);
  }

  private selectedSharedCourses(): SharedCalendarCourse[] {
    return this.sharedCoursesOn(this.selectedDate);
  }

  private sharedCoursesOn(date: DateParts): SharedCalendarCourse[] {
    const day: CalendarTimelineDay | undefined = this.days.find(
      (item: CalendarTimelineDay) => item.date.equals(date));
    return day?.sharedCourses ?? [];
  }

  private showSelectedSharedAction(): boolean {
    return !this.expanded && this.selectedSharedCourses().length > 0;
  }

  private openSharedDetails(date: DateParts, entries: SharedCalendarCourse[]): void {
    if (!this.sharedInteractionEnabled || entries.length === 0) { return; }
    this.courseDetails = null;
    this.sharedDetailsDate = date;
    this.sharedDetailsEntries = entries;
    this.sharedDetailsVisible = true;
  }

  private viewportWidthValue(): number {
    return this.fixedDayAreaWidth > 0 ? this.fixedDayAreaWidth : this.viewportWidth;
  }

  private yPos(minute: number): number {
    const clamped: number = Math.min(Math.max(minute, this.axisStartMinute()), this.axisEndMinute());
    return (clamped - this.axisStartMinute()) / 60 * this.hourHeight();
  }

  private shanghaiMinuteOfDay(): number {
    const shanghaiMs: number = (this.nowEpochMs + 8 * 3600 * 1000) % 86400000;
    return Math.floor(shanghaiMs / 60000);
  }

  private includesToday(): boolean {
    const today: DateParts = StrictDates.todayParts();
    for (const day of this.days) {
      if (day.date.equals(today)) {
        return true;
      }
    }
    return false;
  }

  // 为各天一次计算课程布局（BUG-046 修复）。
  static placementsFor(days: CalendarTimelineDay[]): Map<string, CoursePlacement[]> {
    const result: Map<string, CoursePlacement[]> = new Map<string, CoursePlacement[]>();
    for (const day of days) {
      result.set(StrictDates.formatDateParts(day.date),
        MobileCalendarTimelineView.placeCourses(day.courses));
    }
    return result;
  }

  static placeCourses(courses: Course[]): CoursePlacement[] {
    const sorted: Course[] = courses.filter((course: Course) => ScheduleLogic.hasTime(course))
      .sort((lhs: Course, rhs: Course) => {
      if (ScheduleLogic.startMinute(lhs) !== ScheduleLogic.startMinute(rhs)) {
        return (ScheduleLogic.startMinute(lhs) ?? 0) - (ScheduleLogic.startMinute(rhs) ?? 0);
      }
      if (ScheduleLogic.endMinute(lhs) !== ScheduleLogic.endMinute(rhs)) {
        return (ScheduleLogic.endMinute(lhs) ?? 0) - (ScheduleLogic.endMinute(rhs) ?? 0);
      }
      return lhs.name < rhs.name ? -1 : (lhs.name > rhs.name ? 1 : 0);
    });
    const trackEnds: number[] = [];
    const result: CoursePlacement[] = [];
    for (const course of sorted) {
      let track: number = -1;
      for (let i = 0; i < trackEnds.length; i++) {
        if (trackEnds[i] <= (ScheduleLogic.startMinute(course) ?? 0)) {
          track = i;
          break;
        }
      }
      if (track < 0) {
        track = trackEnds.length;
        trackEnds.push(ScheduleLogic.endMinute(course) ?? 0);
      } else {
        trackEnds[track] = ScheduleLogic.endMinute(course) ?? 0;
      }
      result.push(new CoursePlacement(course, track));
    }
    return result;
  }

  build() {
    Column() {
      if (this.showSelectedSharedAction()) {
        Button(SharedCalendarProjection.countLabel(this.selectedSharedCourses().length, this.model.resolvedLanguage()))
          .type(ButtonType.Normal)
          .fontSize(12)
          .fontColor(AppTheme.text())
          .backgroundColor(AppTheme.surfaceVariant())
          .width('100%')
          .height(36)
          .borderRadius(6)
          .enabled(this.sharedInteractionEnabled)
          .id('calendar.shared.selected-day-action')
          .onClick(() => this.openSharedDetails(this.selectedDate, this.selectedSharedCourses()))
      }
      Stack({ alignContent: Alignment.TopStart }) {
        // 左侧整点/节次轴与日期网格使用同一组线型；先画线、后画标签，
        // 保证平板和 PC 宽屏不会只在右侧日期列看到网格。
        ForEach(this.hours(), (hour: number) => {
          Divider()
            .strokeWidth(this.expanded ? 1 : 0.5)
            .color(AppTheme.border())
            .width(this.expanded ? this.axisWidth() : MobileCalendarTimelineLayout.compactAxisLineStub)
            .position({
              x: this.expanded ? 0 : this.hourAxisWidth() - MobileCalendarTimelineLayout.compactAxisLineStub,
              y: this.yPos(hour * 60)
            })
        }, (hour: number) => 'axis-hour-line.' + hour.toString())
        if (this.expanded) {
          ForEach(CalendarTimelineLogic.nonHourlyCourseBoundaryMinutes(), (minute: number) => {
            Column()
              .width(this.slotAxisWidth())
              .height(2)
              .border({
                width: { top: this.expanded ? 0.7 : 1.2 },
                color: AppTheme.secondaryText(),
                style: BorderStyle.Dashed
              })
              .opacity(this.expanded ? 0.30 : 0.56)
              .position({ x: this.hourAxisWidth(), y: this.yPos(minute) })
          }, (minute: number) => 'axis-slot-line.' + minute.toString())
        }

        // 整点、课中下课时间和当前时间共用左侧小时轴。
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(this.hours(), (hour: number) => {
            if (!this.hourLabelObscured(hour)) {
              Stack({ alignContent: Alignment.Center }) {
                Text(CalendarFormatters.hourLabel(hour))
                  .fontSize(CalendarTypography.fontSize(this.expanded ? 10 : 9, this.isPc))
                  .fontColor(AppTheme.secondaryText())
              }
              .width(this.hourAxisWidth() - 8)
              .height(CourseBreakAxisLayout.labelHeight)
              .position({ x: 0, y: this.axisHourLabelCenter(hour) - CourseBreakAxisLayout.labelHeight / 2 })
            }
          }, (hour: number) => 'hour-label.' + hour.toString())
          ForEach(this.axisBreakMarkers, (marker: CourseBreakAxisMarker) => {
            this.breakAxisMarker(marker)
          }, (marker: CourseBreakAxisMarker) => marker.minute.toString() + '|' + marker.tickY.toString() + '|' +
            (marker.labelY ?? -1).toString() + '|' + AppTheme.colorKey())
          if (this.isNowVisible()) {
            Text(this.timeLabel(this.shanghaiMinuteOfDay()))
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppTheme.onPrimary())
              .width(40)
              .height(CourseBreakAxisLayout.clockHeight)
              .textAlign(TextAlign.Center)
              .borderRadius(9)
              .backgroundColor(AppTheme.nowIndicator())
              .position({ x: 4, y: this.axisClockCenter() - CourseBreakAxisLayout.clockHeight / 2 })
          }
        }
        .width(this.hourAxisWidth())
        .height(this.bodyHeight())
        .hitTestBehavior(HitTestMode.None)

        // 宽屏课程节次轴（对应 Android 96vp slot axis / Tauri .slot-time-labels）
        if (this.expanded) {
          ForEach(SlotMetadata.defaults, (slot: SlotMetadata) => {
            this.slotAxisLabel(slot)
          }, (slot: SlotMetadata) => 'slot-axis.' + slot.index.toString())
          Divider()
            .vertical(true)
            .strokeWidth(1)
            .color(AppTheme.border())
            .height(this.bodyHeight())
            .position({ x: this.hourAxisWidth(), y: 0 })
          Divider()
            .vertical(true)
            .strokeWidth(1)
            .color(AppTheme.border())
            .height(this.bodyHeight())
            .position({ x: this.axisWidth(), y: 0 })
        }

        // 右侧网格视口
        Stack({ alignContent: Alignment.TopStart }) {
          // 选中日期列先铺底，确保后绘制的整点实线和节次虚线始终清晰可见。
          if (this.expanded || this.showsWeekColumns) {
            ForEach(this.days, (day: CalendarTimelineDay, index: number) => {
              if (day.date.equals(this.selectedDate)) {
                Column()
                  .width(this.dayWidthValue())
                  .height(this.bodyHeight())
                  .backgroundColor(AppTheme.selectedDateSurface())
                  .hitTestBehavior(HitTestMode.None)
                  .position({ x: index * this.dayWidthValue(), y: 0 })
              }
            }, (day: CalendarTimelineDay) => 'selected-column.' + this.dayKey(day))
          }

          // 整列日期命中层是背景层：空白区域可选日，后绘制且 zIndex 更高的
          // 课程块保留自己的指针命中，不会被整列透明层吞掉。
          if (this.showsWeekColumns) {
            ForEach(this.days, (day: CalendarTimelineDay, index: number) => {
              Column()
                .width(this.dayWidthValue())
                .height(this.bodyHeight())
                .backgroundColor(Color.Transparent)
                .zIndex(MobileCalendarTimelineLayout.columnSelectionLayerZ)
                .position({ x: index * this.dayWidthValue(), y: 0 })
                .onClick(() => {
                  this.onSelectDay(day.date);
                })
            }, (day: CalendarTimelineDay) => 'column-click.' + this.dayKey(day))
          }

          // 小时线
          ForEach(this.hours(), (hour: number) => {
            Divider()
              .strokeWidth(this.expanded ? 1 : 0.5)
              .color(AppTheme.border())
              .width(this.viewportWidthValue())
              .hitTestBehavior(HitTestMode.None)
              .position({ x: 0, y: this.yPos(hour * 60) })
          }, (hour: number) => 'grid-hour.' + hour.toString())

          // 课程节次边界使用更清晰的虚线，避免在深色模式和周视图窄列中消失。
          ForEach(CalendarTimelineLogic.nonHourlyCourseBoundaryMinutes(), (minute: number) => {
            Column()
              .width(this.viewportWidthValue())
              .height(2)
              .border({
                width: { top: this.expanded ? 0.7 : 1.2 },
                color: AppTheme.border(),
                style: BorderStyle.Dashed
              })
              .opacity(this.expanded ? 0.30 : 0.56)
              .hitTestBehavior(HitTestMode.None)
              .position({ x: 0, y: this.yPos(minute) })
          }, (minute: number) => 'grid-slot.' + minute.toString())

          // 周视图列分隔线
          if (this.showsWeekColumns) {
            ForEach(this.days, (day: CalendarTimelineDay, index: number) => {
              Divider()
                .vertical(true)
                .strokeWidth(this.expanded ? 1 : 0.5)
                .color(AppTheme.border())
                .opacity(this.expanded ? 1 : 0.7)
                .height(this.bodyHeight())
                .hitTestBehavior(HitTestMode.None)
                .position({ x: index * this.dayWidthValue(), y: 0 })
            }, (day: CalendarTimelineDay) => 'grid-column.' + this.dayKey(day))
          }

          // 单日模式的节次胶囊
          if (!this.showsWeekColumns) {
            ForEach(SlotMetadata.defaults, (slot: SlotMetadata) => {
              this.slotGuide(slot)
            }, (slot: SlotMetadata) => 'slot-guide.' + slot.index.toString())
          }

          // 课程块
          ForEach(this.days, (day: CalendarTimelineDay, dayIndex: number) => {
            ForEach(this.placementsOf(day), (placement: CoursePlacement) => {
              this.courseBlock(dayIndex, placement)
            }, (placement: CoursePlacement) => this.dayKey(day) + '|' + placement.course.id + '|' +
              placement.track.toString())
          }, (day: CalendarTimelineDay) => 'day-blocks.' + this.dayKey(day))

          // A retained date key would also retain the old inner ForEach item after a visibility change.
          ForEach(CalendarTimelineLogic.sharedPlacements(this.days), (placement: CalendarTimelineSharedPlacement) => {
            this.sharedCourseBlock(placement.dayIndex, placement.date, placement.block)
          }, (placement: CalendarTimelineSharedPlacement) => placement.key)

          ForEach(this.days, (day: CalendarTimelineDay, dayIndex: number) => {
            ForEach(day.timedActivities, (placement: CalendarTimelineActivity) => {
              this.activityBlock(dayIndex, placement)
            }, (placement: CalendarTimelineActivity) => JSON.stringify(placement))
          }, (day: CalendarTimelineDay) => 'activity-day.' + this.dayKey(day) + JSON.stringify(day.timedActivities))

          // 当前时间指示
          ForEach(this.days, (day: CalendarTimelineDay, dayIndex: number) => {
            ForEach(this.moments(day), (moment: CalendarDeadlineMoment) => {
              Column().width(CalendarDeadlineMoments.barWidth(this.dayWidthValue())).height(1)
                .backgroundColor(AppTheme.primary()).hitTestBehavior(HitTestMode.None)
                .zIndex(4)
                .position({ x: CalendarDeadlineMoments.barX(this.dayWidthValue(), dayIndex), y: this.yPos(moment.minute) })
            }, (moment: CalendarDeadlineMoment) => this.dayKey(day) + '.deadline-anchor.' + moment.minute.toString())
            ForEach(this.badges(day), (moment: CalendarDeadlineBadge) => {
              Row({ space: 3 }) {
                Circle().width(4).height(4).fill(AppTheme.onPrimary())
                Text((this.courseSelection.contains(this.courseworkEntry(moment.items[0], day.date).key) ? '✓ ' : '') +
                  moment.clock() + ' · ' + moment.items[0].title)
                  .fontSize(CalendarTypography.fontSize(9, this.isPc)).fontColor(AppTheme.onPrimary())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  .accessibilitySelected(this.courseSelection.contains(this.courseworkEntry(moment.items[0], day.date).key))
                  .gesture(GestureGroup(GestureMode.Exclusive,
                    LongPressGesture({ repeat: false }).onAction(() => this.toggleCoursework(moment.items[0], day.date, true)),
                    TapGesture().onAction(() => this.toggleCoursework(moment.items[0], day.date, false))))
                if (moment.items.length > 1) {
                  Text('+')
                    .fontSize(CalendarTypography.fontSize(9, this.isPc)).fontColor(AppTheme.onPrimary())
                    .accessibilityText(moment.items.length.toString())
                    .onClick(() => this.onMoreCoursework(moment.items, day.date))
                }
              }
              .height(18).width(CalendarDeadlineMoments.barWidth(this.dayWidthValue()))
              .padding({ left: 4, right: 4 }).borderRadius(4).backgroundColor(AppTheme.primary())
              .position({ x: CalendarDeadlineMoments.barX(this.dayWidthValue(), dayIndex), y: moment.top })
              .zIndex(4).id('calendar.deadline-moment.' + this.dayKey(day) + '.' + moment.minute.toString())
              if (CalendarDeadlineMoments.showsPending(moment.items)) {
                Circle().width(6).height(6).fill(AppTheme.danger())
                  .position({ x: CalendarDeadlineMoments.barX(this.dayWidthValue(), dayIndex), y: Math.max(0, moment.top - 3) })
                  .hitTestBehavior(HitTestMode.None).zIndex(5)
              }
            }, (moment: CalendarDeadlineBadge) => this.dayKey(day) + '.deadline.' + moment.minute.toString())
          }, (day: CalendarTimelineDay) => 'deadline-moments.' + this.dayKey(day))

          if (this.isNowVisible()) {
            this.currentTimeIndicator()
          }

        }
        .width(this.viewportWidthValue())
        .height(this.bodyHeight())
        .position({ x: this.axisWidth(), y: 0 })
        .clip(true)
      }
      .width('100%')
      .height(this.bodyHeight())
    }
    .width('100%')
    .height(this.totalHeight())
    .backgroundColor(AppTheme.surface())
    .bindSheet(this.sharedDetailsVisible, this.sharedDetailsSheet(), {
      height: SheetSize.MEDIUM,
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      title: { title: this.courseDetails?.name ?? SharedCalendarProjection.title(this.model.resolvedLanguage()),
        subtitle: CalendarFormatters.fullDate(this.sharedDetailsDate, this.model.resolvedLanguage()) },
      backgroundColor: AppTheme.background(),
      onDisappear: (): void => {
        this.sharedDetailsVisible = false;
        this.sharedDetailsEntries = [];
        this.courseDetails = null;
      }
    })
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.viewportWidth = Math.max(Number(newArea.width) - this.axisWidth(), 1);
    })
    .onVisibleAreaChange([0.0, 1.0], (isVisible: boolean, currentRatio: number): void => {
      this.viewVisible = isVisible;
      if (isVisible) {
        this.startTimerIfNeeded();
      } else {
        this.stopTimer();
      }
    })
  }

  // 宽屏课程节次轴标签：第 N 节（bold）+ 起止时间。
  @Builder
  slotAxisLabel(slot: SlotMetadata) {
    Column({ space: 1 }) {
      Text(this.model.text('第' + slot.label + '节'))
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.secondaryText())
        .maxLines(1)
      Text(slot.start + '-' + slot.end)
        .fontSize(CalendarTypography.fontSize(9, this.isPc))
        .fontColor(AppTheme.secondaryText())
        .maxLines(1)
    }
    .width(this.slotAxisWidth())
    .alignItems(HorizontalAlign.Center)
    .position({ x: this.hourAxisWidth(), y: this.slotAxisCenterY(slot) })
  }

  private slotAxisCenterY(slot: SlotMetadata): number {
    const startMinute: number = CalendarTimelineLogic.minuteOf(slot.start) ?? 0;
    const endMinute: number = CalendarTimelineLogic.minuteOf(slot.end) ?? 0;
    return (this.yPos(startMinute) + this.yPos(endMinute)) / 2 - 10;
  }

  @Builder
  slotGuide(slot: SlotMetadata) {
    Text(this.model.text('第' + slot.label + '节') + ' ' + slot.start + '-' + slot.end)
      .fontSize(CalendarTypography.fontSize(9, this.isPc))
      .fontColor(AppTheme.secondaryText())
      .padding({ left: 6, right: 6, top: 3, bottom: 3 })
      .borderRadius(9)
      .backgroundColor(AppTheme.surface())
      .border({ radius: 9, width: 0.5, color: AppTheme.border() })
      .position({
        x: 8,
        y: this.slotGuideY(slot)
      })
  }

  private slotGuideY(slot: SlotMetadata): number {
    const startMinute: number = CalendarTimelineLogic.minuteOf(slot.start) ?? 0;
    const endMinute: number = CalendarTimelineLogic.minuteOf(slot.end) ?? 0;
    return (this.yPos(startMinute) + this.yPos(endMinute)) / 2 - 9;
  }

  private occurrenceSelected(dayIndex: number, course: Course): boolean {
    return this.courseSelection.isSelected(course, this.days[dayIndex].date);
  }

  private toggleOccurrence(dayIndex: number, course: Course, longPress: boolean): void {
    if (!this.sharedInteractionEnabled) { return; }
    const date: DateParts = this.days[dayIndex].date;
    if (longPress || this.courseSelection.active) {
      this.courseSelection.toggle(this.model.schedule, course, date);
    } else if (ScheduleLogic.isRegularCourse(course)) {
      this.courseDetails = course;
      this.sharedDetailsDate = date;
      this.sharedDetailsVisible = true;
    }
  }

  private occurrenceLabel(dayIndex: number, course: Course): string {
    const selected: boolean = this.occurrenceSelected(dayIndex, course);
    return course.name + ' · ' + this.dayKey(this.days[dayIndex]) + ' · ' + course.timeRange +
      (this.courseSelection.active ? ' · ' + this.model.text(selected ? '已选择' : '未选择') : '');
  }

  private courseworkEntry(item: CalendarCourseworkItem, date: DateParts): CalendarSelectionEntry {
    return CalendarCourseSelection.fromDeadline(item.kind === 'quiz' ? CalendarSelectionKind.quiz :
      CalendarSelectionKind.assignment, item.key, item.title, item.deadline, date);
  }

  private toggleCoursework(item: CalendarCourseworkItem, date: DateParts, longPress: boolean): void {
    if (!this.sharedInteractionEnabled) { return; }
    if (longPress || this.courseSelection.active) {
      this.courseSelection.toggleEntry(this.model.schedule, this.courseworkEntry(item, date));
    } else { this.onOpenCoursework(item, date); }
  }

  private activityEntry(activity: PersonalActivity): CalendarSelectionEntry {
    return CalendarCourseSelection.fromActivity(activity, this.model.text('全天'));
  }

  private activitySelected(activity: PersonalActivity): boolean {
    return this.courseSelection.contains(this.activityEntry(activity).key);
  }

  private activateActivity(activity: PersonalActivity, longPress: boolean): void {
    if (!this.sharedInteractionEnabled) { return; }
    if (longPress || this.courseSelection.active) {
      this.courseSelection.toggleEntry(this.model.schedule, this.activityEntry(activity));
    } else {
      this.onEditActivity(activity);
    }
  }

  private activityLaneWidth(dayIndex: number): number {
    return this.days[dayIndex].activityLaneNeeded ? this.dayWidthValue() * 0.42 : 0;
  }

  private existingLaneWidth(dayIndex: number): number {
    return this.dayWidthValue() - this.activityLaneWidth(dayIndex);
  }

  private activityTrackWidth(dayIndex: number): number {
    const width: number = this.activityLaneWidth(dayIndex) || this.dayWidthValue();
    return width / this.days[dayIndex].activityTracks;
  }

  private activityTrackInset(dayIndex: number): number {
    return Math.min(1, this.activityTrackWidth(dayIndex) / 4);
  }

  private activityBlockTop(placement: CalendarTimelineActivity): number {
    return this.yPos(placement.startMinute) + MobileCalendarTimelineLayout.activityVerticalInset;
  }

  private activityBlockHeight(placement: CalendarTimelineActivity): number {
    return Math.max(MobileCalendarTimelineLayout.activityMinimumHeight,
      this.yPos(placement.endMinute) - this.activityBlockTop(placement) -
      MobileCalendarTimelineLayout.activityVerticalInset);
  }

  @Builder
  activityBlock(dayIndex: number, placement: CalendarTimelineActivity) {
    Column({ space: 2 }) {
      Text((this.activitySelected(placement.activity) ? '✓ ' : '') + placement.activity.title)
        .fontSize(CalendarTypography.fontSize(this.showsWeekColumns ? 10 : 12, this.isPc))
        .fontWeight(FontWeight.Bold).fontColor(AppTheme.selectionText()).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      if (this.activityTrackWidth(dayIndex) >= 68 && this.activityBlockHeight(placement) >= 34) {
        Text(placement.activity.timeLabel(''))
          .fontSize(10).fontColor(AppTheme.selectionText()).maxLines(1)
      }
    }
    .padding({ left: 2, right: 2, top: 2 })
    .width(this.activityTrackWidth(dayIndex) - 2 * this.activityTrackInset(dayIndex))
    .height(this.activityBlockHeight(placement))
    .alignItems(HorizontalAlign.Start)
    .borderRadius(5)
    .border({ radius: 5, width: this.activitySelected(placement.activity) ? 2 : 1, color: AppTheme.primary() })
    .backgroundColor(AppTheme.selectionSurface())
    .clip(true)
    .zIndex(MobileCalendarTimelineLayout.courseBlockLayerZ)
    .hitTestBehavior(this.sharedInteractionEnabled ? HitTestMode.Block : HitTestMode.None)
    .focusable(this.sharedInteractionEnabled)
    .position({
      x: dayIndex * this.dayWidthValue() +
        (this.activityLaneWidth(dayIndex) > 0 ? this.existingLaneWidth(dayIndex) : 0) +
        placement.track * this.activityTrackWidth(dayIndex) + this.activityTrackInset(dayIndex),
      y: this.activityBlockTop(placement)
    })
    .accessibilityGroup(true)
    .accessibilitySelected(this.activitySelected(placement.activity))
    .accessibilityText(this.model.text('个人活动') + ' · ' + placement.activity.title + ' · ' +
      placement.activity.date + ' · ' + placement.activity.timeLabel(''))
    .id('calendar.activity.timeline.' + placement.activity.id)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ repeat: false }).onAction(() => this.activateActivity(placement.activity, true)),
      TapGesture().onAction(() => this.activateActivity(placement.activity, false))))
  }

  @Builder
  courseBlock(dayIndex: number, placement: CoursePlacement) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.expanded) {
        this.courseBlockForExpanded(dayIndex, placement)
      } else if (this.showsWeekColumns) {
        this.courseBlockForWeek(dayIndex, placement)
      } else {
        this.courseBlockForDay(dayIndex, placement)
      }
      if (placement.breakMinutes.length > 0) {
        CoursePeriodGuideView({
          breakMinutes: placement.breakMinutes,
          cardWidth: this.courseCardWidth(dayIndex, placement),
          textAreaHeight: this.guideTextHeight(),
          textAreaWidth: this.guideTextWidth(dayIndex, placement.course),
          cardTop: this.blockTop(placement.course),
          cardHeight: this.blockHeight(placement.course),
          axisStartMinute: this.axisStartMinute(),
          hourHeight: this.hourHeight(),
          tint: AppTheme.onPrimary()
        })
      }
    }
    .width(this.courseCardWidth(dayIndex, placement))
    .height(this.blockHeight(placement.course))
    .zIndex(MobileCalendarTimelineLayout.courseBlockLayerZ)
    .position({ x: this.courseCardX(dayIndex, placement), y: this.blockTop(placement.course) })
  }

  @Builder
  sharedCourseBlock(dayIndex: number, date: DateParts, block: SharedCalendarBlock) {
    Stack({ alignContent: Alignment.TopStart }) {
      this.sharedCourseCard(dayIndex, date, block)
      if (block.breakMinutes.length > 0) {
        CoursePeriodGuideView({
          breakMinutes: block.breakMinutes,
          cardWidth: this.sharedBlockWidth(dayIndex, block),
          textAreaHeight: this.guideTextHeight(),
          textAreaWidth: this.sharedBlockWidth(dayIndex, block),
          cardTop: this.yPos(block.startMinute) + 2,
          cardHeight: this.sharedBlockHeight(block),
          axisStartMinute: this.axisStartMinute(),
          hourHeight: this.hourHeight(),
          tint: AppTheme.secondaryText()
        })
      }
    }
    .width(this.sharedBlockWidth(dayIndex, block))
    .height(this.sharedBlockHeight(block))
    .zIndex(MobileCalendarTimelineLayout.courseBlockLayerZ)
    .position({ x: dayIndex * this.dayWidthValue() + this.existingLaneWidth(dayIndex) -
      this.sharedBlockAreaWidth(dayIndex, block) +
      this.sharedBlockInset(dayIndex, block), y: this.yPos(block.startMinute) + 2 })
    .hitTestBehavior(this.sharedInteractionEnabled ? HitTestMode.Default : HitTestMode.None)
  }

  @Builder
  sharedCourseCard(dayIndex: number, date: DateParts, block: SharedCalendarBlock) {
    Column({ space: 2 }) {
      Text(this.sharedBlockLabel(dayIndex, block))
        .fontSize(10).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.sharedBlockAreaWidth(dayIndex, block) >= 26 && block.entries.length === 1) {
        Text(block.entries[0].course.name)
          .fontSize(10).fontColor(AppTheme.text()).maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width(this.sharedBlockWidth(dayIndex, block))
    .height(this.sharedBlockHeight(block))
    .padding({ left: this.sharedBlockInset(dayIndex, block), top: this.sharedBlockInset(dayIndex, block),
      bottom: this.sharedBlockInset(dayIndex, block), right: this.sharedBlockInset(dayIndex, block) })
    .alignItems(HorizontalAlign.Start)
    .border({ width: 1, radius: 5, color: AppTheme.selectedDate(), style: BorderStyle.Dashed })
    .borderRadius(5)
    .backgroundColor(AppTheme.surfaceVariant())
    .clip(true)
    .hitTestBehavior(this.sharedInteractionEnabled ? HitTestMode.Block : HitTestMode.None)
    .focusable(this.sharedInteractionEnabled)
    .accessibilityGroup(true)
    .accessibilityText(SharedCalendarProjection.title(this.model.resolvedLanguage()) + ' · ' +
      (block.entries.length === 1 ? SharedCalendarProjection.calendarLabel(block.entries[0]) : block.entries.length.toString()))
    .accessibilityDescription(SharedCalendarProjection.title(this.model.resolvedLanguage()) + ' · ' +
      (block.entries.length === 1 ? SharedCalendarProjection.calendarLabel(block.entries[0]) : block.entries.length.toString()))
    .id('calendar.shared.block.' + block.entries[0].id)
    .onClick(() => this.openSharedDetails(date, block.entries))
  }

  @Builder
  sharedDetailsSheet() {
    Scroll() {
      if (this.courseDetails !== null) {
        this.regularCourseDetail(this.courseDetails as Course)
      } else {
        SharedCalendarCourseList({ entries: this.sharedDetailsEntries, language: this.model.resolvedLanguage(),
          showHeading: false, showPeriodEnds: true })
          .padding({ left: 16, right: 16, top: 8, bottom: 16 })
      }
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .id('calendar.shared.details-scroll')
  }

  @Builder
  regularCourseDetail(course: Course) {
    Column({ space: 8 }) {
      Text(course.timeRange).fontSize(14).fontColor(AppTheme.text())
      if (this.courseMetadataOf(course).length > 0) {
        Text(this.courseMetadataOf(course)).fontSize(13).fontColor(AppTheme.secondaryText())
      }
      CoursePeriodEndList({ ends: ScheduleLogic.coursePeriodEnds(course), language: this.model.resolvedLanguage() })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 16, right: 16, top: 8, bottom: 16 })
    .id('calendar.course-detail')
  }

  private sharedBlockLabel(dayIndex: number, block: SharedCalendarBlock): string {
    const width: number = this.sharedBlockAreaWidth(dayIndex, block);
    if (width < 22) { return SharedCalendarProjection.shortLabel(this.model.resolvedLanguage()); }
    if (width < 40) { return SharedCalendarProjection.friendLabel(this.model.resolvedLanguage()); }
    return block.entries.length === 1 ? block.entries[0].owner :
      SharedCalendarProjection.title(this.model.resolvedLanguage()) + ' · ' + block.entries.length.toString();
  }

  private sharedBlockInset(dayIndex: number, block: SharedCalendarBlock): number {
    return Math.min(this.sharedBlockAreaWidth(dayIndex, block) * 0.12, 4);
  }

  private sharedBlockAreaWidth(dayIndex: number, block: SharedCalendarBlock): number {
    return block.conflictsWithPersonal ? this.sharedLaneWidth(dayIndex) : this.existingLaneWidth(dayIndex);
  }

  private sharedBlockWidth(dayIndex: number, block: SharedCalendarBlock): number {
    return this.sharedBlockAreaWidth(dayIndex, block) - 2 * this.sharedBlockInset(dayIndex, block);
  }

  private sharedBlockHeight(block: SharedCalendarBlock): number {
    return Math.max(this.yPos(block.endMinute) - this.yPos(block.startMinute) - 4, 1);
  }

  private sharedLaneWidth(dayIndex: number): number {
    return this.days[dayIndex].hasSharedConflict ?
      SharedCalendarProjection.laneWidth(this.existingLaneWidth(dayIndex), this.showsWeekColumns && !this.expanded) : 0;
  }

  // 宽屏课程块沿用 macOS 层级；PC 单独遵循 >=10fp 下限，平板保留原字号。
  // 单行 metadata、每轨 6vp gutter、4vp padding、5vp 圆角且不加左强调边。
  @Builder
  courseBlockForExpanded(dayIndex: number, placement: CoursePlacement) {
    Column({ space: 1 }) {
      if (this.showsCourseExamBadge(placement.course)) {
        Text(this.model.text('考试')).fontSize(CalendarTypography.fontSize(9, this.isPc)).fontWeight(FontWeight.Bold).fontColor(AppTheme.onPrimary())
          .lineHeight(this.courseTitleLineHeight())
      }
      Text(this.courseTitle(dayIndex, placement.course))
        .fontSize(CalendarTypography.fontSize(this.showsWeekColumns ? 9 : 11, this.isPc))
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.onPrimary())
        .lineHeight(this.courseTitleLineHeight())
        .maxLines(this.courseTitleLines(placement.course, this.showsWeekColumns ? 4 : 5, 1))
        .displayPriority(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (placement.course.timeRange.length > 0) {
        Text(this.timeRangeText(placement.course))
          .fontSize(CalendarTypography.fontSize(this.showsWeekColumns ? 8 : 9, this.isPc))
          .fontColor(AppTheme.onPrimary())
          .lineHeight(this.courseTimeLineHeight())
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Clip })
          .displayPriority(3)
      }
      if (this.blockHeight(placement.course) >= 42 &&
        this.courseMetadataOf(placement.course).length > 0) {
        Text(this.courseMetadataOf(placement.course))
          .fontSize(CalendarTypography.fontSize(this.showsWeekColumns ? 8 : 9, this.isPc))
          .fontColor(AppTheme.onPrimary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: this.showsWeekColumns ? 4 : 5, right: this.showsWeekColumns ? 4 : 5,
      top: this.courseVerticalPadding(placement.course, this.showsWeekColumns ? 4 : 5),
      bottom: this.courseVerticalPadding(placement.course, this.showsWeekColumns ? 4 : 5) })
    .width(this.blockExpandedWidth(dayIndex))
    .height(this.blockHeight(placement.course))
    .borderRadius(5)
    .border({ radius: 5, width: this.occurrenceSelected(dayIndex, placement.course) ? 2 : 0, color: AppTheme.onPrimary() })
    .backgroundColor(this.occurrenceSelected(dayIndex, placement.course) ? AppTheme.selectedDateStrong() : AppTheme.primaryFill())
    .clip(true)
    .hitTestBehavior(HitTestMode.Block)
    .accessibilityGroup(true)
    .accessibilitySelected(this.occurrenceSelected(dayIndex, placement.course))
    .accessibilityText(this.occurrenceLabel(dayIndex, placement.course))
    .accessibilityDescription(this.occurrenceLabel(dayIndex, placement.course))
    .id('calendar.selection.timeline.' + this.dayKey(this.days[dayIndex]) + '.' + placement.course.id)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ repeat: false }).onAction(() => this.toggleOccurrence(dayIndex, placement.course, true)),
      TapGesture().onAction(() => this.toggleOccurrence(dayIndex, placement.course, false))))
  }

  @Builder
  courseBlockForDay(dayIndex: number, placement: CoursePlacement) {
    Column({ space: 2 }) {
      if (this.showsCourseExamBadge(placement.course)) {
        Text(this.model.text('考试')).fontSize(10).fontWeight(FontWeight.Bold).fontColor(AppTheme.onPrimary())
          .lineHeight(this.courseTitleLineHeight())
      }
      Text(this.courseTitle(dayIndex, placement.course))
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.onPrimary())
        .lineHeight(this.courseTitleLineHeight())
        .maxLines(this.courseTitleLines(placement.course, 6, 2))
        .displayPriority(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (placement.course.timeRange.length > 0) {
        Text(this.timeRangeText(placement.course))
          .fontSize(10)
          .fontColor(AppTheme.onPrimary())
          .lineHeight(this.courseTimeLineHeight())
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Clip })
          .displayPriority(3)
      }
      if (this.blockHeight(placement.course) >= 60) {
        Text(placement.course.room)
          .fontSize(10)
          .fontColor(AppTheme.onPrimary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.blockHeight(placement.course) >= 76 && placement.course.teacher.length > 0) {
        Text(placement.course.teacher)
          .fontSize(10)
          .fontColor(AppTheme.onPrimary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 6, right: 6,
      top: this.courseVerticalPadding(placement.course, 6),
      bottom: this.courseVerticalPadding(placement.course, 6) })
    .width(this.blockDayWidth(dayIndex, placement))
    .height(this.blockHeight(placement.course))
    .borderRadius(6)
    .border({ radius: 6, width: this.occurrenceSelected(dayIndex, placement.course) ? 2 : { left: 3 },
      color: this.occurrenceSelected(dayIndex, placement.course) ? AppTheme.onPrimary() : AppTheme.accent() })
    .backgroundColor(this.occurrenceSelected(dayIndex, placement.course) ? AppTheme.selectedDateStrong() : AppTheme.primaryFill())
    .clip(true)
    .hitTestBehavior(HitTestMode.Block)
    .accessibilityGroup(true)
    .accessibilitySelected(this.occurrenceSelected(dayIndex, placement.course))
    .accessibilityText(this.occurrenceLabel(dayIndex, placement.course))
    .accessibilityDescription(this.occurrenceLabel(dayIndex, placement.course))
    .id('calendar.selection.timeline.' + this.dayKey(this.days[dayIndex]) + '.' + placement.course.id)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ repeat: false }).onAction(() => this.toggleOccurrence(dayIndex, placement.course, true)),
      TapGesture().onAction(() => this.toggleOccurrence(dayIndex, placement.course, false))))
  }

  @Builder
  courseBlockForWeek(dayIndex: number, placement: CoursePlacement) {
    Column({ space: 1 }) {
      if (this.showsCourseExamBadge(placement.course)) {
        Text(this.model.text('考试')).fontSize(CalendarTypography.fontSize(9, this.isPc)).fontWeight(FontWeight.Bold).fontColor(AppTheme.onPrimary())
          .lineHeight(this.courseTitleLineHeight())
      }
      Text(this.courseTitle(dayIndex, placement.course))
        .fontSize(10)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.onPrimary())
        .lineHeight(this.courseTitleLineHeight())
        .maxLines(this.courseTitleLines(placement.course, 5, 1))
        .displayPriority(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (placement.course.timeRange.length > 0) {
        Text(this.timeRangeText(placement.course))
          .fontSize(CalendarTypography.fontSize(8, this.isPc))
          .fontColor(AppTheme.onPrimary())
          .lineHeight(this.courseTimeLineHeight())
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Clip })
          .displayPriority(3)
      }
      if (this.blockHeight(placement.course) >= 48) {
        Text(placement.course.room.length === 0 ? this.model.text('地点未标注') :
          placement.course.room)
          .fontSize(10)
          .fontColor(AppTheme.onPrimary())
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(placement.course.teacher.length === 0 ? this.model.text('教师未标注') :
          this.model.text('教师：') + placement.course.teacher)
          .fontSize(10)
          .fontColor(AppTheme.onPrimary())
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      } else if (this.blockHeight(placement.course) >= 44 &&
        this.courseMetadataOf(placement.course).length > 0) {
        Text(this.courseMetadataOf(placement.course))
          .fontSize(10)
          .fontColor(AppTheme.onPrimary())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 5, right: 5,
      top: this.courseVerticalPadding(placement.course, 5),
      bottom: this.courseVerticalPadding(placement.course, 5) })
    .width(this.blockWeekWidth(dayIndex, placement))
    .height(this.blockHeight(placement.course))
    .borderRadius(6)
    .border({ radius: 6, width: this.occurrenceSelected(dayIndex, placement.course) ? 2 : { left: 3 },
      color: this.occurrenceSelected(dayIndex, placement.course) ? AppTheme.onPrimary() : AppTheme.accent() })
    .backgroundColor(this.occurrenceSelected(dayIndex, placement.course) ? AppTheme.selectedDateStrong() : AppTheme.primaryFill())
    .clip(true)
    .hitTestBehavior(HitTestMode.Block)
    .accessibilityGroup(true)
    .accessibilitySelected(this.occurrenceSelected(dayIndex, placement.course))
    .accessibilityText(this.occurrenceLabel(dayIndex, placement.course))
    .accessibilityDescription(this.occurrenceLabel(dayIndex, placement.course))
    .id('calendar.selection.timeline.' + this.dayKey(this.days[dayIndex]) + '.' + placement.course.id)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ repeat: false }).onAction(() => this.toggleOccurrence(dayIndex, placement.course, true)),
      TapGesture().onAction(() => this.toggleOccurrence(dayIndex, placement.course, false))))
  }

  private blockStartMinute(course: Course): number {
    return ScheduleLogic.startMinute(course) ?? 0;
  }

  private blockEndMinute(course: Course): number {
    return ScheduleLogic.endMinute(course) ?? 0;
  }

  private blockTop(course: Course): number {
    return this.yPos(this.blockStartMinute(course)) + 2;
  }

  private blockHeight(course: Course): number {
    const top: number = this.blockTop(course);
    const bottom: number = Math.max(top + (this.expanded ? 34 : 38),
      this.yPos(this.blockEndMinute(course)) - 2);
    return bottom - top;
  }

  private courseCardWidth(dayIndex: number, placement: CoursePlacement): number {
    if (this.expanded) { return this.blockExpandedWidth(dayIndex); }
    return this.showsWeekColumns ? this.blockWeekWidth(dayIndex, placement) : this.blockDayWidth(dayIndex, placement);
  }

  private courseCardX(dayIndex: number, placement: CoursePlacement): number {
    if (this.expanded) { return this.blockExpandedX(dayIndex, placement); }
    return this.showsWeekColumns ? this.blockWeekX(dayIndex, placement) : this.blockDayX(dayIndex, placement);
  }

  private courseMetadataOf(course: Course): string {
    return CalendarTimelineLogic.courseMetadata(course, this.model.text('教师：'));
  }

  private showsCourseExamBadge(course: Course): boolean {
    return course.eventKind === 'exam' && this.blockHeight(course) >= 64;
  }

  private courseTitle(dayIndex: number, course: Course): string {
    const selected: string = this.occurrenceSelected(dayIndex, course) ? '✓ ' : '';
    const exam: string = course.eventKind === 'exam' && !this.showsCourseExamBadge(course) ?
      this.model.text('考试') + ' · ' : '';
    return selected + exam + course.name;
  }

  private courseTitleLineHeight(): number {
    const fontSize: number = this.expanded ? (this.showsWeekColumns ? 9 : 11) : (this.showsWeekColumns ? 10 : 12);
    return CalendarTypography.fontSize(fontSize, this.isPc) + 2;
  }

  private courseTimeLineHeight(): number {
    const fontSize: number = this.showsWeekColumns ? 8 : (this.expanded ? 9 : 10);
    return CalendarTypography.fontSize(fontSize, this.isPc) + 2;
  }

  private courseVerticalPadding(course: Course, regularPadding: number): number {
    return this.blockHeight(course) < 54 ? 2 : regularPadding;
  }

  private courseTitleLines(course: Course, padding: number, rowGap: number): number {
    const ui = this.getUIContext();
    const titleHeight: number = ui.px2vp(ui.fp2px(this.courseTitleLineHeight()));
    const timeHeight: number = ui.px2vp(ui.fp2px(this.courseTimeLineHeight()));
    const timeSpace: number = course.timeRange.length > 0 ? 2 * timeHeight + rowGap : 0;
    const badgeSpace: number = this.showsCourseExamBadge(course) ? titleHeight + rowGap : 0;
    // Give the time interval room to wrap before using extra rows for the title.
    const reserved: number = 2 * this.courseVerticalPadding(course, padding) + timeSpace + badgeSpace;
    return MobileCalendarTimelineLayout.courseTitleLineLimit(this.blockHeight(course), titleHeight, reserved);
  }

  private timeRangeText(course: Course): string {
    // 正常宽度保持单行；空间不足时优先在连字符后断成两行。
    return course.timeRange.replace('-', '-\u200B');
  }

  private guideTextHeight(): number {
    const ui = this.getUIContext();
    const lines: number = this.showsWeekColumns && !this.expanded ? 11 : 7;
    return 10 + ui.px2vp(ui.fp2px(lines * (this.courseTitleLineHeight() + 2)));
  }

  private guideTextWidth(dayIndex: number, course: Course): number {
    if (this.showsWeekColumns && !this.expanded) { return this.dayWidthValue(); }
    const ui = this.getUIContext();
    const lines: string[] = [this.courseTitle(dayIndex, course), course.timeRange, course.room, course.teacher];
    if (this.expanded) { lines.push(this.courseMetadataOf(course)); }
    let width: number = 0;
    for (const line of lines) {
      if (line.length > 0) {
        width = Math.max(width, ui.px2vp(ui.getMeasureUtils().measureText({
          textContent: line, fontSize: '12fp', fontWeight: FontWeight.Medium
        })));
      }
    }
    return width + 12;
  }

  private blockTrackCount(dayIndex: number): number {
    const placements: CoursePlacement[] = this.placementsOf(this.days[dayIndex]);
    let trackCount: number = 1;
    for (const item of placements) {
      if (item.track + 1 > trackCount) {
        trackCount = item.track + 1;
      }
    }
    return trackCount;
  }

  private blockTrackWidth(dayIndex: number): number {
    return (this.existingLaneWidth(dayIndex) - this.sharedLaneWidth(dayIndex)) / this.blockTrackCount(dayIndex);
  }

  private blockDayWidth(dayIndex: number, placement: CoursePlacement): number {
    return this.personalBlockWidth(dayIndex, 3, 8);
  }

  private blockDayX(dayIndex: number, placement: CoursePlacement): number {
    return dayIndex * this.dayWidthValue() +
      placement.track * this.blockTrackWidth(dayIndex) + this.personalTrackInset(dayIndex, 3);
  }

  private blockExpandedWidth(dayIndex: number): number {
    return this.personalBlockWidth(dayIndex, 3, 20);
  }

  private blockExpandedX(dayIndex: number, placement: CoursePlacement): number {
    return dayIndex * this.dayWidthValue() +
      placement.track * this.blockTrackWidth(dayIndex) + this.personalTrackInset(dayIndex, 3);
  }

  private blockWeekWidth(dayIndex: number, placement: CoursePlacement): number {
    return this.personalBlockWidth(dayIndex, 1, 8);
  }

  private blockWeekX(dayIndex: number, placement: CoursePlacement): number {
    return dayIndex * this.dayWidthValue() +
      placement.track * this.blockTrackWidth(dayIndex) + this.personalTrackInset(dayIndex, 1);
  }

  private personalTrackInset(dayIndex: number, defaultInset: number): number {
    return this.days[dayIndex].hasSharedConflict || this.days[dayIndex].activityLaneNeeded ?
      Math.min(defaultInset, this.blockTrackWidth(dayIndex) / 4) : defaultInset;
  }

  private personalBlockWidth(dayIndex: number, defaultInset: number, minimumWidth: number): number {
    const width: number = this.blockTrackWidth(dayIndex) - 2 * this.personalTrackInset(dayIndex, defaultInset);
    return this.days[dayIndex].hasSharedConflict || this.days[dayIndex].activityLaneNeeded ?
      width : Math.max(width, minimumWidth);
  }

  @Builder
  currentTimeIndicator() {
    Column() {
      Divider()
        .strokeWidth(2)
        .color(AppTheme.nowIndicator())
        .width(this.indicatorWidth())
        .position({ x: this.indicatorLeft(), y: 0 })
      Column()
        .width(8)
        .height(8)
        .borderRadius(4)
        .backgroundColor(AppTheme.nowIndicator())
        .position({ x: this.indicatorLeft(), y: -3 })
    }
    .width(this.viewportWidthValue())
    .height(2)
    .position({ x: 0, y: this.indicatorY() })
    .hitTestBehavior(HitTestMode.None)
  }

  private indicatorLeft(): number {
    if (!this.showsWeekColumns) {
      return 0;
    }
    const today: DateParts = StrictDates.todayParts();
    for (let i = 0; i < this.days.length; i++) {
      if (this.days[i].date.equals(today)) {
        return i * this.dayWidthValue();
      }
    }
    return 0;
  }

  private indicatorWidth(): number {
    return this.showsWeekColumns ? this.dayWidthValue() : this.viewportWidthValue();
  }

  private indicatorY(): number {
    return this.yPos(this.shanghaiMinuteOfDay());
  }

  private isNowVisible(): boolean {
    const minute: number = this.shanghaiMinuteOfDay();
    if (minute < this.axisStartMinute() || minute > this.axisEndMinute()) {
      return false;
    }
    return this.includesToday();
  }

  private timeLabel(minute: number): string {
    const hour: number = Math.floor(minute / 60);
    const rest: number = minute % 60;
    return (hour < 10 ? '0' + hour.toString() : hour.toString()) + ':' +
      (rest < 10 ? '0' + rest.toString() : rest.toString());
  }

  private axisClockCenter(): number {
    return CourseBreakAxisLayout.labelCenter(this.indicatorY(), CourseBreakAxisLayout.clockHeight, this.bodyHeight());
  }

  private axisHourLabelCenter(hour: number): number {
    return CourseBreakAxisLayout.labelCenter(this.yPos(hour * 60), CourseBreakAxisLayout.labelHeight, this.bodyHeight());
  }

  private hourLabelObscured(hour: number): boolean {
    return CourseBreakAxisLayout.hourLabelObscured(this.axisHourLabelCenter(hour), this.axisBreakMarkers,
      this.isNowVisible() ? this.axisClockCenter() : null);
  }

  @Builder
  breakAxisMarker(marker: CourseBreakAxisMarker) {
    Divider()
      .strokeWidth(1)
      .color(AppTheme.primary())
      .width(CourseBreakAxisLayout.tickWidth)
      .position({ x: this.hourAxisWidth() - CourseBreakAxisLayout.tickWidth, y: marker.tickY })
    if (marker.labelY !== null) {
      if (marker.labelY !== marker.tickY) {
        Divider()
          .vertical(true)
          .strokeWidth(1)
          .color(AppTheme.primary())
          .height(Math.abs(marker.tickY - marker.labelY))
          .position({ x: this.hourAxisWidth() - CourseBreakAxisLayout.tickWidth,
            y: Math.min(marker.tickY, marker.labelY) })
      }
      Stack({ alignContent: Alignment.Center }) {
        Text(this.timeLabel(marker.minute))
          .fontSize(CalendarTypography.fontSize(this.expanded ? 10 : 9, this.isPc))
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.primary())
      }
      .width(this.hourAxisWidth() - 8)
      .height(CourseBreakAxisLayout.labelHeight)
      .position({ x: 0, y: marker.labelY - CourseBreakAxisLayout.labelHeight / 2 })
      .id('calendar.break-time.' + marker.minute.toString())
    }
  }

  private dayKey(day: CalendarTimelineDay): string {
    return StrictDates.formatDateParts(day.date);
  }
}
