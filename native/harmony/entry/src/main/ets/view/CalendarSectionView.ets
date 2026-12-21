// 教学日历一级页面，对应 iOS 端 AdaptiveTeachingCalendarView：
// 内容宽度不足 868vp 或半折叠时使用 MobileTeachingCalendarView；
// 横屏平板达到七个 96vp 日期列的几何宽度后使用 ExpandedTeachingCalendarView。
import { AppModel } from '../model/AppModel';
import { AdaptiveLayoutPolicy } from '../common/DeviceState';
import { MobileTeachingCalendarView } from './calendar/MobileTeachingCalendarView';
import { ExpandedTeachingCalendarView } from './calendar/ExpandedTeachingCalendarView';
import { TeachingCalendarSession } from './calendar/TeachingCalendarSession';
import { CalendarMode, CalendarModeInfo } from './calendar/CalendarLogic';
import { CalendarViewportPreloadController } from './calendar/CalendarViewportPreloadController';
import { DateParts } from '../common/StrictDates';
import { AppTheme } from '../common/AppTheme';
import { CalendarSelectionKind, CalendarSelectionPayload } from '../common/CalendarCourseSelection';
import { ScheduleSharingLocalization } from '../common/ScheduleSharingLocalization';
import { QMPlusSession } from './QMPlusSession';
import { scheduleSharingTitle } from './ScheduleSharingView';

@ComponentV2
export struct CalendarSectionView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param containerWidth: number = 390;
  @Param compactLandscape: boolean = false;
  @Param qmPlusSession: QMPlusSession = new QMPlusSession();
  @Param hasPhoneNavigation: boolean = false;
  @Param phoneNavigationGlobalTop: number = -1;
  @Param phoneNavigationGlobalBottom: number = -1;
  @Event onShare: (selection: CalendarSelectionPayload | null) => void = () => {};
  @Event onOpenCourse: (source: string, id: string) => boolean = () => false;
  @Param session: TeachingCalendarSession = new TeachingCalendarSession();
  private viewportPreloader: CalendarViewportPreloadController =
    new CalendarViewportPreloadController();

  aboutToAppear(): void {
    this.prewarmViewport();
  }

  @Monitor('session.selectedDate', 'session.modeRawValue')
  onViewportChange(monitor: IMonitor): void {
    this.prewarmViewport();
  }

  @Monitor('model.competitionDeadlinesEnabled', 'model.conferenceDeadlinesEnabled',
    'model.schoolContestNoticesEnabled',
    'model.summerCampDeadlinesEnabled', 'model.hackathonDeadlinesEnabled',
    'model.customDeadlinesEnabled', 'model.customDeadlinesURL', 'model.favoriteDeadlines',
    'model.almanacEnabled', 'model.calendarDailyInfoRevision')
  onViewportSourceChange(monitor: IMonitor): void {
    this.prewarmViewport(true);
  }

  private prewarmViewport(refresh: boolean = false): void {
    const mode: CalendarMode = CalendarModeInfo.fromRawValue(this.session.modeRawValue);
    const dates: DateParts[] = mode === CalendarMode.month ? [
      this.session.selectedDate,
      this.session.monthNavigationDestination(-1),
      this.session.monthNavigationDestination(1)
    ] : [this.session.selectedDate];
    for (const date of dates) {
      this.viewportPreloader.prewarm(this.model, mode, date, refresh);
    }
  }

  private selectionText(source: string, english: string): string {
    return ScheduleSharingLocalization.text(this.model.resolvedLanguage(), source, english);
  }

  private selectionKindLabel(kind: CalendarSelectionKind): string {
    if (kind === CalendarSelectionKind.exam) { return this.model.text('考试'); }
    if (kind === CalendarSelectionKind.assignment) { return this.model.text('作业'); }
    if (kind === CalendarSelectionKind.quiz) { return this.model.text('测验'); }
    if (kind === CalendarSelectionKind.custom) { return this.model.text('自定义日程'); }
    return this.model.text('课程');
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        if (this.session.courseSelection.active) {
          Text(this.selectionText('已选 {count} 项', '{count} selected')
            .replace('{count}', this.session.courseSelection.entries.length.toString()))
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppTheme.text()).layoutWeight(1)
            .id('calendar.selection.count')
          Button(this.selectionText('取消多选', 'Cancel selection'))
            .type(ButtonType.Normal).stateEffect(true).fontSize(12).fontColor(AppTheme.primary())
            .backgroundColor(AppTheme.surfaceVariant()).borderRadius(11)
            .constraintSize({ minHeight: 36, maxWidth: '36%' }).labelStyle({ maxLines: 2 })
            .id('calendar.selection.cancel').onClick(() => this.session.courseSelection.clear())
          Button(this.selectionText('分享所选', 'Share selected'))
            .type(ButtonType.Normal).stateEffect(true).fontSize(13).fontWeight(FontWeight.Medium)
            .fontColor(AppTheme.onPrimary()).backgroundColor(AppTheme.primaryFill()).borderRadius(11)
            .constraintSize({ minHeight: 36, maxWidth: '36%' }).labelStyle({ maxLines: 2 })
            .enabled(this.session.courseSelection.entries.length > 0)
            .id('calendar.selection.share').onClick(() => {
              const selection: CalendarSelectionPayload | null = this.session.courseSelection.preview(this.model.schedule,
                this.selectionText('已选日程', 'Selected schedule'),
                (kind: CalendarSelectionKind): string => this.selectionKindLabel(kind), this.model.text('无时间'));
              if (selection !== null) { this.onShare(selection); }
            })
        } else {
          if (this.model.schedule !== null && this.model.schedule.courses.length > 0) {
            Text(this.selectionText('长按课程可多选分享', 'Long-press a class to select several'))
              .fontSize(11).fontColor(AppTheme.secondaryText()).layoutWeight(1).maxLines(2)
          } else { Blank() }
          Button(scheduleSharingTitle(this.model.resolvedLanguage()))
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor(AppTheme.primary()).backgroundColor(AppTheme.surfaceVariant())
            .type(ButtonType.Normal).stateEffect(true).borderRadius(11)
            .padding({ left: 12, right: 12, top: 4, bottom: 4 })
            .constraintSize({ minHeight: 32, maxWidth: '48%' })
            .labelStyle({ maxLines: 2 })
            .id('calendar.share')
            .onClick(() => this.onShare(null))
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .padding({ left: 16, right: 16, top: 3, bottom: 3 })
      Column() {
    if (!this.compactLandscape && AdaptiveLayoutPolicy.useExpandedCalendar(this.containerWidth)) {
      ExpandedTeachingCalendarView({ session: this.session, qmPlusSession: this.qmPlusSession, onOpenCourse: this.onOpenCourse })
    } else {
      MobileTeachingCalendarView({ session: this.session, qmPlusSession: this.qmPlusSession,
        hasPhoneNavigation: this.hasPhoneNavigation,
        phoneNavigationGlobalTop: this.phoneNavigationGlobalTop,
        phoneNavigationGlobalBottom: this.phoneNavigationGlobalBottom,
        onOpenCourse: this.onOpenCourse })
    }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}
