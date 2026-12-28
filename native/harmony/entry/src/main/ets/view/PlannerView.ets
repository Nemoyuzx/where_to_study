// 手机布局以 Android PlannerPage.kt 为视觉和交互基准。
import { AppModel } from '../model/AppModel';
import { SampleModeIndicator } from './SampleModeIndicator';
import { AppTheme } from '../common/AppTheme';
import { AppLanguage } from '../common/AppLocalization';
import { ControlMetrics } from '../common/ControlMetrics';
import { ClassroomDateStripLayout, ClassroomDateStripPlan } from '../common/ClassroomDateStripLayout';
import { Classroom, Course, SlotMetadata } from '../common/Models';
import { DateParts, StrictDates } from '../common/StrictDates';
import { CampusWeather, CampusWeatherDay } from '../net/DailyInfoClient';
import { WeatherCardPolicy } from '../common/WeatherCardPolicy';
import { CourseRemovalButton } from './CourseRemovalButton';
import { LengthMetrics, uiAppearance } from '@kit.ArkUI';
import { AppContext, AppVisibility } from '../store/AppContext';

export class PlannerLayoutMetrics {
  static readonly slotMinimumWidth: number = 104;
  static readonly slotMaximumWidth: number = 156;
  static readonly slotSpacing: number = 4;
  static readonly buildingMinimumWidth: number = 128;
  static readonly buildingMaximumWidth: number = 220;
  static readonly buildingSpacing: number = 5;
}

@ComponentV2
export struct PlannerView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Local appVisibility: AppVisibility = AppContext.visibility;
  @Param phoneContentBottomInset: number = 0;
  @Local contentWidth: number = 350;
  @Local classroomDateWidth: number = 0;
  @Local classroomDateFontScale: number = 1;
  @Computed
  get visibleRooms(): Classroom[] {
    return this.model.matchingRooms();
  }
  @Computed
  get campusWeather(): CampusWeather | undefined {
    return this.model.weatherByCampus.get(this.model.queryCampusID);
  }
  @Computed
  get selectedPeriodText(): string {
    return this.model.text(this.selectedRanges());
  }
  // 宽屏双列时左列（查询/节次/教学楼）实际宽度，用于节次/教学楼列数计算。
  @Local leftColumnWidth: number = 300;
  // 当天日期文本：跨午夜自动刷新（BUG-024 修复）。
  @Local todayText: string = StrictDates.formatDateParts(StrictDates.todayParts());
  // 派生数据缓存（BUG-015/023 修复）：由 @Monitor 在依赖状态变化时刷新。
  @Local todayCoursesValue: Course[] = [];
  @Local busySlotsValue: Set<number> = new Set<number>();
  @Local pageVisible: boolean = false;
  @Local weatherExpanded: boolean = WeatherCardPolicy.startsExpanded;
  private dayRefreshTimer: number = -1;
  private mounted: boolean = false;

  @Monitor('model.schedule', 'model.usePersonalSchedule')
  onDerivedStateChange(monitor: IMonitor): void {
    this.refreshDerivedState();
  }

  @Monitor('model.classroomForecastDate', 'model.queryCampusID')
  onClassroomQueryChange(): void {
    this.refreshDerivedState();
  }

  @Monitor('model.queryCampusID', 'model.weatherEnabled')
  onWeatherCampusChange(monitor: IMonitor): void {
    if (this.model.weatherEnabled) {
      this.model.loadWeather(this.model.queryCampusID);
    }
  }

  private refreshDerivedState(): void {
    this.todayCoursesValue = this.model.coursesOn(this.model.classroomQueryDate());
    this.busySlotsValue = this.model.usePersonalSchedule ?
      this.model.personalBusySlots() : new Set<number>();
  }

  aboutToAppear(): void {
    this.mounted = true;
    this.updateClassroomDateFontScale();
    this.updateForecastDate();
    this.refreshDerivedState();
    if (this.model.weatherEnabled) {
      this.model.loadWeather(this.model.queryCampusID);
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.pageVisible = true;
    });
    this.scheduleClassroomClock();
  }

  @Monitor('appVisibility.foreground')
  onForegroundChange(): void {
    if (!this.mounted) { return; }
    if (this.appVisibility.foreground) {
      this.updateClassroomDateFontScale();
      this.updateClassroomClock();
      this.scheduleClassroomClock();
    } else {
      this.stopClassroomClock();
    }
  }

  private updateClassroomClock(): void {
    const today: string = StrictDates.formatDateParts(StrictDates.todayParts());
    if (today !== this.todayText) {
      this.updateForecastDate();
      if (this.model.weatherEnabled) { this.model.loadWeather(this.model.queryCampusID); }
      this.refreshDerivedState();
    }
    this.model.synchronizePastClassroomSlots();
  }

  private scheduleClassroomClock(): void {
    if (!this.mounted || !this.appVisibility.foreground || this.dayRefreshTimer >= 0) { return; }
    this.dayRefreshTimer = setTimeout((): void => {
      this.dayRefreshTimer = -1;
      if (!this.mounted || !this.appVisibility.foreground) { return; }
      this.updateClassroomClock();
      this.scheduleClassroomClock();
    }, 60000 - Date.now() % 60000);
  }

  private dateOptionLabel(date: string, compact: boolean = false): string {
    if (date === this.todayText) { return this.model.text('今天'); }
    const day: DateParts | null = StrictDates.parseDateString(date);
    if (day === null) { return this.model.text('今天'); }
    const weekdays: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    const weekday: string = weekdays[StrictDates.weekdayMonday1(day) - 1];
    return compact ? weekday.slice(1) : this.model.text(weekday);
  }

  private updateClassroomDateFontScale(): void {
    try {
      const scale: number = uiAppearance.getFontScale();
      this.classroomDateFontScale = Number.isFinite(scale) && scale > 0 ? scale : 1;
    } catch (e) {
      const scale: number = AppContext.get().config.fontSizeScale ?? 1;
      this.classroomDateFontScale = Number.isFinite(scale) && scale > 0 ? scale : 1;
    }
  }

  private classroomDateFontSize(): string {
    return (ClassroomDateStripLayout.fontSize * this.classroomDateFontScale).toString() + 'vp';
  }

  private widestClassroomDateLabel(dates: string[], compact: boolean): number {
    let widest: number = 0;
    for (const date of dates) {
      const label: string = this.dateOptionLabel(date, compact);
      let measured: number = label.length * ClassroomDateStripLayout.fontSize * this.classroomDateFontScale;
      try {
        const pixels: number = this.getUIContext().getMeasureUtils().measureText({
          textContent: label, fontSize: this.classroomDateFontSize(), fontWeight: FontWeight.Medium
        });
        const vp: number = this.getUIContext().px2vp(pixels);
        if (Number.isFinite(vp) && vp > 0) { measured = vp; }
      } catch (e) {}
      widest = Math.max(widest, measured);
    }
    return widest;
  }

  @Computed
  get classroomDatePlan(): ClassroomDateStripPlan {
    const dates: string[] = this.model.classroomDateOptions();
    const width: number = this.classroomDateWidth > 0 ? this.classroomDateWidth :
      this.sectionWidth() - 2 * this.surfacePadding();
    const language: AppLanguage = this.model.resolvedLanguage();
    const chinese: boolean = language === AppLanguage.simplifiedChinese || language === AppLanguage.traditionalChinese;
    const widest: number = this.widestClassroomDateLabel(dates, false);
    const compact: boolean = chinese && ClassroomDateStripLayout.shouldCompactChinese(dates.length, width, widest);
    return ClassroomDateStripLayout.plan(dates, width, compact ? this.widestClassroomDateLabel(dates, true) : widest, compact);
  }

  private updateForecastDate(): void {
    this.todayText = StrictDates.formatDateParts(StrictDates.todayParts());
    this.model.synchronizeClassroomQueryDay();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.stopClassroomClock();
  }

  private stopClassroomClock(): void {
    if (this.dayRefreshTimer >= 0) {
      clearTimeout(this.dayRefreshTimer);
      this.dayRefreshTimer = -1;
    }
  }

  private slotColumnCount(): number {
    const available: number = Math.max(this.sectionWidth() - 2 * this.surfacePadding(), 0);
    const count: number = Math.floor(
      (available + PlannerLayoutMetrics.slotSpacing) /
      (PlannerLayoutMetrics.slotMinimumWidth + PlannerLayoutMetrics.slotSpacing));
    return Math.max(1, Math.min(count, 6));
  }

  private buildingColumnCount(): number {
    const available: number = Math.max(this.sectionWidth() - 2 * this.surfacePadding(), 0);
    const count: number = Math.floor(
      (available + PlannerLayoutMetrics.buildingSpacing) /
      (PlannerLayoutMetrics.buildingMinimumWidth + PlannerLayoutMetrics.buildingSpacing));
    return Math.max(1, Math.min(count, 4));
  }

  private isCompact(): boolean {
    return this.contentWidth < 700;
  }

  // 宽屏（>= 760vp，对应 AdaptiveLayoutPolicy.useTwoColumn）双列布局，
  // 与 iOS PlannerView 的 HStack 双列一致：左列 1/3、右列 2/3。
  private twoColumn(): boolean {
    return this.contentWidth >= 760;
  }

  // 节次/教学楼网格按所在列的实际宽度计算（双列时用左列宽度）。
  private sectionWidth(): number {
    return this.twoColumn() ? this.leftColumnWidth : this.contentWidth;
  }

  private sectionSpacing(): number {
    return this.isCompact() ? 10 : 16;
  }

  private surfacePadding(): number {
    return this.isCompact() ? 12 : 16;
  }

  private sectionTitleSize(): number {
    return this.isCompact() ? 15 : 17;
  }

  private toggleWeather(): void {
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, (): void => {
      this.weatherExpanded = WeatherCardPolicy.toggled(this.weatherExpanded);
    });
  }

  build() {
    Scroll() {
      Column({ space: this.sectionSpacing() }) {
        this.header()
        if (this.model.weatherEnabled) {
          this.weatherSurface()
        }
        if (this.twoColumn()) {
          // 宽屏双列：左列 = 查询条件/节次筛选/教学楼（1/3），
          // 右列 = 当天课程/空教室结果/查询概览（2/3），对应 iOS HStack。
          Row({ space: 16 }) {
            Column({ space: 16 }) {
              this.querySurface()
              this.slotSurface()
              this.buildingsSurface()
            }
            .layoutWeight(1)
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .onAreaChange((oldArea: Area, newArea: Area) => {
              this.leftColumnWidth = Number(newArea.width);
            })
            Column({ space: 16 }) {
              this.todayCoursesSurface()
              this.resultsSurface()
              this.summarySurface()
            }
            .layoutWeight(2)
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        } else {
          Column({ space: this.sectionSpacing() }) {
            this.querySurface()
            this.slotSurface()
            this.todayCoursesSurface()
            this.buildingsSurface()
            this.resultsSurface()
            this.summarySurface()
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding({ left: 20, right: 20, top: 20, bottom: Math.max(20, this.phoneContentBottomInset) })
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onAreaChange((oldArea: Area, newArea: Area) => {
        this.contentWidth = Number(newArea.width) - 40;
        this.updateClassroomDateFontScale();
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppTheme.background())
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .opacity(this.pageVisible ? 1 : 0)
    .translate({ y: this.pageVisible ? 0 : 6 })
  }

  @Builder
  header() {
    Row({ space: 8 }) {
      if (this.model.isSampleMode()) { SampleModeIndicator() }
      Column({ space: 3 }) {
        Text('Where To Study')
          .fontSize(this.isCompact() ? 11 : 12)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.secondaryText())
        Row({ space: 12 }) {
          Text(this.model.text('联动查询'))
            .fontSize(this.isCompact() ? 28 : 34)
            .minFontSize(19)
            .maxFontSize(this.isCompact() ? 28 : 34)
            .heightAdaptivePolicy(TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.text())
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.clock'))
              .fontSize(14)
              .fontColor([AppTheme.secondaryText()])
            Text(this.model.classroomForecastDate || this.todayText)
              .fontSize(this.isCompact() ? 13 : 14)
              .fontColor(AppTheme.secondaryText())
          }
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .padding({ bottom: this.isCompact() ? 2 : 6 })
      .layoutWeight(1)
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder
  weatherSurface() {
    Column() {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.cloud'))
          .fontSize('20vp')
          .fontColor([AppTheme.primary()])
          .accessibilityLevel('no')
        Column({ space: 2 }) {
          Text(this.model.text('校区天气'))
            .fontSize(this.sectionTitleSize())
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.text())
          Text(this.weatherSummary())
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .id('planner.weather.summary')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize('18vp')
          .fontWeight(FontWeight.Medium)
          .fontColor([AppTheme.secondaryText()])
          .rotate({ angle: this.weatherExpanded ? 180 : 0, centerX: '50%', centerY: '50%' })
          .accessibilityLevel('no')
          .id('planner.weather.chevron')
      }
      .width('100%')
      .constraintSize({ minHeight: this.isCompact() ? 58 : 62 })
      .padding({ left: this.surfacePadding(), right: this.surfacePadding(), top: 8, bottom: 8 })
      .alignItems(VerticalAlign.Center)
      .id('planner.weather.toggle')
      .accessibilityGroup(true)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(this.model.text(this.weatherExpanded ? '校区天气，已展开，点击折叠' : '校区天气，已折叠，点击展开'))
      .accessibilityDescription(this.weatherSummary())
      .accessibilitySelected(this.weatherExpanded)
      .onClick(() => this.toggleWeather())
      Column() {
        this.weatherDetailsBody()
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: this.surfacePadding(), right: this.surfacePadding(), bottom: this.isCompact() ? 10 : 12 })
      .id('planner.weather.details')
      .visibility(this.weatherExpanded ? Visibility.Visible : Visibility.None)
    }
    .width('100%')
    .borderRadius(8)
    .border({ radius: 8, width: 1, color: AppTheme.border() })
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
    .id('planner.weather')
  }

  @Builder
  weatherDetailsBody() {
    Divider()
      .color(AppTheme.border())
      .margin({ bottom: 10 })
    if (this.model.loadingWeatherCampuses.has(this.model.queryCampusID) &&
      this.campusWeather === undefined) {
      this.emptyMessage('正在更新今日与明日天气…')
    } else if (this.model.weatherErrors.has(this.model.queryCampusID) &&
      this.campusWeather === undefined) {
      Button(this.model.text(this.model.weatherErrors.get(this.model.queryCampusID) ??
        '天气获取失败') + '，' + this.model.text('点击重试'))
        .fontSize(this.isCompact() ? 12.5 : 14)
        .fontColor(AppTheme.danger())
        .constraintSize({ minHeight: this.isCompact() ? 48 : 56 })
        .width('100%')
        .borderRadius(7)
        .border({ radius: 7, width: 1, color: AppTheme.border() })
        .backgroundColor(AppTheme.surfaceVariant())
        .onClick(() => {
          this.model.loadWeather(this.model.queryCampusID, true);
        })
    } else if (this.campusWeather !== undefined) {
      this.weatherContent()
    } else {
      this.emptyMessage('暂无天气数据')
    }
  }

  @Builder
  weatherContent() {
    Column({ space: 8 }) {
      if (this.contentWidth >= 600) {
        Row({ space: 8 }) {
          ForEach(this.campusWeather?.days ?? [], (day: CampusWeatherDay, index: number) => {
            Column() {
              this.weatherDayCard(day, index === 0 ? '今日' : '明日')
            }
            .layoutWeight(1)
          }, (day: CampusWeatherDay) => WeatherCardPolicy.dayKey(this.model.queryCampusID, day))
        }
        .width('100%')
      } else {
        Column({ space: 8 }) {
          ForEach(this.campusWeather?.days ?? [], (day: CampusWeatherDay, index: number) => {
            this.weatherDayCard(day, index === 0 ? '今日' : '明日')
          }, (day: CampusWeatherDay) => WeatherCardPolicy.dayKey(this.model.queryCampusID, day))
        }
        .width('100%')
      }
      Row() {
        Text(this.campusWeather?.reportTime ?? '')
          .id('planner.weather.report')
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .layoutWeight(1)
        Text(this.model.text('数据：UAPI'))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  weatherDayCard(day: CampusWeatherDay, label: string) {
    Row({ space: 8 }) {
      Text(this.weatherSymbol(day.weatherDay))
        .fontSize(20)
        .width(24)
        .textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Text(this.model.text(label) + ' · ' + this.shortWeatherDate(day.date))
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
        Text(day.weatherDay === day.weatherNight ? day.weatherDay :
          day.weatherDay + this.model.text('转') + day.weatherNight)
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Column({ space: 2 }) {
        Text(day.temperatureMinimum.toString() + '° / ' + day.temperatureMaximum.toString() + '°')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
          .id('planner.weather.range.' + day.date)
        if (day.precipitationProbability !== null) {
          Text(this.model.text('降水') + ' ' +
            (day.precipitationProbability as number).toString() + '%')
            .fontSize(11)
            .fontColor(AppTheme.secondaryText())
        }
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 9, bottom: 9 })
    .borderRadius(7)
    .border({ radius: 7, width: 1, color: AppTheme.border() })
    .backgroundColor(AppTheme.surfaceVariant())
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  sectionHeader(icon: Resource, title: string, useImage: boolean = false) {
    Row({ space: 6 }) {
      if (useImage) {
        Image(icon).width(18).height(18).fillColor(AppTheme.text()).accessibilityLevel('no')
      } else {
        SymbolGlyph(icon)
          .fontSize(18)
          .fontColor([AppTheme.text()])
      }
      Text(this.model.text(title))
        .fontSize(this.sectionTitleSize())
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.text())
    }
    .constraintSize({ minHeight: this.isCompact() ? 22 : 24 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  emptyMessage(message: string) {
    Text(this.model.text(message))
      .fontSize(this.isCompact() ? 12.5 : 14)
      .fontColor(AppTheme.secondaryText())
      .width('100%')
      .constraintSize({ minHeight: this.isCompact() ? 56 : 72 })
      .textAlign(TextAlign.Center)
  }

  @Builder
  querySurface() {
    Column() {
      this.sectionHeader($r('sys.symbol.calendar_badge_clock'), '查询条件')
      Blank().height(6)
      this.campusSegment()
      Blank().height(6)
      if (!this.model.isSampleMode() && this.model.classroomDateOptions().length > 1) {
        this.classroomDateStrip()
        Blank().height(6)
      }
      Button() {
        Text(this.model.text(this.model.classroomForecastDate.length > 0 ? '刷新' :
          this.model.isRefreshingClassrooms ? '正在获取当天空教室…' : '获取空教室信息'))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.onPrimary())
      }
      .type(ButtonType.Normal)
      .borderRadius(8)
      .backgroundColor(AppTheme.primaryFill())
      .width('100%')
      .height(ControlMetrics.height)
      .enabled(this.model.classroomForecastDate.length > 0 ?
        !this.model.classroomForecastLoading : !this.model.isRefreshingClassrooms)
      .onClick(() => {
        if (this.model.classroomForecastDate.length > 0) {
          this.model.refreshClassroomForecast(true);
        } else {
          this.model.refreshClassrooms(true);
        }
      })
      if (this.model.classroomFetchedAt().length > 0) {
        Text(this.model.text('更新时间：') + this.model.classroomFetchedAt())
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
          .margin({ top: 4 })
      }
      if (!this.model.isSampleMode() && this.model.classroomForecastDate.length === 0 &&
        !this.model.isRefreshingClassrooms && this.model.classroomStatusMessage.length > 0 &&
        this.model.classroomStatusMessage !== '当天空教室已更新') {
        Text(this.model.text(this.model.classroomStatusMessage)).fontSize(12)
          .fontColor(AppTheme.secondaryText()).width('100%').margin({ top: 8 })
      }

    }
    .padding(this.surfacePadding())
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  classroomDateStrip() {
    Column({ space: ClassroomDateStripLayout.gap }) {
      this.classroomDateRows()
    }
    .padding(ClassroomDateStripLayout.padding)
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surfaceVariant())
    .alignItems(HorizontalAlign.Center)
    .id('planner.classrooms.date')
    .onAreaChange((_old: Area, area: Area) => {
      const width: number = Number(area.width);
      if (width > 0 && Math.abs(width - this.classroomDateWidth) > 0.25) { this.classroomDateWidth = width; }
      this.updateClassroomDateFontScale();
    })
  }

  @Builder
  classroomDateRows() {
    ForEach(this.classroomDatePlan.rows, (dates: string[]) => {
      Row({ space: ClassroomDateStripLayout.gap }) {
        ForEach(dates, (date: string) => {
          Button() {
            Text(this.dateOptionLabel(date, this.classroomDatePlan.compactWeekdays))
              .fontSize(this.classroomDateFontSize()).fontWeight(FontWeight.Medium)
              .fontColor(AppTheme.text()).textAlign(TextAlign.Center).width('100%')
              .padding({ left: ClassroomDateStripLayout.labelPadding, right: ClassroomDateStripLayout.labelPadding })
          }
          .type(ButtonType.Normal)
          .constraintSize({ minWidth: 0, minHeight: ControlMetrics.height })
          .layoutWeight(1)
          .padding(0)
          .borderRadius(8)
          .backgroundColor(date === (this.model.classroomForecastDate || this.todayText) ?
            AppTheme.segmentedSelection() : Color.Transparent)
          .accessibilityGroup(true)
          .accessibilityText(this.dateOptionLabel(date))
          .accessibilityDescription(this.dateOptionLabel(date))
          .accessibilitySelected(date === (this.model.classroomForecastDate || this.todayText))
          .id('planner.date.' + date)
          .onClick(() => this.model.selectClassroomDate(date))
        }, (date: string) => date)
      }.width((100 * dates.length / this.classroomDatePlan.columns).toString() + '%').justifyContent(FlexAlign.Center)
    }, (dates: string[]) => dates.join(',') + '|' + this.classroomDatePlan.columns.toString() + '|' +
      this.classroomDatePlan.compactWeekdays.toString() + '|' +
      this.classroomDateFontScale.toString() + '|' + this.model.resolvedLanguage())
  }

  @Builder
  campusSegment() {
    Row() {
      ForEach(['01', '04'], (id: string) => {
        Text(this.model.text(id === '01' ? '西土城' : '沙河'))
          .fontSize(14)
          .fontWeight(this.model.queryCampusID === id ? FontWeight.Bold : FontWeight.Regular)
          .fontColor(AppTheme.text())
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .height(28)
          .backgroundColor(this.model.queryCampusID === id ?
            AppTheme.segmentedSelection() : Color.Transparent)
          .borderRadius(6)
          .animation({ duration: 160, curve: Curve.EaseOut })
          .onClick(() => {
            this.model.selectQueryCampus(id);
          })
      }, (id: string) => 'campus.' + id)
    }
    .width('100%')
    .height(32)
    .padding(2)
    .borderRadius(8)
    .backgroundColor(AppTheme.surfaceVariant())
  }

  @Builder
  slotSurface() {
    Column() {
      this.sectionHeader($r('sys.symbol.clock'), '节次筛选')
      Row({ space: 8 }) {
        Text(this.model.text('使用个人课表排除已有课程'))
          .fontSize(14)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.model.usePersonalSchedule })
          .width(40)
          .height(24)
          .selectedColor(AppTheme.primaryFill())
          .onChange((value: boolean) => {
            this.model.setUsePersonalSchedule(value);
          })
      }
      .width('100%')
      .constraintSize({ minHeight: 32 })
      .alignItems(VerticalAlign.Center)
      .margin({ top: 4, bottom: 4 })

      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(4) } }) {
        Button(this.model.text('选中空闲'))
          .fontSize(13)
          .fontWeight(FontWeight.Regular)
          .fontColor(AppTheme.text())
          .height(32)
          .padding({ left: 10, right: 10 })
          .borderRadius(6)
          .border({ radius: 6, width: 1, color: AppTheme.border() })
          .backgroundColor(AppTheme.surface())
          .onClick(() => {
            this.model.selectFreeSlots();
          })
        Button(this.model.text('清空'))
          .fontSize(13)
          .fontWeight(FontWeight.Regular)
          .fontColor(AppTheme.text())
          .height(32)
          .padding({ left: 10, right: 10 })
          .borderRadius(6)
          .border({ radius: 6, width: 1, color: AppTheme.border() })
          .backgroundColor(AppTheme.surface())
          .onClick(() => {
            this.model.clearSelectedSlots();
          })
        if (this.model.classroomForecastDate.length === 0) {
          Button(this.model.text('排除已过节次'))
            .fontSize(13)
            .fontWeight(FontWeight.Regular)
            .fontColor(this.model.excludePastClassroomSlots ? AppTheme.onPrimary() : AppTheme.text())
            .height(32)
            .padding({ left: 10, right: 10 })
            .borderRadius(6)
            .border({ radius: 6, width: 1,
              color: this.model.excludePastClassroomSlots ? AppTheme.primaryFill() : AppTheme.border() })
            .backgroundColor(this.model.excludePastClassroomSlots ? AppTheme.primaryFill() : AppTheme.surface())
            .accessibilitySelected(this.model.excludePastClassroomSlots)
            .id('planner.classrooms.skip-past-periods')
            .onClick(() => this.model.setExcludePastClassroomSlots(!this.model.excludePastClassroomSlots))
        }
      }
      .width('100%')
      .margin({ bottom: 6 })

      Grid() {
        ForEach(this.model.slots, (slot: SlotMetadata) => {
          GridItem() {
            this.slotChip(slot)
          }
        }, (slot: SlotMetadata) => 'slot.' + slot.index.toString())
      }
      .columnsTemplate('repeat(' + this.slotColumnCount().toString() + ', 1fr)')
      .columnsGap(PlannerLayoutMetrics.slotSpacing)
      .rowsGap(PlannerLayoutMetrics.slotSpacing)
      .width('100%')
    }
    .padding(this.surfacePadding())
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  slotChip(slot: SlotMetadata) {
    Column({ space: 2 }) {
      Text(this.model.text('第 ' + slot.label + ' 节'))
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.model.selectedSlots.has(slot.index) ? AppTheme.onPrimary() : AppTheme.text())
      Text(slot.start + '-' + slot.end)
        .fontSize(10.5)
        .fontWeight(FontWeight.Regular)
        .fontColor(this.model.selectedSlots.has(slot.index) ? AppTheme.onPrimary() : AppTheme.text())
    }
    .width('100%')
    .height(this.isCompact() ? 46 : 54)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.model.selectedSlots.has(slot.index) ? AppTheme.primaryFill() :
      (this.busySlotsValue.has(slot.index) ? '#73E2BC62' : AppTheme.surface()))
    .borderRadius(6)
    .border({
      radius: 6,
      width: 1,
      color: this.model.selectedSlots.has(slot.index) ? AppTheme.primaryFill() : AppTheme.border()
    })
    .animation({ duration: 160, curve: Curve.EaseOut })
    .enabled(!this.model.isPastClassroomSlot(slot.index))
    .id('planner.slot.' + slot.index.toString())
    .accessibilitySelected(this.model.selectedSlots.has(slot.index))
    .opacity(this.model.isPastClassroomSlot(slot.index) ? 0.55 : 1)
    .onClick(() => {
      if (!this.busySlotsValue.has(slot.index)) {
        this.model.toggleSlot(slot.index);
      }
    })
  }

  @Builder
  todayCoursesSurface() {
    Column() {
      this.sectionHeader($r('sys.symbol.calendar'), this.model.classroomForecastDate.length > 0 ? '课程' : '当天课程')
      if (this.todayCoursesValue.length === 0) {
        this.emptyMessage('暂无本地课程，请在设置中获取/刷新个人课表')
      } else {
        ForEach(this.todayCoursesValue, (course: Course, index: number) => {
          Column() {
            this.courseRow(course)
            if (index < this.todayCoursesValue.length - 1) {
              Divider().color(AppTheme.border())
            }
          }
          .width('100%')
        }, (course: Course, index: number) => 'today-course.' + (this.model.classroomForecastDate || this.todayText) + '.' + course.id + '.' + index.toString())
      }
    }
    .padding(this.surfacePadding())
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  courseRow(course: Course) {
    Row({ space: 12 }) {
      Column({ space: 1 }) {
        Text(course.name)
          .fontSize(this.isCompact() ? 14 : 15)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
        Text(course.room.length === 0 ? this.model.text('地点未标注') : course.room)
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.model.courseTimeText(course))
        .fontSize(13)
        .fontColor(AppTheme.secondaryText())
      CourseRemovalButton({ course: course, date: this.model.classroomQueryDate() })
    }
    .width('100%')
    .padding({ top: this.isCompact() ? 7 : 10, bottom: this.isCompact() ? 7 : 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  buildingsSurface() {
    Column() {
      this.sectionHeader($r('app.media.ic_academic_building'), '教学楼', true)
      Blank().height(this.isCompact() ? 8 : 12)
      if (this.model.campusBuildings().length === 0) {
        this.emptyMessage('暂无教学楼，请先获取当天空教室')
      } else {
        Grid() {
          ForEach(this.model.campusBuildings(), (building: string) => {
            GridItem() {
              this.buildingChip(building)
            }
          }, (building: string) => 'building.' + building)
        }
        .columnsTemplate('repeat(' + this.buildingColumnCount().toString() + ', 1fr)')
        .columnsGap(PlannerLayoutMetrics.buildingSpacing)
        .rowsGap(PlannerLayoutMetrics.buildingSpacing)
        .width('100%')
      }
    }
    .padding(this.surfacePadding())
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  buildingChip(building: string) {
    Row({ space: 3 }) {
      Image($r('app.media.ic_building_location'))
        .width(16)
        .height(16)
        .fillColor(this.model.selectedBuildings.has(building) ? AppTheme.onPrimary() : AppTheme.text())
        .flexShrink(0)
        .accessibilityLevel('no')
      Text(building)
        .fontSize(this.isCompact() ? 13 : 15)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.model.selectedBuildings.has(building) ? AppTheme.onPrimary() : AppTheme.text())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(this.isCompact() ? 40 : 46)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.model.selectedBuildings.has(building) ? AppTheme.primaryFill() : AppTheme.surface())
    .borderRadius(6)
    .border({
      radius: 6,
      width: 1,
      color: this.model.selectedBuildings.has(building) ? AppTheme.primaryFill() : AppTheme.border()
    })
    .animation({ duration: 160, curve: Curve.EaseOut })
    .id('planner.building.' + building)
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(building)
    .accessibilitySelected(this.model.selectedBuildings.has(building))
    .onClick(() => {
      this.model.toggleBuilding(building);
    })
  }

  @Builder
  resultsSurface() {
    Column() {
      Row({ space: 8 }) {
        this.sectionHeader($r('sys.symbol.checkmark_circle'), '空教室结果')
        Blank()
        if (this.model.classroomResultSource().length > 0) {
          Text(this.model.text(this.model.classroomResultSource()))
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .id('planner.classrooms.source')
        }
      }.width('100%')
      if (this.model.classroomForecastDate.length > 0 && this.model.classroomForecastLoading) {
        LoadingProgress().width(28).height(28).color(AppTheme.primary())
      }
      if (this.model.classroomForecastDate.length > 0 && this.model.classroomForecastFailed) {
        this.emptyMessage('空教室预测暂不可用')
        if (this.model.currentClassroomForecast() !== null) {
          Text(this.model.text('正在显示此前查询结果。')).fontSize(12).fontColor(AppTheme.secondaryText())
        }
      }
      if (this.model.classroomForecastDate.length > 0 && this.model.currentClassroomForecast() === null) {
        if (!this.model.classroomForecastLoading && !this.model.classroomForecastFailed) {
          this.emptyMessage('暂无预测数据')
        }
      } else if (this.model.classroomForecastDate.length > 0 && this.model.campusRooms().length === 0) {
        this.emptyMessage('暂无预测数据')
      } else if (this.model.classroomForecastDate.length === 0 && this.model.currentCampusClassroom() === null) {
        if (this.model.isRefreshingClassrooms) {
          LoadingProgress().width(28).height(28).color(AppTheme.primary())
        } else {
          this.emptyMessage('暂无本地空教室数据')
        }
      } else if (this.model.selectedBuildings.size === 0) {
        this.emptyMessage('未选择教学楼')
      } else if (this.model.selectedSlots.size === 0) {
        this.emptyMessage('未选择节次')
      } else if (this.visibleRooms.length === 0) {
        this.emptyMessage('暂无匹配空教室')
      } else {
        Grid() {
          ForEach(this.visibleRooms, (room: Classroom) => {
            GridItem() {
              this.classroomRow(room)
            }
            .width('100%')
          }, (room: Classroom) => [this.model.queryCampusID, this.model.classroomForecastDate, room.id,
            room.name, (room.size ?? 0).toString()].join('/'))
        }
        .columnsTemplate(this.twoColumn() ? 'repeat(2, 1fr)' : '1fr')
        .columnsGap(this.twoColumn() ? 12 : 0)
        .rowsGap(0)
        .width('100%')
      }
    }
    .padding(this.surfacePadding())
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  classroomRow(room: Classroom) {
    Column({ space: 3 }) {
      Row({ space: 12 }) {
        Text(room.name)
          .fontSize(this.isCompact() ? 13.5 : 15)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Text(this.model.text(room.size !== null ? room.size.toString() + ' 座' : '座位未知'))
          .fontSize(this.isCompact() ? 11 : 12)
          .fontColor(AppTheme.secondaryText())
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Text(this.selectedPeriodText)
        .fontSize(this.isCompact() ? 11 : 12)
        .fontColor(AppTheme.primary())
    }
    .width('100%')
    .padding({ top: this.isCompact() ? 7 : 10, bottom: this.isCompact() ? 7 : 10 })
    .border({ width: { bottom: 1 }, color: AppTheme.border() })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  summarySurface() {
    Column() {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.square_grid_2x2'))
          .fontSize(18)
          .fontColor([AppTheme.text()])
        Text(this.model.text('查询概览'))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
      }
      .height(24)
      .alignItems(VerticalAlign.Center)
      Row({ space: 0 }) {
        this.summaryItem(this.model.classroomForecastDate.length > 0 ? '课程' : '当天课程', this.todayCoursesValue.length)
        Divider()
          .vertical(true)
          .height(64)
          .color(AppTheme.border())
        this.summaryItem('个人空闲节次', this.freeSlotCount())
        Divider()
          .vertical(true)
          .height(64)
          .color(AppTheme.border())
        this.summaryItem('匹配教室', this.model.classroomResultsAvailable() ? this.visibleRooms.length : null)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .padding({ left: 10, right: 10, top: 16, bottom: 16 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  summaryItem(label: string, value: number | null) {
    Column({ space: 1 }) {
      Text(this.model.text(label))
        .fontSize(11.5)
        .fontColor(AppTheme.secondaryText())
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(value === null ? '—' : value.toString())
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.text())
    }
    .layoutWeight(1)
    .height(72)
    .padding({ left: 2, right: 2, top: 10, bottom: 10 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  private weatherSummary(): string {
    const weather: CampusWeather | undefined = this.campusWeather;
    if (weather === undefined) {
      return this.model.text('今日与明日');
    }
    return weather.campusName + ' · ' + weather.district + ' · ' + weather.currentWeather + ' ' +
      weather.currentTemperature.toString() + '°';
  }

  private weatherSymbol(value: string): string {
    if (value.includes('雷')) {
      return '⛈';
    }
    if (value.includes('雪') || value.includes('冰')) {
      return '❄';
    }
    if (value.includes('雨')) {
      return '☂';
    }
    if (value.includes('雾') || value.includes('霾') || value.includes('沙')) {
      return '≋';
    }
    if (value.includes('多云') || value.includes('阴')) {
      return '☁';
    }
    return '☀';
  }

  private shortWeatherDate(value: string): string {
    if (value.length !== 10) {
      return value;
    }
    return value.substring(5).replace('-', '/');
  }

  private freeSlotCount(): number {
    return this.model.slots.filter((slot: SlotMetadata): boolean =>
      !this.busySlotsValue.has(slot.index) && !this.model.isPastClassroomSlot(slot.index)).length;
  }

  private selectedRanges(): string {
    const slots: number[] = [];
    for (const slot of this.model.selectedSlots) {
      slots.push(slot);
    }
    slots.sort((a: number, b: number) => a - b);
    if (slots.length === 0) {
      return '未选择';
    }
    const parts: string[] = [];
    let start: number = slots[0];
    let end: number = slots[0];
    for (let i = 1; i < slots.length; i++) {
      if (slots[i] === end + 1) {
        end = slots[i];
      } else {
        parts.push(this.rangeLabel(start, end));
        start = slots[i];
        end = slots[i];
      }
    }
    parts.push(this.rangeLabel(start, end));
    return parts.join(' / ');
  }

  private rangeLabel(start: number, end: number): string {
    const first: SlotMetadata = this.model.slots[start];
    const last: SlotMetadata = this.model.slots[end];
    const label: string = start === end ?
      '第 ' + first.label + ' 节' :
      '第 ' + first.label + '-' + last.label + ' 节';
    return this.model.text(label + ' ') + first.start + '-' + last.end;
  }
}
