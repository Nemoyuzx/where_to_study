// 与 Android MainActivity 对应的根布局：
// 宽度 >= 700vp 时使用侧栏（对应 NavigationSplitView 的 regular 布局），
// 否则使用底部 Tabs（对应 compact 布局）；示例模式顶部显示提示条。

import { hilog } from '@kit.PerformanceAnalysisKit';
import { FrameCallback, FrameNode, window } from '@kit.ArkUI';
import { settings } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { SharedScheduleStore } from '../store/SharedScheduleStore';
import { ScheduleSharingView } from './ScheduleSharingView';
import { CalendarSelectionPayload } from '../common/CalendarCourseSelection';
import { HolidayDefaults, ScheduleSnapshot } from '../common/Models';
import { StrictDates } from '../common/StrictDates';
import { AppModel } from '../model/AppModel';
import { AppLaunchConfiguration } from '../model/LaunchSupport';
import { AppSection, AppSectionInfo } from '../common/AppSection';
import { AppLanguage, AppLanguageInfo } from '../common/AppLocalization';
import { AppTheme } from '../common/AppTheme';
import { PlannerView } from './PlannerView';
import { CalendarSectionView } from './CalendarSectionView';
import { TeachingCalendarSession } from './calendar/TeachingCalendarSession';
import { SettingsView } from './SettingsView';
import { SettingsSession } from './SettingsSession';
import { PrivacyPolicyView } from './PrivacyPolicyView';
import { QueryView } from './QueryView';
import { QuerySession } from './QuerySession';
import { CourseView } from './CourseView';
import { CourseSession } from './CourseSession';
import { QMPlusSession } from './QMPlusSession';
import { NewAssignmentNotice, NewAssignmentNoticeQueue, NewAssignmentNoticeTicket } from '../common/NewAssignmentNotice';
import { QMPlusConnectionView } from './QMPlusConnectionView';
import { LanguagePickerView } from './LanguagePickerView';
import { AppContext, AppVisibility } from '../store/AppContext';
import { ReleaseUpdate } from '../net/ReleaseUpdateClient';
import { ReleaseUpdatePresentation } from './ReleaseUpdatePresentation';

// 布局策略统一在 common/DeviceState.ets 中（含折叠屏半折叠降级规则），
// 这里保留导出以兼容旧引用。
import { AdaptiveLayoutPolicy, DeviceState, PhoneNavigationLayout } from '../common/DeviceState';
export { AdaptiveLayoutPolicy };

// Index owns the platform Back event. The mounted root alone knows which
// nested screen can consume it; no global listener outlives the window.
export class RootBackHandler {
  action: (() => boolean) | null = null;
}

// UIContext 的一次性帧回调没有取消 API；RootView 的 epoch 在离页/后台/新点击后
// 使旧回调无权读写新页面。每次只排下一帧，不持有整页截图或循环定时器。
class LanguageLayoutFrameCallback extends FrameCallback {
  private readonly work: () => void;

  constructor(work: () => void) {
    super();
    this.work = work;
  }

  onFrame(frameTimeInNano: number): void {
    this.work();
  }

  onIdle(timeLeftInNano: number): void {}
}
@ComponentV2
export struct RootView {
  @Param backHandler: RootBackHandler = new RootBackHandler();
  @Param releaseChecksAllowed: boolean = false;
  @Consumer('appModel') model: AppModel = new AppModel();
  @Consumer('sharedSchedules') sharedSchedules: SharedScheduleStore = new SharedScheduleStore();
  @Local sharingPresented: boolean = false;
  @Local sharingSelection: CalendarSelectionPayload | null = null;
  @Local sharingSelectionSnapshot: ScheduleSnapshot | null = null;
  @Local currentSection: AppSection = AppSection.planner;
  // 初始值按屏幕宽度预估，避免宽屏启动首帧闪 Tabs（BUG-022 修复）。
  @Local containerWidth: number = DeviceState.screenWidthVp();
  @Local settingsFavoriteManagerVisible: boolean = false;
  @Local settingsSession: SettingsSession = new SettingsSession();
  @Local calendarSession: TeachingCalendarSession = new TeachingCalendarSession();
  @Local keyboardVisible: boolean = false;
  @Local keyboardHeight: number = 0;
  @Local consumedBottom: number = 0;
  @Local railHeight: number = 0;
  @Local windowHeight: number = DeviceState.screenHeightVp();
  private rootBottom: number = 0;
  @Local querySession: QuerySession = new QuerySession();
  @Local courseSession: CourseSession = new CourseSession();
  @Local qmPlusSession: QMPlusSession = new QMPlusSession();
  @Local appVisibility: AppVisibility = AppContext.visibility;
  @Local phoneNavigationBottomMargin: number = PhoneNavigationLayout.minimumBottomClearanceVp;
  @Local phoneNavigationGlobalTop: number = -1;
  @Local phoneNavigationGlobalBottom: number = -1;
  private deadlineRefreshTimer: number = -1;
  private holidayRefreshTimer: number = -1;
  private readonly assignmentNotices: NewAssignmentNoticeQueue = new NewAssignmentNoticeQueue();
  private assignmentModelEpoch: number = 0;
  private assignmentQMEpoch: number = 0;
  private navigationWindow: window.Window | null = null;
  private navigationAvoidAreaListener: ((options: window.AvoidAreaOptions) => void) | null = null;
  private navigationAvoidanceActive: boolean = false;
  private qmWindowListener: ((event: window.WindowEventType) => void) | null = null;
  @Local languageOverlayVisible: boolean = false;
  @Local languageOverlayOpacity: number = 0;
  @Local languageOverlayCompleted: boolean = false;
  @Local languageCircleProgress: number = 0;
  @Local languageCheckProgress: number = 0;
  private languageLastTreeGeometry: number[] = [];
  private languageReducedMotion: boolean = false;
  private languageTransitionEpoch: number = 0;
  private languageAppliedRequestEpoch: number = 0;
  private languageTransitionTarget: AppLanguage | null = null;
  private languageTransitionTimer: number = -1;
  private languageOverlayFading: boolean = false;
  private languageStableFrames: number = 0;
  private languageLastCardX: number = Number.NaN;
  private languageLastCardY: number = Number.NaN;
  private languageLastCardWidth: number = Number.NaN;
  private languageLastCardHeight: number = Number.NaN;
  private languageLastTargetX: number = Number.NaN;
  private languageLastTargetY: number = Number.NaN;
  private languageLastTargetWidth: number = Number.NaN;
  private languageLastTargetHeight: number = Number.NaN;

  private usePhoneRail(): boolean {
    return PhoneNavigationLayout.useRail(this.containerWidth, this.windowHeight) &&
      DeviceState.instance().allowsExpandedLayout();
  }

  private sidebarWidth(): number {
    if (this.usePhoneRail()) { return 64; }
    return this.containerWidth < 1000 ? 210 : 230;
  }

  private isRightToLeftUI(): boolean {
    return AppLanguageInfo.isRightToLeft(this.model.resolvedLanguage());
  }

  @Monitor('model.runtimeMode')
  onSharingModeChanged(): void {
    this.closeScheduleSharing();
    if (!this.model.isSampleMode()) {
      void this.sharedSchedules.load().catch((): void => {});
    }
  }

  @Monitor('appVisibility.foreground', 'model.runtimeMode', 'releaseChecksAllowed')
  refreshReleaseUpdateContext(): void {
    this.model.releaseUpdates.setContext(this.navigationAvoidanceActive && this.releaseChecksAllowed &&
      !this.model.isSampleMode(), this.appVisibility.foreground);
  }

  @Monitor('appVisibility.foreground', 'model.runtimeMode')
  refreshHolidayCalendarContext(): void {
    if (this.holidayRefreshTimer >= 0) {
      clearTimeout(this.holidayRefreshTimer);
      this.holidayRefreshTimer = -1;
    }
    if (!this.navigationAvoidanceActive || !this.appVisibility.foreground || this.model.isSampleMode()) { return; }
    const now: number = Date.now();
    this.model.refreshHolidayYears(now);
    const next: number = Math.min(HolidayDefaults.failureRetryMs, StrictDates.millisecondsUntilNextBeijingDay(now));
    this.holidayRefreshTimer = setTimeout(() => this.refreshHolidayCalendarContext(), next);
  }

  @Monitor('model.schedule', 'model.runtimeMode', 'model.account', 'model.termStartDate',
    'model.isRefreshingSchedule', 'model.assignmentNoticeEpoch', 'qmPlusSession.assignmentNoticeEpoch',
    'model.calendarDailyInfoRevision', 'model.personalActivityStore.revision', 'model.customDeadlinesURL', 'model.customDeadlinesEnabled', 'model.qmplusEnabled')
  onCalendarSelectionSourceChanged(): void {
    this.calendarSession.courseSelection.clear();
    if (this.sharingSelection !== null) { this.closeScheduleSharing(); }
  }

  private openScheduleSharing(selection: CalendarSelectionPayload | null): void {
    this.sharingSelection = selection;
    this.sharingSelectionSnapshot = selection === null ? null : this.model.schedule;
    this.sharingPresented = true;
  }

  private closeScheduleSharing(): void {
    this.sharingPresented = false;
    this.sharingSelection = null;
    this.sharingSelectionSnapshot = null;
  }

  @Monitor('model.qmplusEnabled', 'model.localHydrationReady')
  onQMplusEnabledChanged(monitor: IMonitor): void {
    this.qmPlusSession.setFeatureEnabled(this.model.qmplusEnabled && !this.model.isSampleMode());
    if (this.model.localHydrationReady && this.model.qmplusEnabled && !this.model.isSampleMode()) {
      this.qmPlusSession.updateTermID(this.model.termID);
      void this.qmPlusSession.startWarmRefresh();
    }
    if (!this.model.qmplusEnabled && this.courseSession.selectedCourseSource === 'qmplus') {
      this.courseSession.closeCourse();
    }
  }

  @Monitor('model.termID')
  onAssignmentTermChanged(monitor: IMonitor): void {
    this.qmPlusSession.updateTermID(this.model.termID);
    this.qmPlusSession.newAssignmentNotice = null;
    this.model.newAssignmentNotice = null;
    this.assignmentNotices.retire('ucloud');
    this.assignmentNotices.retire('qmplus');
    if (this.navigationAvoidanceActive && this.model.localHydrationReady &&
      this.model.qmplusEnabled && !this.model.isSampleMode()) { void this.qmPlusSession.startWarmRefresh(); }
  }

  @Monitor('model.assignmentNoticeEpoch', 'qmPlusSession.assignmentNoticeEpoch')
  onAssignmentIdentityRetired(monitor: IMonitor): void {
    if (this.assignmentModelEpoch !== this.model.assignmentNoticeEpoch) {
      this.assignmentModelEpoch = this.model.assignmentNoticeEpoch;
      this.model.newAssignmentNotice = null;
      this.assignmentNotices.retire('ucloud');
    }
    if (this.assignmentQMEpoch !== this.qmPlusSession.assignmentNoticeEpoch) {
      this.assignmentQMEpoch = this.qmPlusSession.assignmentNoticeEpoch;
      this.qmPlusSession.newAssignmentNotice = null;
      this.assignmentNotices.retire('qmplus');
    }
  }

  @Monitor('model.newAssignmentNotice', 'qmPlusSession.newAssignmentNotice')
  onNewAssignments(monitor: IMonitor): void {
    this.collectAssignmentNotices();
  }

  private collectAssignmentNotices(): void {
    if (!this.navigationAvoidanceActive) { return; }
    const cloud: NewAssignmentNotice | null = this.model.newAssignmentNotice;
    const qm: NewAssignmentNotice | null = this.qmPlusSession.newAssignmentNotice;
    this.model.newAssignmentNotice = null;
    this.qmPlusSession.newAssignmentNotice = null;
    if (cloud !== null && cloud.term === this.model.termID) { this.assignmentNotices.enqueue(cloud); }
    if (qm !== null && qm.term === this.model.termID) { this.assignmentNotices.enqueue(qm); }
    this.showNextAssignmentDialog();
  }

  private showNextAssignmentDialog(): void {
    if (!this.navigationAvoidanceActive) { return; }
    const ticket: NewAssignmentNoticeTicket | null = this.assignmentNotices.begin();
    if (ticket === null) { return; }
    const finish: () => void = (): void => {
      if (this.assignmentNotices.finish(ticket.id)) { this.showNextAssignmentDialog(); }
    };
    this.getUIContext().showAlertDialog({ title: this.model.text('发现新作业'),
      message: ticket.notice.message(this.model.text('发现新作业')),
      autoCancel: false, confirm: { value: this.model.text('确定'), action: finish } });
  }

  private consumeBack(): boolean {
    if (this.languageOverlayVisible) { return true; }
    if (this.keyboardVisible) {
      this.getUIContext().getFocusController().clearFocus();
      return true;
    }
    if (this.qmPlusSession.loginPresented) {
      this.qmPlusSession.closeLogin();
    } else if (this.sharingPresented) {
      this.closeScheduleSharing();
    } else if (this.settingsSession.showingLanguagePicker) {
      this.settingsSession.showingLanguagePicker = false;
    } else if (this.settingsSession.showingPrivacyPolicy) {
      this.setSettingsPrivacyPolicyVisible(false);
    } else if (this.settingsFavoriteManagerVisible) {
      this.settingsFavoriteManagerVisible = false;
    } else if (this.currentSection === AppSection.courses && this.courseSession.selectedCourseSource.length > 0) {
      this.courseSession.closeCourse();
    } else if (this.currentSection === AppSection.calendar && this.calendarSession.courseSelection.active) {
      this.calendarSession.courseSelection.clear();
    } else {
      return false;
    }
    return true;
  }

  aboutToAppear(): void {
    this.backHandler.action = (): boolean => this.consumeBack();
    this.assignmentModelEpoch = this.model.assignmentNoticeEpoch;
    this.assignmentQMEpoch = this.qmPlusSession.assignmentNoticeEpoch;
    this.qmPlusSession.assignmentText = (source: string): string => this.model.text(source);
    this.qmPlusSession.updateTermID(this.model.termID);
    this.qmPlusSession.setFeatureEnabled(this.model.qmplusEnabled && !this.model.isSampleMode());
    if (AppLaunchConfiguration.consumeSettingsPresentationSeedForTesting()) {
      this.settingsSession.seedReviewPresentationDraftsOnce();
    }
    this.navigationAvoidanceActive = true;
    this.refreshReleaseUpdateContext();
    this.refreshHolidayCalendarContext();
    this.collectAssignmentNotices();
    this.attachPhoneNavigationAvoidance();
    if (!this.model.isSampleMode()) {
      void this.sharedSchedules.load().catch((): void => {});
    }
    // 与 iOS 端 AppModel.init + RootView.onAppear 对应：引导加载后按需刷新当天教室。
    this.model.launch().then((): void => {
      if (!this.navigationAvoidanceActive || this.model.isSampleMode()) { return; }
      this.qmPlusSession.setFeatureEnabled(this.model.qmplusEnabled);
      if (this.model.localHydrationReady && this.model.qmplusEnabled) {
        this.qmPlusSession.updateTermID(this.model.termID);
        void this.qmPlusSession.startWarmRefresh();
      }
    }).catch((): void => {
      this.model.statusMessage = '数据暂时无法读取。';
    });
    this.model.refreshClassroomsIfNeeded();
    if (this.deadlineRefreshTimer < 0) {
      this.deadlineRefreshTimer = setInterval(() => {
        this.model.prewarmPublicDeadlines();
      }, 5 * 60 * 1000 + 1000);
    }
  }

  aboutToDisappear(): void {
    this.backHandler.action = null;
    this.assignmentNotices.clear();
    this.settingsSession.clearTransientPasswords();
    this.cancelLanguageTransition(true);
    this.navigationAvoidanceActive = false;
    this.refreshReleaseUpdateContext();
    this.refreshHolidayCalendarContext();
    this.querySession.dispose();
    this.qmPlusSession.dispose();
    this.detachPhoneNavigationAvoidance();
    if (this.deadlineRefreshTimer >= 0) {
      clearInterval(this.deadlineRefreshTimer);
      this.deadlineRefreshTimer = -1;
    }
  }

  onPageShow(): void {
    this.qmPlusSession.setLoginForeground(true);
    // 对应 iOS scenePhase == .active 时的刷新。
    this.model.refreshClassroomsIfNeeded();
    this.model.refreshDailyCourseNotificationAuthorization();
    this.model.refreshSystemLanguage();
    this.model.prewarmPublicDeadlines();
    this.refreshHolidayCalendarContext();
    if (this.navigationWindow !== null) {
      this.refreshPhoneNavigationBottomMargin(this.navigationWindow);
    }
  }

  private attachPhoneNavigationAvoidance(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined || hostContext === null) {
      return;
    }
    window.getLastWindow(hostContext).then((mainWindow: window.Window): void => {
      if (!this.navigationAvoidanceActive) {
        return;
      }
      this.detachPhoneNavigationAvoidance();
      this.navigationWindow = mainWindow;
      this.refreshPhoneNavigationBottomMargin(mainWindow);
      const listener = (options: window.AvoidAreaOptions): void => {
        if (options.type === window.AvoidAreaType.TYPE_KEYBOARD) {
          this.keyboardVisible = options.area.visible && options.area.bottomRect.height > 0;
          this.keyboardHeight = this.keyboardVisible ? this.getUIContext().px2vp(options.area.bottomRect.height) : 0;
        }
        if (options.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR ||
          options.type === window.AvoidAreaType.TYPE_SYSTEM) {
          this.refreshPhoneNavigationBottomMargin(mainWindow);
        }
      };
      this.navigationAvoidAreaListener = listener;
      mainWindow.on('avoidAreaChange', listener);
      const qmListener = (event: window.WindowEventType): void => {
        if (event === window.WindowEventType.WINDOW_INACTIVE || event === window.WindowEventType.WINDOW_HIDDEN) {
          this.qmPlusSession.cancelQuietLoginOnBackground();
          this.cancelLanguageTransition(true);
        } else if (event === window.WindowEventType.WINDOW_ACTIVE || event === window.WindowEventType.WINDOW_SHOWN) {
          this.qmPlusSession.setLoginForeground(true);
        }
      };
      this.qmWindowListener = qmListener;
      mainWindow.on('windowEvent', qmListener);
    }).catch(() => {
      // 获取窗口失败时仍保留 28vp 的审核安全下限。
      this.phoneNavigationBottomMargin = PhoneNavigationLayout.minimumBottomClearanceVp;
    });
  }

  private detachPhoneNavigationAvoidance(): void {
    if (this.navigationWindow !== null && this.qmWindowListener !== null) {
      try { this.navigationWindow.off('windowEvent', this.qmWindowListener); } catch (e) {}
    }
    this.qmWindowListener = null;
    if (this.navigationWindow !== null && this.navigationAvoidAreaListener !== null) {
      try {
        this.navigationWindow.off('avoidAreaChange', this.navigationAvoidAreaListener);
      } catch (e) {
        // 窗口销毁期间注销失败不会影响后续实例重新注册。
      }
    }
    this.navigationWindow = null;
    this.navigationAvoidAreaListener = null;
  }

  private reduceLanguageMotion(): boolean {
    // 只读系统公开动画比例，不写系统设置、也不请求 MANAGE_SETTINGS 权限。
    try {
      const context = this.getUIContext().getHostContext();
      if (context === undefined) { return false; }
      const animatorScale: string = settings.getValueSync(context, settings.display.ANIMATOR_DURATION_SCALE, '1');
      const transitionScale: string = settings.getValueSync(context, settings.display.TRANSITION_ANIMATION_SCALE, '1');
      return (animatorScale.length > 0 && Number(animatorScale) === 0) ||
        (transitionScale.length > 0 && Number(transitionScale) === 0);
    } catch (e) {
      return false;
    }
  }

  private clearLanguageTransitionTimer(): void {
    if (this.languageTransitionTimer >= 0) {
      clearTimeout(this.languageTransitionTimer);
      this.languageTransitionTimer = -1;
    }
  }

  private resetLanguageLayoutSamples(): void {
    this.languageStableFrames = 0;
    this.languageLastTreeGeometry = [];
    this.languageLastCardX = Number.NaN;
    this.languageLastCardY = Number.NaN;
    this.languageLastCardWidth = Number.NaN;
    this.languageLastCardHeight = Number.NaN;
    this.languageLastTargetX = Number.NaN;
    this.languageLastTargetY = Number.NaN;
    this.languageLastTargetWidth = Number.NaN;
    this.languageLastTargetHeight = Number.NaN;
  }

  private postLanguageFrame(epoch: number, work: () => void): void {
    try {
      this.getUIContext().postFrameCallback(new LanguageLayoutFrameCallback((): void => {
        if (epoch === this.languageTransitionEpoch) { work(); }
      }));
    } catch (e) {
      // 渲染上下文销毁时由 deadline 清理遮罩；不能保留重试轮询。
    }
  }

  private cancelLanguageTransition(commitIntent: boolean): void {
    const target: AppLanguage | null = this.languageTransitionTarget;
    this.languageTransitionEpoch++;
    this.clearLanguageTransitionTimer();
    this.languageTransitionTarget = null;
    this.settingsSession.requestedLanguageRawValue = '';
    this.languageOverlayOpacity = 0;
    this.languageOverlayVisible = false;
    this.languageOverlayCompleted = false;
    this.languageCircleProgress = 0;
    this.languageCheckProgress = 0;
    this.languageOverlayFading = false;
    this.languageStableFrames = 0;
    if (commitIntent && target !== null) {
      // The accepted choice can be interrupted before SettingsView receives
      // its request. Dismiss that picker as well as the transition cover.
      this.settingsSession.showingLanguagePicker = false;
      if (this.model.languageSetting() !== target ||
        AppLanguageInfo.systemLanguage() !== this.model.systemLanguageID) {
        // 离页/后台不能吞掉已接受的最终选择；不启动动画或重新持有 SettingsView。
        void this.model.setLanguageSetting(target);
      }
    }
  }

  private beginLanguageTransition(target: AppLanguage): void {
    if (this.currentSection !== AppSection.settings) { return; }
    if (this.languageTransitionTarget === target) { return; }
    if (target === this.model.languageSetting() &&
      AppLanguageInfo.systemLanguage() === this.model.systemLanguageID) {
      if (this.languageTransitionTarget !== null) { this.cancelLanguageTransition(false); }
      this.settingsSession.showingLanguagePicker = false;
      return;
    }
    this.languageReducedMotion = this.reduceLanguageMotion();
    const epoch: number = ++this.languageTransitionEpoch;
    this.languageTransitionTarget = target;
    this.languageOverlayCompleted = false;
    this.languageOverlayFading = false;
    this.resetLanguageLayoutSamples();
    this.clearLanguageTransitionTimer();
    if (!this.languageOverlayVisible) {
      this.languageOverlayOpacity = 0;
      this.languageOverlayVisible = true;
    }
    // 失去窗口/帧回调时也必须有界结束；deadline 不启动任何网络请求。
    this.languageTransitionTimer = setTimeout((): void => {
      if (epoch !== this.languageTransitionEpoch) { return; }
      this.languageTransitionTimer = -1;
      // Missing frames or layout are an interrupted transition, not proof that
      // the target is ready. Retire the mask and preserve the accepted choice.
      this.cancelLanguageTransition(true);
    }, 5000);
    // 先给独立模糊层一个实际布局帧，再覆盖内容；不能让文字变化跟随整页动画。
    this.postLanguageFrame(epoch, (): void => {
      this.getUIContext().animateTo({ duration: this.languageReducedMotion ? 0 : 110, curve: Curve.EaseOut,
        onFinish: (): void => {
          if (epoch !== this.languageTransitionEpoch) { return; }
          this.requestLanguageUnderOverlay(epoch);
          this.sampleLanguageLayout(epoch);
        }
      }, (): void => {
        this.languageOverlayOpacity = 1;
      });
    });
  }

  private requestLanguageUnderOverlay(epoch: number): void {
    const target: AppLanguage | null = this.languageTransitionTarget;
    if (target === null || epoch !== this.languageTransitionEpoch ||
      this.languageAppliedRequestEpoch === epoch) { return; }
    this.languageAppliedRequestEpoch = epoch;
    this.settingsSession.requestLanguage(target);
  }

  private languageOptionIndex(target: AppLanguage): number {
    return AppLanguageInfo.all.indexOf(target);
  }

  private sampleLanguageLayout(epoch: number): void {
    const target: AppLanguage | null = this.languageTransitionTarget;
    if (epoch !== this.languageTransitionEpoch || target === null || this.languageOverlayFading) { return; }
    if (this.currentSection !== AppSection.settings) {
      this.cancelLanguageTransition(true);
      return;
    }
    let sampled: boolean = false;
    if (this.languageAppliedRequestEpoch === epoch && this.model.languageChangeReady(target)) {
      try {
        const card: FrameNode | null = this.getUIContext().getAttachedFrameNodeById('settings_language_surface');
        const targetNode: FrameNode | null = this.getUIContext().getAttachedFrameNodeById('settings.language.current.target.' + target);
        const mainNode: FrameNode | null = this.getUIContext().getAttachedFrameNodeById('language.main.ui.' + target);
        const tree: number[] | null = mainNode === null ? null : this.languageTreeGeometry(mainNode);
        if (card !== null && targetNode !== null && tree !== null) {
          const position = card.getPositionToWindow();
          const bounds = card.getMeasuredSize();
          const targetPosition = targetNode.getPositionToWindow();
          const targetBounds = targetNode.getMeasuredSize();
          const geometry: number[] = [position.x, position.y, bounds.width, bounds.height,
            targetPosition.x, targetPosition.y, targetBounds.width, targetBounds.height];
          if (geometry.every((value: number): boolean => Number.isFinite(value)) &&
            bounds.width > 0 && bounds.height > 0 && targetBounds.width > 0 && targetBounds.height > 0) {
            sampled = true;
            const stable: boolean = tree.length === this.languageLastTreeGeometry.length && tree.every(
              (value: number, index: number): boolean => Math.abs(value - this.languageLastTreeGeometry[index]) <= 1) &&
              Math.abs(position.x - this.languageLastCardX) <= 1 &&
              Math.abs(position.y - this.languageLastCardY) <= 1 &&
              Math.abs(bounds.width - this.languageLastCardWidth) <= 1 &&
              Math.abs(bounds.height - this.languageLastCardHeight) <= 1 &&
              Math.abs(targetPosition.x - this.languageLastTargetX) <= 1 &&
              Math.abs(targetPosition.y - this.languageLastTargetY) <= 1 &&
              Math.abs(targetBounds.width - this.languageLastTargetWidth) <= 1 &&
              Math.abs(targetBounds.height - this.languageLastTargetHeight) <= 1;
            this.languageStableFrames = stable ? this.languageStableFrames + 1 : 1;
            this.languageLastTreeGeometry = tree;
            this.languageLastCardX = position.x; this.languageLastCardY = position.y;
            this.languageLastCardWidth = bounds.width; this.languageLastCardHeight = bounds.height;
            this.languageLastTargetX = targetPosition.x; this.languageLastTargetY = targetPosition.y;
            this.languageLastTargetWidth = targetBounds.width; this.languageLastTargetHeight = targetBounds.height;
            if (this.languageStableFrames >= 3) { this.fadeLanguageOverlay(epoch); return; }
          }
        }
      } catch (e) {}
    }
    if (!sampled) { this.resetLanguageLayoutSamples(); }
    this.postLanguageFrame(epoch, (): void => this.sampleLanguageLayout(epoch));
  }

  private languageTreeGeometry(root: FrameNode): number[] | null {
    const nodes: FrameNode[] = [root];
    const result: number[] = [];
    for (let index: number = 0; index < nodes.length; index++) {
      if (index >= 2048) { return null; }
      const node: FrameNode = nodes[index];
      const position = node.getPositionToWindow();
      const size = node.getMeasuredSize();
      const values: number[] = [position.x, position.y, size.width, size.height, node.getChildrenCount()];
      if (!values.every((value: number): boolean => Number.isFinite(value))) { return null; }
      result.push(...values);
      for (let childIndex: number = 0; childIndex < node.getChildrenCount(); childIndex++) {
        const child: FrameNode | null = node.getChild(childIndex);
        if (child !== null) { nodes.push(child); }
      }
    }
    return result;
  }

  private fadeLanguageOverlay(epoch: number): void {
    if (epoch !== this.languageTransitionEpoch || this.languageTransitionTarget === null ||
      this.languageOverlayFading) { return; }
    this.languageOverlayFading = true;
    this.languageOverlayCompleted = true;
    this.clearLanguageTransitionTimer();
    // Completion is reached only after task ACKs, target resources, restored
    // anchors and three stable frames. This deadline merely removes the mask
    // if a drawing callback disappears; it never manufactures completion.
    this.languageTransitionTimer = setTimeout((): void => {
      if (epoch === this.languageTransitionEpoch) { this.cancelLanguageTransition(true); }
    }, 1100);
    this.languageSuccessHaptic(epoch);
    this.postLanguageFrame(epoch, (): void => {
      this.getUIContext().animateTo({ duration: this.languageReducedMotion ? 0 : 210, curve: Curve.EaseOut,
        onFinish: (): void => {
          if (epoch !== this.languageTransitionEpoch) { return; }
          this.getUIContext().animateTo({ duration: this.languageReducedMotion ? 0 : 150, curve: Curve.EaseOut,
            onFinish: (): void => {
              if (epoch !== this.languageTransitionEpoch) { return; }
              this.finishLanguageCompletion(epoch);
            }
          }, (): void => { this.languageCheckProgress = 1; });
        }
      }, (): void => { this.languageCircleProgress = 1; });
    });
  }

  private languageSuccessHaptic(epoch: number): void {
    if (epoch !== this.languageTransitionEpoch || !this.languageOverlayCompleted ||
      !this.navigationAvoidanceActive || !this.qmPlusSession.loginForeground) { return; }
    try { vibrator.startVibration({ type: 'time', duration: 12 }, { usage: 'touch' }).catch((): void => {}); } catch (e) {}
  }

  private finishLanguageCompletion(epoch: number): void {
    this.clearLanguageTransitionTimer();
    // Separate the two supported-device pulses even with Reduce Motion. This
    // bounded hold comes after proven completion, never acts as a task ACK.
    this.languageTransitionTimer = setTimeout((): void => {
      if (epoch !== this.languageTransitionEpoch) { return; }
      this.languageSuccessHaptic(epoch);
      this.languageTransitionTimer = setTimeout((): void => {
        if (epoch === this.languageTransitionEpoch) { this.cancelLanguageTransition(true); }
      }, 340);
      this.getUIContext().animateTo({ duration: this.languageReducedMotion ? 0 : 190, curve: Curve.EaseOut,
        onFinish: (): void => { if (epoch === this.languageTransitionEpoch) { this.cancelLanguageTransition(true); } }
      }, (): void => { this.languageOverlayOpacity = 0; });
    }, 100);
  }

  @Builder
  languageCompletionMark() {
    Stack({ alignContent: Alignment.Center }) {
      Circle().width(36).height(36).fill(Color.Transparent).stroke(AppTheme.primary()).strokeWidth(2.5)
        .strokeDashArray([114, 114]).strokeDashOffset(114 * (1 - this.languageCircleProgress))
        .rotate({ angle: -90 })
      Path().width(40).height(40).commands('M 11 20 L 17 26 L 29 13')
        .fill(Color.Transparent).stroke(AppTheme.primary()).strokeWidth(2.5)
        .strokeLineCap(LineCapStyle.Round).strokeLineJoin(LineJoinStyle.Round)
        .strokeDashArray([27, 27]).strokeDashOffset(27 * (1 - this.languageCheckProgress))
    }.width(40).height(40).accessibilityLevel('no')
  }
  private visibleBottomInsetVp(mainWindow: window.Window, type: window.AvoidAreaType): number {
    try {
      const area: window.AvoidArea = mainWindow.getWindowAvoidArea(type);
      if (!area.visible) {
        return 0;
      }
      return this.getUIContext().px2vp(area.bottomRect.height);
    } catch (e) {
      return 0;
    }
  }

  private refreshPhoneNavigationBottomMargin(mainWindow: window.Window): void {
    const navigationIndicatorInsetVp: number = this.visibleBottomInsetVp(
      mainWindow, window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
    const systemInsetVp: number = this.visibleBottomInsetVp(
      mainWindow, window.AvoidAreaType.TYPE_SYSTEM);
    this.phoneNavigationBottomMargin = PhoneNavigationLayout.bottomMarginFor(
      navigationIndicatorInsetVp, systemInsetVp);
    this.measureWindowInsets(mainWindow);
  }

  private measureWindowInsets(mainWindow: window.Window): void {
    try {
      const bounds: window.Rect = mainWindow.getWindowProperties().windowRect;
      const height: number = this.getUIContext().px2vp(bounds.height);
      if (height > 0) { this.windowHeight = height; }
      // RESIZE can shrink the root without an orientation change. The gap
      // then belongs to the keyboard, not to the bottom system indicator.
      const below: number = height - this.rootBottom;
      if (below >= -1 && below <= this.phoneNavigationBottomMargin + 1) {
        this.consumedBottom = Math.max(0, Math.min(below, this.phoneNavigationBottomMargin));
      }
    } catch (e) { this.consumedBottom = 0; }
  }

  private navigationItemHeight(): number {
    return this.usePhoneRail() ? PhoneNavigationLayout.railItemHeight(this.railHeight) : 50;
  }

  private phoneBarVisible(): boolean {
    return !this.keyboardVisible && AppSectionInfo.showsPhoneNavigation(this.currentSection, this.settingsFavoriteManagerVisible);
  }

  private phoneBarOffset(): number {
    return PhoneNavigationLayout.bottomOffset(this.phoneNavigationBottomMargin, this.consumedBottom);
  }

  private handleDesktopSectionKey(event: KeyEvent): boolean {
    if (this.sharingPresented || !AdaptiveLayoutPolicy.useSidebar(this.containerWidth) ||
      event.type !== KeyType.Down || event.metaKey === 0) {
      return false;
    }
    const index: number = event.keyCode === 2001 ? 0 :
      (event.keyCode === 2002 ? 1 :
        (event.keyCode === 2003 ? 2 :
          (event.keyCode === 2004 ? 3 : (event.keyCode === 2005 ? 4 : -1))));
    const section: AppSection | undefined = this.sectionAt(index);
    if (section === undefined) {
      return false;
    }
    this.selectSection(section);
    return true;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        if (this.model.isSampleMode()) {
          this.sampleModeBanner()
        } else if (this.model.releaseUpdates.banner !== null && this.appVisibility.foreground &&
          !this.sharingPresented && !this.settingsFavoriteManagerVisible && !this.settingsSession.showingPrivacyPolicy &&
          !this.languageOverlayVisible && !this.settingsSession.showingLanguagePicker && !this.qmPlusSession.loginPresented) {
          this.releaseUpdateBanner(this.model.releaseUpdates.banner as ReleaseUpdate)
        }
        if (AdaptiveLayoutPolicy.useSidebar(this.containerWidth) || this.usePhoneRail()) {
          this.sidebarLayout()
        } else {
          this.tabLayout()
        }
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(this.sharingPresented ? HitTestMode.None : HitTestMode.Default)
      .accessibilityLevel(this.sharingPresented ? 'no-hide-descendants' : 'auto')
      .id('language.main.ui.' + this.model.languageSetting())

      if (this.sharingPresented) {
        ScheduleSharingView({
          store: this.sharedSchedules, keyboardVisible: this.keyboardVisible,
          keyboardInset: Math.max(0, this.keyboardHeight - this.consumedBottom),
          selectedDocument: this.sharingSelection?.document ?? null, selectedSnapshot: this.sharingSelectionSnapshot,
          selectedText: this.sharingSelection?.text ?? '', selectedCount: this.sharingSelection?.count ?? 0,
          onClose: (): void => { this.closeScheduleSharing(); }
        })
          .width('100%')
          .height('100%')
          .backgroundColor(AppTheme.background())
          .zIndex(101)
      }

      if (this.settingsFavoriteManagerVisible) {
        SettingsView({
          session: this.settingsSession,
          favoriteManagerOnly: true,
          onFavoriteManagerVisibilityChanged: (visible: boolean): void => {
            this.settingsFavoriteManagerVisible = visible;
          }
        })
          .width('100%')
          .height('100%')
          .zIndex(100)
      }

      // 隐私页由根布局持有，切换平板侧栏/手机底栏不会销毁它；
      // 下层 SettingsView 仍保持挂载，返回时滚动位置与编辑状态不变。
      if (this.settingsSession.showingPrivacyPolicy) {
        PrivacyPolicyView({
          onClose: (): void => {
            this.setSettingsPrivacyPolicyVisible(false);
          }
        })
          .width('100%')
          .height('100%')
          .zIndex(110)
          .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut }))
      }
      if (this.languageOverlayVisible) {
        Column({ space: 10 }) {
          if (this.languageOverlayCompleted) {
            this.languageCompletionMark()
          } else {
            Text('Switching…').fontSize(15).fontColor(AppTheme.text())
          }
        }
          .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
          .direction(Direction.Ltr)
          .width('100%').height('100%')
          .backgroundBlurStyle(BlurStyle.Regular)
          .opacity(this.languageOverlayOpacity)
          .hitTestBehavior(HitTestMode.Block)
          .id('language_transition_overlay')
          .zIndex(130)
      }

      if (this.settingsSession.showingLanguagePicker) {
        LanguagePickerView({
          onSelect: (language: AppLanguage): void => { this.beginLanguageTransition(language); },
          onClose: (): void => { this.settingsSession.showingLanguagePicker = false; }
        })
          .width('100%')
          .height('100%')
          .zIndex(115)
          .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut }))
      }

      if (this.qmPlusSession.loginVisible) {
        QMPlusConnectionView({ session: this.qmPlusSession })
          .width('100%')
          .height('100%')
          .zIndex(120)
          .opacity(this.qmPlusSession.loginPresented ? 1 : 0)
          .hitTestBehavior(this.qmPlusSession.loginPresented ? HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.qmPlusSession.loginPresented ? 'auto' : 'no-hide-descendants')
          .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut }))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppTheme.background())
    .direction(this.isRightToLeftUI() ? Direction.Rtl : Direction.Ltr)
    .onAreaChange((oldArea: Area, newArea: Area) => {
      this.containerWidth = Number(newArea.width);
      this.rootBottom = Number(newArea.globalPosition.y) + Number(newArea.height);
      if (this.navigationWindow !== null) {
        this.measureWindowInsets(this.navigationWindow);
      }
    })
  }

  @Builder
  releaseUpdateBanner(release: ReleaseUpdate) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.model.text('发现新版本') + ' ' + release.tag)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.text())
        Button(this.model.text('查看更新说明'), { type: ButtonType.Normal })
          .fontSize(13)
          .fontColor(AppTheme.primary())
          .labelStyle({ maxLines: 2 })
          .constraintSize({ minHeight: 36 })
          .padding({ left: 0, right: 6 })
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.model.releaseUpdates.dismissBanner();
            ReleaseUpdatePresentation.showNotes(this.getUIContext(), release, (source: string): string =>
              this.model.text(source));
          })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(17)
          .fontColor([AppTheme.secondaryText()])
      }
      .width(44)
      .height(44)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.model.text('关闭提示'))
      .onClick(() => { this.model.releaseUpdates.dismissBanner(); })
    }
    .padding({ left: 16, right: 8, top: 4, bottom: 4 })
    .width('100%')
    .backgroundColor(AppTheme.surfaceVariant())
    .id('release_update_banner')
    .onVisibleAreaChange([0.5], (visible: boolean, ratio: number): void => {
      if (visible && ratio >= 0.5 && this.appVisibility.foreground) {
        this.model.releaseUpdates.markBannerPresented(release.tag);
      }
    })
  }

  @Builder
  sampleModeBanner() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.eye'))
        .fontSize(14)
        .fontColor([AppTheme.onAccent()])
      Text(this.model.text('示例数据 · 不连接北邮教务服务'))
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(AppTheme.onAccent())
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .justifyContent(FlexAlign.Center)
    .backgroundColor(AppTheme.accent())
  }

  @Builder
  sidebarLayout() {
    Row() {
      if (this.usePhoneRail()) {
        this.phoneRail()
      } else {
        this.sidebar()
      }
      Divider()
        .vertical(true)
        .color(AppTheme.border())
      Column() {
        // 注意：@ComponentV2 中 @Builder 方法的参数变化不会触发重渲染，
        // 因此这里在 build() 的直接子树中内联 currentSection 分支，
        // 保证侧栏切换一级页面时内容区随之更新。
        if (this.currentSection === AppSection.planner) {
          PlannerView({ phoneContentBottomInset: 0 })
        } else if (this.currentSection === AppSection.calendar) {
          CalendarSectionView({ session: this.calendarSession, onShare: (selection: CalendarSelectionPayload | null): void => { this.openScheduleSharing(selection); }, containerWidth: this.containerWidth - this.sidebarWidth(), compactLandscape: this.usePhoneRail(), qmPlusSession: this.qmPlusSession,
            onOpenCourse: (source: string, id: string): boolean => this.openCalendarCourse(source, id) })
            .direction(Direction.Ltr)
        } else if (this.currentSection === AppSection.courses) {
          CourseView({ phoneContentBottomInset: 0, session: this.courseSession, qmPlusSession: this.qmPlusSession,
            onOpenSettings: () => this.selectSection(AppSection.settings) })
        } else if (this.currentSection === AppSection.query) {
          QueryView({ phoneContentBottomInset: 0, keyboardVisible: this.keyboardVisible, session: this.querySession,
            onOpenSettings: () => this.selectSection(AppSection.settings) })
        } else {
          SettingsView({
            phoneContentBottomInset: 0,
            session: this.settingsSession,
            qmPlusSession: this.qmPlusSession,
            onFavoriteManagerVisibilityChanged: (visible: boolean): void => {
              this.settingsFavoriteManagerVisible = visible;
            }
          })
        }
      }
      .layoutWeight(1)
      .height('100%')
    }
    .width('100%')
    .layoutWeight(1)
    // 仅宽屏侧栏布局承接桌面快捷键；手机根节点保持普通容器，避免屏蔽输入控件焦点。
    .id('root_sidebar_layout')
    .focusable(true)
    .defaultFocus(true)
    .onKeyEvent((event: KeyEvent): boolean => this.handleDesktopSectionKey(event))
  }

  @Builder
  phoneRail() {
    Scroll() {
      Column({ space: 3 }) {
        ForEach(AppSectionInfo.all, (section: AppSection) => {
          Row() {
            this.phoneNavigationItem(section)
          }
          .width('100%')
        }, (section: AppSection) => AppSectionInfo.accessibilityId(section))
      }
      .padding({ top: 6, bottom: 6, left: 4, right: 4 })
      .width('100%')
    }
    .width(this.sidebarWidth())
    .height('100%')
    .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
    .scrollBar(BarState.Off)
    .backgroundColor(AppTheme.surfaceVariant())
    .id('phone_navigation_rail')
    .onAreaChange((_old: Area, area: Area) => {
      this.railHeight = Number(area.height);
    })
  }

  @Builder
  sidebar() {
    Scroll() {
      Column({ space: 14 }) {
        Column({ space: 4 }) {
          Text('BUPT')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.secondaryText())
          Text('Where To Study')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.text())
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 40, right: 40 })

        Divider()
          .color(AppTheme.border())

        Column({ space: 8 }) {
          ForEach(AppSectionInfo.all, (section: AppSection) => {
            Row({ space: 8 }) {
              SymbolGlyph(AppSectionInfo.symbol(section))
                // 密集日历符号在 14fp 下易出现锯齿，使用独立 vp 尺寸保留轮廓细节。
                .fontSize(section === AppSection.calendar ? '20vp' : '14vp')
                .fontWeight(section === AppSection.calendar ? FontWeight.Medium : FontWeight.Regular)
                .fontColor([AppTheme.text()])
                .width(20)
                .height(20)
              Text(this.model.text(AppSectionInfo.title(section)))
                .fontSize(13)
                .fontWeight(this.currentSection === section ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(AppTheme.text())
            }
            .width('100%')
            .constraintSize({ minHeight: 36 })
            .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            .id('sidebar.' + section)
            .accessibilityGroup(true)
            .accessibilitySelected(this.currentSection === section)
            .accessibilityText(this.model.text(AppSectionInfo.title(section)))
            .borderRadius(6)
            .backgroundColor(this.currentSection === section ? AppTheme.selection() : Color.Transparent)
            .onClick(() => {
              this.selectSection(section);
            })
          }, (section: AppSection) => AppSectionInfo.accessibilityId(section))
        }
        .width('100%')
        .padding({ left: 8, right: 8 })
      }
      .width('100%')
      .padding({ top: 16, bottom: 16 })
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.sidebarWidth())
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.Fade, { alwaysEnabled: true })
    .backgroundColor(AppTheme.inputSurface())
  }

  @Builder
  tabLayout() {
    Column() {
      Column() {
        if (this.currentSection === AppSection.planner) {
          PlannerView({ phoneContentBottomInset: 0 })
        } else if (this.currentSection === AppSection.calendar) {
          CalendarSectionView({ session: this.calendarSession, onShare: (selection: CalendarSelectionPayload | null): void => { this.openScheduleSharing(selection); }, containerWidth: this.containerWidth, qmPlusSession: this.qmPlusSession,
            hasPhoneNavigation: this.phoneBarVisible(),
            phoneNavigationGlobalTop: this.phoneNavigationGlobalTop,
            phoneNavigationGlobalBottom: this.phoneNavigationGlobalBottom,
            onOpenCourse: (source: string, id: string): boolean => this.openCalendarCourse(source, id) })
            .direction(Direction.Ltr)
        } else if (this.currentSection === AppSection.courses) {
          CourseView({ phoneContentBottomInset: 0, session: this.courseSession, qmPlusSession: this.qmPlusSession,
            onOpenSettings: () => this.selectSection(AppSection.settings) })
        } else if (this.currentSection === AppSection.query) {
          QueryView({ phoneContentBottomInset: 0, keyboardVisible: this.keyboardVisible, session: this.querySession,
            onOpenSettings: () => this.selectSection(AppSection.settings) })
        } else {
          SettingsView({
            phoneContentBottomInset: 0,
            session: this.settingsSession,
            qmPlusSession: this.qmPlusSession,
            onFavoriteManagerVisibilityChanged: (visible: boolean): void => {
              this.settingsFavoriteManagerVisible = visible;
            }
          })
        }
      }
      .width('100%')
      .layoutWeight(1)

      if (this.phoneBarVisible()) {
        Row({ space: 4 }) {
          ForEach(AppSectionInfo.all, (section: AppSection) => {
            this.phoneNavigationItem(section)
          }, (section: AppSection) => AppSectionInfo.accessibilityId(section))
        }
        .width(PhoneNavigationLayout.barWidth(this.containerWidth))
        .height(PhoneNavigationLayout.navigationHeightVp)
        .padding({ left: 6, right: 6, top: 3, bottom: 3 })
        .margin({ top: 4, bottom: this.phoneBarOffset() })
        .borderRadius(30)
        .backgroundColor(AppTheme.surfaceVariant())
        .shadow({ radius: 8, color: '#33000000', offsetY: 4 })
        .id('phone_navigation')
        .onAreaChange((oldArea: Area, newArea: Area) => {
          const top: number = Number(newArea.globalPosition.y);
          const height: number = Number(newArea.height);
          this.phoneNavigationGlobalTop = height > 0 ? top : -1;
          this.phoneNavigationGlobalBottom = height > 0 ? top + height : -1;
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  phoneNavigationItem(section: AppSection) {
    Stack() {
      // 选中态直接跟随唯一路由，不让旧项淡出与新项高亮重叠。
      Column() {}
        .width('100%')
        .height(this.navigationItemHeight())
        .borderRadius(26)
        .backgroundColor(this.currentSection === section ? AppTheme.background() : Color.Transparent)
      Column({ space: 2 }) {
        SymbolGlyph(AppSectionInfo.symbol(section))
          .fontSize(22)
          .fontColor([this.currentSection === section ? AppTheme.primary() : AppTheme.secondaryText()])
        Text(this.model.text(AppSectionInfo.title(section)))
          .width('100%')
          .textAlign(TextAlign.Center)
          .maxLines(2)
          .minFontSize(9)
          .maxFontSize(11)
          .heightAdaptivePolicy(TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST)
          .constraintSize({ maxHeight: this.navigationItemHeight() - 24 })
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontSize(11)
          .fontWeight(this.currentSection === section ? FontWeight.Bold : FontWeight.Regular)
          .fontColor(this.currentSection === section ? AppTheme.primary() : AppTheme.secondaryText())
      }
      .width('100%')
      .height(this.navigationItemHeight())
      .justifyContent(FlexAlign.Center)
    }
    .layoutWeight(1)
    .height(this.navigationItemHeight())
    .id(AppSectionInfo.accessibilityId(section))
    .accessibilityGroup(true)
    .accessibilityText(this.model.text(AppSectionInfo.title(section)))
    .accessibilitySelected(this.currentSection === section)
    .onClick(() => {
      this.selectSection(section);
    })
  }

  @Builder
  sectionView(section: AppSection) {
    if (section === AppSection.planner) {
      PlannerView()
    } else if (section === AppSection.calendar) {
      CalendarSectionView({ session: this.calendarSession, onShare: (selection: CalendarSelectionPayload | null): void => {
        this.openScheduleSharing(selection);
      }, containerWidth: this.containerWidth, qmPlusSession: this.qmPlusSession,
        onOpenCourse: (source: string, id: string): boolean => this.openCalendarCourse(source, id) })
        .direction(Direction.Ltr)
    } else if (section === AppSection.courses) {
      CourseView({ session: this.courseSession, qmPlusSession: this.qmPlusSession,
        onOpenSettings: () => this.selectSection(AppSection.settings) })
    } else if (section === AppSection.query) {
      QueryView({ session: this.querySession,
        onOpenSettings: () => this.selectSection(AppSection.settings) })
    } else {
      SettingsView({ session: this.settingsSession, qmPlusSession: this.qmPlusSession })
    }
  }

  private openCalendarCourse(source: string, id: string): boolean {
    const known: boolean = source === 'ucloud' ? this.model.cloudCourses.some((course): boolean => course.id === id) :
      source === 'qmplus' && this.model.qmplusEnabled && !this.model.isSampleMode() &&
        (this.qmPlusSession.snapshot?.courses.some((course): boolean => course.id === id) ?? false);
    if (!known) { return false; }
    this.courseSession.skipNextAutomaticCourseLoad = true;
    this.courseSession.openCourse(source, id);
    this.selectSection(AppSection.courses);
    return true;
  }

  selectSection(section: AppSection): void {
    if (section !== AppSection.calendar && this.currentSection === AppSection.calendar) {
      this.calendarSession.courseSelection.clear();
    }
    if (section !== AppSection.settings) { this.settingsSession.clearTransientPasswords(); }
    if (section !== AppSection.settings && this.languageTransitionTarget !== null) { this.cancelLanguageTransition(true); }
    hilog.info(0x0000, 'RootView', 'selectSection -> %{public}s', section);
    if (section !== this.currentSection && this.qmPlusSession.loginVisible) {
      this.qmPlusSession.closeLogin();
    }
    this.currentSection = section;
    if (section !== AppSection.settings) {
      const pendingLanguage: AppLanguage | null = this.settingsSession.takeLanguageRequest();
      if (pendingLanguage !== null) { void this.model.setLanguageSetting(pendingLanguage); }
      this.settingsSession.showingLanguagePicker = false;
      this.settingsFavoriteManagerVisible = false;
      this.settingsSession.showingPrivacyPolicy = false;
    }
    this.model.selectedSection = section;
  }

  private setSettingsPrivacyPolicyVisible(visible: boolean): void {
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.settingsSession.showingPrivacyPolicy = visible;
    });
  }

  private sectionIndexOf(section: AppSection): number {
    for (let i = 0; i < AppSectionInfo.all.length; i++) {
      if (AppSectionInfo.all[i] === section) {
        return i;
      }
    }
    return 0;
  }

  private sectionAt(index: number): AppSection | undefined {
    if (index < 0 || index >= AppSectionInfo.all.length) {
      return undefined;
    }
    return AppSectionInfo.all[index];
  }
}
