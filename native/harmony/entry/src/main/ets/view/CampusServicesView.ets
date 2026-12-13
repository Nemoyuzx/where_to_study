import { AppModel } from '../model/AppModel';
import { AppTheme } from '../common/AppTheme';
import { DateParts, StrictDates } from '../common/StrictDates';
import { ControlMetrics } from '../common/ControlMetrics';
import { AppContext, AppVisibility } from '../store/AppContext';
import {
  CampusPublicClient, CampusService, CampusServiceHours, CampusServicesSnapshot, ServicePeriod
} from '../net/CampusPublicClient';
import { CampusServicesSession } from './CampusServicesSession';

@ComponentV2
export struct CampusServicesView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param session: CampusServicesSession = new CampusServicesSession();
  @Local appVisibility: AppVisibility = AppContext.visibility;
  @Local campus: string = '西土城';
  @Local category: string = '全部';
  @Local search: string = '';
  @Local onlyOpen: boolean = false;
  @Local customDate: string = '';
  @Local customMinute: number = -1;
  @Local panelWidth: number = 0;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.campus = this.model.selectedCampusName();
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

  private date(): string {
    return this.customDate.length === 0 ? CampusServiceHours.currentDate(this.session.now) : this.customDate;
  }

  private minute(): number {
    return this.customMinute < 0 ? CampusServiceHours.currentMinute(this.session.now) : this.customMinute;
  }

  private chooseDate(): void {
    const today: DateParts = StrictDates.todayParts();
    const selected: DateParts = StrictDates.parseDateString(this.date()) ?? today;
    this.getUIContext().showDatePickerDialog({
      start: new Date(2000, 0, 1, 12),
      end: new Date(2100, 11, 31, 12),
      selected: new Date(selected.year, selected.month - 1, selected.day, 12),
      showTime: false,
      onAccept: (value: DatePickerResult): void => {
        if (value.year !== undefined && value.month !== undefined && value.day !== undefined) {
          this.customDate = StrictDates.formatDateParts(new DateParts(value.year, value.month + 1, value.day));
        }
      }
    });
  }

  private chooseTime(): void {
    const selected: Date = new Date();
    const minute: number = this.minute();
    selected.setHours(Math.floor(minute / 60), minute % 60, 0, 0);
    this.getUIContext().showTimePickerDialog({
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult): void => { this.customMinute = value.hour * 60 + value.minute; }
    });
  }

  private state(entry: CampusService): string {
    const snapshot: CampusServicesSnapshot | null = this.session.snapshot;
    return snapshot === null || this.session.failed ? '待确认' :
      CampusServiceHours.state(snapshot, entry, this.date(), this.minute(), this.session.now);
  }

  private displayPeriods(entry: CampusService): ServicePeriod[] {
    const periods: ServicePeriod[] = entry.periodsOn(this.date());
    return periods.length > 0 ? periods : entry.periods;
  }

  private scopedEntries(): CampusService[] {
    return (this.session.snapshot?.entries ?? []).filter((entry: CampusService): boolean =>
      entry.campus === this.campus && (this.category === '全部' || entry.category === this.category) &&
      CampusServiceHours.matches(entry, this.search));
  }

  private canFilterOpen(entries: CampusService[]): boolean {
    return entries.some((entry: CampusService): boolean => this.state(entry) !== '待确认');
  }

  private results(): CampusService[] {
    const entries: CampusService[] = this.scopedEntries();
    return this.onlyOpen && this.canFilterOpen(entries) ?
      entries.filter((entry: CampusService): boolean => this.state(entry) === '开放中') : entries;
  }

  private openOfficialPage(): void {
    try { AppContext.get().openLink(CampusPublicClient.servicePage); } catch (e) {}
  }

  @Builder
  serviceFilter(label: string, selected: boolean, onPick: () => void) {
    Button(this.model.text(label))
      .type(ButtonType.Normal)
      .height(ControlMetrics.height)
      .padding({ left: 8, right: 8 })
      .borderRadius(6)
      .fontSize(12)
      .backgroundColor(selected ? AppTheme.segmentedSelection() : Color.Transparent)
      .fontColor(AppTheme.text())
      .accessibilitySelected(selected)
      .onClick(onPick)
  }

  @Builder
  serviceFilters(inline: boolean) {
    Scroll() {
      Row({ space: 6 }) {
        Row() {
          this.serviceFilter('西土城', this.campus === '西土城', () => { this.campus = '西土城'; })
          this.serviceFilter('沙河', this.campus === '沙河', () => { this.campus = '沙河'; })
        }
        .padding(2).borderRadius(8).backgroundColor(AppTheme.surfaceVariant())
        .id('services.campus-filter')
        Row() {
          ForEach(CampusServiceHours.categories, (category: string) => {
            this.serviceFilter(category, this.category === category, () => { this.category = category; })
          }, (category: string) => category)
        }
        .padding(2).borderRadius(8).backgroundColor(AppTheme.surfaceVariant())
        .id('services.category-filter')
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
    .width('100%')
    .align(inline ? Alignment.End : Alignment.Start)
  }

  @Builder
  serviceHeader() {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(this.model.text('服务时间'))
          .fontSize(20).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
          .id('services.title')
        if (this.panelWidth >= 600) {
          Column() {
            this.serviceFilters(true)
          }.layoutWeight(1)
        } else {
          Blank()
        }
        Button() {
          if (this.session.loading) {
            LoadingProgress().height(19).width(19).color(AppTheme.primary())
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(16).fontColor([AppTheme.primary()])
          }
        }
        .type(ButtonType.Normal)
        .width(ControlMetrics.height).height(ControlMetrics.height)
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
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(this.model.text(this.state(entry)))
          .fontSize(13).fontWeight(FontWeight.Bold)
          .fontColor(this.state(entry) === '开放中' ? AppTheme.primary() : AppTheme.secondaryText())
      }
      .width('100%')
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

  build() {
    Column({ space: 5 }) {
      this.serviceHeader()
      Row({ space: 6 }) {
        Button(this.date()).layoutWeight(1).height(ControlMetrics.height)
          .accessibilityText(this.model.text('查询日期') + ' ' + this.date()).onClick(() => this.chooseDate())
        Button(CampusServiceHours.clock(this.minute())).height(ControlMetrics.height)
          .accessibilityText(this.model.text('查询时间') + ' ' + CampusServiceHours.clock(this.minute()))
          .onClick(() => this.chooseTime())
        Button(this.model.text('当前时间')).height(ControlMetrics.height).onClick(() => {
          this.customDate = '';
          this.customMinute = -1;
          this.session.refresh();
        })
      }.width('100%')
      Row({ space: 6 }) {
        TextInput({ text: this.search, placeholder: this.model.text('搜索地点') })
          .height(ControlMetrics.height).layoutWeight(1)
          .backgroundColor(AppTheme.inputSurface()).onChange((value: string) => { this.search = value; })
        Toggle({ type: ToggleType.Switch, isOn: this.onlyOpen && this.canFilterOpen(this.scopedEntries()) })
          .enabled(this.canFilterOpen(this.scopedEntries()))
          .onChange((value: boolean) => { this.onlyOpen = value; })
          .accessibilityText(this.model.text('仅看开放'))
        Text(this.model.text('仅看开放')).fontSize(12).fontColor(AppTheme.text())
      }.width('100%')
      Text(this.model.text('按常规时段估算，以现场和学校通知为准。'))
        .fontSize(11).fontColor(AppTheme.secondaryText())
      if (this.session.failed || this.model.isSampleMode()) {
        Text(this.model.text('服务时间暂不可用')).fontSize(14).fontColor(AppTheme.secondaryText())
        if (this.session.snapshot !== null) {
          Text(this.model.text('正在显示此前查询结果。')).fontSize(12).fontColor(AppTheme.secondaryText())
        }
      }
      if (this.session.snapshot !== null) {
        if (this.results().length === 0) {
          Text(this.model.text('暂无匹配地点')).fontSize(14).fontColor(AppTheme.secondaryText())
        }
        ForEach(this.results(), (entry: CampusService) => {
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
