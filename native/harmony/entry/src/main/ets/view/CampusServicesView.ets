import { AppLanguage } from '../common/AppLocalization';
import { AppModel } from '../model/AppModel';
import { AppTheme } from '../common/AppTheme';
import { DateParts, StrictDates } from '../common/StrictDates';
import { ControlMetrics } from '../common/ControlMetrics';
import { AppContext, AppVisibility } from '../store/AppContext';
import {
  CampusPublicClient, CampusService, CampusServiceHours, CampusServicesSnapshot, ServicePeriod
} from '../net/CampusPublicClient';
import { CampusServicesSession } from './CampusServicesSession';
import { CampusServiceFilters } from './QuerySession';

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
        }
      }
    });
  }

  private state(entry: CampusService): string {
    const snapshot: CampusServicesSnapshot | null = this.session.snapshot;
    const now: number = this.session.now;
    return snapshot === null || this.session.failed ? '待确认' :
      CampusServiceHours.state(snapshot, entry, this.serviceDate, CampusServiceHours.currentMinute(now), now);
  }

  private displayPeriods(entry: CampusService): ServicePeriod[] {
    const periods: ServicePeriod[] = entry.periodsOn(this.serviceDate);
    return periods.length > 0 ? periods : entry.periods;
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

  @Builder
  serviceFilter(label: string, selected: boolean, onPick: () => void) {
    Button() {
      Text(this.compactLabel(label))
        .fontSize(this.panelWidth < 306 ? 11 : 12)
        .fontWeight(selected ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(selected ? AppTheme.primary() : AppTheme.text())
    }
      .type(ButtonType.Normal)
      .constraintSize({ minHeight: ControlMetrics.height, maxWidth: Math.max(110, this.panelWidth - 4) })
      .padding({ left: this.panelWidth < 360 ? 3 : 8, right: this.panelWidth < 360 ? 3 : 8, top: 4, bottom: 4 })
      .borderRadius(6)
      .backgroundColor(selected ? AppTheme.segmentedSelection() : Color.Transparent)
      .accessibilityText(this.model.text(label))
      .accessibilitySelected(selected)
      .onClick(onPick)
  }

  @Builder
  serviceFilters(inline: boolean) {
    Scroll() {
      Row({ space: this.panelWidth < 306 ? 4 : 6 }) {
        Row() {
          this.serviceFilter('西土城', this.campus() === '西土城', () => { this.filters.campus = '西土城'; })
          this.serviceFilter('沙河', this.campus() === '沙河', () => { this.filters.campus = '沙河'; })
        }
        .padding(2).borderRadius(8).backgroundColor(AppTheme.surfaceVariant())
        .id('services.campus-filter')
        Row() {
          ForEach(CampusServiceHours.categories, (category: string) => {
            this.serviceFilter(category, this.filters.category === category, () => { this.filters.category = category; })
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
        if (this.panelWidth >= 360) { this.serviceStatus(this.state(entry)) }
      }
      .width('100%')
      if (this.panelWidth < 360) { this.serviceStatus(this.state(entry)) }
      if (this.displayPeriods(entry).length > 0) {
        ForEach(this.displayPeriods(entry), (period: ServicePeriod) => {
          Text((period.label.length > 0 ? this.model.text(period.label) + '  ' : '') +
            period.start + '–' + period.end).fontSize(14).fontColor(AppTheme.text())
        }, (period: ServicePeriod) => period.label + period.start + period.end)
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
  serviceStatus(status: string) {
    Text(this.model.text(status))
      .fontSize(13).fontWeight(FontWeight.Bold)
      .fontColor(status === '开放中' ? AppTheme.primary() : AppTheme.secondaryText())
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
      Text(this.model.text('按常规时段估算，以现场和学校通知为准。'))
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
        }
        ForEach(this.results, (entry: CampusService) => {
          this.serviceCard(entry)
        }, (entry: CampusService) => [this.session.snapshotRevision.toString(), entry.campus,
          entry.category, entry.place, entry.name].join('/'))
      }
      Button(this.model.text('查看官网')).type(ButtonType.Normal).height(ControlMetrics.height)
        .onClick(() => this.openOfficialPage())
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onAreaChange((_previous: Area, next: Area): void => {
      this.panelWidth = Number(next.width);
    })
  }
}
