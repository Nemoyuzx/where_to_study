import { LengthMetrics } from '@kit.ArkUI';
import { AppLanguage } from '../common/AppLocalization';
import { AppModel } from '../model/AppModel';
import { AppTheme } from '../common/AppTheme';
import { DateParts, StrictDates } from '../common/StrictDates';
import { HolidayDayState } from '../common/Models';
import { ControlMetrics } from '../common/ControlMetrics';
import { AppContext, AppVisibility } from '../store/AppContext';
import {
  CampusPublicClient, CampusService, CampusServiceHours, CampusServicesSnapshot, ServicePeriod
} from '../net/CampusPublicClient';
import { CampusServicesSession } from './CampusServicesSession';
import { CampusServiceFilters } from './QuerySession';
import { CampusServiceTimeline } from './CampusServiceTimeline';

@ComponentV2
export struct CampusServicesView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param session: CampusServicesSession = new CampusServicesSession();
  @Param filters: CampusServiceFilters = new CampusServiceFilters();
  @Local appVisibility: AppVisibility = AppContext.visibility;
  @Local panelWidth: number = 0;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.session.attach(this.appVisibility.foreground, this.model.isSampleMode());
    this.model.refreshHolidayYears();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.session.detach();
  }

  @Monitor('model.runtimeMode', 'appVisibility.foreground')
  onEnvironmentChange(): void {
    if (this.active) { this.session.setEnvironment(this.appVisibility.foreground, this.model.isSampleMode()); }
  }

  private campus(): string {
    return this.filters.campus.length > 0 ? this.filters.campus : this.model.selectedCampusName();
  }

  @Computed
  get serviceDate(): string {
    const day: string = CampusServiceHours.currentDate(this.session.now);
    const first: DateParts | null = StrictDates.parseDateString(day);
    const selection: string = this.filters.customDate;
    return first !== null && selection >= day &&
      selection <= StrictDates.formatDateParts(StrictDates.addDays(first, 6)) ? selection : day;
  }

  private chooseDate(): void {
    const today: DateParts = StrictDates.parseDateString(CampusServiceHours.currentDate(this.session.now)) ?? StrictDates.todayParts();
    const last: DateParts = StrictDates.addDays(today, 6);
    const selected: DateParts = StrictDates.parseDateString(this.serviceDate) ?? today;
    this.getUIContext().showDatePickerDialog({
      start: new Date(today.year, today.month - 1, today.day, 12),
      end: new Date(last.year, last.month - 1, last.day, 12),
      selected: new Date(selected.year, selected.month - 1, selected.day, 12),
      showTime: false,
      onAccept: (value: DatePickerResult): void => {
        if (value.year !== undefined && value.month !== undefined && value.day !== undefined) {
          const date: string = StrictDates.formatDateParts(new DateParts(value.year, value.month + 1, value.day));
          this.filters.customDate = date === CampusServiceHours.currentDate(this.session.now) ? '' : date;
          void this.model.ensureHolidays(value.year);
        }
      }
    });
  }

  private serviceHolidayState(): HolidayDayState {
    const date: DateParts | null = StrictDates.parseDateString(this.serviceDate);
    return date === null ? HolidayDayState.unknown : this.model.holidayDayState(date);
  }

  private state(entry: CampusService): string {
    const snapshot: CampusServicesSnapshot | null = this.session.snapshot;
    const now: number = this.session.now;
    return snapshot === null || this.session.failed ? '待确认' :
      CampusServiceHours.state(snapshot, entry, this.serviceDate, CampusServiceHours.currentMinute(now), now,
        this.serviceHolidayState());
  }

  private displayPeriods(entry: CampusService): ServicePeriod[] {
    return CampusServiceTimeline.displayPeriods(entry, this.serviceDate);
  }

  @Computed
  get timelineStart(): number {
    const campusEntries: CampusService[] = (this.session.snapshot?.entries ?? []).filter(
      (entry: CampusService): boolean => entry.campus === this.campus());
    return CampusServiceTimeline.start(campusEntries, this.scopedEntries);
  }

  @Computed
  get timelineWidth(): number {
    return Math.max(1, this.panelWidth - 20);
  }

  @Computed
  get queryMinute(): number {
    return CampusServiceHours.currentMinute(this.session.now);
  }

  private timelineX(minute: number): number {
    return CampusServiceTimeline.position(minute, this.timelineStart, this.timelineWidth);
  }

  private markerX(): number {
    return Math.max(3, Math.min(this.timelineWidth - 3, this.timelineX(this.queryMinute)));
  }

  private periodActive(entry: CampusService, period: ServicePeriod): boolean {
    const status: string = this.state(entry);
    return CampusServiceTimeline.active(period, this.queryMinute, status,
      CampusServiceTimeline.muted(entry, this.serviceDate, status));
  }

  private periodColor(entry: CampusService, period: ServicePeriod): ResourceColor {
    if (CampusServiceTimeline.muted(entry, this.serviceDate, this.state(entry))) {
      return AppTheme.secondaryText();
    }
    return CampusServiceTimeline.meal(entry, period) ? CampusServiceTimeline.mealColor(AppTheme.state.dark) :
      CampusServiceTimeline.continuousColor(AppTheme.state.dark);
  }

  private periodText(entry: CampusService, period: ServicePeriod): string {
    const label: string = entry.selfService && period.label.length === 0 ? '常规时段' : period.label;
    return (label.length > 0 ? this.model.text(label) + '  ' : '') + period.start + '–' + period.end;
  }

  private hatchGradient(width: number): LinearGradientOptions {
    const period: number = Math.min(1, 7 / Math.max(1, width));
    const base: ResourceColor = AppTheme.surfaceVariant();
    const stripe: ResourceColor = AppTheme.state.dark ? '#55565D' : '#B8BDC3';
    return {
      angle: 120,
      colors: [[base, 0], [base, period * 0.6], [stripe, period * 0.6], [stripe, period]],
      repeating: true
    };
  }

  private hasMealPeriods(meal: boolean): boolean {
    return this.results.some((entry: CampusService): boolean => this.displayPeriods(entry).some(
      (period: ServicePeriod): boolean => CampusServiceTimeline.meal(entry, period) === meal));
  }

  @Computed
  get scopedEntries(): CampusService[] {
    return (this.session.snapshot?.entries ?? []).filter((entry: CampusService): boolean =>
      entry.campus === this.campus() && (this.filters.category === '全部' || entry.category === this.filters.category) &&
      CampusServiceHours.matches(entry, this.filters.search));
  }

  @Computed
  get openFilterAvailable(): boolean {
    return this.scopedEntries.some((entry: CampusService): boolean => this.state(entry) !== '待确认');
  }

  @Computed
  get results(): CampusService[] {
    const entries: CampusService[] = this.scopedEntries;
    return this.filters.onlyOpen && this.openFilterAvailable ?
      entries.filter((entry: CampusService): boolean => this.state(entry) === '开放中') : entries;
  }

  private openOfficialPage(): void {
    try { AppContext.get().openLink(CampusPublicClient.servicePage); } catch (e) {}
  }

  private compactLabel(label: string): string {
    if (this.panelWidth < 470 && this.model.resolvedLanguage() === AppLanguage.english) {
      if (label === '食堂') { return 'Dining'; }
      if (label === '生活场馆') { return 'Daily'; }
      if (label === '体育场馆') { return 'Sports'; }
    }
    return this.model.text(label);
  }

  private matchesFilter(label: string, campusFilter: boolean): boolean {
    return campusFilter ? this.campus() === label : this.filters.category === label;
  }

  @Builder
  serviceFilter(label: string, campusFilter: boolean, onPick: () => void) {
    Button() {
      Text(this.compactLabel(label))
        .fontSize(this.panelWidth < 306 ? 11 : 12)
        .fontWeight(this.matchesFilter(label, campusFilter) ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.matchesFilter(label, campusFilter) ? AppTheme.primary() : AppTheme.text())
    }
      .type(ButtonType.Normal)
      .constraintSize({ minHeight: ControlMetrics.height, maxWidth: Math.max(110, this.panelWidth - 4) })
      .padding({ left: this.panelWidth < 360 ? 3 : 8, right: this.panelWidth < 360 ? 3 : 8, top: 4, bottom: 4 })
      .borderRadius(6)
      .backgroundColor(this.matchesFilter(label, campusFilter) ? AppTheme.segmentedSelection() : Color.Transparent)
      .accessibilityText(this.model.text(label))
      .accessibilitySelected(this.matchesFilter(label, campusFilter))
      .onClick(onPick)
  }

  @Builder
  serviceFilters(inline: boolean) {
    Scroll() {
      Row({ space: this.panelWidth < 306 ? 4 : 6 }) {
        Row() {
          this.serviceFilter('西土城', true, () => { this.filters.campus = '西土城'; })
          this.serviceFilter('沙河', true, () => { this.filters.campus = '沙河'; })
        }
        .padding(2).borderRadius(8).backgroundColor(AppTheme.surfaceVariant())
        .id('services.campus-filter')
        Row() {
          ForEach(CampusServiceHours.categories, (category: string) => {
            this.serviceFilter(category, false, () => { this.filters.category = category; })
          }, (category: string) => category)
        }
        .padding(2).borderRadius(8).backgroundColor(AppTheme.surfaceVariant())
        .id('services.category-filter')
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(inline ? BarState.Off : BarState.Auto)
    .scrollBarWidth(2)
    .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
    .width('100%')
    .align(Alignment.Start)
  }

  @Builder
  serviceHeader() {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(this.model.text('服务时间'))
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
          .layoutWeight(this.panelWidth >= 600 ? 0 : 1)
          .constraintSize({ maxWidth: this.panelWidth >= 600 ? this.panelWidth / 3 : '100%' })
          .id('services.title')
        if (this.panelWidth >= 600) {
          Column() {
            this.serviceFilters(true)
          }.layoutWeight(1)
        }
        Button() {
          if (this.session.loading) {
            LoadingProgress().height(19).width(19).color(AppTheme.primary())
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(16).fontColor([AppTheme.primary()])
          }
        }
        .type(ButtonType.Normal)
        .width(44).height(44)
        .borderRadius(8).backgroundColor(AppTheme.surfaceVariant())
        .enabled(!this.session.loading && !this.model.isSampleMode())
        .accessibilityText(this.model.text('刷新'))
        .id('services.refresh')
        .onClick(() => this.session.refresh(true))
      }.width('100%')
      if (this.panelWidth < 600) {
        this.serviceFilters(false)
      }
    }.width('100%')
  }

  @Builder
  selfServiceTrack(width: number, height: number) {
    Column()
    .width(width).height(height)
    .linearGradient(this.hatchGradient(width))
    .borderRadius(4)
    .clip(true)
    .accessibilityLevel('no-hide-descendants')
  }

  @Builder
  legendItem(label: string, meal: boolean) {
    Row({ space: 4 }) {
      Rect().width(14).height(7)
        .fill(meal ? CampusServiceTimeline.mealColor(AppTheme.state.dark) :
          CampusServiceTimeline.continuousColor(AppTheme.state.dark))
        .radius(3).accessibilityLevel('no')
      Text(this.model.text(label)).fontSize(12).fontColor(AppTheme.secondaryText())
    }
  }

  @Builder
  timelineLegend() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(12), cross: LengthMetrics.vp(3) } }) {
      if (this.hasMealPeriods(true)) {
        this.legendItem('分餐供应', true)
      }
      if (this.hasMealPeriods(false)) {
        this.legendItem('连续开放', false)
      }
      if (this.scopedEntries.some((entry: CampusService): boolean => entry.selfService)) {
        Row({ space: 4 }) {
          this.selfServiceTrack(14, 7)
          Text(this.model.text('自助售卖')).fontSize(12).fontColor(AppTheme.secondaryText())
        }
      }
      Row({ space: 4 }) {
        Stack({ alignContent: Alignment.Top }) {
          Rect().width(2).height(12).fill(CampusServiceTimeline.momentColor(AppTheme.state.dark))
          Circle().width(5).height(5).fill(CampusServiceTimeline.momentColor(AppTheme.state.dark))
        }
        .width(8).height(12)
        .accessibilityLevel('no-hide-descendants')
        Text(this.model.text('查询时间') + ' ' + CampusServiceTimeline.clock(this.queryMinute) +
          this.model.text('（北京时间）'))
          .fontSize(12).fontColor(AppTheme.secondaryText())
      }
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 4 })
    .id('services.timeline-legend')
  }

  @Builder
  timelineAxis() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(CampusServiceTimeline.ticks(this.timelineStart, this.timelineWidth), (tick: number) => {
        Text(CampusServiceTimeline.clock(tick))
          .fontSize(11)
          .maxFontScale(1.2)
          .fontColor(AppTheme.secondaryText())
          .textAlign(tick === this.timelineStart ? TextAlign.Start :
            tick === CampusServiceTimeline.end ? TextAlign.End : TextAlign.Center)
          .width(40)
          .position({ x: Math.max(0, Math.min(this.timelineWidth - 40, this.timelineX(tick) - 20)), y: 0 })
      }, (tick: number) => tick.toString())
    }
    .width(this.timelineWidth)
    .height(20)
    .margin({ left: 10, right: 10 })
    .direction(Direction.Ltr)
    .accessibilityLevel('no-hide-descendants')
    .id('services.timeline-axis')
  }

  @Builder
  serviceTimeline(entry: CampusService) {
    Stack({ alignContent: Alignment.TopStart }) {
      Rect().width(this.timelineWidth).height(14).radius(4)
        .fill(AppTheme.surfaceVariant())
        .position({ x: 0, y: 6 })
      if (entry.selfService) {
        Column()
        .width(this.timelineWidth).height(14)
        .linearGradient(this.hatchGradient(this.timelineWidth))
        .borderRadius(4)
        .clip(true)
        .opacity(CampusServiceTimeline.muted(entry, this.serviceDate, this.state(entry)) ? 0.5 : 1)
        .position({ x: 0, y: 6 })
      }
      ForEach(CampusServiceTimeline.ticks(this.timelineStart, this.timelineWidth).slice(1, -1), (tick: number) => {
        Rect().width(1).height(14).fill(AppTheme.border())
          .position({ x: this.timelineX(tick) - 0.5, y: 6 })
      }, (tick: number) => tick.toString())
      ForEach(this.displayPeriods(entry), (period: ServicePeriod) => {
        Rect()
          .width(this.timelineX(CampusServiceHours.minutes(period.end)) -
            this.timelineX(CampusServiceHours.minutes(period.start)))
          .height(14).radius(4)
          .fill(this.periodColor(entry, period))
          .opacity(CampusServiceTimeline.muted(entry, this.serviceDate, this.state(entry)) ? 0.45 :
            this.periodActive(entry, period) ? 1 : 0.72)
          .position({ x: this.timelineX(CampusServiceHours.minutes(period.start)), y: 6 })
      }, (period: ServicePeriod) => period.label + period.start + period.end)
      if (this.queryMinute >= this.timelineStart && this.queryMinute < CampusServiceTimeline.end) {
        Rect().width(2).height(22)
          .fill(CampusServiceTimeline.momentColor(AppTheme.state.dark))
          .position({ x: this.markerX() - 1, y: 1 })
        Circle().width(6).height(6)
          .fill(CampusServiceTimeline.momentColor(AppTheme.state.dark))
          .position({ x: this.markerX() - 3, y: 0 })
      }
    }
    .width(this.timelineWidth)
    .height(24)
    .direction(Direction.Ltr)
    .accessibilityLevel('no-hide-descendants')
    .id('services.timeline-track.' + entry.name)
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(12), cross: LengthMetrics.vp(3) } }) {
      if (entry.selfService) {
        Text(this.model.text('自助售卖'))
          .fontSize(13).fontColor(AppTheme.secondaryText())
      }
      ForEach(this.displayPeriods(entry), (period: ServicePeriod) => {
        Text(this.periodText(entry, period)).fontSize(14)
          .fontColor(this.periodActive(entry, period) ? this.periodColor(entry, period) : AppTheme.text())
          .fontWeight(this.periodActive(entry, period) ? FontWeight.Bold : FontWeight.Regular)
          .constraintSize({ maxWidth: '100%' })
      }, (period: ServicePeriod) => period.label + period.start + period.end)
    }
    .width('100%')
    .id('services.timeline-periods.' + entry.name)
  }

  @Builder
  serviceCard(entry: CampusService) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(entry.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
          Text(this.model.text(entry.category) + ' · ' + entry.place)
            .fontSize(12).fontColor(AppTheme.secondaryText())
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        if (this.panelWidth >= 360) { this.serviceStatus(entry) }
      }
      .width('100%')
      if (this.panelWidth < 360) { this.serviceStatus(entry) }
      if (this.displayPeriods(entry).length > 0) {
        this.serviceTimeline(entry)
      }
      if (entry.weekdaysOnly) {
        Text(this.model.text('仅工作日')).fontSize(13).fontColor(AppTheme.secondaryText())
      }
      if (entry.reference || entry.note.length > 0 || entry.source.length > 0) {
        Text([entry.reference ? this.model.text('仅供参考') : '', entry.note, entry.source]
          .filter((line: string): boolean => line.length > 0).join('\n'))
          .fontSize(12).fontColor(AppTheme.secondaryText())
      }
    }
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius(10)
    .backgroundColor(AppTheme.surface())
  }

  @Builder
  serviceStatus(entry: CampusService) {
    Text(this.model.text(this.state(entry)))
      .fontSize(13).fontWeight(FontWeight.Bold)
      .fontColor(this.state(entry) === '开放中' ? CampusServiceTimeline.mealColor(AppTheme.state.dark) :
        this.state(entry) === '待确认' ? CampusServiceTimeline.momentColor(AppTheme.state.dark) : AppTheme.secondaryText())
  }

  @Builder
  openOnlyFilter() {
    Row({ space: 8 }) {
      Text(this.model.text('仅看开放')).fontSize(12).fontColor(AppTheme.text()).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.filters.onlyOpen && this.openFilterAvailable })
        .enabled(this.openFilterAvailable)
        .width(46).height(26)
        .responseRegion({ x: 0, y: -8, width: 46, height: 42 })
        .onChange((value: boolean) => { this.filters.onlyOpen = value; })
        .accessibilityText(this.model.text('仅看开放'))
    }
    .width('100%')
    .constraintSize({ minHeight: 42 })
  }

  build() {
    Column({ space: 5 }) {
      this.serviceHeader()
      Row({ space: 8 }) {
        Button(this.serviceDate).type(ButtonType.Normal).borderRadius(8)
          .backgroundColor(AppTheme.surfaceVariant()).fontColor(AppTheme.primary())
          .padding({ left: 10, right: 10 }).fontSize(14)
          .constraintSize({ minHeight: ControlMetrics.height })
          .accessibilityText(this.model.text('查询日期') + ' ' + this.serviceDate).onClick(() => this.chooseDate())
        TextInput({ text: this.filters.search, placeholder: this.model.text('搜索地点') })
          .id('services.search').height(ControlMetrics.height).layoutWeight(1)
          .enterKeyType(EnterKeyType.Search)
          .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
          .fontSize(ControlMetrics.inputFontSize).placeholderFont({ size: ControlMetrics.inputFontSize })
          .backgroundColor(AppTheme.inputSurface()).onChange((value: string) => { this.filters.search = value; })
      }.width('100%')
      this.openOnlyFilter()
      Text(this.model.text(this.serviceHolidayState() === HolidayDayState.unknown ?
        '节假日安排未确认，仅供参考' : '按常规时段估算，以现场和学校通知为准。'))
        .fontSize(11).fontColor(AppTheme.secondaryText()).width('100%')
      if (this.session.failed || this.model.isSampleMode()) {
        Text(this.model.text('服务时间暂不可用')).fontSize(14).fontColor(AppTheme.secondaryText())
        if (this.session.snapshot !== null) {
          Text(this.model.text('正在显示此前查询结果。')).fontSize(12).fontColor(AppTheme.secondaryText())
        }
      }
      if (this.session.snapshot !== null) {
        if (this.results.length === 0) {
          Text(this.model.text('暂无匹配地点')).fontSize(14).fontColor(AppTheme.secondaryText())
        } else if (CampusServiceTimeline.hasPeriods(this.results, this.serviceDate)) {
          this.timelineLegend()
          this.timelineAxis()
        }
        ForEach(this.results, (entry: CampusService) => {
          this.serviceCard(entry)
        }, (entry: CampusService) => [this.session.snapshotRevision.toString(), this.serviceHolidayState().toString(), entry.campus,
          entry.category, entry.place, entry.name].join('/'))
      }
      Button() {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.arrow_up_right'))
            .fontSize(16)
            .fontColor([AppTheme.primary()])
            .accessibilityLevel('no')
          Text(this.model.text('查看官网'))
            .fontSize(14)
            .fontWeight(600)
            .fontColor(AppTheme.primary())
        }
      }
        .type(ButtonType.Normal)
        .constraintSize({ minHeight: 44, maxWidth: '100%' })
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .borderRadius(12)
        .backgroundColor(AppTheme.selectionSurface())
        .accessibilityText(this.model.text('查看官网'))
        .id('services.open-official')
        .onClick(() => this.openOfficialPage())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onAreaChange((_previous: Area, next: Area): void => {
      this.panelWidth = Number(next.width);
    })
  }
}
