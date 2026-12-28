// 以原生 Android SettingsPage.kt 为手机端视觉与交互基准的设置页。
import { LengthMetrics } from '@kit.ArkUI';
import { AppModel } from '../model/AppModel';
import { SampleModeIndicator } from './SampleModeIndicator';
import { AppMeta } from '../common/AppMeta';
import { ReleaseCheckStatus } from '../model/ReleaseUpdateSession';
import { ReleaseUpdate } from '../net/ReleaseUpdateClient';
import { ReleaseUpdatePresentation } from './ReleaseUpdatePresentation';
import { CourseRemovalRecord } from '../common/CourseRemoval';
import { AppTheme } from '../common/AppTheme';
import { ControlMetrics } from '../common/ControlMetrics';
import { AdaptiveLayoutPolicy, PhoneNavigationLayout } from '../common/DeviceState';
import { AppContext } from '../store/AppContext';
import { SemesterLogic, SemesterSuggestion } from '../common/SemesterLogic';
import { SettingsSession } from './SettingsSession';
import { QMPlusSession } from './QMPlusSession';
import { ColorThemeSettingsCard } from './ColorThemeSettingsCard';
import { DisclosureClip } from './SharedComponents';
import { TodayCourseWidgetData, WidgetCoursePreferences } from '../widget/TodayCourseWidgetData';
import { AppLanguage, AppLanguageInfo } from '../common/AppLocalization';
import { DailyCourseNotificationSettings, PreClassNotificationSettings } from '../notify/DailyCoursePlanning';
import { PublicDeadlineItem, PublicDeadlineKindInfo,
  PublicDeadlineSource } from '../net/CalendarDailyInfoClient';

@Builder
function disabledSettingsButton(configuration: ButtonConfiguration) {
  Text(configuration.label)
    .fontSize(15)
    .fontWeight(FontWeight.Bold)
    .fontColor(AppTheme.disabledText())
    .textAlign(TextAlign.Center)
    .width('100%')
    .constraintSize({ minHeight: ControlMetrics.height })
    .padding({ left: 12, right: 12, top: 5, bottom: 5 })
    .borderRadius(6)
    .backgroundColor(AppTheme.surfaceVariant())
}

// 禁用时由内容独自绘制底色和内边距，外层按钮不再添加边框或第二层留白。
// 原生 Button 的 disabled alpha 会再乘 opacity；仅禁用时改用内容定制，
// 保留 enabled(false) 的交互/无障碍语义，同时由主题完整控制文字与底色。
class DisabledSettingsButtonContent implements ContentModifier<ButtonConfiguration> {
  applyContent(): WrappedBuilder<[ButtonConfiguration]> {
    return wrapBuilder(disabledSettingsButton);
  }
}

class SettingsLanguageAnchor {
  readonly revision: number;
  readonly globalY: number;
  readonly scrollOffsetY: number;

  constructor(revision: number, globalY: number, scrollOffsetY: number) {
    this.revision = revision;
    this.globalY = globalY;
    this.scrollOffsetY = scrollOffsetY;
  }
}

@ComponentV2
export struct SettingsView {
  @Consumer('appModel') model: AppModel = new AppModel();
  @Param session: SettingsSession = new SettingsSession();
  @Param qmPlusSession: QMPlusSession = new QMPlusSession();
  @Param favoriteManagerOnly: boolean = false;
  @Param phoneContentBottomInset: number = -1;
  @Event onFavoriteManagerVisibilityChanged: (visible: boolean) => void = () => {
  };
  @Local contentWidth: number = 350;
  @Local requestedFavoriteCount: number = 20;
  @Local qmplusFeatureSwitchValue: boolean = false;
  @Local qmplusFeatureSaving: boolean = false;
  @Local releasePreferenceSaveFailed: boolean = false;
  private statusDismissRevision: number = 0;
  private readonly settingsScroller: Scroller = new Scroller();
  private languageCardGlobalY: number = Number.NaN;
  private languageAnchorRevision: number = 0;
  private pendingLanguageAnchor: SettingsLanguageAnchor | null = null;
  private languageAnchorCleanupTimer: number = -1;

  private static readonly projectURL: string =
    'https://github.com/Nemoyuzx/where_to_study';

  aboutToAppear(): void {
    this.session.updateQMplusDisclosure(this.model.qmplusEnabled);
    this.qmplusFeatureSwitchValue = this.model.qmplusEnabled;
    if (!this.favoriteManagerOnly) {
      this.session.syncCustomDeadlineURL(this.model.customDeadlinesURL);
      this.applyPendingLanguageRequest();
      if (!this.model.isSampleMode()) {
        void this.session.restoreQMPlusSaveSelection();
        void this.qmPlusSession.restoreSavedLoginStatus();
      }
    }
  }

  @Monitor('session.requestedLanguageRawValue')
  onLanguagePickerSelection(monitor: IMonitor): void {
    if (!this.favoriteManagerOnly) { this.applyPendingLanguageRequest(); }
  }

  @Monitor('model.runtimeMode')
  onQMPlusRuntimeScopeChanged(): void {
    if (this.model.isSampleMode()) {
      this.session.qmPlusAccountDraft = '';
      this.session.qmPlusPasswordDraft = '';
    } else if (!this.favoriteManagerOnly) {
      void this.qmPlusSession.restoreSavedLoginStatus();
    }
  }

  @Monitor('model.qmplusEnabled')
  onQMplusFeatureChanged(monitor: IMonitor): void {
    this.qmplusFeatureSwitchValue = this.model.qmplusEnabled;
    this.session.updateQMplusDisclosure(this.model.qmplusEnabled);
  }

  private applyPendingLanguageRequest(): void {
    const requested: AppLanguage | null = this.session.takeLanguageRequest();
    if (requested !== null) { this.selectLanguageAtCurrentPosition(requested); }
  }

  aboutToDisappear(): void {
    this.languageAnchorRevision++;
    this.pendingLanguageAnchor = null;
    if (this.languageAnchorCleanupTimer >= 0) {
      clearTimeout(this.languageAnchorCleanupTimer);
      this.languageAnchorCleanupTimer = -1;
    }
  }

  build() {
    if (this.favoriteManagerOnly) {
      this.favoriteManagerView()
    } else {
      this.settingsContent()
    }
  }

  private isCompact(): boolean {
    return !AdaptiveLayoutPolicy.useTwoColumn(this.contentWidth);
  }

  private setPrivacyPolicyVisible(visible: boolean): void {
    if (visible) { this.getUIContext().getFocusController().clearFocus(); }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.session.showingPrivacyPolicy = visible;
    });
  }

  private setFavoriteManagerVisible(visible: boolean): void {
    if (visible) { this.getUIContext().getFocusController().clearFocus(); }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.onFavoriteManagerVisibilityChanged(visible);
    });
  }

  private selectLanguageAtCurrentPosition(target: AppLanguage): void {
    if (target === this.model.languageSetting() &&
      AppLanguageInfo.systemLanguage() === this.model.systemLanguageID) { return; }
    const revision: number = ++this.languageAnchorRevision;
    this.pendingLanguageAnchor = null;
    if (this.languageAnchorCleanupTimer >= 0) {
      clearTimeout(this.languageAnchorCleanupTimer);
      this.languageAnchorCleanupTimer = -1;
    }
    try {
      const offset: number = this.settingsScroller.currentOffset().yOffset;
      if (Number.isFinite(offset) && Number.isFinite(this.languageCardGlobalY)) {
        this.pendingLanguageAnchor = new SettingsLanguageAnchor(revision, this.languageCardGlobalY, offset);
        this.languageAnchorCleanupTimer = setTimeout(() => {
          this.languageAnchorCleanupTimer = -1;
          if (revision === this.languageAnchorRevision) { this.pendingLanguageAnchor = null; }
        }, 900);
      }
    } catch (e) {
      // Scroll 尚未绑定时继续切换语言，但不执行猜测性的位移补偿。
    }
    void this.model.setLanguageSetting(target);
  }

  private preserveLanguageAnchorAfterLayout(area: Area): void {
    const globalY: number = Number(area.globalPosition.y);
    this.languageCardGlobalY = globalY;
    const pending: SettingsLanguageAnchor | null = this.pendingLanguageAnchor;
    if (pending === null || pending.revision !== this.languageAnchorRevision || !Number.isFinite(globalY)) {
      return;
    }
    const delta: number = globalY - pending.globalY;
    if (Math.abs(delta) < 0.5) { return; }
    // One-shot：先撤销 owner，再 scrollTo，避免自己的滚动触发下一次 onAreaChange 循环。
    this.pendingLanguageAnchor = null;
    if (this.languageAnchorCleanupTimer >= 0) {
      clearTimeout(this.languageAnchorCleanupTimer);
      this.languageAnchorCleanupTimer = -1;
    }
    try {
      const current: number = this.settingsScroller.currentOffset().yOffset;
      const offset: number = Number.isFinite(current) ? current : pending.scrollOffsetY;
      this.settingsScroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, offset + delta), animation: false });
    } catch (e) {
      // 已离开设置或组件卸载，旧语言回调不允许重设新页面的滚动。
    }
  }

  private appendFavoritePage(endingIndex: number): void {
    const total: number = this.model.favoriteDeadlines.length;
    if (this.requestedFavoriteCount >= total || endingIndex < this.requestedFavoriteCount - 5) {
      return;
    }
    this.requestedFavoriteCount = Math.min(total, this.requestedFavoriteCount + 20);
  }

  private dismissStatusMessageAfter(message: string, delay: number = 1800): void {
    this.statusDismissRevision++;
    const revision: number = this.statusDismissRevision;
    setTimeout(() => {
      if (revision === this.statusDismissRevision && this.model.statusMessage === message) {
        this.model.statusMessage = '';
      }
    }, delay);
  }

  private openProjectPage(): void {
    try {
      AppContext.get().openLink(SettingsView.projectURL);
    } catch (e) {
      // 系统无法打开链接时保持在当前页。
    }
  }

  private openAppFilingPage(): void {
    try {
      AppContext.get().openLink(AppMeta.appFilingURL);
    } catch (e) {
      // 系统无法打开链接时保持在当前页。
    }
  }

  @Builder
  settingsContent() {
    Scroll(this.settingsScroller) {
      Column({ space: 10 }) {
        this.settingsTitle()
        this.referenceNotice()
        if (AdaptiveLayoutPolicy.useTwoColumn(this.contentWidth)) {
          Row({ space: 16 }) {
            Column({ space: 10 }) {
              this.accountSurface()
              this.qmPlusConnectionSurface()
              this.removedCoursesSurface()
              this.semesterSurface()
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Column({ space: 10 }) {
              this.notificationSurface()
              this.dailyInfoSurface()
              this.networkSurface()
              this.widgetSurface()
              ColorThemeSettingsCard({ seedOnlyScene: this.session.seedOnlyScene })
              this.languageSurface()
              this.aboutSurface()
              this.localDataSurface()
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .alignItems(VerticalAlign.Top)
          .width('100%')
        } else {
          Column({ space: 10 }) {
            this.accountSurface()
            this.qmPlusConnectionSurface()
            this.removedCoursesSurface()
            this.semesterSurface()
            this.notificationSurface()
            this.dailyInfoSurface()
            this.networkSurface()
            this.widgetSurface()
            ColorThemeSettingsCard({ seedOnlyScene: this.session.seedOnlyScene })
            this.languageSurface()
            this.aboutSurface()
            this.localDataSurface()
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding({
        left: 20,
        right: 20,
        top: this.isCompact() ? 10 : 14,
        bottom: Math.max(28, this.phoneContentBottomInset >= 0 ? this.phoneContentBottomInset :
          this.isCompact() ? PhoneNavigationLayout.minimumContentBottomInsetVp : 0)
      })
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onAreaChange((oldArea: Area, newArea: Area) => {
        this.contentWidth = Number(newArea.width) - 40;
      })
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .backgroundColor(AppTheme.background())
    .align(Alignment.Top)
    .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut }))
    .id('settings_scroll')
  }

  @Builder
  settingsTitle() {
    Row({ space: 8 }) {
      if (this.model.isSampleMode()) { SampleModeIndicator() }
      Column({ space: 3 }) {
        Text('Where To Study')
          .fontSize(this.isCompact() ? 11 : 12)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.secondaryText())
        Text(this.model.text('设置'))
          .fontSize(this.isCompact() ? 28 : 34)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder
  referenceNotice() {
    Column({ space: 4 }) {
      Text(this.model.text('显示数据仅供参考，请以实际情况为准。'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.text())
    }
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  reviewDemoSurface() {
    Column({ space: 6 }) {
      if (this.model.isSampleMode()) {
        Text(this.model.text('内置示例模式已开启，不会连接教务服务或读写真实用户数据。'))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.primary())
          .lineHeight(18)
          .width('100%')
        if (this.model.canExitSampleMode()) {
          this.linkButton('返回真实数据', (): void => {
            this.model.exitReviewDemo();
          })
        }
      } else {
        Text(this.model.text('无需教务账号即可浏览内置虚构课表、空教室和教学日历。'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
          .lineHeight(18)
          .width('100%')
        this.linkButton('浏览内置示例数据', (): void => {
          this.model.enterReviewDemo();
        }, this.model.canEnterReviewDemo())
      }
    }
    .width('100%')
    .margin({ bottom: 6 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  sectionTitle(title: string, bottomGap: number = 7) {
    Text(this.model.text(title))
      .fontSize(17)
      .fontWeight(FontWeight.Bold)
      .fontColor(AppTheme.text())
      .width('100%')
      .padding({ bottom: bottomGap })
  }

  @Builder
  segmentedOptions(labels: string[], selectedIndex: () => number,
    onSelect: (index: number) => void, idPrefix: string, compactText: boolean = false) {
    Flex({ alignItems: ItemAlign.Stretch }) {
      ForEach(labels, (label: string, index: number) => {
        // V2 ForEach 的稳定 key 会复用子树；校区标签直接读取响应式语言状态。
        Text(idPrefix === 'settings.campus' ? this.model.text(index === 0 ? '西土城' : '沙河') : label)
          .id(idPrefix + '.' + index.toString())
          .fontSize(compactText ? 11 : 13.5)
          .fontWeight(selectedIndex() === index ? FontWeight.Bold : FontWeight.Regular)
          .fontColor(AppTheme.text())
          .textAlign(TextAlign.Center)
          .align(Alignment.Center)
          .flexBasis(0)
          .flexGrow(1)
          .constraintSize({ minHeight: ControlMetrics.height })
          .padding({ left: 2, right: 2, top: 5, bottom: 5 })
          .backgroundColor(selectedIndex() === index ?
            AppTheme.segmentedSelection() : Color.Transparent)
          .borderRadius(6)
          .animation({ duration: 160, curve: Curve.EaseOut })
          .onClick(() => {
            this.getUIContext().animateTo({ duration: 160, curve: Curve.EaseOut }, (): void => {
              onSelect(index);
            });
          })
      // 通过读取当前状态的回调更新选中样式，避免 Builder 的按值参数停留在首次构建。
      }, (label: string, index: number) => idPrefix + '.' + index.toString())
    }
    .width('100%')
    .padding(3)
    .borderRadius(9)
    .backgroundColor(AppTheme.surfaceVariant())
  }

  @Builder
  languageSurface() {
    Column() {
      this.sectionTitle('语言')
      Button() {
        Row({ space: 8 }) {
          Column() {
            Text(AppLanguageInfo.label(this.model.languageSetting(), this.model.resolvedLanguage()))
              .id('settings.language.current')
              .fontSize(14)
              .fontColor(AppTheme.text())
              .textDirection(TextDirection.AUTO)
              .width('100%')
          }
          .id('settings.language.current.target.' + this.model.languageSetting())
          .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(14)
            .fontColor([AppTheme.secondaryText()])
        }
        .width('100%')
      }
      .type(ButtonType.Normal)
      .width('100%')
      .constraintSize({ minHeight: 38 })
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(9)
      .backgroundColor(AppTheme.surfaceVariant())
      .id('settings.language.open')
      .accessibilityText(this.model.text('选择语言') + '：' +
        AppLanguageInfo.label(this.model.languageSetting(), this.model.resolvedLanguage()))
      .onClick(() => {
        this.getUIContext().getFocusController().clearFocus();
        this.session.showingLanguagePicker = true;
      })
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .id('settings_language_surface')
    .alignSelf(ItemAlign.Stretch)
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.preserveLanguageAnchorAfterLayout(newArea);
    })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  removedCoursesSurface() {
    Column({ space: 6 }) {
      this.sectionTitle('已删除课程', 0)
      Text(this.model.text('恢复后将重新计入个人课表、空闲节次、卡片和课程提醒。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
      if (this.model.removedCoursesForAccount().length === 0) {
        Text(this.model.text('暂无已删除课程'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
      } else {
        ForEach(this.model.removedCoursesForAccount(), (record: CourseRemovalRecord) => {
          Row({ space: 8 }) {
            Column({ space: 3 }) {
              Text(record.name).fontSize(14).fontColor(AppTheme.text())
              if (record.teacher.length > 0) {
                Text(record.teacher).fontSize(12).fontColor(AppTheme.secondaryText())
              }
              Text(record.termID + ' · ' + (record.date.length === 0 ?
                this.model.text('整门课程') : record.date + ' · ' +
                (record.startSlot + 1).toString() + '-' + (record.endSlot + 1).toString()))
                .fontSize(12).fontColor(AppTheme.secondaryText())
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Button(this.model.text('恢复'))
              .type(ButtonType.Normal)
              .fontColor(AppTheme.primary())
              .backgroundColor(Color.Transparent)
              .enabled(!this.model.isSampleMode() && !this.model.isUpdatingCourseRemovals)
              .onClick(() => {
                this.model.restoreCourse(record).catch((): void => {});
              })
          }
          .width('100%')
        }, (record: CourseRemovalRecord): string => record.id)
      }
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  qmPlusConnectionSurface() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Baseline }) {
          Text('QMplus')
            .fontSize(17).fontWeight(FontWeight.Bold).fontColor(AppTheme.text())
          Text(this.model.text('仅适用国院'))
            .fontSize(12).fontColor(AppTheme.secondaryText()).margin({ left: 8 })
        }.layoutWeight(1)
        Button() { SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(16).fontColor([AppTheme.secondaryText()])
          .rotate({ angle: this.session.qmplusDetailsExpanded ? 180 : 0 }) }
          .type(ButtonType.Normal).height(ControlMetrics.height).width(ControlMetrics.height).padding(4)
          .backgroundColor(Color.Transparent)
          .id('settings.qmplus.details-toggle')
          .accessibilityText(this.model.text(this.session.qmplusDetailsExpanded ? '已展开' : '已折叠'))
          .onClick(() => {
            if (this.session.qmplusDetailsExpanded) {
              this.getUIContext().getFocusController().clearFocus();
            }
            this.session.qmplusDetailsExpanded = !this.session.qmplusDetailsExpanded;
          })
      }
      .width('100%')
      Row({ space: 10 }) {
        Text(this.model.text('启用 QMplus')).fontSize(15).fontColor(AppTheme.text()).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.qmplusFeatureSwitchValue })
          .selectedColor(AppTheme.primaryFill())
          .enabled(!this.model.isSampleMode() && !this.qmplusFeatureSaving)
          .id('settings.qmplus.enabled')
          .onChange((enabled: boolean): void => {
            if (this.qmplusFeatureSaving || enabled === this.model.qmplusEnabled) { return; }
            this.qmplusFeatureSwitchValue = enabled;
            this.session.updateQMplusDisclosure(enabled);
            this.qmplusFeatureSaving = true;
            if (!enabled) { this.qmPlusSession.setFeatureEnabled(false); }
            void this.model.setQMplusEnabled(enabled).then((): void => {
              this.qmplusFeatureSwitchValue = this.model.qmplusEnabled;
              this.session.updateQMplusDisclosure(this.model.qmplusEnabled);
              this.qmplusFeatureSaving = false;
            });
          })
      }
      .width('100%')
      DisclosureClip({ expanded: this.session.qmplusDetailsExpanded }) {
        Column({ space: 10 }) {
          Column({ space: 5 }) {
            Text(this.model.text('登录与同步在后台完成，只在需要验证码或 MFA 时自动显示官方窗口。无法识别的页面会暂停，您可手动继续。'))
              .fontSize(12)
              .fontColor(AppTheme.secondaryText())
              .width('100%')
            if (this.model.isSampleMode()) {
              Text(this.model.text('示例模式不展示或连接真实 QMplus 数据。'))
                .fontSize(12)
                .fontColor(AppTheme.secondaryText())
                .width('100%')
            }
            if (!this.model.isSampleMode() && this.qmPlusSession.snapshot !== null) {
              Text(this.model.text('上次同步：') + (this.qmPlusSession.snapshot?.fetchedAt ?? ''))
                .fontSize(12)
                .fontColor(AppTheme.secondaryText())
                .width('100%')
            }
            if (!this.model.isSampleMode() && this.qmPlusSession.showingStalePartial) {
              Text(this.model.text('本次仅部分同步成功，继续显示上次完整资料；时间仍以上次同步为准，仅供对照。'))
                .fontSize(12)
                .fontColor(AppTheme.secondaryText())
                .width('100%')
            }
            if (!this.model.isSampleMode() && this.qmPlusSession.error.length > 0) {
              Text(this.model.text(this.qmPlusSession.error) + (this.qmPlusSession.errorCode.length > 0 &&
                this.qmPlusSession.errorCode !== 'QM_LOGIN_REQUIRED' ? ' (' + this.qmPlusSession.errorCode + ')' : ''))
                .fontSize(12)
                .fontColor(AppTheme.danger())
                .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          Button(this.model.text(this.qmPlusSession.manualContinuationRequired ? '手动继续' :
            this.qmPlusSession.snapshot === null ? '连接 QMplus' : '重新同步 QMplus'))
            .type(ButtonType.Normal)
            .constraintSize({ minHeight: ControlMetrics.height })
            .labelStyle({ maxLines: 3 })
            .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            .width('100%')
            .borderRadius(6)
            .backgroundColor(AppTheme.surfaceVariant())
            .fontColor(AppTheme.primary())
            .id('settings.qmplus.connect')
            .enabled(!this.model.isSampleMode() && this.model.qmplusEnabled)
            .onClick(() => {
              this.getUIContext().getFocusController().clearFocus();
              this.qmPlusSession.openLogin();
            })
          if (!this.model.isSampleMode()) {
            Column({ space: 5 }) {
              Row({ space: 8 }) {
                Text(this.model.text('允许官方登录页自动填写'))
                  .fontSize(13)
                  .fontColor(AppTheme.text())
                  .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.qmPlusSession.savedLoginAvailable ?
                  this.qmPlusSession.autoFillEnabled : this.session.qmPlusSaveLoginSelected })
                  .selectedColor(AppTheme.primaryFill())
                  .width(48)
                  .enabled(!this.qmPlusSession.loginSettingsBusy)
                  .id('settings.qmplus.autofill')
                  .onChange((enabled: boolean): void => {
                    const selected: boolean = this.qmPlusSession.savedLoginAvailable ?
                      this.qmPlusSession.autoFillEnabled : this.session.qmPlusSaveLoginSelected;
                    if (enabled === selected) { return; }
                    void this.session.updateQMPlusSaveSelection(enabled).then((saved: boolean): void => {
                      if (!saved) { this.qmPlusSession.loginSettingsError = '无法保存本地偏好。'; }
                    });
                    if (this.qmPlusSession.savedLoginAvailable) { void this.qmPlusSession.setAutoFillEnabled(enabled); }
                  })
              }
              .width('100%')
              Text(this.model.text(this.qmPlusSession.savedLoginAvailable ?
                '已在本机安全保存 QMplus 登录资料。' : '尚未保存 QMplus 登录资料。'))
                .fontSize(12)
                .fontColor(AppTheme.secondaryText())
                .width('100%')
              if (this.qmPlusSession.savedLoginAvailable) {
                Text(this.model.text('已保存的密码不会回显。仅更新登录资料时需要重新填写。'))
                  .fontSize(12)
                  .fontColor(AppTheme.secondaryText())
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            if (this.qmPlusSession.savedLoginAvailable ? this.qmPlusSession.autoFillEnabled : this.session.qmPlusSaveLoginSelected) {
              Column({ space: 8 }) {
                this.labeledField('QMplus Microsoft 登录邮箱', this.session.qmPlusAccountDraft, InputType.Normal,
                  (value: string): void => { this.session.qmPlusAccountDraft = value; },
                  !this.qmPlusSession.loginSettingsBusy, 'settings.qmplus.account')
                this.labeledField('QMplus 密码（仅在本机安全保存）', this.session.qmPlusPasswordDraft, InputType.Password,
                  (value: string): void => { this.session.qmPlusPasswordDraft = value; },
                  !this.qmPlusSession.loginSettingsBusy, 'settings.qmplus.password')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              Button(this.model.text('安全保存 QMplus 登录资料'))
                .type(ButtonType.Normal)
                .constraintSize({ minHeight: ControlMetrics.height })
                .labelStyle({ maxLines: 3 })
                .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                .width('100%')
                .borderRadius(6)
                .backgroundColor(AppTheme.surfaceVariant())
                .fontColor(AppTheme.primary())
                .enabled(!this.qmPlusSession.loginSettingsBusy &&
                  this.session.qmPlusAccountDraft.trim().length > 0 && this.session.qmPlusPasswordDraft.length > 0)
                .id('settings.qmplus.save-login')
                .onClick(() => {
                  const account: string = this.session.qmPlusAccountDraft;
                  const password: string = this.session.qmPlusPasswordDraft;
                  const autoFillSelected: boolean = this.qmPlusSession.savedLoginAvailable ?
                    this.qmPlusSession.autoFillEnabled : this.session.qmPlusSaveLoginSelected;
                  this.session.qmPlusPasswordDraft = '';
                  void this.qmPlusSession.saveSavedLogin(account, password).then(async (saved: boolean): Promise<void> => {
                    if (saved && autoFillSelected) { await this.qmPlusSession.setAutoFillEnabled(true); }
                  });
                })
            }
            Column({ space: 5 }) {
              Text(this.model.text('关闭“启用 QMplus”只暂停连接和同步，保留登录资料、会话及课程缓存。关闭自动填写、删除登录资料或退出并清除数据，请使用对应操作。'))
                .fontSize(11)
                .fontColor(AppTheme.secondaryText())
                .width('100%')
              Text(this.model.text('已保存的账号和密码用于自动完成官方登录；只有验证码或 MFA 需要您操作。未知页面会暂停，可手动继续。'))
                .fontSize(12)
                .fontColor(AppTheme.secondaryText())
                .width('100%')
              if (this.qmPlusSession.loginSettingsError.length > 0) {
                Text(this.model.text(this.qmPlusSession.loginSettingsError))
                  .fontSize(12)
                  .fontColor(AppTheme.danger())
                  .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            Button(this.model.text('删除已保存的 QMplus 登录资料'))
              .type(ButtonType.Normal)
              .constraintSize({ minHeight: ControlMetrics.height })
              .labelStyle({ maxLines: 3 })
              .padding({ left: 12, right: 12, top: 5, bottom: 5 })
              .width('100%')
              .borderRadius(6)
              .backgroundColor(AppTheme.surfaceVariant())
              .fontColor(AppTheme.danger())
              .enabled(this.qmPlusSession.savedLoginAvailable && !this.qmPlusSession.loginSettingsBusy)
              .id('settings.qmplus.delete-login')
              .onClick(() => { void this.qmPlusSession.deleteSavedLogin(); })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .enabled(this.session.qmplusDetailsExpanded)
      }
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  accountSurface() {
    Column({ space: 10 }) {
      Column({ space: 0 }) {
        this.sectionTitle('个人账户')
        this.field('教务账号', this.model.account, InputType.Normal, (value: string): void => {
          this.model.editAccount(value);
        }, true, 'settings_account_input')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      Column({ space: 5 }) {
        this.field('教务密码', this.model.password, InputType.Password, (value: string): void => {
          this.model.editPassword(value);
        }, true, 'settings_password_input')
        if (this.model.canPreserveSavedPassword()) {
          Text(this.model.text('密码已安全保存，留空保持不变'))
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
            .padding({ left: 2, right: 2 })
        }
        Text(this.model.text('用于移动教务登录和查询课表、成绩及考试安排；可能与统一身份认证密码不同。部分账号的初始密码可能是八位出生日期（YYYYMMDD），请以本人实际设置为准。'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
          .padding({ left: 2, right: 2 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      Column({ space: 5 }) {
        this.field('教学云平台密码', this.model.cloudPassword, InputType.Password, (value: string): void => {
          this.model.editCloudPassword(value);
        }, true, 'settings_cloud_password_input')
        Text(this.model.text(this.model.hasSavedCloudPassword && this.model.canPreserveSavedPassword() &&
          !this.model.useAcademicPasswordForCloud ? '独立密码已安全保存，留空保持不变' :
          '未设置独立密码时使用教务密码'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
        Text(this.model.text('用于课程作业 DDL 查询，通常是统一身份认证密码；未单独设置时使用教务密码。已保存的独立密码留空不变；修改后请保存设置。'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
        Button() {
          Flex({ alignItems: ItemAlign.Center, justifyContent: FlexAlign.Center,
            space: { main: LengthMetrics.vp(6) } }) {
            SymbolGlyph($r('sys.symbol.arrow_left_arrow_right'))
              .fontSize(15)
              .fontColor([AppTheme.primary()])
              .flexShrink(0)
            Text(this.model.text('改用教务密码'))
              .fontSize(13)
              .fontColor(AppTheme.primary())
              .flexShrink(1)
          }
          .width('auto')
        }
          .type(ButtonType.Normal)
          .constraintSize({ minHeight: ControlMetrics.height })
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(8)
          .backgroundColor(AppTheme.surfaceVariant())
          .accessibilityText(this.model.text('改用教务密码'))
          .id('settings.cloud.use-academic-password')
          .enabled(!this.model.isSampleMode())
          .onClick(() => {
            this.model.selectAcademicPasswordForCloud();
          })
        if (this.model.useAcademicPasswordForCloud) {
          Text(this.model.text('保存后将清除独立密码并使用教务密码'))
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      Column({ space: 5 }) {
        Text(this.model.text('默认校区'))
          .fontSize(13)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
        this.segmentedOptions(
          [this.model.text('西土城'), this.model.text('沙河')],
          () => this.model.campusID === '04' ? 1 : 0,
          (index: number): void => {
            this.model.campusID = index === 1 ? '04' : '01';
          }, 'settings.campus')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      Column({ space: 7 }) {
        Button(this.model.text(this.model.isSavingAccountSettings ? '正在保存…' : '保存设置'))
          .type(ButtonType.Normal)
          .stateEffect(true)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.onPrimary())
          .borderRadius(6)
          .backgroundColor(AppTheme.primaryFill())
          .width('100%')
          .constraintSize({ minHeight: ControlMetrics.height })
          .labelStyle({ maxLines: 3 })
          .padding(this.model.isSampleMode() || this.model.isSavingAccountSettings ? 0 : { left: 12, right: 12, top: 5, bottom: 5 })
          .enabled(!this.model.isSampleMode() && !this.model.isSavingAccountSettings)
          .contentModifier(this.model.isSampleMode() || this.model.isSavingAccountSettings ?
            new DisabledSettingsButtonContent() : undefined)
          .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.98 })
          .onClick(() => {
            const work: Promise<boolean> = this.model.saveSettings();
            work.then((saved: boolean) => {
              if (saved) {
                this.dismissStatusMessageAfter(this.model.statusMessage);
              }
            }).catch(() => {
              // 错误说明已由 AppModel 写入状态消息。
            });
          })
        Button(this.model.isRefreshingSchedule ? this.model.text('正在获取…') :
          this.model.text('获取/刷新个人课表'))
          .type(ButtonType.Normal)
          .stateEffect(true)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.primary())
          .borderRadius(6)
          .backgroundColor(AppTheme.selectionSurface())
          .width('100%')
          .constraintSize({ minHeight: ControlMetrics.height })
          .labelStyle({ maxLines: 3 })
          .padding(this.model.isRefreshingSchedule || this.model.isSampleMode() || this.model.isSavingAccountSettings ? 0 : { left: 12, right: 12, top: 5, bottom: 5 })
          .enabled(!this.model.isRefreshingSchedule && !this.model.isSampleMode() && !this.model.isSavingAccountSettings)
          .contentModifier(this.model.isRefreshingSchedule || this.model.isSampleMode() || this.model.isSavingAccountSettings ?
            new DisabledSettingsButtonContent() : undefined)
          .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.98 })
          .onClick(() => {
            const work: Promise<void> = (async (): Promise<void> => {
              const saved: boolean = await this.model.saveSettings();
              if (saved) {
                await this.model.refreshSchedule();
              }
            })();
            work.catch(() => {
              // 错误说明已由 AppModel 写入状态消息。
            });
          })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      Column({ space: 5 }) {
        Text(this.model.text('账号和密码仅保存于本机，并由 HarmonyOS ASSET 安全存储保护。'))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
        Button(this.model.text('阅读隐私政策'))
          .type(ButtonType.Normal)
          .stateEffect(true)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.primary())
          .borderRadius(6)
          .backgroundColor(AppTheme.selectionSurface())
          .width('100%')
          .constraintSize({ minHeight: ControlMetrics.height })
          .labelStyle({ maxLines: 3 })
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .id('settings_account_privacy_policy')
          .accessibilityText(this.model.text('阅读隐私政策'))
          .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.98 })
          .onClick(() => {
            this.setPrivacyPolicyVisible(true);
          })

        if (this.model.statusMessage.length > 0) {
          Text(this.model.text(this.model.statusMessage))
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
            .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: Curve.EaseOut }))
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  labeledField(label: string, value: string, inputType: InputType,
    onChangeValue: (value: string) => void, enabled: boolean, accessibilityID: string) {
    Column({ space: 4 }) {
      Text(this.model.text(label))
        .fontSize(13)
        .fontColor(AppTheme.text())
        .width('100%')
        .accessibilityLevel('no')
      this.field(label, value, inputType, onChangeValue, enabled, accessibilityID, false, true)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  field(placeholder: string, value: string, inputType: InputType,
    onChangeValue: (value: string) => void, enabled: boolean = true,
    accessibilityID: string = '', allowsSampleDraft: boolean = false, showsLabel: boolean = false) {
    TextInput({ placeholder: showsLabel ? '' : this.model.text(placeholder), text: value })
      .id(accessibilityID)
      .accessibilityText(this.model.text(placeholder))
      .type(inputType)
      .fontSize(ControlMetrics.inputFontSize)
      .placeholderFont({ size: ControlMetrics.inputFontSize })
      .fontColor(AppTheme.text())
      .placeholderColor(AppTheme.secondaryText())
      .backgroundColor(AppTheme.inputSurface())
      .borderRadius(6)
      .border({ width: 1, radius: 6, color: AppTheme.border() })
      .padding({ left: 13, right: 13, top: 0, bottom: 0 })
      .align(Alignment.Center)
      .width('100%')
      .height(ControlMetrics.height)
      .showPasswordIcon(false)
      .enabled(enabled && (!this.model.isSampleMode() || allowsSampleDraft))
      .opacity(!enabled || (this.model.isSampleMode() && !allowsSampleDraft) ? 0.62 : 1)
      .focusable(true)
      .focusOnTouch(true)
      .enableKeyboardOnFocus(!(this.session.seedOnlyScene && accessibilityID === 'settings_custom_deadline_url'))
      .onChange((text: string) => {
        onChangeValue(text);
      })
  }

  // 学期设置独立卡片（对齐 Android SettingsPage.semesterSurface）：
  // 自动检测开关 + 手动学期字段（自动检测开启时禁用）+ 说明 + 保存学期设置。
  @Builder
  semesterSurface() {
    Column() {
      this.sectionTitle('学期设置')
      Row({ space: 8 }) {
        Text(this.model.text('自动检测当前学期'))
          .fontSize(15)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.model.automaticTermDetection })
          .selectedColor(AppTheme.primaryFill())
          .width(48)
          .height(28)
          .enabled(!this.model.isSampleMode())
          .onChange((value: boolean) => {
            this.model.automaticTermDetection = value;
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .alignItems(VerticalAlign.Center)

      Blank().height(6)
      this.field('学期编号', this.model.termID, InputType.Normal, (value: string): void => {
        this.model.termID = value;
      }, !this.model.automaticTermDetection)
      Blank().height(6)
      this.field('第一周周一（YYYY-MM-DD）', this.model.termStartDate, InputType.Normal,
        (value: string): void => {
          this.model.termStartDate = value;
        }, !this.model.automaticTermDetection)

      Text(this.model.text(this.model.automaticTermDetection ?
        '启动或获取/刷新课表后，会自动应用教务返回的学期与开学日期。' :
        '关闭自动检测后，将使用手动填写的学期信息。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .lineHeight(17)
        .width('100%')
        .padding({ left: 2, right: 2, top: 5 })

      Blank().height(8)
      Button(this.model.text('保存学期设置'))
        .type(ButtonType.Normal)
        .stateEffect(true)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.primary())
        .borderRadius(6)
        .backgroundColor(AppTheme.selectionSurface())
        .width('100%')
        .constraintSize({ minHeight: ControlMetrics.height })
        .labelStyle({ maxLines: 3 })
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.98 })
        .onClick(() => {
          const work: Promise<boolean> = this.model.saveSemesterSettings();
          work.then((saved: boolean) => {
            if (saved) {
              this.dismissStatusMessageAfter(this.model.statusMessage);
            }
          }).catch(() => {
            // 错误说明已由 AppModel 写入状态消息。
          });
        })
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  // 桌面小组件设置卡片（对齐 Android widgetSurface）：
  // 显示课程地点/任课教师开关 + 课程数量 + 样式预览。
  @Builder
  widgetSurface() {
    Column() {
      this.sectionTitle('桌面小组件')

      Row({ space: 8 }) {
        Text(this.model.text('显示课程地点'))
          .fontSize(15)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.model.widgetShowsLocation })
          .selectedColor(AppTheme.primaryFill())
          .width(48)
          .height(28)
          .enabled(!this.model.isSampleMode())
          .onChange((value: boolean) => {
            this.model.setWidgetShowsLocation(value);
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Text(this.model.text('显示任课教师'))
          .fontSize(15)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.model.widgetShowsTeacher })
          .selectedColor(AppTheme.primaryFill())
          .width(48)
          .height(28)
          .enabled(!this.model.isSampleMode())
          .onChange((value: boolean) => {
            this.model.setWidgetShowsTeacher(value);
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .alignItems(VerticalAlign.Center)

      Text(this.model.text('显示课程数量'))
        .fontSize(13)
        .fontColor(AppTheme.secondaryText())
        .width('100%')
        .padding({ top: 6, bottom: 4 })
      this.segmentedOptions(['1', '2', '3', '4', '5', '6'],
        () => this.model.widgetCourseLimit - 1, (index: number): void => {
          this.model.setWidgetCourseLimit(index + 1);
        }, 'settings.widget-limit', true)

      Divider()
        .strokeWidth(1)
        .color(AppTheme.border())
        .margin({ top: 8, bottom: 8 })

      Text(this.model.text('样式预览 · 示例内容'))
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.text())
        .width('100%')
      this.segmentedOptions(
        ['2×2', '2×4', '4×4'],
        () => this.session.previewDimension - 2,
        (index: number): void => {
          this.session.previewDimension = index + 2;
        }, 'settings.widget-preview')

      this.widgetPreview()
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  // 样式预览：用示例归档 + 当前偏好生成绑定数据并渲染（对应 Android 预览）。
  @Builder
  widgetPreview() {
    Column() {
      this.widgetPreviewRow()
    }
    .padding(12)
    .margin({ top: 6 })
    .width(this.session.previewDimension === 2 ? 160 : '100%')
    .height(this.session.previewDimension === 4 ? 320 : 160)
    .borderRadius(16)
    .backgroundColor(AppTheme.surface())
    .border({ width: 1, radius: 16, color: AppTheme.border() })
    .alignItems(HorizontalAlign.Start)
    .clip(true)
  }

  @Computed
  get widgetPreviewData(): Record<string, Object> {
    const prefs: WidgetCoursePreferences = new WidgetCoursePreferences(
      this.model.widgetShowsLocation, this.model.widgetShowsTeacher,
      this.model.widgetCourseLimit, this.model.resolvedLanguage());
    return TodayCourseWidgetData.previewBinding(prefs, this.session.previewDimension);
  }

  private previewString(key: string): string {
    return String(this.widgetPreviewData[key] ?? '');
  }

  private previewBoolean(key: string): boolean {
    return this.widgetPreviewData[key] === true;
  }

  @Builder
  widgetPreviewRow() {
    Row() {
      Text(this.previewString('todayTitle'))
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.text())
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.previewString('todayCountText'))
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.secondaryText())
    }
    .width('100%')
    .height(26)
    .alignItems(VerticalAlign.Center)
    Text(this.previewString('dateContext'))
      .fontSize(this.session.previewDimension === 4 ? 11 : 10)
      .fontColor(AppTheme.secondaryText())
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .width('100%')
      .height(this.session.previewDimension === 4 ? 15 : 12)
    if (this.previewString('statusText').length > 0) {
      Text(this.previewString('statusText'))
        .fontSize(11)
        .minFontSize(9)
        .maxFontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.text())
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .height(this.session.previewDimension === 4 ? 16 : 14)
    }
    Blank().height(this.session.previewDimension === 4 ? 4 : 2)
    Column({ space: 0 }) {
      ForEach([1, 2, 3, 4, 5, 6], (index: number) => {
        if (this.previewString('course' + index.toString() + 'Name').length > 0) {
          if (this.previewString('course' + index.toString() + 'Group').length > 0) {
            Text(this.previewString('course' + index.toString() + 'Group'))
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor(AppTheme.secondaryText())
              .height(this.session.previewDimension === 4 ? 18 : 16)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          this.widgetPreviewRowItem('course' + index.toString())
        }
      }, (index: number) => index.toString())
      if (this.previewString('moreHint').length > 0) {
        Text(this.previewString('moreHint'))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .maxLines(1)
          .width('100%')
          .margin({ top: 2 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  widgetPreviewRowItem(key: string) {
    Row() {
      Column()
        .width(3)
        .height(this.session.previewDimension === 4 ? 30 : 26)
        .borderRadius(1.5)
        .backgroundColor(this.previewBoolean(key + 'Highlighted') ? AppTheme.primaryFill() : AppTheme.accent())
      Column({ space: 1 }) {
        Text(this.previewString(key + 'Name'))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.previewString(key + 'Details'))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.previewString(key + 'PeriodEnds').length > 0) {
          Text(this.previewString(key + 'PeriodEnds'))
            .fontSize(10)
            .fontColor(AppTheme.secondaryText())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 8 })
    }
    .width('100%')
    .height(this.session.previewDimension !== 4 ? 30 :
      this.previewString(key + 'PeriodEnds').length > 0 ? 48 : 34)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  networkSurface() {
    Column({ space: 5 }) {
      this.sectionTitle('网络与流量', 0)
      Row({ space: 8 }) {
        Text(this.model.text('使用移动网络改善数据获取'))
          .fontSize(15)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.model.cellularAssistEnabled })
          .id('settings_cellular_assist_toggle')
          .selectedColor(AppTheme.primaryFill())
          .width(48)
          .height(28)
          .enabled(!this.model.isSampleMode())
          .onChange((value: boolean): void => { void this.model.setCellularAssistEnabled(value); })
      }
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .alignItems(VerticalAlign.Center)
      Text(this.model.text('默认关闭。Wi-Fi 读取失败时，仅对可安全重试的只读请求尝试一次移动网络；可能产生流量费用。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .width('100%')
      Text(this.model.text('不会通过移动网络重发密码或修改请求；QMplus 官方登录网页不在此功能范围内。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .width('100%')
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
    .id('settings_cellular_assist_surface')
  }

  @Builder
  dailyInfoSurface() {
    Column() {
      this.sectionTitle('日期详情与生活信息')
      this.featureToggle('校区天气', this.model.weatherEnabled, (value: boolean): void => {
        this.model.setWeatherEnabled(value);
      })
      this.featureToggle('黄历与宜忌', this.model.almanacEnabled, (value: boolean): void => {
        this.model.setAlmanacEnabled(value);
      })
      Divider()
        .color(AppTheme.border())
        .margin({ top: 5, bottom: 5 })
      this.deadlineLegend('课程作业 DDL', AppTheme.assignment())
      this.featureToggle('学科竞赛 DDL', this.model.competitionDeadlinesEnabled,
        (value: boolean): void => {
          this.model.setCompetitionDeadlinesEnabled(value);
        }, AppTheme.competitionDeadline(), true)
      this.featureToggle('学术会议/期刊专题 DDL', this.model.conferenceDeadlinesEnabled,
        (value: boolean): void => {
          this.model.setConferenceDeadlinesEnabled(value);
        }, AppTheme.conferenceDeadline(), true)
      this.featureToggle('校内竞赛通知', this.model.schoolContestNoticesEnabled,
        (value: boolean): void => {
          this.model.setSchoolContestNoticesEnabled(value);
        }, AppTheme.schoolNotice(), true)
      this.featureToggle('夏令营/预推免 DDL', this.model.summerCampDeadlinesEnabled,
        (value: boolean): void => {
          this.model.setSummerCampDeadlinesEnabled(value);
        }, AppTheme.summerCampDeadline(), true)
      this.featureToggle('黑客松 DDL', this.model.hackathonDeadlinesEnabled,
        (value: boolean): void => {
          this.model.setHackathonDeadlinesEnabled(value);
        }, AppTheme.hackathonDeadline(), true)

      Divider()
        .color(AppTheme.border())
        .margin({ top: 5, bottom: 5 })
      this.field('自定义日程 HTTPS 地址', this.session.customDeadlineURLDraft, InputType.Normal,
        (value: string): void => {
          this.session.editCustomDeadlineURL(value);
        }, true, 'settings_custom_deadline_url', true)
      Blank().height(7)
      this.linkButton('保存自定义日程地址', (): void => {
        const submitted: string = this.session.customDeadlineURLDraft;
        this.model.setCustomDeadlinesURL(submitted).then((saved: boolean): void => {
          if (saved) {
            this.session.savedCustomDeadlineURL(submitted, this.model.customDeadlinesURL);
            this.model.statusMessage = '自定义日程地址已保存';
          }
        }).catch(() => {
          this.model.statusMessage = '无法保存自定义日程地址';
        });
      }, !this.model.isSampleMode())
      this.featureToggle('显示自定义日程', this.model.customDeadlinesEnabled,
        (value: boolean): void => {
          this.model.setCustomDeadlinesEnabled(value).catch(() => {
            this.model.statusMessage = '无法保存自定义日程开关';
          });
        }, AppTheme.customDeadline(), true)
      this.linkButton('收藏管理', (): void => {
        this.setFavoriteManagerVisible(true);
      })

      Text(this.model.text('天气、黄历和 DDL 来自第三方公开服务；校内竞赛通知由脚本从学校内部网站公开通知页提取整理，各卡片底部会标明具体来源。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .lineHeight(17)
        .width('100%')
        .padding({ top: 5 })
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  deadlineLegend(label: string, markerColor: ResourceColor) {
    Flex({ alignItems: ItemAlign.Center, space: { main: LengthMetrics.vp(8) } }) {
      Text(this.model.text(label))
        .fontSize(15)
        .fontColor(AppTheme.text())
        .flexShrink(1)
      Column()
        .width(8)
        .height(8)
        .borderRadius(4)
        .backgroundColor(markerColor)
        .flexShrink(0)
    }
    .width('100%')
    .constraintSize({ minHeight: ControlMetrics.height })
  }

  @Builder
  featureToggle(label: string, isOn: boolean, onChangeValue: (value: boolean) => void,
    markerColor: ResourceColor = Color.Transparent, showsMarker: boolean = false) {
    Row({ space: 8 }) {
      Flex({ alignItems: ItemAlign.Center, space: { main: LengthMetrics.vp(6) } }) {
        Text(this.model.text(label))
          .fontSize(15)
          .fontColor(AppTheme.text())
          .flexShrink(1)
        if (showsMarker) {
          Column()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(markerColor)
            .flexShrink(0)
        }
      }
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: isOn })
        .selectedColor(AppTheme.primaryFill())
        .width(48)
        .height(28)
        .enabled(!this.model.isSampleMode())
        .onChange((value: boolean) => {
          onChangeValue(value);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: ControlMetrics.height })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  preClassReminderSettings() {
    Row({ space: 8 }) {
      Text(this.model.text('课前提醒'))
        .fontSize(15)
        .fontColor(AppTheme.text())
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.model.preClassNotificationsEnabled })
        .id('settings_pre_class_notification_toggle')
        .selectedColor(AppTheme.primaryFill())
        .width(48)
        .height(28)
        .enabled(!this.model.isSampleMode() || this.model.isReviewDemo())
        .onChange((value: boolean) => { this.model.setPreClassNotificationsEnabled(value); })
    }
    .width('100%')
    .constraintSize({ minHeight: ControlMetrics.height })
    .margin({ top: 7 })
    Row({ space: 8 }) {
      Text(this.model.text('提前分钟') + '：' + this.model.preClassNotificationLeadMinutes.join(' / '))
        .fontSize(14)
        .fontColor(AppTheme.secondaryText())
        .layoutWeight(1)
      Button(this.model.text('编辑提醒'))
        .id('settings_pre_class_notification_edit')
        .fontSize(14)
        .constraintSize({ minHeight: ControlMetrics.height, maxWidth: '55%' })
        .labelStyle({ maxLines: 3 })
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .fontColor(AppTheme.primary())
        .backgroundColor(AppTheme.surfaceVariant())
        .enabled(!this.model.isSampleMode() || this.model.isReviewDemo())
        .onClick(() => {
          this.session.preClassLeadDrafts = this.model.preClassNotificationLeadMinutes.map((value: number) => value.toString());
          this.session.preClassInputError = '';
          this.session.editingPreClassReminders = true;
        })
    }
    .width('100%')
    .margin({ top: 4 })
    if (this.session.editingPreClassReminders) {
      Row({ space: 8 }) {
        Text(this.model.text('提醒次数') + '：' + this.session.preClassLeadDrafts.length.toString())
          .fontSize(14)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Button('−')
          .id('settings_pre_class_count_decrease')
          .accessibilityText(this.model.text('减少提醒次数'))
          .width(ControlMetrics.height)
          .height(ControlMetrics.height)
          .enabled(this.session.preClassLeadDrafts.length > 1)
          .onClick(() => { this.session.preClassLeadDrafts = this.session.preClassLeadDrafts.slice(0, -1); })
        Button('+')
          .id('settings_pre_class_count_increase')
          .accessibilityText(this.model.text('增加提醒次数'))
          .width(ControlMetrics.height)
          .height(ControlMetrics.height)
          .enabled(this.session.preClassLeadDrafts.length < PreClassNotificationSettings.maximumCount)
          .onClick(() => {
            let next: number = 5;
            while (this.session.preClassLeadDrafts.includes(next.toString())) { next += 5; }
            this.session.preClassLeadDrafts = this.session.preClassLeadDrafts.concat([next.toString()]);
          })
      }
      .width('100%')
      .margin({ top: 8 })
      ForEach(this.session.preClassLeadDrafts, (value: string, index: number) => {
        Row({ space: 8 }) {
          Text(this.model.text('提醒') + ' ' + (index + 1).toString())
            .fontSize(14)
            .fontColor(AppTheme.secondaryText())
            .layoutWeight(1)
          TextInput({ text: value, placeholder: '1–1440' })
            .id('settings_pre_class_minutes_' + index.toString())
            .accessibilityText(this.model.text('提前分钟') + ' ' + (index + 1).toString())
            .type(InputType.Number)
            .height(ControlMetrics.height)
            .padding({ left: 16, right: 16, top: 0, bottom: 0 })
            .align(Alignment.Center)
            .backgroundColor(AppTheme.inputSurface())
            .borderRadius(6)
            .border({ width: 1, radius: 6, color: AppTheme.border() })
            .width(104)
            .fontSize(ControlMetrics.inputFontSize)
            .placeholderFont({ size: ControlMetrics.inputFontSize })
            .enableKeyboardOnFocus(!this.session.seedOnlyScene)
            .onChange((text: string) => {
              const drafts: string[] = this.session.preClassLeadDrafts.slice();
              drafts[index] = text;
              this.session.preClassLeadDrafts = drafts;
              this.session.preClassInputError = '';
            })
          Text(this.model.text('分钟'))
            .fontSize(14)
            .fontColor(AppTheme.secondaryText())
        }
        .width('100%')
        .margin({ top: 6 })
      }, (value: string, index: number) => index.toString())
      Row({ space: 8 }) {
        Button(this.model.text('取消'))
          .layoutWeight(1)
          .constraintSize({ minHeight: ControlMetrics.height })
          .labelStyle({ maxLines: 3 })
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .onClick(() => { this.session.editingPreClassReminders = false; })
        Button(this.model.text('保存提醒'))
          .id('settings_pre_class_notification_save')
          .layoutWeight(1)
          .constraintSize({ minHeight: ControlMetrics.height })
          .labelStyle({ maxLines: 3 })
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .onClick(() => {
            const values: number[] | null = PreClassNotificationSettings.parseDrafts(this.session.preClassLeadDrafts);
            if (values === null || !this.model.setPreClassNotificationLeadMinutes(values)) {
              this.session.preClassInputError = '请输入 1–5 个不重复的整数，每个为 1–1440 分钟。';
              return;
            }
            this.session.preClassInputError = '';
            this.session.editingPreClassReminders = false;
          })
      }
      .width('100%')
      .margin({ top: 8 })
      if (this.session.preClassInputError.length > 0) {
        Text(this.model.text(this.session.preClassInputError))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }
    }
    Text(this.model.text('按北京时间，在课程或考试开始前提醒；默认提前 10 分钟。'))
      .fontSize(12)
      .fontColor(AppTheme.secondaryText())
      .width('100%')
      .margin({ top: 6 })
    Text(this.model.text('系统最多保留近期 30 条提醒；打开应用时自动补充后续安排。'))
      .fontSize(12)
      .fontColor(AppTheme.secondaryText())
      .width('100%')
      .margin({ top: 4 })
  }

  @Builder
  notificationSurface() {
    Column() {
      this.sectionTitle('课程提醒')
      Row({ space: 8 }) {
        Text(this.model.text('每日课程摘要'))
          .fontSize(15)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.model.dailyCourseNotificationsEnabled })
          .id('settings_daily_course_notification_toggle')
          .selectedColor(AppTheme.primaryFill())
          .width(48)
          .height(28)
          .enabled(!this.model.isSampleMode() || this.model.isReviewDemo())
          .onChange((value: boolean) => {
            this.model.setDailyCourseNotificationsEnabled(value);
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Text(this.model.text('提醒时间（北京时间）'))
          .fontSize(14)
          .fontColor(AppTheme.secondaryText())
          .layoutWeight(1)
        Button(DailyCourseNotificationSettings.timeText(this.model.dailyCourseNotificationMinutes))
          .id('settings_daily_course_notification_time')
          .type(ButtonType.Normal)
          .borderRadius(8)
          .constraintSize({ minHeight: ControlMetrics.height })
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          .fontSize(16)
          .fontColor(AppTheme.primary())
          .backgroundColor(AppTheme.surfaceVariant())
          .enabled(!this.model.isSampleMode() || this.model.isReviewDemo())
          .onClick(() => {
            const selected: Date = new Date();
            selected.setHours(Math.floor(this.model.dailyCourseNotificationMinutes / 60),
              this.model.dailyCourseNotificationMinutes % 60, 0, 0);
            this.getUIContext().showTimePickerDialog({
              selected: selected,
              useMilitaryTime: true,
              onAccept: (value: TimePickerResult): void => {
                this.model.setDailyCourseNotificationMinutes(value.hour * 60 + value.minute);
              }
            });
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .alignItems(VerticalAlign.Center)

      Text(this.model.text('仅在当天有课时通知；课表更新或账号变更后会自动重排。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .width('100%')
        .padding({ top: 4 })
      this.preClassReminderSettings()
      if (this.model.dailyCourseNotificationStatusMessage.length > 0) {
        Text(this.model.text(this.model.dailyCourseNotificationStatusMessage))
          .fontSize(12)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
          .padding({ top: 4 })
          .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: Curve.EaseOut }))
      }
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  localDataSurface() {
    Column() {
      this.sectionTitle('本地数据')
      Text(this.model.text('个人课表、空教室缓存、节假日缓存、自定义日程设置、收藏、账号与偏好均只保存在本机。'))
        .fontSize(12)
        .fontColor(AppTheme.secondaryText())
        .lineHeight(17)
        .width('100%')
        .padding({ bottom: 6 })
      Button(this.model.text('清除本地数据'))
        .type(ButtonType.Normal)
        .stateEffect(true)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.danger())
        .borderRadius(6)
        .backgroundColor('#14FF3B30')
        .width('100%')
        .constraintSize({ minHeight: ControlMetrics.height })
        .labelStyle({ maxLines: 3 })
        .padding(this.model.isSampleMode() ? 0 : { left: 12, right: 12, top: 5, bottom: 5 })
        .enabled(!this.model.isSampleMode())
        .contentModifier(this.model.isSampleMode() ? new DisabledSettingsButtonContent() : undefined)
        .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.98 })
        .onClick(() => {
          this.getUIContext().showAlertDialog({
            title: this.model.text('清除全部本地数据？'),
            message: this.model.text('将删除保存的账号、密码、个人课表、空教室缓存、自定义日程设置、收藏、QMplus 会话和独立保存的登录资料及其它设置。此操作无法撤销。') + '\n' +
              this.model.text('已导入的好友课表也会删除。') + '\n' + this.model.text('个人活动也会删除。'),
            primaryButton: {
              value: this.model.text('取消'),
              action: () => {
              }
            },
            secondaryButton: {
              value: this.model.text('确认清除'),
              fontColor: AppTheme.danger(),
              action: () => {
                this.session.qmPlusAccountDraft = '';
                this.session.qmPlusPasswordDraft = '';
                void this.qmPlusSession.disconnectAndDeleteSavedLogin().then((qmPlusCleared: boolean) => {
                  return this.model.clearLocalData().then((): void => {
                    this.session.clearDrafts();
                    if (!qmPlusCleared) {
                      this.model.statusMessage = this.qmPlusSession.loginSettingsError.length > 0 ?
                        this.qmPlusSession.loginSettingsError : this.qmPlusSession.error;
                    } else {
                      this.dismissStatusMessageAfter(this.model.statusMessage);
                    }
                  });
                }).catch((): void => {
                  // 错误说明已由 AppModel 或 QMPlusSession 写入状态消息。
                });
              }
            }
          });
        })
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .id('settings_local_data_surface')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  favoriteManagerView() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Button() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(20)
            .fontColor([AppTheme.primary()])
        }
        .type(ButtonType.Normal)
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .accessibilityText(this.model.text('返回设置'))
        .onClick(() => {
          this.setFavoriteManagerVisible(false);
        })
        Text(this.model.text('收藏管理'))
          .fontSize(this.isCompact() ? 24 : 28)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.text())
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      List({ space: 10 }) {
        if (this.model.favoriteDeadlines.length === 0) {
          ListItem() {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.star'))
                .fontSize(34)
                .fontColor([AppTheme.secondaryText()])
              Text(this.model.text('暂无收藏日程'))
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(AppTheme.text())
              Text(this.model.text('在日程详情右侧点击星标后，即使关闭来源或上游删除条目，收藏仍会保存在本机。'))
                .fontSize(12)
                .fontColor(AppTheme.secondaryText())
                .lineHeight(17)
                .textAlign(TextAlign.Center)
                .width('100%')
            }
            .padding(16)
            .width('100%')
            .borderRadius(8)
            .backgroundColor(AppTheme.surface())
          }
        } else {
          ForEach(this.model.favoriteDeadlines.slice(0, this.requestedFavoriteCount),
            (item: PublicDeadlineItem) => {
              ListItem() {
                this.favoriteDeadlineRow(item)
              }
            }, (item: PublicDeadlineItem) => this.model.favoriteDeadlineKey(item))
        }
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .onScrollIndex((start: number, end: number, center: number) => {
        this.appendFavoritePage(end);
      })
      if (this.requestedFavoriteCount < this.model.favoriteDeadlines.length) {
        this.linkButton('加载更多', (): void => {
          this.requestedFavoriteCount = Math.min(this.model.favoriteDeadlines.length,
            this.requestedFavoriteCount + 20);
        })
      }
    }
    .padding({ left: 20, right: 20, top: 12, bottom: 28 })
    .width('100%')
    .height('100%')
    .backgroundColor(AppTheme.background())
    .alignItems(HorizontalAlign.Start)
    .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut }))
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.contentWidth = Number(newArea.width) - 40;
    })
  }

  @Builder
  favoriteDeadlineRow(item: PublicDeadlineItem) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(item.name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.text())
          .width('100%')
        Text(this.favoriteDeadlineSubtitle(item))
          .fontSize(11)
          .fontColor(AppTheme.secondaryText())
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Button() {
        SymbolGlyph($r('sys.symbol.star_fill'))
          .fontSize(19)
          .fontColor([AppTheme.assignment()])
      }
      .type(ButtonType.Normal)
      .width(38)
      .height(38)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.model.text('取消收藏'))
      .onClick(() => {
        this.model.removeFavoriteDeadline(item).catch(() => {
          this.model.statusMessage = '无法删除收藏';
        });
      })
    }
    .padding({ left: 13, right: 13, top: 9, bottom: 9 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .alignItems(VerticalAlign.Center)
  }

  private favoriteDeadlineSubtitle(item: PublicDeadlineItem): string {
    const source: string = item.source === PublicDeadlineSource.schoolNotice ?
      this.model.text('校内竞赛通知') :
      (item.source === PublicDeadlineSource.custom ? this.model.text('自定义日程') :
        this.model.text(PublicDeadlineKindInfo.title(item.kind)));
    const time: string = item.deadline.length >= 16 ?
      item.deadline.substring(0, 16).replace('T', ' ') : item.deadline;
    return time + ' · ' + source;
  }

  @Builder
  aboutSurface() {
    Column() {
      this.sectionTitle('关于本应用')
      Text('Where To Study  ' + AppMeta.version + '\n' + this.model.text(
        '北邮课表与空教室查询的独立非官方客户端，不由北京邮电大学运营。'))
        .fontSize(13)
        .fontColor(AppTheme.secondaryText())
        .lineHeight(18)
        .width('100%')
        .padding({ bottom: 6 })

      if (this.model.releaseUpdates.allowed) {
        this.releaseUpdateSettings()
      }

      this.reviewDemoSurface()
      Button(this.model.text(AppMeta.appFilingLabel))
        .type(ButtonType.Normal)
        .stateEffect(true)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.primary())
        .borderRadius(6)
        .backgroundColor(AppTheme.background())
        .width('100%')
        .constraintSize({ minHeight: ControlMetrics.height })
        .labelStyle({ maxLines: 3 })
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .id('settings.app_filing')
        .accessibilityText(this.model.text(AppMeta.appFilingLabel))
        .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.98 })
        .onClick(() => {
          this.openAppFilingPage();
        })
      Blank().height(7)
      this.linkButton('GitHub 项目主页', (): void => {
        this.openProjectPage();
      })
      Blank().height(7)
      this.linkButton('隐私说明', (): void => {
        this.setPrivacyPolicyVisible(true);
      }, true, 'settings_privacy_policy')
    }
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .width('100%')
    .borderRadius(8)
    .backgroundColor(AppTheme.surface())
    .id('settings_about_surface')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  releaseUpdateSettings() {
    Column({ space: 7 }) {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(this.model.text('自动检查更新'))
            .fontSize(15)
            .fontColor(AppTheme.text())
            .width('100%')
          Text(this.model.text('每天自动检查一次，仅获取公开版本信息。'))
            .fontSize(12)
            .fontColor(AppTheme.secondaryText())
            .width('100%')
        }
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.model.releaseUpdates.automatic })
          .selectedColor(AppTheme.primaryFill())
          .width(48)
          .height(28)
          .id('settings_automatic_release_check')
          .accessibilityText(this.model.text('自动检查更新'))
          .enabled(this.model.releaseUpdates.ready && !this.model.releaseUpdates.saving &&
            !this.model.releaseUpdates.clearing)
          .onChange((value: boolean) => {
            void this.model.releaseUpdates.setAutomatic(value).then((saved: boolean): void => {
              this.releasePreferenceSaveFailed = !saved;
            });
          })
      }
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      if (this.releasePreferenceSaveFailed) {
        this.releaseCheckMessage(this.model.text('无法保存本地偏好。'))
      }
      this.linkButton('检查更新', (): void => { void this.model.releaseUpdates.checkManually(); },
        this.model.releaseUpdates.checkStatus !== ReleaseCheckStatus.checking && !this.model.releaseUpdates.saving &&
        !this.model.releaseUpdates.clearing,
        'settings_check_release')
      if (this.model.releaseUpdates.checkStatus === ReleaseCheckStatus.checking) {
        this.releaseCheckMessage(this.model.text('正在检查更新…'))
      } else if (this.model.releaseUpdates.checkStatus === ReleaseCheckStatus.current) {
        this.releaseCheckMessage(this.model.text('已是最新版本'))
      } else if (this.model.releaseUpdates.checkStatus === ReleaseCheckStatus.failed) {
        this.releaseCheckMessage(this.model.text('暂时无法检查更新'))
      }
      if (this.model.releaseUpdates.available !== null) {
        this.releaseCheckMessage(this.model.text('发现新版本') + ' ' + (this.model.releaseUpdates.available?.tag ?? ''))
        this.linkButton('查看更新说明', (): void => {
          const release: ReleaseUpdate | null = this.model.releaseUpdates.available;
          if (release !== null) {
            this.model.releaseUpdates.dismissBanner();
            ReleaseUpdatePresentation.showNotes(this.getUIContext(), release, (source: string): string =>
              this.model.text(source));
          }
        }, true, 'settings_release_notes')
      }
    }
    .width('100%')
    .padding({ bottom: 7 })
  }

  @Builder
  releaseCheckMessage(message: string) {
    Text(message)
      .fontSize(13)
      .fontColor(AppTheme.secondaryText())
      .width('100%')
  }

  @Builder
  linkButton(label: string, action: () => void, enabled: boolean = true, accessibilityID: string = '') {
    Button(this.model.text(label))
      .type(ButtonType.Normal)
      .stateEffect(true)
      .fontSize(15)
      .fontWeight(FontWeight.Bold)
      .fontColor(AppTheme.primary())
      .borderRadius(6)
      .backgroundColor(AppTheme.background())
      .width('100%')
      .constraintSize({ minHeight: ControlMetrics.height })
      .labelStyle({ maxLines: 3 })
      .padding(!enabled ? 0 : { left: 12, right: 12, top: 5, bottom: 5 })
      .id(accessibilityID)
      .enabled(enabled)
      .contentModifier(enabled ? undefined : new DisabledSettingsButtonContent())
      .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.98 })
      .onClick(() => {
        action();
      })
  }
}
