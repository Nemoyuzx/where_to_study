// HarmonyOS 查询页：班车、重要事件与服务时间。
import { deviceInfo, settings } from '@kit.BasicServicesKit';
import { accessibility } from '@kit.AccessibilityKit';
import { LengthMetrics } from '@kit.ArkUI';
import { AppModel } from '../model/AppModel';
import { SampleModeIndicator } from './SampleModeIndicator';
import { AppTheme } from '../common/AppTheme';
import { ControlMetrics } from '../common/ControlMetrics';
import { StrictDates } from '../common/StrictDates';
import { HolidayDayState } from '../common/Models';
import { DeadlineVisual } from '../common/DeadlineVisual';
import { PhoneNavigationLayout } from '../common/DeviceState';
import { AppContext } from '../store/AppContext';
import { AppLanguage } from '../common/AppLocalization';
import { QuerySession } from './QuerySession';
import { CampusServicesView } from './CampusServicesView';
import { DisclosureClip, PageTitle } from './SharedComponents';
import { ShuttleQueryLayout } from './ShuttleQueryLayout';
import {
  ImportantEventFilter, ImportantEventQueryLogic, QueryPageContract, QueryPageTab
} from '../common/QueryLogic';
import {
  CalendarDailyInfoSources, PublicDeadlineItem, PublicDeadlineKindInfo, PublicDeadlineSource
} from '../net/CalendarDailyInfoClient';
import {
  ShuttleBusClient, ShuttleBusDailyView, ShuttleBusFetching, ShuttleBusLogic,
  ShuttleBusPeriodState, ShuttleBusRow, ShuttleBusSchedule, ShuttleBusService,
  ShuttleBusSnapshot, ShuttleBusSources, ShuttleBusStop
} from '../net/ShuttleBusClient';

enum QueryTabStyle { iconsOnly, textOnly, iconsAndText }

@ComponentV2
export struct QueryView {
  @Event onOpenSettings: () => void = () => {};
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param session: QuerySession = new QuerySession();
  @Param keyboardVisible: boolean = false;
  @Param phoneContentBottomInset: number = -1;
  @Local contentWidth: number = 390;
  @Local contentHeight: number = 844;
  @Local contentFontScale: number = 1;
  @Local tabPickerWidth: number = 358;
  @Local fullTimetableMotionDuration: number = 160;
  private readonly shuttleClient: ShuttleBusFetching = new ShuttleBusClient();
  private readonly eventScroller: Scroller = new Scroller();
  private readonly shuttleScroller: Scroller = new Scroller();
  private readonly servicesScroller: Scroller = new Scroller();
  private mountedRegularTab: string = '';
  private tabMotionGeneration: number = 0;

  @Monitor('session.searchText', 'session.eventFilterRawValue', 'session.eventCategory', 'session.showEndedEvents')
  onEventQueryChange(): void {
    this.resetEventRendering();
  }

  aboutToAppear(): void {
    this.updateFontScale();
    this.session.attachView();
    this.session.activateScope(this.model.isSampleMode());
    if (this.selectedTab() === QueryPageTab.shuttle) { this.loadShuttle(); }
    this.model.loadImportantEvents(false);
  }

  aboutToDisappear(): void {
    this.saveCurrentTabScroll();
    this.session.detachView();
    this.tabMotionGeneration++;
    this.mountedRegularTab = '';
  }

  @Monitor('model.runtimeMode')
  onRuntimeModeChange(): void {
    this.session.activateScope(this.model.isSampleMode());
    if (this.selectedTab() === QueryPageTab.shuttle) { this.loadShuttle(); }
  }

  private regularScroller(tab: QueryPageTab): Scroller {
    return tab === QueryPageTab.services ? this.servicesScroller : this.shuttleScroller;
  }

  private saveCurrentTabScroll(): void {
    const tab: QueryPageTab = this.selectedTab();
    if (tab !== this.mountedRegularTab) { return; }
    try {
      const offset: number = this.regularScroller(tab).currentOffset().yOffset;
      if (Number.isFinite(offset)) {
        this.session.regularScrollOffsets.set(tab, Math.max(0, offset));
      }
    } catch (e) {
      // 首帧或空页面尚未绑定 Scroller；保留此前记录的偏移量。
    }
  }

  private selectTab(tab: QueryPageTab): void {
    if (tab === this.selectedTab()) { return; }
    if (this.keyboardVisible) { this.getUIContext().getFocusController().clearFocus(); }
    this.saveCurrentTabScroll();
    this.tabMotionGeneration++;
    this.session.selectedTabRawValue = tab;
    if (tab === QueryPageTab.shuttle) { this.loadShuttle(); }
  }

  private todayHolidayState(): HolidayDayState {
    return this.model.holidayDayState(this.model.holidayToday);
  }

  private shuttleWeekdays(): string[] {
    return ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
  }

  private shuttleWeekdayLabel(key: string): string {
    if (key === 'monday') { return '周一'; }
    if (key === 'tuesday') { return '周二'; }
    if (key === 'wednesday') { return '周三'; }
    if (key === 'thursday') { return '周四'; }
    if (key === 'friday') { return '周五'; }
    if (key === 'saturday') { return '周六'; }
    return '周日';
  }

  @Computed
  get fullTimetableWeekdayWidth(): number {
    const ui = this.getUIContext();
    let widest: number = 36 * this.contentFontScale;
    for (const weekday of this.shuttleWeekdays()) {
      const title: string = this.model.text(this.shuttleWeekdayLabel(weekday));
      try {
        const measured: number = ui.px2vp(ui.getMeasureUtils().measureText({
          textContent: title, fontSize: '12fp', fontWeight: FontWeight.Medium
        }));
        if (Number.isFinite(measured)) { widest = Math.max(widest, measured + 2); }
      } catch (e) {}
    }
    return Math.min(96, Math.ceil(widest));
  }

  private fullTimetablePeriodDates(schedule: ShuttleBusSchedule): string {
    const period = schedule.period;
    if (period.startDate !== null && period.endDate !== null) {
      return period.startDate + ' – ' + period.endDate;
    }
    if (period.startDate !== null) { return period.startDate + ' ' + this.model.text('起'); }
    if (period.endDate !== null) { return this.model.text('截至') + ' ' + period.endDate; }
    return '';
  }

  private fullTimetablePeriodStatus(schedule: ShuttleBusSchedule): string {
    const today: string = StrictDates.formatDateParts(this.model.holidayToday);
    const state: ShuttleBusPeriodState = ShuttleBusLogic.periodState(schedule.period, today);
    if (state === ShuttleBusPeriodState.active) { return this.model.text('当前时段'); }
    if (state === ShuttleBusPeriodState.upcoming) { return this.model.text('未来时段'); }
    if (state === ShuttleBusPeriodState.ended) { return this.model.text('已过时段'); }
    return this.model.text('时段待确认');
  }

  private fullTimetablePeriodAccessibilityLabel(schedule: ShuttleBusSchedule): string {
    return [schedule.period.label, this.fullTimetablePeriodDates(schedule), this.fullTimetablePeriodStatus(schedule)]
      .filter((part: string): boolean => part.length > 0).join(' · ');
  }

  private reduceFullTimetableMotion(): boolean {
    // Fresh read per user action: no lifecycle listener/timer or preference write.
    try { if (accessibility.isAnimationReduceEnabledSync()) { return true; } } catch (e) {}
    try {
      const context = this.getUIContext().getHostContext();
      if (context === undefined) { return false; }
      const animator: string = settings.getValueSync(context, settings.display.ANIMATOR_DURATION_SCALE, '1');
      const transition: string = settings.getValueSync(context, settings.display.TRANSITION_ANIMATION_SCALE, '1');
      return (animator.length > 0 && Number(animator) === 0) ||
        (transition.length > 0 && Number(transition) === 0);
    } catch (e) { return false; }
  }

  private timetableSectionKey(schedule: ShuttleBusSchedule): string {
    return JSON.stringify([schedule.period.key(), schedule.from, schedule.to]);
  }

  private timetablePeriods(daily: ShuttleBusDailyView): ShuttleBusSchedule[] {
    const seen: Set<string> = new Set<string>();
    return (daily.scheduleNotice?.schedules ?? []).filter((schedule: ShuttleBusSchedule): boolean => {
      if (seen.has(schedule.period.key())) { return false; }
      seen.add(schedule.period.key()); return true;
    });
  }

  private timetableDirections(daily: ShuttleBusDailyView, period: ShuttleBusSchedule): ShuttleBusSchedule[] {
    return (daily.scheduleNotice?.schedules ?? []).filter((schedule: ShuttleBusSchedule): boolean => schedule.period.key() === period.period.key());
  }

  private toggleTimetablePeriod(schedule: ShuttleBusSchedule): void {
    this.fullTimetableMotionDuration = this.reduceFullTimetableMotion() ? 0 : 160;
    this.getUIContext().animateTo({ duration: this.fullTimetableMotionDuration, curve: Curve.EaseOut }, (): void => {
      this.session.toggleShuttlePeriod(schedule.period.key());
    });
  }

  private toggleTimetableSection(schedule: ShuttleBusSchedule): void {
    this.fullTimetableMotionDuration = this.reduceFullTimetableMotion() ? 0 : 160;
    // Only presentation changes; never reload or replace the cached snapshot.
    this.getUIContext().animateTo({ duration: this.fullTimetableMotionDuration, curve: Curve.EaseOut }, (): void => {
      this.session.toggleShuttleSection(this.timetableSectionKey(schedule));
    });
  }

  private selectedTab(): QueryPageTab {
    if (this.session.selectedTabRawValue === QueryPageTab.services) { return QueryPageTab.services; }
    return this.session.selectedTabRawValue === QueryPageTab.events ? QueryPageTab.events : QueryPageTab.shuttle;
  }

  private eventFilter(): ImportantEventFilter {
    for (const filter of this.availableEventFilters()) {
      if (filter === this.session.eventFilterRawValue) {
        return filter;
      }
    }
    return ImportantEventFilter.all;
  }

  private isWide(): boolean {
    return this.contentWidth >= 760;
  }

  private contentBottomInset(): number {
    if (this.phoneContentBottomInset >= 0) { return Math.max(16, this.phoneContentBottomInset); }
    return this.isWide() ? 28 : PhoneNavigationLayout.minimumContentBottomInsetVp;
  }

  private updateFontScale(): void {
    try {
      this.contentFontScale = ShuttleQueryLayout.fontScale(AppContext.get().config.fontSizeScale ?? 1);
    } catch (e) {
      this.contentFontScale = 1;
    }
  }

  private compactTabs(): boolean {
    return this.contentWidth < 600 || deviceInfo.deviceType === 'phone';
  }

  private tabTitle(tab: QueryPageTab): string {
    if (tab === QueryPageTab.services && this.compactTabs() && this.model.resolvedLanguage() === AppLanguage.english) {
      return 'Hours';
    }
    return this.model.text(this.compactTabs() ?
      QueryPageContract.compactTabTitle(tab) : QueryPageContract.tabTitle(tab));
  }

  private tabStyle(): QueryTabStyle {
    let maximumWidth: number = 0;
    for (const tab of QueryPageContract.tabs) {
      const width: number = this.getUIContext().getMeasureUtils().measureText({
        textContent: this.tabTitle(tab),
        fontSize: (14 * this.contentFontScale).toString() + 'vp',
        fontWeight: FontWeight.Bold
      });
      maximumWidth = Math.max(maximumWidth, this.getUIContext().px2vp(width));
    }
    if (this.compactTabs() && !QueryPageContract.iconOnlyTabs(this.tabPickerWidth, maximumWidth, true)) {
      return QueryTabStyle.iconsAndText;
    }
    return QueryPageContract.iconOnlyTabs(this.tabPickerWidth, maximumWidth, false) ?
      QueryTabStyle.iconsOnly : QueryTabStyle.textOnly;
  }

  private loadShuttle(force: boolean = false): void {
    this.model.refreshHolidayYears();
    void this.session.loadShuttle(this.shuttleClient, this.model.isSampleMode(), force);
  }

  private filteredEvents(): PublicDeadlineItem[] {
    return ImportantEventQueryLogic.filter(this.mergedEvents, this.session.searchText, this.eventFilter(),
      this.effectiveEventCategory(), this.session.showEndedEvents);
  }

  private visibleEvents(): PublicDeadlineItem[] {
    return ImportantEventQueryLogic.visiblePage(
      this.filteredEvents(), this.session.requestedVisibleEventCount);
  }

  private resetEventRendering(): void {
    this.session.requestedVisibleEventCount = ImportantEventQueryLogic.initialRequestedCount();
    this.session.eventFirstVisibleIndex = 0;
    try {
      this.eventScroller.scrollToIndex(0, false, ScrollAlign.START);
    } catch (e) {
      // 查询页尚未切到重要事件或列表为空时 Scroller 还未绑定；状态仍已完成重置。
    }
  }

  private appendEventPage(endingListIndex: number): void {
    const totalCount: number = this.filteredEvents().length;
    const visibleCount: number = ImportantEventQueryLogic.visibleCount(
      totalCount, this.session.requestedVisibleEventCount);
    // The filter form is the first ListItem, before the first event.
    if (!ImportantEventQueryLogic.shouldAppend(endingListIndex - 1, visibleCount, totalCount)) {
      return;
    }
    this.session.requestedVisibleEventCount = ImportantEventQueryLogic.nextRequestedCount(
      this.session.requestedVisibleEventCount, totalCount);
  }

  @Computed
  get mergedEvents(): PublicDeadlineItem[] {
    return ImportantEventQueryLogic.mergeCatalog(
      this.model.importantEventsCatalog, this.model.favoriteDeadlines);
  }

  private availableEventFilters(): ImportantEventFilter[] {
    return ImportantEventQueryLogic.availableFilters(this.mergedEvents);
  }

  private availableEventCategories(): string[] {
    return ImportantEventQueryLogic.availableCategories(
      this.mergedEvents,
      this.eventFilter(), this.session.showEndedEvents);
  }

  private effectiveEventCategory(): string {
    return this.availableEventCategories().indexOf(this.session.eventCategory) >= 0 ?
      this.session.eventCategory : '';
  }

  private openURL(url: string | null): void {
    if (url === null) {
      return;
    }
    try {
      AppContext.get().openLink(url);
    } catch (e) {
      // 保持在本页；系统无法打开链接时不丢失查询状态。
    }
  }

  build() {
    Column({ space: 0 }) {
      Column({ space: this.contentHeight < 440 || this.selectedTab() === QueryPageTab.services ? 6 : 16 }) {
        if (!this.keyboardVisible) {
          this.pageHeader()
        }
        this.tabPickerRow(this.tabStyle())
      }
      .width('100%')
      .constraintSize({ maxWidth: ShuttleQueryLayout.maximumPageWidthVp })
      .padding({ left: 16, right: 16,
        top: this.keyboardVisible ? 20 : this.contentHeight < 440 || this.selectedTab() === QueryPageTab.services ? 6 : 16,
        bottom: this.keyboardVisible ? 0 : this.contentHeight < 440 || this.selectedTab() === QueryPageTab.services ? 6 : 16 })
      .alignSelf(ItemAlign.Center)
      .alignItems(HorizontalAlign.Start)
      if (this.selectedTab() === QueryPageTab.events) {
        this.eventsContent()
      } else {
        ForEach([this.selectedTab()], (tab: QueryPageTab) => {
          this.regularTabContent(tab)
        }, (tab: QueryPageTab) => tab)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppTheme.background())
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.contentWidth = Number(newArea.width);
      this.contentHeight = Number(newArea.height);
      this.updateFontScale();
    })
    .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut }))
  }

  @Builder
  regularTabContent(tab: QueryPageTab) {
    Scroll(this.regularScroller(tab)) {
      Column({ space: 16 }) {
        if (tab === QueryPageTab.services) {
          CampusServicesView({ session: this.session.campusServices, filters: this.session.serviceFilters })
        } else {
          this.shuttleContent()
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: ShuttleQueryLayout.maximumPageWidthVp })
      .padding({ left: 16, right: 16, bottom: this.contentBottomInset() })
      .alignSelf(ItemAlign.Center)
      .alignItems(HorizontalAlign.Start)
    }
    .id('query.' + tab + '.scroll')
    .clip(true)
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .initialOffset({ xOffset: 0, yOffset: this.session.regularScrollOffsets.get(tab) ?? 0 })
    .onAreaChange((_previous: Area, next: Area) => {
      if (tab === this.selectedTab() && Number(next.height) > 0) { this.mountedRegularTab = tab; }
    })
    .onScrollStop(() => {
      if (tab === this.selectedTab()) { this.saveCurrentTabScroll(); }
    })
  }

  @Builder
  pageHeader() {
    Row({ space: 10 }) {
      if (this.model.isSampleMode()) { SampleModeIndicator() }
      if (this.contentHeight < 440) {
        Text(this.model.text('信息查询')).fontSize(20).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
          .layoutWeight(1)
      } else {
        PageTitle({ eyebrow: 'Where To Study', title: this.model.text('信息查询') }).layoutWeight(1)
      }
      if (this.selectedTab() === QueryPageTab.events) {
        Button() {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(17)
            .fontColor([AppTheme.primary()])
        }
        .type(ButtonType.Normal)
        .width(44)
        .height(44)
        .borderRadius(8)
        .backgroundColor(AppTheme.surfaceVariant())
        .id('query.events.reload')
        .accessibilityText(this.model.text('刷新重要事件'))
        .enabled(!this.model.isLoadingImportantEvents)
        .onClick(() => {
          this.model.loadImportantEvents(true);
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  tabPickerRow(style: QueryTabStyle) {
    Row() {
      ForEach(QueryPageContract.tabs, (tab: QueryPageTab) => {
        this.tabLabel(tab, style)
      }, (tab: QueryPageTab) => 'query-tab.' + tab)
    }
    .width('100%')
    .constraintSize({ minHeight: ControlMetrics.height })
    .padding(3)
    .borderRadius(11)
    .backgroundColor(AppTheme.surfaceVariant())
    .alignSelf(ItemAlign.Center)
    .id('query.tab_picker')
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.tabPickerWidth = Number(newArea.width);
    })
  }

  @Builder
  tabLabel(tab: QueryPageTab, style: QueryTabStyle) {
    Button() {
      Row({ space: 4 }) {
        if (style !== QueryTabStyle.textOnly) {
          SymbolGlyph(QueryPageContract.tabSymbol(tab))
            .fontSize('20vp')
            .fontColor([this.selectedTab() === tab ? AppTheme.primary() : AppTheme.text()])
            .accessibilityLevel('no')
        }
        if (style !== QueryTabStyle.iconsOnly) {
          Text(this.tabTitle(tab))
            .fontSize((14 * this.contentFontScale).toString() + 'vp')
            .fontWeight(this.selectedTab() === tab ? FontWeight.Bold : FontWeight.Regular)
            .fontColor(AppTheme.text())
            .maxLines(1)
            .accessibilityLevel('no')
        }
      }
      .justifyContent(FlexAlign.Center)
    }
    .type(ButtonType.Normal)
    .layoutWeight(1)
    .constraintSize({ minHeight: 44 })
    .padding({ left: 6, right: 6, top: 4, bottom: 4 })
    .borderRadius(8)
    .backgroundColor(this.selectedTab() === tab ? AppTheme.surface() : Color.Transparent)
    .accessibilityGroup(true)
    .accessibilityText(this.model.text(QueryPageContract.tabTitle(tab)))
    .accessibilityDescription(this.model.text(QueryPageContract.tabTitle(tab)))
    .accessibilitySelected(this.selectedTab() === tab)
    .id(QueryPageContract.tabAccessibilityID(tab))
    .onClick(() => { this.selectTab(tab); })
  }

  @Builder
  shuttleContent() {
    if (this.session.shuttleLoading && this.session.shuttleSnapshot === null) {
      this.shuttleMessage('正在读取最新班车信息', '正在读取后勤部最新通知与当前生效时刻表。', false)
    } else if (this.session.shuttleSnapshot === null) {
      this.shuttleMessage('班车信息暂不可用', this.session.shuttleError, true)
    } else {
      this.shuttleSnapshotContent(ShuttleBusLogic.dailyView(
        this.session.shuttleSnapshot as ShuttleBusSnapshot, this.model.holidayToday))
    }
  }

  @Builder
  shuttleSnapshotContent(daily: ShuttleBusDailyView) {
    Column({ space: 16 }) {
      this.shuttleStatusCard(daily)
      this.shuttleScheduleGrid(daily)
      this.shuttleFullTimetable(daily)
      this.shuttleSourceCard()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  shuttleMessage(title: string, detail: string, retry: boolean) {
    Column({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.bus_fill'))
        .fontSize(24)
        .fontColor([AppTheme.primary()])
      Text(this.model.text(title))
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.text())
        .textAlign(TextAlign.Center)
      Text(this.model.text(detail))
        .fontSize(13)
        .fontColor(AppTheme.secondaryText())
        .textAlign(TextAlign.Center)
      if (retry) {
        Button(this.model.text('重新加载'))
          .fontColor(AppTheme.primary())
          .backgroundColor(AppTheme.surfaceVariant())
          .borderRadius(8)
          .onClick(() => this.loadShuttle(true))
      } else {
        LoadingProgress().width(22).height(22).color(AppTheme.primary())
      }
    }
    .padding(24)
    .width('100%')
    .constraintSize({ minHeight: 180 })
    .borderRadius(10)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  shuttleStatusCard(daily: ShuttleBusDailyView) {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.bus_fill'))
          .fontSize(24)
          .fontColor([AppTheme.primary()])
        Column({ space: 4 }) {
          Text(this.model.text(ShuttleQueryLayout.statusTitle(daily, this.todayHolidayState())))
            .id('query.shuttle.status')
            .fontSize(this.contentWidth < 345 ? 15 : 17)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.text())
            .width('100%')
          Text(this.model.text('今日共 {routes} 个方向、{departures} 个计划班次')
            .replace('{routes}', daily.schedules.length.toString())
            .replace('{departures}', ShuttleQueryLayout.departureCount(daily).toString()))
            .fontSize(14)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button() {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(17)
            .fontColor([AppTheme.primary()])
        }
        .type(ButtonType.Normal)
        .width(44)
        .height(44)
        .borderRadius(8)
        .backgroundColor(AppTheme.surfaceVariant())
        .id('query.reload')
        .accessibilityText(this.model.text('刷新班车信息'))
        .enabled(!this.session.shuttleLoading)
        .onClick(() => this.loadShuttle(true))
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      if (this.session.shuttleSnapshot?.status !== 'healthy') {
        Text(this.model.text('当前展示最近一次成功同步的缓存'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }
      if (this.session.shuttleError.length > 0) {
        Text(this.model.text('班车刷新失败，继续显示上次获取的数据。') + ' ' + this.session.shuttleError)
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }
      Text(this.model.text('数据生成时间：') + (this.session.shuttleSnapshot?.generatedAt ?? ''))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .width('100%')
      if (this.session.shuttleFetchedAtMillis > 0) {
        Text(this.model.text('本机获取时间：') + StrictDates.formatFetchedAt(this.session.shuttleFetchedAtMillis))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }
      if (daily.usingFallback && daily.state === ShuttleBusPeriodState.active) {
        Text(this.model.text('最新通知尚未完成结构化识别，以下为上一份可安全展示的时刻表，仅供对照。'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }
      if (daily.latestNotice !== null) {
        Divider().strokeWidth(1).color(AppTheme.border())
        Row({ space: 8 }) {
          Column({ space: 3 }) {
            Text(daily.latestNotice?.title ?? '')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppTheme.text())
              .width('100%')
            Text(this.model.text('后勤部通知 · ') + (daily.latestNotice?.publishedAt ?? ''))
              .fontSize(12)
              .fontColor(AppTheme.secondaryText())
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          SymbolGlyph($r('sys.symbol.arrow_up_right'))
            .fontSize(18)
            .fontColor([AppTheme.primary()])
        }
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .alignItems(VerticalAlign.Top)
        .accessibilityText(this.model.text('查看班车通知原文'))
        .onClick(() => {
          this.openURL(daily.latestNotice?.sourceURL ?? ShuttleBusSources.sourcePage);
        })
      }
      ForEach(daily.scheduleNotice?.notes ?? [], (note: string) => {
        Text(note)
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }, (note: string) => 'shuttle-note.' + note)
      ForEach(ShuttleQueryLayout.unmatchedStops(daily), (stop: ShuttleBusStop) => {
        Text(this.model.text('发车地点：') + stop.campus + ' · ' + stop.location)
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }, (stop: ShuttleBusStop) => 'shuttle-stop.' + stop.campus + '.' + stop.location)
      Text(this.model.text('法定节假日班车安排以学校通知为准，请提前五分钟候车。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .width('100%')
      if (this.todayHolidayState() === HolidayDayState.holiday) {
        Text(this.model.text('今日为法定节假日，班车不一定运行；请以学校放假安排为准，放假期间无班车。'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
          .id('query.shuttle.holiday.warning')
      }
    }
    .padding(16)
    .width('100%')
    .borderRadius(10)
    .border({ radius: 10, width: 0.5, color: AppTheme.border() })
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  shuttleScheduleGrid(daily: ShuttleBusDailyView) {
    if (daily.state !== ShuttleBusPeriodState.active || daily.schedules.length === 0) {
      Column({ space: 6 }) {
        Text(this.model.text('今日暂无生效的班车时刻表'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.text())
        Text(this.model.text('不会使用未来或历史时刻表代替今日安排，请以后勤部最新通知为准。'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .textAlign(TextAlign.Center)
      }
      .padding(18)
      .width('100%')
      .borderRadius(10)
      .border({ radius: 10, width: 1, color: AppTheme.border() })
      .backgroundColor(AppTheme.surface())
    } else {
      Column({ space: ShuttleQueryLayout.routeGapVp }) {
        ForEach(ShuttleQueryLayout.rows(daily.schedules,
          ShuttleQueryLayout.routeColumns(this.contentWidth, this.contentFontScale)),
          (schedules: ShuttleBusSchedule[]) => {
            Row({ space: ShuttleQueryLayout.routeGapVp }) {
              ForEach(ShuttleQueryLayout.columnIndices(
                ShuttleQueryLayout.routeColumns(this.contentWidth, this.contentFontScale)),
                (column: number) => {
                  if (column < schedules.length) {
                    Column() {
                      this.shuttleRouteCard(schedules[column], daily)
                    }
                    .layoutWeight(1)
                  } else {
                    Column() {}
                    .layoutWeight(1)
                    .height(1)
                    .hitTestBehavior(HitTestMode.None)
                    .accessibilityLevel('no')
                  }
                }, (column: number) => 'route-column.' + column)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (schedules: ShuttleBusSchedule[]) => this.routeRowKey(schedules, daily))
      }
      .width('100%')
      .direction(Direction.Ltr)
    }
  }

  @Builder
  shuttleFullTimetable(daily: ShuttleBusDailyView) {
    if (daily.scheduleNotice !== null && daily.scheduleNotice.schedules.length > 0) {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.bus_fill'))
            .fontSize(18)
            .fontColor([AppTheme.text()])
            .accessibilityLevel('no')
          Text(this.model.text('完整班车时刻表'))
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.text())
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Text(this.model.text('按运行时段、方向和星期展示学校公布的计划班次；实际运行以官方通知为准。'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
        if (daily.usingFallback) {
          Text(daily.scheduleNotice.title)
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
        }
        Column({ space: 12 }) {
          ForEach(this.timetablePeriods(daily), (period: ShuttleBusSchedule) => {
            this.shuttleFullTimetablePeriod(daily, period)
          }, (period: ShuttleBusSchedule) => period.period.key())
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .id('query.shuttle.full-timetable.content')
      }
      .padding(16)
      .width('100%')
      .borderRadius(10)
      .border({ radius: 10, width: 0.5, color: AppTheme.border() })
      .backgroundColor(AppTheme.surface())
      .alignItems(HorizontalAlign.Start)
      .id('query.shuttle.full-timetable')
      .direction(Direction.Ltr)
    }
  }

  @Builder
  shuttleFullTimetablePeriod(daily: ShuttleBusDailyView, period: ShuttleBusSchedule) {
    Column({ space: 5 }) {
      Button() {
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            Text(period.period.label)
              .fontSize(16).fontWeight(FontWeight.Bold).fontColor(AppTheme.text()).width('100%')
            if (this.fullTimetablePeriodDates(period).length > 0) {
              Text(this.fullTimetablePeriodDates(period))
                .fontSize(12).fontColor(AppTheme.secondaryText()).width('100%')
            }
            Text(this.fullTimetablePeriodStatus(period))
              .fontSize(12).fontColor(AppTheme.secondaryText()).width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(18)
            .fontColor([AppTheme.secondaryText()])
            .rotate({ angle: this.session.isShuttlePeriodExpanded(period.period.key()) ? 180 : 0 })
            .accessibilityLevel('no')
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .type(ButtonType.Normal)
      .padding(0)
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .backgroundColor(Color.Transparent)
      .id('query.shuttle.period.toggle.' + period.period.key())
      .accessibilityText(this.fullTimetablePeriodAccessibilityLabel(period))
      .accessibilityStateDescription(this.model.text(
        this.session.isShuttlePeriodExpanded(period.period.key()) ? '已展开' : '已折叠'))
      .onClick(() => this.toggleTimetablePeriod(period))
      DisclosureClip({ expanded: this.session.isShuttlePeriodExpanded(period.period.key()) }) {
        Column({ space: 12 }) {
          ForEach(this.timetableDirections(daily, period), (schedule: ShuttleBusSchedule) => {
            this.shuttleFullTimetableDirection(schedule)
          }, (schedule: ShuttleBusSchedule) => this.timetableSectionKey(schedule))
        }
        .width('100%')
        .padding({ top: 7 })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(AppTheme.surfaceVariant())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  shuttleFullTimetableDirection(schedule: ShuttleBusSchedule) {
    Column({ space: 5 }) {
      Button() {
        Row({ space: 8 }) {
          Text(schedule.from + ' → ' + schedule.to)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.text())
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(18)
            .fontColor([AppTheme.secondaryText()])
            .rotate({ angle: this.session.isShuttleSectionExpanded(this.timetableSectionKey(schedule)) ? 180 : 0 })
            .accessibilityLevel('no')
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .type(ButtonType.Normal)
      .padding(0)
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .backgroundColor(Color.Transparent)
      .id('query.shuttle.direction.toggle.' + this.timetableSectionKey(schedule))
      .accessibilityText(schedule.period.label + ' · ' + schedule.from + ' → ' + schedule.to)
      .accessibilityStateDescription(this.model.text(
        this.session.isShuttleSectionExpanded(this.timetableSectionKey(schedule)) ? '已展开' : '已折叠'))
      .onClick(() => this.toggleTimetableSection(schedule))
      DisclosureClip({ expanded: this.session.isShuttleSectionExpanded(this.timetableSectionKey(schedule)) }) {
        Column({ space: 10 }) {
          ForEach(this.shuttleWeekdays(), (weekday: string) => {
            ShuttleTimetableWeekdayRow({
              title: this.model.text(this.shuttleWeekdayLabel(weekday)),
              weekdayKey: weekday,
              departures: ShuttleBusLogic.servicesForToday(schedule, weekday),
              emptyTitle: this.model.text('无班次'),
              labelWidth: this.fullTimetableWeekdayWidth,
              fontScale: this.contentFontScale,
              rowKey: this.timetableSectionKey(schedule) + '.' + weekday
            })
            if (weekday !== 'sunday') {
              Divider().strokeWidth(0.5).color(AppTheme.border())
            }
          }, (weekday: string) => weekday)
        }
        .width('100%')
        .padding({ top: 7 })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  shuttleRouteCard(schedule: ShuttleBusSchedule, daily: ShuttleBusDailyView) {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.arrow_left_arrow_right'))
          .fontSize(18)
          .fontColor([AppTheme.primary()])
        Column({ space: 3 }) {
          Text(schedule.from + ' → ' + schedule.to)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.text())
            .width('100%')
          Text(this.routePeriodLabel(schedule))
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      if (daily.scheduleNotice?.stopLocation(schedule.from) !== null) {
        Text(this.model.text('发车地点：') + (daily.scheduleNotice?.stopLocation(schedule.from) ?? ''))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }
      if (ShuttleBusLogic.servicesForToday(schedule, daily.weekdayKey).length === 0) {
        Text(this.model.text('今日暂无计划班车'))
          .fontSize(14)
          .fontColor(AppTheme.secondaryText())
          .padding({ top: 12, bottom: 12 })
          .width('100%')
          .textAlign(TextAlign.Center)
      } else {
        Column({ space: ShuttleQueryLayout.departureGapVp }) {
          ForEach(ShuttleQueryLayout.rows(ShuttleBusLogic.servicesForToday(schedule, daily.weekdayKey),
            ShuttleQueryLayout.departureColumns(this.contentWidth, this.contentFontScale)),
            (departures: ShuttleBusRow[]) => {
              Row({ space: ShuttleQueryLayout.departureGapVp }) {
                ForEach(ShuttleQueryLayout.columnIndices(
                  ShuttleQueryLayout.departureColumns(this.contentWidth, this.contentFontScale)),
                  (column: number) => {
                    if (column < departures.length) {
                      Column() {
                        this.shuttleDepartureRow(departures[column], daily.weekdayKey,
                          this.isNextDeparture(departures[column], schedule, daily))
                      }
                      .layoutWeight(1)
                    } else {
                      Column() {}
                      .layoutWeight(1)
                      .height(1)
                      .hitTestBehavior(HitTestMode.None)
                      .accessibilityLevel('no')
                    }
                  }, (column: number) => 'departure-column.' + column)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            }, (departures: ShuttleBusRow[]) => this.departureRowKey(departures, daily))
        }
        .width('100%')
      }
    }
    .padding(ShuttleQueryLayout.cardPaddingVp)
    .width('100%')
    .borderRadius(10)
    .border({ radius: 10, width: 0.5, color: AppTheme.border() })
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  shuttleDepartureRow(row: ShuttleBusRow, weekdayKey: string, isNext: boolean) {
    Column({ space: 2 }) {
      Row({ space: 4 }) {
        Text(row.departureTime)
          .fontSize(14)
          .fontFeature('"tnum" 1')
          .fontWeight(FontWeight.Bold)
          .fontColor(isNext ? AppTheme.textOnPrimaryBlend(0.12, AppTheme.state.dark) : AppTheme.text())
        if (isNext) {
          Circle().width(5).height(5).fill(AppTheme.primary())
        }
      }
      .justifyContent(FlexAlign.Center)
      Text(this.serviceLabel(row.services.get(weekdayKey)))
        .fontSize(11)
        .fontColor(isNext ? AppTheme.textOnPrimaryBlend(0.12, AppTheme.state.dark, true) :
          AppTheme.secondaryText())
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .padding({ left: 4, right: 4, top: 7, bottom: 7 })
    .borderRadius(8)
    .backgroundColor(isNext ? AppTheme.primaryWithAlpha(0.12, AppTheme.state.dark) : AppTheme.background())
    .alignItems(HorizontalAlign.Center)
    .accessibilityGroup(true)
    .accessibilityText(row.departureTime + ' ' + this.serviceLabel(row.services.get(weekdayKey)) +
      (isNext ? ' · ' + this.model.text('下一班') : ''))
  }

  @Builder
  eventFilterButton(label: string, selected: boolean, onPick: () => void) {
    Button() {
      Text(label).fontSize(12)
        .fontWeight(selected ? FontWeight.Bold : FontWeight.Regular)
        .fontColor(selected ? AppTheme.onPrimary() : AppTheme.text())
    }
    .type(ButtonType.Normal)
    .constraintSize({ minHeight: ControlMetrics.height, maxWidth: Math.max(110, this.contentWidth - 32) })
    .padding({ left: 11, right: 11, top: 4, bottom: 4 })
    .borderRadius(16)
    .backgroundColor(selected ? AppTheme.primaryFill() : AppTheme.surfaceVariant())
    .accessibilityText(label)
    .accessibilitySelected(selected)
    .onClick(onPick)
  }

  @Builder
  eventFilters() {
    Column({ space: 10 }) {
      TextInput({ placeholder: this.contentWidth < 470 && this.model.resolvedLanguage() === AppLanguage.english ?
        'Search events' : this.model.text('搜索名称、主办方、分类、地点或来源'), text: this.session.searchText })
        .accessibilityText(this.model.text('搜索名称、主办方、分类、地点或来源'))
        .id('query.events.search')
        .type(InputType.Normal)
        .fontSize(ControlMetrics.inputFontSize)
        .placeholderFont({ size: ControlMetrics.inputFontSize })
        .fontColor(AppTheme.text())
        .placeholderColor(AppTheme.secondaryText())
        .backgroundColor(AppTheme.inputSurface())
        .border({ width: 1, color: AppTheme.border() })
        .borderRadius(8)
        .height(38)
        .padding({ left: 12, right: 12, top: 0, bottom: 0 })
        .align(Alignment.Center)
        .width('100%')
        .enableKeyboardOnFocus(true)
        .enterKeyType(EnterKeyType.Search)
        .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
        .onChange((value: string) => {
          this.session.searchText = value;
        })
      Scroll() {
        Row({ space: 7 }) {
          ForEach(this.availableEventFilters(), (filter: ImportantEventFilter) => {
            this.eventFilterButton(this.model.text(QueryPageContract.filterTitle(filter)),
              this.eventFilter() === filter, () => {
                if (this.eventFilter() === filter) { return; }
                this.session.eventFilterRawValue = filter;
                this.session.eventCategory = '';
              })
          }, (filter: ImportantEventFilter) => 'query-filter.' + filter)
        }
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      if (this.availableEventCategories().length > 0) {
        Scroll() {
          Row({ space: 7 }) {
            this.eventFilterButton(this.model.text('全部分类'), this.effectiveEventCategory().length === 0,
              () => {
                this.session.eventCategory = '';
              })
            ForEach(this.availableEventCategories(), (category: string) => {
              this.eventFilterButton(category, this.effectiveEventCategory() === category,
                () => { this.session.eventCategory = category; })
            }, (category: string) => 'query-category.' + category)
          }
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      }
      Row({ space: 8 }) {
        Text(this.model.text('显示已结束或归档事件'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.session.showEndedEvents })
          .id('query.events.show_ended')
          .accessibilityText(this.model.text('显示已结束或归档事件'))
          .selectedColor(AppTheme.primaryFill())
          .width(46)
          .height(26)
          .responseRegion({ x: 0, y: -8, width: 46, height: 42 })
          .onChange((value: boolean) => {
            this.session.showEndedEvents = value;
          })
      }
      .width('100%')
      .constraintSize({ minHeight: 42 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  eventsContent() {
    List({ space: 9, scroller: this.eventScroller,
      initialIndex: Math.min(this.session.eventFirstVisibleIndex, this.visibleEvents().length) }) {
      ListItem() { this.eventFilters() }
      if (this.model.isLoadingImportantEvents && this.model.importantEventsCatalog.length === 0) {
        ListItem() { this.loadingMessage('正在读取重要事件', true) }
      } else if (this.model.importantEventsError.length > 0 &&
        this.model.importantEventsCatalog.length === 0 &&
        this.model.favoriteDeadlines.length === 0) {
        ListItem() {
          this.errorMessage(this.model.importantEventsError,
            (): void => this.model.loadImportantEvents(true), true)
        }
      } else if (this.visibleEvents().length === 0) {
        ListItem() {
          Column({ space: 6 }) {
            Text(this.model.text('没有符合条件的重要事件'))
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(AppTheme.text())
            Text(this.model.text('请调整搜索关键词或分类筛选。'))
              .fontSize(13)
              .fontColor(AppTheme.secondaryText())
          }
          .width('100%')
          .padding({ top: 16, bottom: 16 })
          .alignItems(HorizontalAlign.Start)
        }
      } else {
        ForEach(this.visibleEvents(), (item: PublicDeadlineItem) => {
          ListItem() {
            this.eventRow(item)
          }
        }, (item: PublicDeadlineItem) => this.model.favoriteDeadlineKey(item))
      }
      ListItem() { this.publicEventSourceNotice() }
    }
    .layoutWeight(1)
    .width('100%')
    .constraintSize({ maxWidth: ShuttleQueryLayout.maximumPageWidthVp })
    .padding({ left: 16, right: 16 })
    .alignSelf(ItemAlign.Center)
    .contentEndOffset(this.contentBottomInset())
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .onScrollIndex((start: number, end: number, center: number) => {
      if (this.selectedTab() !== QueryPageTab.events || start < 0) { return; }
      const eventCount: number = this.visibleEvents().length;
      if (eventCount === 0) { return; }
      // Index 0 is the form. The footer is outside the saved range.
      this.session.eventFirstVisibleIndex = Math.min(start, eventCount);
      this.appendEventPage(end);
    })
  }

  @Builder
  eventRow(item: PublicDeadlineItem) {
    Row({ space: 10 }) {
      Column({ space: 5 }) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(7), cross: LengthMetrics.vp(3) } }) {
          Text(this.model.text(item.source === PublicDeadlineSource.schoolNotice ?
            '校内竞赛通知' : PublicDeadlineKindInfo.title(item.kind)))
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(DeadlineVisual.colorForItem(item))
          Text(this.deadlineLabel(item.deadline))
            .fontSize(11)
            .fontColor(AppTheme.secondaryText())
        }
        .width('100%')
        Text(item.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.text())
          .width('100%')
        if (item.organizer !== null) {
          Text(item.organizer ?? '')
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
        }
        if (this.eventMetadataLine(item).length > 0) {
          Text(this.eventMetadataLine(item))
            .fontSize(11)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        this.openURL(item.officialURL);
      })
      Button() {
        SymbolGlyph(this.model.isFavoriteDeadline(item) ?
          $r('sys.symbol.star_fill') : $r('sys.symbol.star'))
          .fontSize(19)
          .fontColor([this.model.isFavoriteDeadline(item) ?
            AppTheme.assignment() : AppTheme.secondaryText()])
      }
      .type(ButtonType.Normal)
      .width(44)
      .height(44)
      .borderRadius(22)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.model.text(this.model.isFavoriteDeadline(item) ? '取消收藏' : '收藏'))
      .onClick(() => {
        const ownerGeneration: number = this.tabMotionGeneration;
        const uiContext = this.getUIContext();
        const showFeedback = (message: string): void => {
          if (ownerGeneration !== this.tabMotionGeneration || this.selectedTab() !== QueryPageTab.events) {
            return;
          }
          try {
            uiContext.getPromptAction().showToast({ message: this.model.text(message) });
          } catch (e) {
            // 页面已离开时不覆盖模型中的准确失败原因。
          }
        };
        this.model.toggleFavoriteDeadline(item).then((changed: boolean): void => {
          if (!changed) {
            showFeedback(AppModel.favoriteDeadlineLimitMessage);
          }
        }, (): void => {
          this.model.statusMessage = '无法保存收藏';
          showFeedback('无法保存收藏');
        });
      })
    }
    .padding(14)
    .width('100%')
    .borderRadius(10)
    .border({ radius: 10, width: 1, color: AppTheme.border() })
    .backgroundColor(AppTheme.surface())
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  loadingMessage(message: string, inList: boolean = false) {
    Column({ space: 8 }) {
      Text(this.model.text(message))
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.text())
      Text(this.model.text('请稍候…'))
        .fontSize(13)
        .fontColor(AppTheme.secondaryText())
    }
    .layoutWeight(inList ? 0 : 1)
    .padding({ top: inList ? 16 : 0, bottom: inList ? 16 : 0 })
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  errorMessage(message: string, retry: () => void, inList: boolean = false) {
    Column({ space: 10 }) {
      Text(this.model.text(message.length > 0 ? message : '数据暂时无法读取。'))
        .fontSize(14)
        .fontColor(AppTheme.secondaryText())
        .textAlign(TextAlign.Center)
      Button(this.model.text('重新加载'))
        .fontSize(13)
        .fontColor(AppTheme.onPrimary())
        .backgroundColor(AppTheme.primaryFill())
        .borderRadius(8)
        .onClick(() => {
          retry();
        })
    }
    .layoutWeight(inList ? 0 : 1)
    .padding({ top: inList ? 16 : 0, bottom: inList ? 16 : 0 })
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  shuttleSourceCard() {
    Row({ space: 9 }) {
      SymbolGlyph($r('sys.symbol.info_circle'))
        .fontSize(16)
        .fontColor([AppTheme.textOnPrimaryBlend(0.08, AppTheme.state.dark)])
      Text(this.model.text('第三方来源：北京邮电大学后勤部公开通知，由 Where To Study 服务解析整理，仅供参考，请以官方原文为准。'))
        .fontSize(12)
        .fontColor(AppTheme.textOnPrimaryBlend(0.08, AppTheme.state.dark, true))
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.arrow_up_right'))
        .fontSize(16)
        .fontColor([AppTheme.textOnPrimaryBlend(0.08, AppTheme.state.dark)])
    }
    .id('query.shuttle.source')
    .padding(12)
    .width('100%')
    .constraintSize({ minHeight: 44 })
    .borderRadius(10)
    .backgroundColor(AppTheme.primaryWithAlpha(0.08, AppTheme.state.dark))
    .alignItems(VerticalAlign.Top)
    .accessibilityText(this.model.text('查看数据来源'))
    .onClick(() => this.openURL(ShuttleBusSources.sourcePage))
  }

  @Builder
  publicEventSourceNotice() {
    Column({ space: 8 }) {
      Row({ space: 9 }) {
        SymbolGlyph($r('sys.symbol.info_circle'))
          .fontSize(16)
          .fontColor([AppTheme.textOnPrimaryBlend(0.08, AppTheme.state.dark)])
        Text(this.model.text('第三方来源：Contest DDL 主源、较新镜像及备用 API；校内通知由脚本从学校内部网站公开通知页提取整理。'))
          .fontSize(11)
          .lineHeight(16)
          .fontColor(AppTheme.textOnPrimaryBlend(0.08, AppTheme.state.dark, true))
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      Flex({ wrap: FlexWrap.Wrap,
        space: { main: LengthMetrics.vp(12), cross: LengthMetrics.vp(5) } }) {
        this.publicEventSourceLink('GitHub 主源', CalendarDailyInfoSources.deadlinePrimaryPage, 'primary')
        this.publicEventSourceLink('站点镜像', CalendarDailyInfoSources.deadlineMirror, 'mirror')
        this.publicEventSourceLink('备用 API', CalendarDailyInfoSources.deadlineBackup, 'backup')
      }
      .width('100%')
    }
    .id('query.events.sources')
    .padding(12)
    .width('100%')
    .borderRadius(10)
    .backgroundColor(AppTheme.primaryWithAlpha(0.08, AppTheme.state.dark))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  publicEventSourceLink(label: string, url: string, key: string) {
    Button() {
      Text(this.model.text(label))
        .fontSize(12)
        .fontColor(AppTheme.textOnPrimaryBlend(0.08, AppTheme.state.dark))
    }
      .type(ButtonType.Normal)
      .backgroundColor(Color.Transparent)
      .padding({ left: 0, right: 0, top: 2, bottom: 2 })
      .constraintSize({ minHeight: ControlMetrics.height, maxWidth: '100%' })
      .id('query.events.source.' + key)
      .accessibilityText(this.model.text(label))
      .onClick(() => this.openURL(url))
  }

  private routePeriodLabel(schedule: ShuttleBusSchedule): string {
    if (schedule.period.startDate !== null && schedule.period.endDate !== null) {
      return schedule.period.startDate + ' — ' + schedule.period.endDate;
    }
    if (schedule.period.startDate !== null) {
      return schedule.period.startDate + this.model.text(' 起');
    }
    return schedule.period.label;
  }

  private routeRowKey(schedules: ShuttleBusSchedule[], daily: ShuttleBusDailyView): string {
    return schedules.map((schedule: ShuttleBusSchedule): string =>
      schedule.period.key() + schedule.from + schedule.to).join('|') +
      this.departureRowKey([], daily);
  }

  private departureRowKey(rows: ShuttleBusRow[], daily: ShuttleBusDailyView): string {
    return rows.map((row: ShuttleBusRow): string =>
      row.departureTime + this.serviceLabel(row.services.get(daily.weekdayKey))).join('|') +
      daily.date + ':' + this.todayHolidayState().toString() +
      (this.session.shuttleSnapshot?.generatedAt ?? '') + AppTheme.colorKey() +
      this.model.languageSettingRawValue + this.contentFontScale.toString() + ':' +
      ShuttleQueryLayout.routeColumns(this.contentWidth, this.contentFontScale).toString() + ':' +
      ShuttleQueryLayout.departureColumns(this.contentWidth, this.contentFontScale).toString();
  }

  private isNextDeparture(row: ShuttleBusRow, schedule: ShuttleBusSchedule,
    daily: ShuttleBusDailyView): boolean {
    if (!ShuttleQueryLayout.allowsNextDeparture(this.todayHolidayState())) {
      return false;
    }
    const rows: ShuttleBusRow[] = ShuttleBusLogic.servicesForToday(schedule, daily.weekdayKey);
    return rows.indexOf(row) === ShuttleBusLogic.nextDepartureIndex(rows, daily.state);
  }

  private serviceLabel(service: ShuttleBusService | undefined): string {
    if (service === undefined) {
      return this.model.text('计划班次');
    }
    return service.vehicle + ' × ' + service.count.toString();
  }

  private deadlineLabel(value: string): string {
    return value.length >= 16 ? value.substring(0, 10) + ' ' + value.substring(11, 16) : value;
  }

  private eventMetadataLine(item: PublicDeadlineItem): string {
    const fields: string[] = [];
    if (item.categories.length > 0) {
      fields.push(item.categories.slice(0, 3).join(' · '));
    }
    if (item.level !== null) {
      fields.push(item.level);
    }
    if (item.location !== null) {
      fields.push(item.location);
    }
    if (item.sourceName !== null) {
      fields.push(item.sourceName);
    }
    return fields.join(' · ');
  }
}

@ComponentV2
struct ShuttleTimetableWeekdayRow {
  @Param title: string = '';
  @Param weekdayKey: string = '';
  @Param departures: ShuttleBusRow[] = [];
  @Param emptyTitle: string = '';
  @Param labelWidth: number = 36;
  @Param fontScale: number = 1;
  @Param rowKey: string = '';
  @Local gridWidth: number = 0;

  private columns(): number {
    return ShuttleQueryLayout.fullTimetableDepartureColumns(this.gridWidth, this.fontScale);
  }

  private tileWidth(): Length {
    return this.gridWidth > 0 ?
      ShuttleQueryLayout.fullTimetableDepartureWidth(this.gridWidth, this.fontScale) : '100%';
  }

  private serviceText(row: ShuttleBusRow): string {
    const service: ShuttleBusService | undefined = row.services.get(this.weekdayKey);
    return service === undefined ? '' : service.vehicle + ' × ' + service.count.toString();
  }

  @Builder
  departureTile(row: ShuttleBusRow, index: number) {
    Column({ space: 2 }) {
      Text(row.departureTime)
        .fontSize(12)
        .fontFeature('"tnum" 1')
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.text())
        .maxLines(1)
        .width('100%')
      Text(this.serviceText(row))
        .fontSize(11)
        .fontColor(AppTheme.secondaryText())
        .wordBreak(WordBreak.BREAK_WORD)
        .width('100%')
    }
    .width(this.tileWidth())
    .padding(6)
    .borderRadius(7)
    .backgroundColor(AppTheme.background())
    .alignItems(HorizontalAlign.Start)
    .id('query.shuttle.full-timetable.departure.' + this.rowKey + '.' + index.toString() + '.' + row.departureTime)
    .accessibilityGroup(true)
    .accessibilityText(row.departureTime + ' · ' + this.serviceText(row))
  }

  build() {
    Row({ space: 10 }) {
      Text(this.title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.secondaryText())
        .width(this.labelWidth)
      if (this.departures.length === 0) {
        Text(this.emptyTitle)
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .layoutWeight(1)
      } else {
        Column({ space: ShuttleQueryLayout.fullTimetableDepartureGapVp }) {
          ForEach(ShuttleQueryLayout.rows(this.departures, this.columns()), (departures: ShuttleBusRow[], index: number) => {
            Row({ space: ShuttleQueryLayout.fullTimetableDepartureGapVp }) {
              ForEach(departures, (row: ShuttleBusRow, column: number) => {
                this.departureTile(row, index * this.columns() + column)
              }, (row: ShuttleBusRow, column: number) => column.toString() + '.' + row.departureTime)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (departures: ShuttleBusRow[], index: number) => this.columns().toString() + '.' + index.toString() +
            ':' + departures.map((row: ShuttleBusRow): string => row.departureTime + this.serviceText(row)).join('|'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .onAreaChange((_: Area, area: Area): void => {
          const width: number = Number(area.width);
          if (Number.isFinite(width) && width > 0 && Math.abs(width - this.gridWidth) >= 0.5) {
            this.gridWidth = width;
          }
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .id('query.shuttle.full-timetable.weekday.' + this.rowKey)
  }
}
