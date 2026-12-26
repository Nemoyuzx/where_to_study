// 宽屏（>= 760vp，含 2in1/PC 与平板展开态）教学日历，对应 iOS 端
// TeachingCalendarView（非移动端布局）：
// 标题 + 视图分段选择 + 日期导航与课表操作 + 日/周时间线（周视图带列）+
// 常展开的月网格（直接显示课程与节假日条目）+ 12 个月年视图与跳转面板。
import { AppModel } from '../../model/AppModel';
import { PersonalActivity } from '../../common/PersonalActivity';
import { PersonalActivityList } from './PersonalActivityList';
import { CalendarCourseSelection, CalendarSelectionEntry, CalendarSelectionKind } from '../../common/CalendarCourseSelection';
import { QMPlusSession } from '../QMPlusSession';
import { CalendarCourseworkItem, CalendarCourseworkProjection, CalendarDeadlineMoments } from './CalendarCourseworkProjection';
import { Course, HolidayItem } from '../../common/Models';
import { CourseRemovalButton } from '../CourseRemovalButton';
import { ScheduleLogic } from '../../common/ScheduleLogic';
import { StrictDates, DateParts } from '../../common/StrictDates';
import { AppTheme } from '../../common/AppTheme';
import { CalendarTypography } from '../../common/CalendarTypography';
import { DeadlineVisual, DeadlineVisualKind } from '../../common/DeadlineVisual';
import { DeviceState } from '../../common/DeviceState';
import { PageTitle } from '../SharedComponents';
import {
  CalendarFormatters, CalendarMode, CalendarModeInfo, CalendarPopoverPosition, CalendarTimelineDay,
  CalendarTimelineLogic, DarkModeProbe, TeachingCalendarLogic
} from './CalendarLogic';
import { TeachingCalendarSession } from './TeachingCalendarSession';
import {
  CoursePlacement, ExpandedCalendarTimelineDayHeaderView,
  MobileCalendarTimelineLayout, MobileCalendarTimelineView
} from './MobileCalendarTimelineView';
import { CalendarDailyInfoCards } from './CalendarDailyInfoCards';
import {
  CalendarDailyInfoSources, PublicDeadlineItem, PublicDeadlineKindInfo, PublicDeadlineSource
} from '../../net/CalendarDailyInfoClient';
import { AppLanguage, AppLocalization, LocalizationValues } from '../../common/AppLocalization';
import { AppContext } from '../../store/AppContext';
import { SharedScheduleRecord, SharedScheduleStore } from '../../store/SharedScheduleStore';
import { SharedCalendarCourse, SharedCalendarProjection } from './SharedCalendarProjection';
import { SharedCalendarCourseList, SharedCalendarMarker } from './SharedCalendarCourseList';

class MonthEventItem {
  readonly id: string;
  readonly title: string;
  readonly tint: ResourceColor;

  constructor(id: string, title: string, tint: ResourceColor) {
    this.id = id;
    this.title = title;
    this.tint = tint;
  }
}

@ComponentV2
export struct ExpandedTeachingCalendarView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Consumer('sharedSchedules') sharedSchedules: SharedScheduleStore = new SharedScheduleStore();
  @Param session: TeachingCalendarSession = new TeachingCalendarSession();
  @Param qmPlusSession: QMPlusSession = new QMPlusSession();
  @Event onEditActivity: (activity: PersonalActivity) => void = () => {};
  @Event onOpenCourse: (source: string, id: string) => boolean = () => false;
  @Local presentedDay: DateParts | null = null;
  @Local presentedDayOpacity: number = 0;
  @Local allDayDialogDay: DateParts | null = null;
  @Local momentDialogItems: CalendarCourseworkItem[] = [];
  @Local allDayDialogModeRawValue: string = CalendarMode.week;
  @Local contentWidth: number = 900;
  @Local timelineViewportWidth: number = 900;
  @Local rootWidth: number = DeviceState.screenWidthVp();
  @Local rootHeight: number = DeviceState.screenHeightVp();
  @Local rootGlobalX: number = 0;
  @Local rootGlobalY: number = 0;
  @Local presentedDayAnchorX: number = 450;
  @Local presentedDayAnchorY: number = 240;
  @Local isDarkMode: boolean = false;
  @Local calendarContentOpacity: number = 1;
  @Local calendarContentAnimating: boolean = false;
  // 时间线数据只在日期、课表或日程源变化时重建一次；同一帧的日期头、全天行和
  // 主体共享快照，避免每个布局修饰符重复 merge/sort 一整周的 DDL。
  @Local timelineDataRevision: number = 0;
  // PC（2in1）按 Windows Tauri 布局；平板/折叠屏按 Android 折叠屏布局。
  @Local isPc: boolean = DeviceState.isPc2in1();
  private darkModeProbe: DarkModeProbe = new DarkModeProbe();
  private cachedTimelineRevision: number = -1;
  private cachedTimelineScopeKey: string = '';
  private cachedTimelineSharedRecords: SharedScheduleRecord[] | null = null;
  private cachedTimelineDays: CalendarTimelineDay[] = [];
  private cachedTimelineAllDayItems: Map<string, ExpandedAllDayItem[]> =
    new Map<string, ExpandedAllDayItem[]>();
  private cachedTimelineAllDayRowCount: number = 0;
  private cachedTimelinePlacements: Map<string, CoursePlacement[]> =
    new Map<string, CoursePlacement[]>();
  private readonly sharedCalendar: SharedCalendarProjection = new SharedCalendarProjection();
  private contentMotionRevision: number = 0;
  private contentSwitchTimer: number = -1;
  private contentSettleTimer: number = -1;
  private pendingContentDate: DateParts | null = null;
  private pendingContentMode: CalendarMode | null = null;
  private pendingMonthAnchor: boolean = false;
  private yearPopupMotionRevision: number = 0;
  private yearPopupMountTimer: number = -1;

  @Monitor('session.selectedDate', 'session.modeRawValue', 'model.schedule', 'model.personalActivityStore.revision',
    'model.holidaysByYear', 'model.assignmentDeadlinesByDate', 'model.publicDeadlinesByDate',
    'model.favoriteDeadlines', 'model.competitionDeadlinesEnabled', 'qmPlusSession.snapshot', 'model.qmplusEnabled',
    'model.conferenceDeadlinesEnabled', 'model.schoolContestNoticesEnabled',
    'model.summerCampDeadlinesEnabled', 'model.hackathonDeadlinesEnabled',
    'model.customDeadlinesEnabled', 'model.languageSettingRawValue', 'model.systemLanguageID',
    'model.colorTheme.selection', 'model.colorTheme.dark', 'model.runtimeMode')
  onTimelineDataChange(monitor: IMonitor): void {
    this.timelineDataRevision++;
  }

  aboutToAppear(): void {
    this.darkModeProbe.register((dark: boolean) => {
      this.isDarkMode = dark;
    });
  }

  aboutToDisappear(): void {
    this.commitPendingContentMotion();
    this.cancelContentMotion();
    this.yearPopupMotionRevision++;
    if (this.yearPopupMountTimer >= 0) {
      clearTimeout(this.yearPopupMountTimer);
      this.yearPopupMountTimer = -1;
    }
    this.presentedDay = null;
    this.presentedDayOpacity = 0;
    this.darkModeProbe.unregister();
  }

  private mode(): CalendarMode {
    return CalendarModeInfo.fromRawValue(this.session.modeRawValue);
  }

  private isEnglish(): boolean {
    return this.model.resolvedLanguage() === AppLanguage.english;
  }

  private selectedDate(): DateParts {
    return this.session.selectedDate;
  }

  private setSelectedDate(date: DateParts): void {
    this.cancelContentMotion();
    this.session.selectDate(date);
  }

  private setMode(mode: CalendarMode): void {
    this.cancelContentMotion();
    this.session.modeRawValue = mode;
  }

  private coursesOn(date: DateParts): Course[] {
    return this.model.coursesOn(date);
  }

  private sharedCoursesOn(date: DateParts): SharedCalendarCourse[] {
    return this.model.isSampleMode() ? [] : this.sharedCalendar.coursesOn(this.sharedSchedules.records, date);
  }

  private holidayItemsOn(date: DateParts): HolidayItem[] {
    const target: string = StrictDates.formatDateParts(date);
    const result: HolidayItem[] = [];
    for (const item of this.model.holidayItems(date.year)) {
      if (item.date === target) {
        result.push(item);
      }
    }
    return result;
  }

  private weekDates(): DateParts[] {
    const weekday: number = StrictDates.weekdayMonday1(this.selectedDate());
    const start: DateParts = StrictDates.addDays(this.selectedDate(), 1 - weekday);
    const result: DateParts[] = [];
    for (let i = 0; i < 7; i++) {
      result.push(StrictDates.addDays(start, i));
    }
    return result;
  }

  private monthGridDates(containing: DateParts): DateParts[] {
    const first: DateParts = new DateParts(containing.year, containing.month, 1);
    const leading: number = StrictDates.weekdayMonday1(first) - 1;
    const gridStart: DateParts = StrictDates.addDays(first, -leading);
    const result: DateParts[] = [];
    for (let i = 0; i < 42; i++) {
      result.push(StrictDates.addDays(gridStart, i));
    }
    return result;
  }

  private visibleHolidayYears(): number[] {
    const result: Set<number> = new Set<number>();
    if (this.mode() === CalendarMode.week) {
      for (const day of this.weekDates()) {
        result.add(day.year);
      }
    } else if (this.mode() === CalendarMode.month) {
      for (const day of this.monthGridDates(this.selectedDate())) {
        result.add(day.year);
      }
    } else {
      result.add(this.selectedDate().year);
    }
    const list: number[] = [];
    for (const year of result) {
      list.push(year);
    }
    return list;
  }

  private holidayStatus(): string {
    for (const year of this.visibleHolidayYears()) {
      const status: string | undefined = this.model.holidayStatusByYear.get(year);
      if (status !== undefined && status.length > 0) {
        return status;
      }
    }
    return '';
  }

  private moveDate(direction: number): void {
    const mode: CalendarMode = this.pendingContentMode ?? this.mode();
    const baseDate: DateParts = this.pendingContentDate ?? this.selectedDate();
    const anchoredMonthNavigation: boolean = mode === CalendarMode.month;
    const target: DateParts = anchoredMonthNavigation ?
      this.session.monthNavigationDestination(direction, baseDate) :
      TeachingCalendarLogic.movedDate(baseDate, mode, direction);
    this.animateSelectedDate(target, anchoredMonthNavigation);
  }

  private animateSelectedDate(target: DateParts,
    preservesMonthNavigationAnchor: boolean = false): void {
    if (target.equals(this.pendingContentDate ?? this.selectedDate())) {
      return;
    }
    this.pendingContentDate = target;
    this.pendingMonthAnchor = preservesMonthNavigationAnchor;
    this.animatePendingContentMotion();
  }

  private animateMode(target: CalendarMode): void {
    if (target === (this.pendingContentMode ?? this.mode())) {
      return;
    }
    this.pendingContentMode = target;
    this.animatePendingContentMotion();
  }

  private animatePendingContentMotion(): void {
    this.clearContentMotionTimers();
    const revision: number = ++this.contentMotionRevision;
    this.calendarContentAnimating = true;
    this.getUIContext().animateTo({ duration: 90, curve: Curve.EaseOut }, () => {
      this.calendarContentOpacity = 0.72;
    });
    this.contentSwitchTimer = setTimeout(() => {
      this.contentSwitchTimer = -1;
      if (revision !== this.contentMotionRevision) {
        return;
      }
      this.commitPendingContentMotion();
      this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseOut }, () => {
        this.calendarContentOpacity = 1;
      });
      this.contentSettleTimer = setTimeout(() => {
        this.contentSettleTimer = -1;
        if (revision !== this.contentMotionRevision) {
          return;
        }
        this.calendarContentAnimating = false;
      }, 150);
    }, 96);
  }

  private commitPendingContentMotion(): void {
    if (this.pendingContentDate !== null) {
      if (this.pendingMonthAnchor) {
        this.session.commitMonthNavigation(this.pendingContentDate);
      } else {
        this.session.selectDate(this.pendingContentDate);
      }
      this.pendingContentDate = null;
      this.pendingMonthAnchor = false;
    }
    if (this.pendingContentMode !== null) {
      this.session.modeRawValue = this.pendingContentMode;
      this.pendingContentMode = null;
    }
  }

  private clearContentMotionTimers(): void {
    if (this.contentSwitchTimer >= 0) {
      clearTimeout(this.contentSwitchTimer);
      this.contentSwitchTimer = -1;
    }
    if (this.contentSettleTimer >= 0) {
      clearTimeout(this.contentSettleTimer);
      this.contentSettleTimer = -1;
    }
  }

  private cancelContentMotion(): void {
    this.contentMotionRevision++;
    this.clearContentMotionTimers();
    this.pendingContentDate = null;
    this.pendingContentMode = null;
    this.pendingMonthAnchor = false;
    this.calendarContentAnimating = false;
    this.calendarContentOpacity = 1;
  }

  private periodTitle(): string {
    const base: string = TeachingCalendarLogic.periodTitle(
      this.selectedDate(), this.mode(), this.model.resolvedLanguage());
    if (this.mode() !== CalendarMode.week) {
      return base;
    }
    const calendarWeek: number = StrictDates.isoWeekNumber(this.selectedDate());
    const teachingWeek: number | null = this.model.weekNumberOn(this.selectedDate());
    if (this.isEnglish()) {
      return base + ' · Calendar Week ' + calendarWeek.toString() +
        (teachingWeek === null ? ' · Outside teaching weeks' :
          ' · Teaching Week ' + teachingWeek.toString());
    }
    if (this.model.resolvedLanguage() !== AppLanguage.simplifiedChinese) {
      return base + ' · ' + this.localizedWeekText(calendarWeek, teachingWeek);
    }
    return base + ' · 公历第 ' + calendarWeek.toString() + ' 周' +
      (teachingWeek === null ? ' · 非教学周' :
        ' · 第 ' + teachingWeek.toString() + ' 教学周');
  }

  private timelineContextText(): string {
    const calendarWeek: number = StrictDates.isoWeekNumber(this.selectedDate());
    const teachingWeek: number | null = this.model.weekNumberOn(this.selectedDate());
    if (this.isEnglish()) {
      return 'Calendar Week ' + calendarWeek.toString() +
        (teachingWeek === null ? ' · Outside teaching weeks' :
          ' · Teaching Week ' + teachingWeek.toString());
    }
    if (this.model.resolvedLanguage() !== AppLanguage.simplifiedChinese) {
      return this.localizedWeekText(calendarWeek, teachingWeek);
    }
    return '公历第 ' + calendarWeek.toString() + ' 周' +
      (teachingWeek === null ? ' · 非教学周' :
        ' · 第 ' + teachingWeek.toString() + ' 教学周');
  }

  private monthWeekLabel(day: DateParts): string {
    if (StrictDates.weekdayMonday1(day) !== 1) {
      return '';
    }
    const calendarWeek: number = StrictDates.isoWeekNumber(day);
    const teachingWeek: number | null = this.model.weekNumberOn(day);
    if (this.isEnglish()) {
      return 'Cal ' + calendarWeek.toString() + ' · Teach ' +
        (teachingWeek === null ? '—' : teachingWeek.toString());
    }
    if (this.model.resolvedLanguage() !== AppLanguage.simplifiedChinese) {
      const language: AppLanguage = this.model.resolvedLanguage();
      return AppLocalization.format('公历{week} · 教学{teaching}',
        new LocalizationValues('week', calendarWeek.toString(), 'teaching',
          teachingWeek === null ? '—' : teachingWeek.toString()),
        language, language);
    }
    return '公历' + calendarWeek.toString() + ' · 教学' +
      (teachingWeek === null ? '—' : teachingWeek.toString());
  }

  private localizedWeekText(calendarWeek: number, teachingWeek: number | null): string {
    const language: AppLanguage = this.model.resolvedLanguage();
    const calendarText: string = AppLocalization.format('公历第 {week} 周',
      new LocalizationValues('week', calendarWeek.toString()), language, language);
    const teachingText: string = teachingWeek === null ? this.model.text('非教学周') :
      AppLocalization.format('第 {week} 教学周',
        new LocalizationValues('week', teachingWeek.toString()), language, language);
    return calendarText + ' · ' + teachingText;
  }

  private statusMessages(): string[] {
    const result: string[] = [];
    const holiday: string = this.holidayStatus();
    if (holiday.length > 0) {
      result.push(holiday);
    }
    if (this.model.statusMessage.length > 0) {
      result.push(this.model.statusMessage);
    }
    if (this.model.calendarImportStatusMessage.length > 0) {
      result.push(this.model.calendarImportStatusMessage);
    }
    return result;
  }

  private handleDesktopKey(event: KeyEvent): boolean {
    if (!this.isPc || event.type !== KeyType.Down) {
      return false;
    }
    if (event.keyCode === 2068 || event.keyCode === 2014) {
      this.moveDate(-1);
      return true;
    }
    if (event.keyCode === 2069 || event.keyCode === 2015) {
      this.moveDate(1);
      return true;
    }
    if (event.keyCode === 2081) {
      this.animateSelectedDate(StrictDates.todayParts());
      return true;
    }
    const targetMode: CalendarMode | null = event.keyCode === 2020 ? CalendarMode.day :
      (event.keyCode === 2039 ? CalendarMode.week :
        (event.keyCode === 2029 ? CalendarMode.month :
          (event.keyCode === 2041 ? CalendarMode.year : null)));
    if (targetMode !== null) {
      this.animateMode(targetMode);
      return true;
    }
    if (event.keyCode === 2070) {
      this.dismissYearDay();
      this.allDayDialogDay = null;
      return true;
    }
    return false;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.mode() === CalendarMode.day || this.mode() === CalendarMode.week ||
        (this.isPc && this.mode() === CalendarMode.month)) {
        Column({ space: 16 }) {
          this.titleBar()
          Column({ space: 14 }) {
            this.calendarPanelHeader()
            Column() {
              if (this.mode() === CalendarMode.month) {
                this.desktopMonthContent()
              } else {
                this.timelineContent()
              }
            }
            .layoutWeight(1)
            .width('100%')
            .opacity(this.calendarContentOpacity)
          }
          .layoutWeight(1)
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .padding(16)
        .width('100%')
        .height('100%')
        .alignItems(HorizontalAlign.Start)
        .onAreaChange((oldArea: Area, newArea: Area) => {
          this.contentWidth = Number(newArea.width);
        })
      } else {
        Scroll() {
          Column({ space: 16 }) {
            this.titleBar()
            Column({ space: 14 }) {
              this.calendarPanelHeader()
              Column() {
                if (this.mode() === CalendarMode.month) {
                  this.monthContent()
                } else {
                  this.yearContent()
                }
              }
              .width('100%')
              .opacity(this.calendarContentOpacity)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .padding(16)
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .onAreaChange((oldArea: Area, newArea: Area) => {
            this.contentWidth = Number(newArea.width);
          })
        }
        .width('100%')
        .height('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
      }

      if (this.presentedDay !== null) {
        this.jumpOverlay()
      }
      if (this.allDayDialogDay !== null) {
        this.weekAllDayDialogOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .id('calendar.expanded.root')
    .backgroundColor(AppTheme.background())
    .focusable(this.isPc)
    .focusOnTouch(this.isPc)
    .onKeyEvent((event: KeyEvent): boolean => this.handleDesktopKey(event))
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.rootWidth = Number(newArea.width);
      this.rootHeight = Number(newArea.height);
      this.rootGlobalX = Number(newArea.globalPosition.x);
      this.rootGlobalY = Number(newArea.globalPosition.y);
    })
  }

  @Builder
  titleBar() {
    Row({ space: 24 }) {
      PageTitle({ eyebrow: 'BUPT Classroom Planner', title: this.periodTitle() })
        .layoutWeight(1)
      Row({ space: 8 }) {
        Text(this.model.text('视图'))
          .fontSize(13)
          .fontColor(AppTheme.text())
          .maxLines(1)
        Row() {
          ForEach(CalendarModeInfo.all, (item: CalendarMode) => {
            Text(this.model.text(item))
              .fontSize(13)
              .fontWeight(this.mode() === item ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(this.mode() === item ? AppTheme.onPrimary() : AppTheme.text())
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(20)
              .backgroundColor(this.mode() === item ?
                AppTheme.primaryFill() : Color.Transparent)
              .borderRadius(6)
              .onClick(() => {
                this.animateMode(item);
              })
          }, (item: CalendarMode) => 'mode.' + item)
        }
        .layoutWeight(1)
        .height(24)
        .padding(2)
        .borderRadius(8)
        .border({ radius: 8, width: 1, color: AppTheme.border() })
        .backgroundColor(AppTheme.background())
      }
      .width(this.model.resolvedLanguage() === AppLanguage.simplifiedChinese ||
        this.model.resolvedLanguage() === AppLanguage.traditionalChinese ? 170 : 243)
    }
    .width('100%')
    .alignItems(VerticalAlign.Bottom)
  }

  @Builder
  calendarPanelHeader() {
    Column({ space: 14 }) {
      this.dateControls()
      ForEach(this.statusMessages(), (message: string, index: number) => {
        Text(this.model.text(message))
          .fontSize(10)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }, (message: string, index: number) => 'status.' + index.toString() + '.' + message)
      Divider()
        .color(AppTheme.border())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  dateControls() {
    Row({ space: 8 }) {
      Text('‹')
        .fontSize(20)
        .fontColor(AppTheme.text())
        .width(32)
        .height(32)
        .textAlign(TextAlign.Center)
        .borderRadius(6)
        .border({ radius: 6, width: 1, color: AppTheme.border() })
        .onClick(() => {
          this.moveDate(-1);
        })

      Row({ space: 7 }) {
        SymbolGlyph($r('sys.symbol.calendar'))
          .fontSize(14)
          .fontColor([AppTheme.text()])
        Text(StrictDates.formatDateParts(this.selectedDate()))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.text())
      }
      .width(148)
      .height(32)
      .padding({ left: 10, right: 10 })
      .borderRadius(7)
      .border({ radius: 7, width: 1, color: AppTheme.border() })
      .backgroundColor(AppTheme.background())

      Text(this.model.text('今天'))
        .fontSize(13)
        .fontColor(AppTheme.text())
        .width(48)
        .height(32)
        .textAlign(TextAlign.Center)
        .borderRadius(6)
        .border({ radius: 6, width: 1, color: AppTheme.border() })
        .onClick(() => {
          this.animateSelectedDate(StrictDates.todayParts());
        })

      Text('›')
        .fontSize(20)
        .fontColor(AppTheme.text())
        .width(32)
        .height(32)
        .textAlign(TextAlign.Center)
        .borderRadius(6)
        .border({ radius: 6, width: 1, color: AppTheme.border() })
        .onClick(() => {
          this.moveDate(1);
        })

      Blank()
        .layoutWeight(1)

      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(13)
              .fontColor([AppTheme.text()])
            Text(this.model.isRefreshingSchedule ? this.model.text('正在获取…') :
              this.model.text('获取/刷新个人课表'))
              .fontSize(13)
              .fontColor(AppTheme.text())
              .maxLines(1)
          }
            .height(24)
            .padding({ left: 12, right: 12 })
            .borderRadius(6)
            .border({ radius: 6, width: 1, color: AppTheme.border() })
            .backgroundColor(AppTheme.background())
            .onClick(() => {
              if (!this.model.isRefreshingSchedule && !this.model.isImportingCalendar) {
                this.model.refreshSchedule();
              }
            })

          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.calendar_badge_plus'))
              .fontSize(13)
              .fontColor([AppTheme.text()])
            Text(this.model.isImportingCalendar ? this.model.text('正在导入…') :
              this.model.text('导入系统日历'))
              .fontSize(13)
              .fontColor(AppTheme.text())
              .maxLines(1)
          }
            .height(24)
            .padding({ left: 12, right: 12 })
            .borderRadius(6)
            .border({ radius: 6, width: 1, color: AppTheme.border() })
            .backgroundColor(AppTheme.background())
            .onClick(() => {
              if (this.model.schedule !== null && !this.model.isRefreshingSchedule &&
                !this.model.isImportingCalendar) {
                this.model.importScheduleToCalendar();
              }
            })
        }

        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.star'))
            .fontSize(13)
            .fontColor([AppTheme.text()])
          Text(this.model.isImportingCalendar ? this.model.text('正在导入…') :
            this.model.text('导入已收藏日程'))
            .fontSize(13)
            .fontColor(AppTheme.text())
            .maxLines(1)
        }
          .height(24)
          .padding({ left: 12, right: 12 })
          .borderRadius(6)
          .border({ radius: 6, width: 1, color: AppTheme.border() })
          .backgroundColor(AppTheme.background())
          .opacity(this.model.favoriteDeadlines.length > 0 && !this.model.isImportingCalendar ? 1 : 0.55)
          .onClick(() => {
            if (this.model.favoriteDeadlines.length > 0 && !this.model.isImportingCalendar) {
              this.model.importFavoritesToCalendar();
            }
          })
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
  }

  @Builder
  timelineContent() {
    Column({ space: 12 }) {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.graduationcap'))
          .fontSize(12)
          .fontColor([AppTheme.secondaryText()])
        Text(this.timelineContextText())
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.secondaryText())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .height(18)
      .id('calendar.expanded.week-context')

      Column({ space: 0 }) {
        if (this.isPc) {
          this.timelineHeader()
        }
        Scroll() {
          Column({ space: 0 }) {
            if (!this.isPc) {
              this.timelineHeader()
            }
            MobileCalendarTimelineView({
              courseSelection: this.session.courseSelection,
              days: this.timelineDays(),
              placements: this.timelinePlacements(),
              coursework: this.timelineCoursework(),
              selectedDate: this.selectedDate(),
              showsWeekColumns: this.mode() === CalendarMode.week,
              expanded: true,
              fixedDayAreaWidth: this.timelineDayAreaWidth(),
              onSelectDay: (day: DateParts): void => {
                this.setSelectedDate(day);
              },
              onEditActivity: this.onEditActivity,
              onOpenCoursework: (item: CalendarCourseworkItem, day: DateParts): void => {
                if (item.courseID === null || !this.onOpenCourse(item.source, item.courseID)) {
                  this.presentAllDayDialog(day, this.mode());
                  this.momentDialogItems = [item];
                }
              },
              onMoreCoursework: (items: CalendarCourseworkItem[], day: DateParts): void => {
                this.presentAllDayDialog(day, this.mode());
                this.momentDialogItems = items;
              }
            })
              .id('calendar.expanded.timeline-body')
          }
          .width('100%')
        }
        .layoutWeight(1)
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
        .width('100%')
        .id('calendar.expanded.timeline-scroll')
      }
      .layoutWeight(1)
      .width('100%')
      .onAreaChange((oldArea: Area, newArea: Area) => {
        this.timelineViewportWidth = Number(newArea.width);
      })
    }
    .width('100%')
    .height('100%')
    .id('calendar.expanded.timeline-container')
  }

  @Builder
  timelineHeader() {
    Column({ space: 0 }) {
      ExpandedCalendarTimelineDayHeaderView({
        days: this.timelineDays(),
        selectedDate: this.selectedDate(),
        dayAreaWidth: this.timelineDayAreaWidth(),
        onSelectDay: (day: DateParts): void => {
          this.setSelectedDate(day);
        }
      })
      this.allDayRow()
    }
    .width('100%')
    .id('calendar.expanded.timeline-header')
  }

  private timelineDayAreaWidth(): number {
    return Math.max(this.timelineViewportWidth - MobileCalendarTimelineLayout.expandedAxisWidth(), 1);
  }

  private timelineDates(): DateParts[] {
    return this.mode() === CalendarMode.week ?
      this.weekDates() : [this.selectedDate()];
  }

  private timelineDayCount(): number {
    return this.mode() === CalendarMode.week ? 7 : 1;
  }

  private timelineCoursework(): Map<string, CalendarCourseworkItem[]> {
    const result: Map<string, CalendarCourseworkItem[]> = new Map<string, CalendarCourseworkItem[]>();
    for (const day of this.timelineDays()) {
      const items: CalendarCourseworkItem[] = [];
      if (this.model.isSampleMode()) {
        for (const item of this.allDayItemsOn(day.date)) { if (item.coursework !== null) { items.push(item.coursework); } }
      } else {
        const date: string = StrictDates.formatDateParts(day.date);
        items.push(...CalendarDeadlineMoments.cloudOn(date, this.model.assignmentMomentCatalog, this.model.cloudCourses));
        if (this.model.qmplusEnabled) { items.push(...CalendarCourseworkProjection.qm(date, this.qmPlusSession.snapshot)); }
      }
      result.set(StrictDates.formatDateParts(day.date), items);
    }
    return result;
  }

  private timelineDays(): CalendarTimelineDay[] {
    this.ensureTimelineSnapshot();
    return this.cachedTimelineDays;
  }

  private timelinePlacements(): Map<string, CoursePlacement[]> {
    this.ensureTimelineSnapshot();
    return this.cachedTimelinePlacements;
  }

  private timelineAllDayItemsOn(day: DateParts): ExpandedAllDayItem[] {
    this.ensureTimelineSnapshot();
    return this.cachedTimelineAllDayItems.get(StrictDates.formatDateParts(day)) ?? [];
  }

  private ensureTimelineSnapshot(): void {
    const revision: number = this.timelineDataRevision;
    const sharedRecords: SharedScheduleRecord[] = this.sharedSchedules.records;
    const scopeKey: string = this.mode() + '|' + StrictDates.formatDateParts(this.selectedDate()) +
      '|' + this.model.resolvedLanguage() + '|' + JSON.stringify(this.model.colorTheme.selection) +
      '|' + this.model.colorTheme.dark + '|' + this.model.isSampleMode();
    if (this.cachedTimelineRevision === revision && this.cachedTimelineScopeKey === scopeKey &&
      this.cachedTimelineSharedRecords === sharedRecords) {
      return;
    }
    const days: DateParts[] = this.timelineDates();
    const timelineDays: CalendarTimelineDay[] = [];
    const allDayItems: Map<string, ExpandedAllDayItem[]> =
      new Map<string, ExpandedAllDayItem[]>();
    let maximumAllDayItems: number = 0;
    for (const day of days) {
      timelineDays.push(new CalendarTimelineDay(day, this.coursesOn(day), this.holidayItemsOn(day), this.sharedCoursesOn(day),
        this.model.personalActivitiesOn(day)));
      const items: ExpandedAllDayItem[] = this.allDayItemsOn(day);
      allDayItems.set(StrictDates.formatDateParts(day), items);
      maximumAllDayItems = Math.max(maximumAllDayItems, items.length);
    }
    this.cachedTimelineDays = timelineDays;
    this.cachedTimelineAllDayItems = allDayItems;
    this.cachedTimelineAllDayRowCount = MobileCalendarTimelineLayout.expandedAllDayRowCount(maximumAllDayItems);
    this.cachedTimelinePlacements = MobileCalendarTimelineView.placementsFor(timelineDays);
    this.cachedTimelineRevision = revision;
    this.cachedTimelineScopeKey = scopeKey;
    this.cachedTimelineSharedRecords = sharedRecords;
  }

  @Builder
  allDayRow() {
    if (this.allDayRowCount() > 0) {
      Row({ space: 0 }) {
        Row({ space: 0 }) {
          Blank()
            .width(MobileCalendarTimelineLayout.expandedHourAxisWidth)
            .height(this.allDayRowHeight())
          Text(this.model.text('全天'))
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(AppTheme.text())
            .width(MobileCalendarTimelineLayout.expandedSlotAxisWidth)
            .height(this.allDayRowHeight())
            .textAlign(TextAlign.Center)
            .border({ width: { left: 1 }, color: AppTheme.border() })
        }
        .width(MobileCalendarTimelineLayout.expandedAxisWidth())
        .height(this.allDayRowHeight())
        .backgroundColor(AppTheme.background())
        .border({ width: { right: 1, bottom: 1 }, color: AppTheme.border() })
        .id('calendar.expanded.all-day-axis')

        Row({ space: 0 }) {
          ForEach(this.timelineDays(), (day: CalendarTimelineDay, dayIndex: number) => {
            Column({ space: 0 }) {
              ForEach(this.timelineAllDayItemsOn(day.date).slice(0,
                MobileCalendarTimelineLayout.expandedVisibleAllDayEventCount(this.timelineAllDayItemsOn(day.date).length)), (item: ExpandedAllDayItem) => {
                Row({ space: 3 }) {
                  Text(item.timeLabel)
                    .fontSize(CalendarTypography.fontSize(9, this.isPc))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(item.tint)
                    .maxLines(1)
                  Text((this.allDaySelected(day.date, item) ? '✓ ' : '') + item.title)
                    .fontSize(CalendarTypography.fontSize(9, this.isPc))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(item.tint)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                  .width('100%')
                  .height(MobileCalendarTimelineLayout.expandedAllDayRowHeight)
                  .padding({ left: 4, right: 4 })
                  .backgroundColor(item.fill)
                  .borderRadius(6)
                  .accessibilitySelected(this.allDaySelected(day.date, item))
                  .gesture(GestureGroup(GestureMode.Exclusive,
                    LongPressGesture({ repeat: false }).onAction(() => this.selectAllDay(day.date, item, true)),
                    TapGesture().onAction(() => this.activateAllDayItem(day.date, item, false))))
              }, (item: ExpandedAllDayItem) => 'wide-all-day.' + item.id + '.' + item.title + AppTheme.colorKey())
              if (MobileCalendarTimelineLayout.expandedHiddenAllDayEventCount(this.timelineAllDayItemsOn(day.date).length) > 0) {
                Text('+' + MobileCalendarTimelineLayout.expandedHiddenAllDayEventCount(this.timelineAllDayItemsOn(day.date).length).toString())
                  .fontSize(CalendarTypography.fontSize(9, this.isPc)).fontColor(AppTheme.secondaryText()).width('100%')
                  .height(MobileCalendarTimelineLayout.expandedAllDayRowHeight).borderRadius(6)
                  .onClick(() => this.presentAllDayDialog(day.date, this.mode()))
              }
            }
            .width(MobileCalendarTimelineLayout.fittedDayWidth(
              this.timelineDayAreaWidth(), this.timelineDayCount()))
            .height(this.allDayRowHeight())
            .border({ width: { left: 1, bottom: 1 }, color: AppTheme.border() })
            .backgroundColor(day.date.equals(this.selectedDate()) ?
              AppTheme.selectedDateSurface() : AppTheme.background())
            .alignItems(HorizontalAlign.Start)
            .id('calendar.expanded.all-day.' + dayIndex.toString())
          }, (day: CalendarTimelineDay) => 'wide-all-day-day.' +
            StrictDates.formatDateParts(day.date))
        }
        .width(this.timelineDayAreaWidth())
        .height(this.allDayRowHeight())
      }
      .width('100%')
      .height(this.allDayRowHeight())
      .backgroundColor(AppTheme.background())
    }
  }

  private allDayRowCount(): number {
    this.ensureTimelineSnapshot();
    return this.cachedTimelineAllDayRowCount;
  }

  private allDayRowHeight(): number {
    return this.allDayRowCount() * MobileCalendarTimelineLayout.expandedAllDayRowHeight;
  }

  private allDayItemsOn(day: DateParts): ExpandedAllDayItem[] {
    const result: ExpandedAllDayItem[] = [];
    for (const activity of this.model.personalActivitiesOn(day)) {
      if (!activity.allDay) { continue; }
      result.push(new ExpandedAllDayItem('personal-activity.' + activity.id, activity.title, this.model.text('全天'),
        AppTheme.selectionText(), AppTheme.selection(), null, null, null, activity));
    }
    for (const course of this.coursesOn(day)) {
      if (course.eventKind === 'exam' && !ScheduleLogic.hasTime(course)) {
        result.push(new ExpandedAllDayItem(course.id, this.model.text('考试') + ' · ' + course.name,
          this.model.text('无时间'), AppTheme.accent(), AppTheme.selection()));
      }
    }
    for (const item of this.holidayItemsOn(day)) {
      result.push(new ExpandedAllDayItem(
        StrictDates.formatDateParts(day) + '.holiday.' + item.id(),
        this.model.text(item.type === 'holiday' ? '休' : '班') + ' ' + item.name,
        TeachingCalendarLogic.allDayTimeLabel('', this.model.text('全天')),
        item.type === 'holiday' ? AppTheme.holiday() : AppTheme.selectionText(),
        AppTheme.selection()));
    }
    const date: string = StrictDates.formatDateParts(day);
    for (const item of this.model.assignmentDeadlinesByDate.get(date) ?? []) {
      const coursework: CalendarCourseworkItem = CalendarCourseworkProjection.cloud(item, this.model.cloudCourses);
      result.push(new ExpandedAllDayItem(date + '.assignment.' + item.key(),
        this.model.text('作业') + ' · ' + item.title,
        this.deadlineTime(item.deadline), AppTheme.assignment(), AppTheme.assignmentSurface(),
        null, CalendarDailyInfoSources.assignments, coursework));
    }
    if (this.model.qmplusEnabled && !this.model.isSampleMode()) {
      for (const item of CalendarCourseworkProjection.qm(date, this.qmPlusSession.snapshot)) {
        result.push(new ExpandedAllDayItem(item.key, this.model.text(item.kind === 'quiz' ? '测验' : '作业') + ' · ' + item.title,
          this.deadlineTime(item.deadline), AppTheme.assignment(), AppTheme.assignmentSurface(), null, null, item));
      }
    }
    for (const item of this.model.deadlineItems(date)) {
        const title: string = item.source === PublicDeadlineSource.schoolNotice ?
          this.model.text('校内') + ' · ' + item.name :
          this.model.text(PublicDeadlineKindInfo.title(item.kind)) + ' · ' + item.name;
        result.push(new ExpandedAllDayItem(date + '.deadline.' + item.id, title,
          this.deadlineTime(item.deadline),
          DeadlineVisual.colorForItem(item), DeadlineVisual.surfaceForItem(item), item,
          item.officialURL));
    }
    return result;
  }

  private deadlineTime(value: string): string {
    return TeachingCalendarLogic.allDayTimeLabel(value, this.model.text('全天'));
  }

  private allDaySelection(day: DateParts, item: ExpandedAllDayItem): CalendarSelectionEntry | null {
    if (item.activity !== null) {
      return CalendarCourseSelection.fromActivity(item.activity, this.model.text('全天'));
    }
    if (item.coursework !== null) {
      return CalendarCourseSelection.fromDeadline(item.coursework.kind === 'quiz' ? CalendarSelectionKind.quiz :
        CalendarSelectionKind.assignment, item.coursework.key, item.coursework.title, item.coursework.deadline, day);
    }
    if (item.deadlineItem !== null && item.deadlineItem.source === PublicDeadlineSource.custom) {
      return CalendarCourseSelection.fromDeadline(CalendarSelectionKind.custom,
        this.model.favoriteDeadlineKey(item.deadlineItem), item.deadlineItem.name, item.deadlineItem.deadline, day);
    }
    const exam: Course | undefined = this.coursesOn(day).find((course: Course): boolean =>
      course.eventKind === 'exam' && course.id === item.id);
    return exam === undefined ? null : CalendarCourseSelection.fromCourse(this.model.schedule, exam, day);
  }

  private allDaySelected(day: DateParts, item: ExpandedAllDayItem): boolean {
    const entry: CalendarSelectionEntry | null = this.allDaySelection(day, item);
    return entry !== null && this.session.courseSelection.contains(entry.key);
  }

  private selectAllDay(day: DateParts, item: ExpandedAllDayItem, longPress: boolean): boolean {
    if (!longPress && !this.session.courseSelection.active) { return false; }
    const entry: CalendarSelectionEntry | null = this.allDaySelection(day, item);
    if (entry !== null) { this.session.courseSelection.toggleEntry(this.model.schedule, entry); }
    return this.session.courseSelection.active;
  }

  private activateAllDayItem(day: DateParts, item: ExpandedAllDayItem,
    fromDialog: boolean): void {
    if (this.selectAllDay(day, item, false)) { return; }
    if (item.activity !== null) {
      this.allDayDialogDay = null;
      this.onEditActivity(item.activity);
      return;
    }
    if (item.coursework !== null) {
      if (item.coursework.courseID !== null && this.onOpenCourse(item.coursework.source, item.coursework.courseID)) {
        this.allDayDialogDay = null; return;
      }
      this.presentAllDayDialog(day, this.mode());
      return;
    }
    if (TeachingCalendarLogic.allDayCardAction(item.linkURL) === 'link') {
      try {
        AppContext.get().openLink(item.linkURL as string);
      } catch (e) {
        // 系统无法打开链接时保持在当前页。
      }
      return;
    }
    this.setSelectedDate(day);
    if (fromDialog) {
      this.allDayDialogDay = null;
      this.showYearDay(day, this.rootWidth / 2, this.rootHeight / 2);
      return;
    }
    this.presentAllDayDialog(day, this.mode());
  }

  @Builder
  monthContent() {
    Column({ space: 12 }) {
      this.monthWeekdayHeader()
      this.monthBody()
    }
    .width('100%')
  }

  @Builder
  desktopMonthContent() {
    Column({ space: 12 }) {
      this.monthWeekdayHeader()
      Scroll() {
        this.monthBody()
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
      .id('calendar.expanded.month-scroll')
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  monthWeekdayHeader() {
    Row({ space: 4 }) {
      ForEach(CalendarFormatters.weekdayLabels, (label: string) => {
        Text(this.model.text(label))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.secondaryText())
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .height(18)
      }, (label: string) => 'month-weekday.' + label)
    }
    .width('100%')
    .id('calendar.expanded.month-weekday-header')
  }

  @Builder
  monthBody() {
    Column({ space: 12 }) {
      Grid() {
        ForEach(this.monthGridDates(new DateParts(
          this.selectedDate().year, this.selectedDate().month, 1)),
          (day: DateParts) => {
            GridItem() {
              this.monthDayCell(day)
            }
          }, (day: DateParts) => 'month-day.' + StrictDates.formatDateParts(day))
      }
      .columnsTemplate('repeat(7, 1fr)')
      .columnsGap(this.isPc ? 4 : 2)
      .rowsGap(this.isPc ? 4 : 2)
      .width('100%')

      Column({ space: 10 }) {
        this.daySummaryCard(this.selectedDate())
        PersonalActivityList({ activities: this.model.personalActivitiesOn(this.selectedDate()),
          selection: this.session.courseSelection, schedule: this.model.schedule, label: this.model.text('个人活动'),
          allDayLabel: this.model.text('全天'), onEdit: this.onEditActivity })
        if (this.sharedCoursesOn(this.selectedDate()).length > 0) {
          SharedCalendarCourseList({ entries: this.sharedCoursesOn(this.selectedDate()), language: this.model.resolvedLanguage() })
        }
        CalendarDailyInfoCards({ day: this.selectedDate(), courseSelection: this.session.courseSelection,
          qmPlusSession: this.qmPlusSession })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
  }

  @Builder
  monthDayCell(day: DateParts) {
    Stack({ alignContent: Alignment.Center }) {
      if (!this.isPc && this.monthWeekLabel(day).length > 0) {
        Text(this.monthWeekLabel(day))
          .fontSize(CalendarTypography.fontSize(8, this.isPc))
          .fontWeight(FontWeight.Medium)
          .fontColor(day.equals(this.selectedDate()) ? AppTheme.onPrimary() : AppTheme.textOnPrimaryBlend(
            Math.min(0.08 + this.coursesOn(day).length * 0.08, 0.36), this.isDarkMode, true))
          .maxLines(1)
          .position({ x: 4, y: 4 })
          .zIndex(2)
      }
      Column({ space: 4 }) {
        if (this.isPc) {
          // 增大周标签后不能继续绝对定位压在日期上；所有日期预留相同一行。
          Text(this.monthWeekLabel(day))
            .fontSize(CalendarTypography.fontSize(8, this.isPc))
            .fontWeight(FontWeight.Medium)
            .fontColor(day.equals(this.selectedDate()) ?
              AppTheme.onPrimary() : AppTheme.textOnPrimaryBlend(
                Math.min(0.08 + this.coursesOn(day).length * 0.08, 0.36), this.isDarkMode, true))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .height(14)
            .textAlign(TextAlign.Start)
            .id('calendar.expanded.month-week.' + StrictDates.formatDateParts(day))
        }
        Row({ space: 3 }) {
          Text(day.day.toString())
            .fontSize(13)
            .fontWeight(day.equals(this.selectedDate()) ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.monthForeground(day))
          if (TeachingCalendarLogic.showsTodayMarker(day.equals(StrictDates.todayParts()))) {
            Column()
              .width(5)
              .height(5)
              .borderRadius(2.5)
              .backgroundColor(AppTheme.nowIndicator())
          }
          if (this.sharedCoursesOn(day).length > 0) {
            SharedCalendarMarker({ language: this.model.resolvedLanguage(), compact: false, tint: this.monthForeground(day) })
              .id('calendar.expanded.month-shared.' + StrictDates.formatDateParts(day))
          }
        }
        .width('100%')
        .height(20)
        .padding({ top: 3 })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        Column({ space: 1 }) {
          ForEach(this.monthEvents(day).slice(0, 2), (event: MonthEventItem) => {
            Text(event.title)
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(day.equals(this.selectedDate()) ? AppTheme.onPrimary() :
                (event.id.startsWith('course-') && this.model.colorTheme.selection.preset !== 'default' ? AppTheme.textOnPrimaryBlend(
                  Math.min(0.08 + this.coursesOn(day).length * 0.08, 0.36), this.isDarkMode) : event.tint))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding({ left: 3, right: 3 })
              .width('100%')
              .height(14)
              .textAlign(TextAlign.Start)
              .backgroundColor(day.equals(this.selectedDate()) ?
                AppTheme.selectedDateStrong() : Color.Transparent)
              .borderRadius(3)
          }, (event: MonthEventItem) => 'month-event.' + event.id + '.' + event.title + AppTheme.colorKey())
          if (this.monthEvents(day).length > 2) {
            Text('+' + (this.monthEvents(day).length - 2).toString())
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor(day.equals(this.selectedDate()) ? AppTheme.onPrimary() : AppTheme.textOnPrimaryBlend(
                Math.min(0.08 + this.coursesOn(day).length * 0.08, 0.36), this.isDarkMode, true))
              .width('100%')
              .height(13)
              .textAlign(TextAlign.Start)
              .padding({ left: 2, right: 2 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .padding({ left: this.isPc ? 4 : 2, right: this.isPc ? 4 : 2,
        bottom: this.isPc ? 4 : 2 })
      this.deadlineBorderLayers(day, this.isPc ? 5 : 9, this.isPc ? 3 : 6, 6,
        day.equals(this.selectedDate()))
    }
    .width('100%')
    .height(this.isPc ? 96 : 82)
    .borderRadius(this.isPc ? 5 : 9)
    .backgroundColor(day.equals(this.selectedDate()) ?
      AppTheme.selectedDate() : this.monthBackground(day))
    .clip(true)
    .accessibilityText(CalendarFormatters.fullDate(day, this.model.resolvedLanguage()) +
      (this.sharedCoursesOn(day).length > 0 ? ' · ' +
        SharedCalendarProjection.countLabel(this.sharedCoursesOn(day).length, this.model.resolvedLanguage()) : ''))
    .onClick(() => {
      const selected: DateParts = this.selectedDate();
      if (day.year !== selected.year || day.month !== selected.month) {
        this.animateSelectedDate(day);
      } else {
        this.setSelectedDate(day);
      }
    })
  }

  private monthEvents(day: DateParts): MonthEventItem[] {
    const result: MonthEventItem[] = [];
    for (const activity of this.model.personalActivitiesOn(day)) {
      result.push(new MonthEventItem('personal-activity.' + activity.id, activity.title, AppTheme.selectionText()));
    }
    for (const item of this.holidayItemsOn(day)) {
      result.push(new MonthEventItem(
        'holiday-' + item.id(),
        this.model.text(item.type === 'holiday' ? '休' : '班') + ' ' + item.name,
        item.type === 'holiday' ? AppTheme.holiday() : AppTheme.primary()));
    }
    if (TeachingCalendarLogic.expandedMonthGridShowsChip('course')) {
      for (const course of this.coursesOn(day)) {
        result.push(new MonthEventItem('course-' + course.id, course.name, AppTheme.primary()));
      }
    }
    const date: string = StrictDates.formatDateParts(day);
    for (const item of this.model.assignmentDeadlinesByDate.get(date) ?? []) {
      result.push(new MonthEventItem('assignment-' + item.key(),
        this.model.text('作业') + ' ' + item.title, AppTheme.assignment()));
    }
    for (const item of this.model.deadlineItems(date)) {
      const school: boolean = item.source === PublicDeadlineSource.schoolNotice;
      result.push(new MonthEventItem('deadline-' + item.id,
        (school ? this.model.text('校内') :
          this.model.text(PublicDeadlineKindInfo.title(item.kind))) + ' ' + item.name,
        DeadlineVisual.colorForItem(item)));
    }
    for (const entry of this.sharedCoursesOn(day)) {
      result.push(new MonthEventItem('shared-' + entry.id, SharedCalendarProjection.calendarLabel(entry), AppTheme.text()));
    }
    return result;
  }

  private markerCount(day: DateParts): number {
    const date: string = StrictDates.formatDateParts(day);
    return this.coursesOn(day).length + this.holidayItemsOn(day).length +
      (this.model.assignmentDeadlinesByDate.get(date) ?? []).length +
      this.model.deadlineItems(date).length + this.model.personalActivitiesOn(day).length;
  }

  private monthForeground(day: DateParts): ResourceColor {
    if (day.equals(this.selectedDate())) {
      return AppTheme.onPrimary();
    }
    if (day.month !== this.selectedDate().month) {
      return AppTheme.textOnPrimaryBlend(Math.min(0.08 + this.coursesOn(day).length * 0.08, 0.36), this.isDarkMode, true);
    }
    const items: HolidayItem[] = this.holidayItemsOn(day);
    if (items.length === 0) {
      return AppTheme.textOnPrimaryBlend(Math.min(0.08 + this.coursesOn(day).length * 0.08, 0.36), this.isDarkMode);
    }
    return items[0].type === 'holiday' ? AppTheme.holiday() : AppTheme.primary();
  }

  private monthBackground(day: DateParts): ResourceColor {
    // PC（Tauri）格底为 surface 白底；平板（Android）无课时为透明（页面背景透出）。
    if (this.isPc && this.coursesOn(day).length <= 0) {
      return AppTheme.surface();
    }
    const count: number = this.coursesOn(day).length;
    if (count <= 0) {
      return Color.Transparent;
    }
    const alpha: number = Math.min(0.08 + count * 0.08, 0.36);
    return CalendarColors.primaryWithAlpha(alpha, this.isDarkMode);
  }

  @Builder
  yearContent() {
    Scroll() {
      Column({ space: 12 }) {
        Text(this.model.text('颜色越深表示当天日程越多'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
        Grid() {
          ForEach(this.monthsOfYear(), (month: number) => {
            GridItem() {
              this.miniMonth(month)
            }
          }, (month: number) => 'mini-month.' + month.toString())
        }
        .columnsTemplate('repeat(' + this.yearColumnCount().toString() + ', 1fr)')
        .columnsGap(14)
        .rowsGap(18)
        .width('100%')
      }
      .padding({ top: 4, bottom: 16 })
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .layoutWeight(1)
    .width('100%')
    .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
  }

  private yearColumnCount(): number {
    // 对齐 Android YearCalendarView：>=1060 -> 4，>=660 -> 3，否则 2。
    if (this.contentWidth >= 1060) {
      return 4;
    }
    if (this.contentWidth >= 660) {
      return 3;
    }
    return 2;
  }

  private monthsOfYear(): number[] {
    const result: number[] = [];
    for (let month = 1; month <= 12; month++) {
      result.push(month);
    }
    return result;
  }

  @Builder
  miniMonth(month: number) {
    Column({ space: 6 }) {
      Text(CalendarFormatters.monthLabel(month, this.model.resolvedLanguage()))
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.text())
      Row({ space: 1 }) {
        ForEach(CalendarFormatters.weekdayLabels, (label: string) => {
          Text(this.model.text(label))
            .fontSize(CalendarTypography.fontSize(8, this.isPc))
            .fontColor(AppTheme.secondaryText())
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
        }, (label: string) => 'year-weekday.' + month.toString() + '.' + label)
      }
      .width('100%')

      Grid() {
        ForEach(this.monthGridDates(new DateParts(this.selectedDate().year, month, 1)),
          (day: DateParts) => {
            GridItem() {
              this.yearDayButton(day, month)
            }
          }, (day: DateParts) => 'year-day.' + StrictDates.formatDateParts(day))
      }
      .columnsTemplate('repeat(7, 1fr)')
      .columnsGap(1)
      .rowsGap(2)
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  yearDayButton(day: DateParts, month: number) {
    if (day.month === month) {
      Stack({ alignContent: Alignment.Center }) {
        Row({ space: 2 }) {
          Text(day.day.toString())
            .fontSize(CalendarTypography.fontSize(9, this.isPc))
            .fontColor(day.equals(this.selectedDate()) ? AppTheme.onPrimary() :
              AppTheme.textOnPrimaryBlend(TeachingCalendarLogic.yearCourseOpacity(this.markerCount(day)), this.isDarkMode))
          if (TeachingCalendarLogic.showsTodayMarker(day.equals(StrictDates.todayParts()))) {
            Column()
              .width(4)
              .height(4)
              .borderRadius(2)
              .backgroundColor(AppTheme.nowIndicator())
          }
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        this.deadlineBorderLayers(day, 3, 1.5, 4, day.equals(this.selectedDate()))
      }
      .width('100%')
      .height(30)
      .borderRadius(3)
      .backgroundColor(day.equals(this.selectedDate()) ?
        AppTheme.selectedDate() : CalendarColors.primaryWithAlpha(
          TeachingCalendarLogic.yearCourseOpacity(this.markerCount(day)), this.isDarkMode))
      .clip(true)
      .onClick((event: ClickEvent) => {
        this.setSelectedDate(day);
        const anchorX: number = Number(event.target.area.globalPosition.x) - this.rootGlobalX +
          Number(event.target.area.width) / 2;
        const anchorY: number = Number(event.target.area.globalPosition.y) - this.rootGlobalY +
          Number(event.target.area.height) / 2;
        this.showYearDay(day, anchorX, anchorY);
      })
    } else {
      Column()
        .width('100%')
        .height(24)
    }
  }

  private showYearDay(day: DateParts, anchorX: number, anchorY: number): void {
    const revision: number = ++this.yearPopupMotionRevision;
    if (this.yearPopupMountTimer >= 0) {
      clearTimeout(this.yearPopupMountTimer);
      this.yearPopupMountTimer = -1;
    }
    this.presentedDayAnchorX = anchorX;
    this.presentedDayAnchorY = anchorY;
    this.presentedDayOpacity = 0;
    this.presentedDay = day;
    this.yearPopupMountTimer = setTimeout(() => {
      this.yearPopupMountTimer = -1;
      if (revision !== this.yearPopupMotionRevision) {
        return;
      }
      this.getUIContext().animateTo({ duration: 160, curve: Curve.EaseOut }, (): void => {
        this.presentedDayOpacity = 1;
      });
    }, 16);
  }

  private dismissYearDay(): void {
    if (this.presentedDay === null) {
      return;
    }
    const revision: number = ++this.yearPopupMotionRevision;
    if (this.yearPopupMountTimer >= 0) {
      clearTimeout(this.yearPopupMountTimer);
      this.yearPopupMountTimer = -1;
    }
    this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseOut,
      onFinish: (): void => {
        if (revision === this.yearPopupMotionRevision) {
          this.presentedDay = null;
        }
      }
    }, (): void => {
      this.presentedDayOpacity = 0;
    });
  }

  private yearDeadlineKinds(day: DateParts): DeadlineVisualKind[] {
    const date: string = StrictDates.formatDateParts(day);
    const assignmentCount: number = (this.model.assignmentDeadlinesByDate.get(date) ?? []).length;
    return DeadlineVisual.borderKinds(assignmentCount, this.model.deadlineItems(date));
  }

  @Builder
  deadlineBorderLayers(day: DateParts, outerRadius: number, innerRadius: number,
    innerInset: number, selected: boolean) {
    if (AppTheme.shouldOutlineSelectedDate(selected, this.yearDeadlineKinds(day).length > 0)) {
      Column()
        .width('100%')
        .height('100%')
        .border({ width: 1.5, color: AppTheme.selectedDateOutline() })
        .borderRadius(outerRadius)
        .hitTestBehavior(HitTestMode.None)
    }
    ForEach(this.yearDeadlineKinds(day),
      (kind: DeadlineVisualKind, index: number) => {
      Column()
        .width(index === 0 ? '100%' : this.deadlineInnerSize(innerInset))
        .height(index === 0 ? '100%' : this.deadlineInnerSize(innerInset))
        .border({
          width: index === 0 ? 1.5 : 1,
          color: DeadlineVisual.color(kind)
        })
        .borderRadius(index === 0 ? outerRadius : innerRadius)
        .hitTestBehavior(HitTestMode.None)
      }, (kind: DeadlineVisualKind, index: number) => kind + '.' + index.toString())
  }

  private deadlineInnerSize(innerInset: number): string {
    return 'calc(100% - ' + innerInset.toString() + 'vp)';
  }

  private presentAllDayDialog(day: DateParts, mode: CalendarMode): void {
    this.momentDialogItems = [];
    if (!TeachingCalendarLogic.supportsAllDayDialog(mode)) {
      return;
    }
    this.setSelectedDate(day);
    this.allDayDialogModeRawValue = mode;
    this.allDayDialogDay = day;
  }

  private dialogItemsOn(day: DateParts): ExpandedAllDayItem[] {
    if (this.momentDialogItems.length === 0) { return this.allDayItemsOn(day); }
    return this.momentDialogItems.map((item: CalendarCourseworkItem): ExpandedAllDayItem =>
      new ExpandedAllDayItem(item.key, item.title, this.deadlineTime(item.deadline),
        AppTheme.assignment(), AppTheme.assignmentSurface(), null, null, item));
  }

  @Builder
  weekAllDayDialogOverlay() {
    this.centeredAllDayDialog(CalendarModeInfo.fromRawValue(this.allDayDialogModeRawValue))
  }

  @Builder
  centeredAllDayDialog(mode: CalendarMode) {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#33000000')
        .onClick(() => {
          this.allDayDialogDay = null;
        })
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(TeachingCalendarLogic.allDayDialogTitle(mode, this.model.resolvedLanguage()))
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(AppTheme.text())
            Text(CalendarFormatters.fullDate(this.allDayDialogDay as DateParts, this.model.resolvedLanguage()))
              .fontSize(12)
              .fontColor(AppTheme.secondaryText())
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Text(this.model.text('完成'))
            .fontSize(14)
            .fontColor(AppTheme.primary())
            .onClick(() => {
              this.allDayDialogDay = null;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.dialogItemsOn(this.allDayDialogDay as DateParts),
              (item: ExpandedAllDayItem) => {
                Row({ space: 6 }) {
                  Column({ space: 2 }) {
                    Text(item.timeLabel)
                      .fontSize(10)
                      .fontColor(AppTheme.secondaryTextOnTint())
                    Text((this.allDaySelected(this.allDayDialogDay as DateParts, item) ? '✓ ' : '') + item.title)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(item.tint)
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  if (item.deadlineItem !== null) {
                    Button() {
                      SymbolGlyph(this.model.isFavoriteDeadline(item.deadlineItem as PublicDeadlineItem) ?
                        $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
                        .fontSize(18)
                        .fontColor([this.model.isFavoriteDeadline(item.deadlineItem as PublicDeadlineItem) ?
                          AppTheme.assignment() : AppTheme.secondaryText()])
                    }
                    .type(ButtonType.Normal)
                    .width(34)
                    .height(34)
                    .backgroundColor(Color.Transparent)
                    .accessibilityText(this.model.text(
                      this.model.isFavoriteDeadline(item.deadlineItem as PublicDeadlineItem) ?
                        '取消收藏' : '收藏'))
                    .onClick(() => {
                      const ownerRevision: number = this.yearPopupMotionRevision;
                      const uiContext = this.getUIContext();
                      const showFeedback = (message: string): void => {
                        if (ownerRevision !== this.yearPopupMotionRevision || this.presentedDay === null) {
                          return;
                        }
                        try {
                          uiContext.getPromptAction().showToast({ message: this.model.text(message) });
                        } catch (e) {
                          // 年视图弹层关闭后不让旧 UI 回调覆盖模型中的准确失败原因。
                        }
                      };
                      this.model.toggleFavoriteDeadline(item.deadlineItem as PublicDeadlineItem)
                        .then((changed: boolean): void => {
                          if (!changed) {
                            showFeedback(AppModel.favoriteDeadlineLimitMessage);
                          }
                        }, (): void => {
                          this.model.statusMessage = '无法保存收藏';
                          showFeedback('无法保存收藏');
                        });
                    })
                  }
                }
                .width('100%')
                .padding({ left: 10, right: 6, top: 5, bottom: 5 })
                .borderRadius(6)
                .backgroundColor(item.fill)
                .alignItems(VerticalAlign.Center)
                .accessibilitySelected(this.allDaySelected(this.allDayDialogDay as DateParts, item))
                .gesture(GestureGroup(GestureMode.Exclusive,
                  LongPressGesture({ repeat: false }).onAction(() => this.selectAllDay(this.allDayDialogDay as DateParts, item, true)),
                  TapGesture().onAction(() => this.activateAllDayItem(this.allDayDialogDay as DateParts, item, true))))
              }, (item: ExpandedAllDayItem) => 'wide-all-day-dialog.' + mode + '.' + item.id + '.' + item.title + AppTheme.colorKey())
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
        .constraintSize({ maxHeight: 360 })
        .width('100%')
      }
      .padding(16)
      .width(360)
      .constraintSize({ maxHeight: 440 })
      .borderRadius(10)
      .border({ radius: 10, width: 1, color: AppTheme.border() })
      .backgroundColor(AppTheme.elevated())
      .shadow({ radius: 18, color: '#33000000', offsetX: 0, offsetY: 8 })
      .position({ x: '50%', y: '50%' })
      .translate({ x: '-50%', y: '-50%' })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  jumpOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#33000000')
        .onClick(() => {
          this.dismissYearDay();
        })
      Column({ space: 12 }) {
        Text(CalendarFormatters.fullDate(this.presentedDay as DateParts, this.model.resolvedLanguage()))
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
        Scroll() {
          Column({ space: 10 }) {
            this.daySummaryCard(this.presentedDay as DateParts)
            PersonalActivityList({ activities: this.model.personalActivitiesOn(this.presentedDay as DateParts),
              selection: this.session.courseSelection, schedule: this.model.schedule, label: this.model.text('个人活动'),
              allDayLabel: this.model.text('全天'), onEdit: (activity: PersonalActivity): void => {
                this.dismissYearDay();
                this.onEditActivity(activity);
              } })
            CalendarDailyInfoCards({ day: this.presentedDay as DateParts, courseSelection: this.session.courseSelection,
              qmPlusSession: this.qmPlusSession })
          }
          .width('100%')
        }
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
        .layoutWeight(1)
        .width('100%')
        Row({ space: 8 }) {
          ForEach(CalendarModeInfo.all.slice(0, 3), (item: CalendarMode) => {
            Text(this.model.text(item + '视图'))
              .fontSize(13)
              .fontColor(AppTheme.text())
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(32)
              .borderRadius(6)
              .border({ radius: 6, width: 1, color: AppTheme.border() })
              .backgroundColor(AppTheme.background())
              .onClick(() => {
                this.setSelectedDate(this.presentedDay as DateParts);
                this.setMode(item);
                this.dismissYearDay();
              })
          }, (item: CalendarMode) => 'year-jump.' + item)
        }
        .width('100%')
      }
      .padding(16)
      .width(320)
      .height(this.yearDetailPanelHeight())
      .borderRadius(10)
      .backgroundColor(AppTheme.elevated())
      .position({ x: this.yearDetailPosition().x, y: this.yearDetailPosition().y })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .opacity(this.presentedDayOpacity)
  }

  private yearDetailPanelHeight(): number {
    return TeachingCalendarLogic.expandedYearDetailPanelHeight(this.rootHeight);
  }

  private yearDetailPosition(): CalendarPopoverPosition {
    return TeachingCalendarLogic.expandedYearDetailPosition(
      this.presentedDayAnchorX, this.presentedDayAnchorY,
      this.rootWidth, this.rootHeight, 320, this.yearDetailPanelHeight());
  }

  private occurrenceAccessibilityLabel(course: Course, date: DateParts): string {
    return course.name + ' · ' + StrictDates.formatDateParts(date) + ' · ' + this.model.courseTimeText(course) +
      (this.session.courseSelection.active ? ' · ' +
        this.model.text(this.session.courseSelection.isSelected(course, date) ? '已选择' : '未选择') : '');
  }

  private toggleCourseOccurrence(course: Course, date: DateParts, longPress: boolean, interactive: boolean = true): void {
    if (interactive && (longPress || this.session.courseSelection.active)) {
      this.session.courseSelection.toggle(this.model.schedule, course, date);
    }
  }

  @Builder
  daySummaryCard(day: DateParts, interactive: boolean = true) {
    Column({ space: 8 }) {
      Text(CalendarFormatters.fullDate(day, this.model.resolvedLanguage()))
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.text())
      ForEach(this.holidayItemsOn(day), (item: HolidayItem) => {
        Text(this.model.text(item.type === 'holiday' ? '休' : '班') + ' ' + item.name)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(item.type === 'holiday' ? AppTheme.holiday() : AppTheme.primary())
      }, (item: HolidayItem) => 'summary-holiday.' + item.id())
      if (this.coursesOn(day).length === 0) {
        Text(this.mode() === CalendarMode.month && this.sharedCoursesOn(day).length > 0 ?
          SharedCalendarProjection.noPersonalClasses(this.model.resolvedLanguage()) : this.model.text('暂无课程'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
      } else {
        ForEach(this.coursesOn(day), (course: Course, index: number) => {
          Row({ space: 8 }) {
            Text(this.model.courseTimeText(course))
              .fontSize(12)
              .fontColor(AppTheme.secondaryText())
              .width(110)
            Column({ space: 2 }) {
              Text((this.session.courseSelection.isSelected(course, day) ? '✓ ' : '') + course.name)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(AppTheme.text())
              Text(CalendarTimelineLogic.courseMetadata(course)
                .replace('教师：', this.model.text('教师：')))
                .fontSize(11)
                .fontColor(AppTheme.secondaryText())
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (!this.session.courseSelection.active) { CourseRemovalButton({ course: course, date: day }) }
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .backgroundColor(this.session.courseSelection.isSelected(course, day) ? AppTheme.selection() : Color.Transparent)
          .borderRadius(6)
          .accessibilitySelected(this.session.courseSelection.isSelected(course, day))
          .accessibilityDescription(this.occurrenceAccessibilityLabel(course, day))
          .id('calendar.selection.detail.' + StrictDates.formatDateParts(day) + '.' + course.id)
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ repeat: false }).onAction(() => this.toggleCourseOccurrence(course, day, true, interactive)),
            TapGesture().onAction(() => this.toggleCourseOccurrence(course, day, false, interactive))))
        }, (course: Course, index: number) => 'summary-course.' + course.id + '.' + index.toString())
      }
    }
    .padding({ top: 4 })
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

class ExpandedAllDayItem {
  readonly id: string;
  readonly title: string;
  readonly timeLabel: string;
  readonly tint: ResourceColor;
  readonly fill: ResourceColor;
  readonly deadlineItem: PublicDeadlineItem | null;
  readonly linkURL: string | null;
  readonly coursework: CalendarCourseworkItem | null;
  readonly activity: PersonalActivity | null;

  constructor(id: string, title: string, timeLabel: string, tint: ResourceColor,
    fill: ResourceColor, deadlineItem: PublicDeadlineItem | null = null,
    linkURL: string | null = null, coursework: CalendarCourseworkItem | null = null,
    activity: PersonalActivity | null = null) {
    this.id = id;
    this.title = title;
    this.timeLabel = timeLabel;
    this.tint = tint;
    this.fill = fill;
    this.deadlineItem = deadlineItem;
    this.linkURL = linkURL;
    this.coursework = coursework;
    this.activity = activity;
  }
}

// 主题主色与背景的混色（对应 Android UiSupport.kt blend(primary, background, amount)）：
// 深浅色分别用 app_primary / app_background 的十六进制计算不透明结果。
class CalendarColors {
  static primaryWithAlpha(alpha: number, dark: boolean): string {
    return AppTheme.primaryWithAlpha(alpha, dark);
  }
}
