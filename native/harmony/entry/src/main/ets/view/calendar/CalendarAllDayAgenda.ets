import { AppModel } from '../../model/AppModel';
import { AppTheme } from '../../common/AppTheme';
import { ColorThemes } from '../../common/ColorThemes';
import { Course, HolidayItem } from '../../common/Models';
import { ScheduleLogic } from '../../common/ScheduleLogic';
import { DateParts, StrictDates } from '../../common/StrictDates';
import { PersonalActivity } from '../../common/PersonalActivity';
import { CalendarCourseSelection, CalendarSelectionEntry, CalendarSelectionKind } from '../../common/CalendarCourseSelection';
import { AssignmentDeadlineItem, PublicDeadlineItem, PublicDeadlineKindInfo, PublicDeadlineSource } from '../../net/CalendarDailyInfoClient';
import { DeadlineVisual } from '../../common/DeadlineVisual';
import { CalendarCourseworkItem, CalendarCourseworkProjection } from './CalendarCourseworkProjection';
import { CalendarFormatters, CalendarMode, TeachingCalendarLogic } from './CalendarLogic';
import { QMPlusSession } from '../QMPlusSession';

// Keep the short title separate from the timing and source used by the detail sheet.
export class CalendarAllDayItem {
  readonly id: string;
  readonly title: string;
  readonly timeLabel: string;
  readonly detail: string;
  readonly tint: ResourceColor;
  readonly fill: ResourceColor;
  readonly deadlineItem: PublicDeadlineItem | null;
  readonly coursework: CalendarCourseworkItem | null;
  readonly activity: PersonalActivity | null;
  readonly exam: Course | null;

  constructor(id: string, title: string, timeLabel: string, detail: string, tint: ResourceColor, fill: ResourceColor,
    deadlineItem: PublicDeadlineItem | null = null, coursework: CalendarCourseworkItem | null = null,
    activity: PersonalActivity | null = null, exam: Course | null = null) {
    this.id = id;
    this.title = title;
    this.timeLabel = timeLabel;
    this.detail = detail;
    this.tint = tint;
    this.fill = fill;
    this.deadlineItem = deadlineItem;
    this.coursework = coursework;
    this.activity = activity;
    this.exam = exam;
  }

  key(): string {
    return JSON.stringify([this.id, this.title, this.detail, this.coursework?.courseID, this.deadlineItem?.officialURL]);
  }

  selection(model: AppModel, day: DateParts): CalendarSelectionEntry | null {
    if (this.activity !== null) {
      return CalendarCourseSelection.fromActivity(this.activity, model.text('全天'));
    }
    if (this.coursework !== null) {
      return CalendarCourseSelection.fromDeadline(this.coursework.kind === 'quiz' ? CalendarSelectionKind.quiz :
        CalendarSelectionKind.assignment, this.coursework.key, this.coursework.title, this.coursework.deadline, day);
    }
    if (this.deadlineItem !== null && this.deadlineItem.source === PublicDeadlineSource.custom) {
      return CalendarCourseSelection.fromDeadline(CalendarSelectionKind.custom,
        model.favoriteDeadlineKey(this.deadlineItem), this.title, this.deadlineItem.deadline, day);
    }
    return this.exam === null ? null : CalendarCourseSelection.fromCourse(model.schedule, this.exam, day);
  }

  static courseworkRow(model: AppModel, item: CalendarCourseworkItem, courseName: string = ''): CalendarAllDayItem {
    const time: string = TeachingCalendarLogic.allDayTimeLabel(item.deadline, model.text('全天'));
    const detail: string = [model.text(item.kind === 'quiz' ? '测验' : '作业'), time, courseName,
      item.pending ? model.text('未提交') : ''].filter((part: string): boolean => part.length > 0).join(' · ');
    return new CalendarAllDayItem(item.key, item.title, time, detail, AppTheme.assignment(), AppTheme.assignmentSurface(), null, item);
  }

  static forDay(model: AppModel, qm: QMPlusSession, day: DateParts, courses: Course[], holidays: HolidayItem[],
    assignments: AssignmentDeadlineItem[], deadlines: PublicDeadlineItem[]): CalendarAllDayItem[] {
    const rows: CalendarAllDayItem[] = [];
    const allDay: string = model.text('全天');
    const accent: string = ColorThemes.seeds(AppTheme.state.selection).accent;
    for (const activity of model.personalActivitiesOn(day)) {
      if (!activity.allDay) { continue; }
      rows.push(new CalendarAllDayItem('personal-activity.' + activity.id, activity.title, allDay, allDay,
        ColorThemes.text(accent, AppTheme.state.dark), '#1A' + accent.substring(1), null, null, activity));
    }
    for (const course of courses) {
      if (course.eventKind === 'exam' && !ScheduleLogic.hasTime(course)) {
        rows.push(new CalendarAllDayItem('exam.' + course.id, course.name, model.text('无时间'),
          model.text('考试 · 无时间'), AppTheme.primary(), AppTheme.selection(), null, null, null, course));
      }
    }
    for (const holiday of holidays) {
      const rest: boolean = holiday.type === 'holiday';
      rows.push(new CalendarAllDayItem('holiday.' + holiday.id(), model.text(rest ? '休' : '班') + ' ' + holiday.name,
        allDay, allDay, rest ? AppTheme.holiday() : AppTheme.primary(),
        rest ? '#1AC62835' : AppTheme.primaryWithAlpha(0.10, AppTheme.state.dark)));
    }
    for (const assignment of assignments) {
      rows.push(CalendarAllDayItem.courseworkRow(model, CalendarCourseworkProjection.cloud(assignment, model.cloudCourses),
        assignment.courseName ?? ''));
    }
    if (model.qmplusEnabled && !model.isSampleMode()) {
      for (const item of CalendarCourseworkProjection.qm(StrictDates.formatDateParts(day), qm.snapshot)) {
        rows.push(CalendarAllDayItem.courseworkRow(model, item));
      }
    }
    for (const item of deadlines) {
      const category: string = model.text(item.source === PublicDeadlineSource.schoolNotice ?
        '校内竞赛通知' : PublicDeadlineKindInfo.title(item.kind));
      const time: string = TeachingCalendarLogic.allDayTimeLabel(item.deadline, allDay);
      const detail: string = [category, time, item.organizer ?? ''].filter((part: string): boolean => part.length > 0).join(' · ');
      rows.push(new CalendarAllDayItem('deadline.' + model.favoriteDeadlineKey(item), item.name, time, detail,
        DeadlineVisual.colorForItem(item), DeadlineVisual.surfaceForItem(item), item));
    }
    return rows;
  }
}

@ComponentV2
export struct CalendarAllDayAgenda {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param day: DateParts = StrictDates.todayParts();
  @Param mode: CalendarMode = CalendarMode.week;
  @Param items: CalendarAllDayItem[] = [];
  @Param selection: CalendarCourseSelection = new CalendarCourseSelection();
  @Param availableWidth: number = 0;
  @Param availableHeight: number = 0;
  @Event onClose: () => void = () => {};
  @Event onActivate: (item: CalendarAllDayItem) => void = () => {};
  @Event onHold: (item: CalendarAllDayItem) => void = () => {};
  private feedbackRevision: number = 0;

  aboutToDisappear(): void { this.feedbackRevision++; }

  private selected(item: CalendarAllDayItem): boolean {
    const entry: CalendarSelectionEntry | null = item.selection(this.model, this.day);
    return entry !== null && this.selection.contains(entry.key);
  }

  private favorite(item: PublicDeadlineItem): void {
    const ownerRevision: number = this.feedbackRevision;
    const day: DateParts = this.day;
    const uiContext = this.getUIContext();
    const showFeedback = (message: string): void => {
      if (ownerRevision !== this.feedbackRevision || !day.equals(this.day)) { return; }
      try { uiContext.getPromptAction().showToast({ message: this.model.text(message) }); } catch (e) {
        // The model retains the error if the dialog has already been dismissed.
      }
    };
    this.model.toggleFavoriteDeadline(item).then((changed: boolean): void => {
      if (!changed) { showFeedback(AppModel.favoriteDeadlineLimitMessage); }
    }, (): void => {
      this.model.statusMessage = '无法保存收藏';
      showFeedback('无法保存收藏');
    });
  }

  @Builder
  favoriteButton(item: PublicDeadlineItem) {
    Button() {
      SymbolGlyph(this.model.isFavoriteDeadline(item) ? $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
        .fontSize(18)
        .fontColor([this.model.isFavoriteDeadline(item) ? AppTheme.assignment() : AppTheme.secondaryText()])
    }
    .type(ButtonType.Normal).width(34).height(34).backgroundColor(Color.Transparent)
    .accessibilityText(this.model.text(this.model.isFavoriteDeadline(item) ? '取消收藏' : '收藏'))
    .onClick(() => this.favorite(item))
  }

  @Builder
  agendaRow(item: CalendarAllDayItem) {
    Row({ space: 9 }) {
      Row({ space: 9 }) {
        if (item.activity !== null) {
          SymbolGlyph($r('sys.symbol.calendar')).fontSize(18).fontColor([item.tint])
        } else {
          Circle().width(8).height(8).fill(item.tint).margin({ top: 5 })
        }
        Column({ space: 2 }) {
          Text((this.selected(item) ? '✓ ' : '') + item.title)
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor(AppTheme.text()).width('100%')
          Text(item.detail).fontSize(12).fontColor(AppTheme.secondaryTextOnTint()).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Top)
      .accessibilityGroup(true)
      .accessibilitySelected(this.selected(item))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false }).onAction(() => this.onHold(item)),
        TapGesture().onAction(() => this.onActivate(item))))
      if (item.deadlineItem !== null) { this.favoriteButton(item.deadlineItem as PublicDeadlineItem) }
    }
    .width('100%').padding(item.activity !== null ? 8 : 10).borderRadius(8)
    .backgroundColor(item.fill).alignItems(VerticalAlign.Top)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column().width('100%').height('100%').backgroundColor('#57000000')
        .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT])
        .onClick(() => this.onClose())
      Column({ space: 12 }) {
        Row({ space: 10 }) {
          Column({ space: 3 }) {
            Text(TeachingCalendarLogic.allDayDialogTitle(this.mode, this.model.resolvedLanguage()))
              .fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
            Text(CalendarFormatters.fullDate(this.day, this.model.resolvedLanguage()))
              .fontSize(12).fontColor(AppTheme.secondaryText())
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button() {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(14).fontColor([AppTheme.text()])
          }.type(ButtonType.Normal).width(32).height(32).backgroundColor(Color.Transparent)
          .accessibilityText(this.model.text('关闭全天日程'))
          .id('calendar.all-day.close').onClick(() => this.onClose())
        }.width('100%').alignItems(VerticalAlign.Top)
        Divider().color(AppTheme.border())
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.items, (item: CalendarAllDayItem) => {
              this.agendaRow(item)
            }, (item: CalendarAllDayItem) => item.key() + AppTheme.colorKey())
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
        .constraintSize({ maxHeight: Math.min(360, Math.max(0, this.availableHeight - 132)) })
        .width('100%')
      }
      .padding(16).width(TeachingCalendarLogic.panelLength(this.availableWidth, 380))
      .constraintSize({ maxHeight: TeachingCalendarLogic.panelLength(this.availableHeight, 512) })
      .borderRadius(14).border({ radius: 14, width: 1, color: AppTheme.border() })
      .backgroundColor(AppTheme.surface())
      .shadow({ radius: 20, color: '#3D000000', offsetX: 0, offsetY: 8 })
      .position({ x: '50%', y: this.availableHeight / 2 }).translate({ x: '-50%', y: '-50%' })
      .alignItems(HorizontalAlign.Start)
      .id('calendar.all-day.panel')
    }.width('100%').height('100%')
  }
}
