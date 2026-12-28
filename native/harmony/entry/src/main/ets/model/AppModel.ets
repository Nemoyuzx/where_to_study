// 与 iOS 端 AppModel.swift 对应的应用状态机（ArkTS 版）。
// 状态使用 V2 的 @ObservedV2/@Trace 装饰，由 Index 根组件通过 @Provider 注入。
// 账号密码只进 ASSET 安全存储；课表/空教室/节假日缓存只进沙箱 JSON 文件。
import { SharedScheduleStore } from '../store/SharedScheduleStore';
import { PersonalActivityStore } from '../store/PersonalActivityStore';
import { PersonalActivity, PersonalActivityDraft } from '../common/PersonalActivity';
import { AppSection } from '../common/AppSection';
import { CampusClassrooms, Classroom, ClassroomDefaults, ClassroomsCache, Course, HolidayDayState, HolidayDefaults, HolidayItem,
  HolidaysSnapshot, ScheduleDefaults, ScheduleSnapshot, SlotMetadata } from '../common/Models';
import { ScheduleLogic } from '../common/ScheduleLogic';
import { AcademicTerm, AcademicTime, ExamSchedule, GradeOptions, GradeSnapshot } from '../common/AcademicModels';
import { ExamFetching, GradeFetching, SJDExamClient, SJDGradeClient } from '../net/SjdGradeClient';
import { SJDAPIClient } from '../net/SjdApi';
import { CourseRemovalLogic, CourseRemovalRecord } from '../common/CourseRemoval';
import { CourseRemovalStoring, FileCourseRemovalStore } from '../store/CourseRemovalStore';
import { SemesterLogic, SemesterSuggestion } from '../common/SemesterLogic';
import { StrictDates, DateParts } from '../common/StrictDates';
import { Credentials, AssetCredentialStore, CredentialStoring } from '../store/CredentialStore';
import { CourseDTOCache, CourseDTOCacheStore } from '../store/CourseDTOCacheStore';
import {
  FileScheduleStore, SchedulePersistenceCoordinator, ScheduleStoring
} from '../store/ScheduleStore';
import { ClassroomCacheLogic, ClassroomPersistenceCoordinator, FileClassroomStore, ClassroomStoring }
  from '../store/ClassroomStore';
import { FileHolidayStore, HolidayStoring } from '../store/HolidayStore';
import { PreferencesStore } from '../store/PreferencesStore';
import { NewAssignmentStore } from '../store/NewAssignmentStore';
import { NewAssignmentNotice } from '../common/NewAssignmentNotice';
import { ColorThemeStore } from '../store/ColorThemeStore';
import { ColorThemes, ColorThemeSelection, ColorThemeState } from '../common/ColorThemes';
import { AppTheme } from '../common/AppTheme';
import { ScheduleFetching, SJDScheduleClient } from '../net/SjdScheduleClient';
import { ClassroomFetching } from '../net/SjdClassroomClient';
import { TodayClassroomClient } from '../net/TodayClassroomClient';
import { CampusPublicClient, CampusServiceHours, ClassroomForecastCalendar, RoomForecast } from '../net/CampusPublicClient';
import { HolidayFetching, HolidayClient } from '../net/HolidayClient';
import { CampusWeather, WeatherFetching, UAPIWeatherClient } from '../net/DailyInfoClient';
import { CellularAssist } from '../net/CellularAssist';
import {
  AlmanacInfo, AssignmentDeadlineItem, CalendarDailyInfoClient, CalendarDailyInfoFetching,
  CustomDeadlineURLPolicy, FavoriteDeadlineCodec, PublicDeadlineItem, PublicDeadlineKind,
  PublicDeadlineResponseParser, PublicDeadlineSnapshot, PublicDeadlineSource
} from '../net/CalendarDailyInfoClient';
import {
  AssignmentDeadlineFetching, AssignmentCatalogPublicationSink, UCloudAssignmentClient, UCloudCourse
} from '../net/UCloudAssignmentClient';
import { HolidayAnnualCoverage, HolidayOfflineFallback } from '../net/parsers/HolidaySourceParser';
import { HolidayYearUnpublishedError } from '../net/SjdErrors';
import { CalendarImporting, HarmonyCalendarImporter } from '../calendar/CalendarImporter';
import { CalendarImportError, CalendarImportLogic, CalendarImportResult } from '../calendar/CalendarImportLogic';
import { HarmonyReminderScheduler } from '../notify/DailyCourseNotifications';
import {
  DailyCourseNotificationCoordinator, DailyCourseNotificationReconcileOutcome,
  DailyCourseNotificationScheduling, DailyCourseNotificationSettings,
  PreClassNotificationSettings, CourseReminderRefill, DailyCourseNotificationAuthorization
} from '../notify/DailyCoursePlanning';
import { AppRuntimeMode } from './AppRuntimeMode';
import { ReleaseUpdateSession } from './ReleaseUpdateSession';
import { SampleData } from './SampleData';
import { WidgetSync } from '../widget/WidgetSync';
import { CalendarViewportPreloadTarget } from '../common/CalendarViewportPreload';
import { WidgetCoursePreferences } from '../widget/TodayCourseWidgetData';
import {
  AppLanguage, AppLanguageInfo, AppLocalization
} from '../common/AppLocalization';

export class CredentialSettingsError extends Error {
  constructor(message: string) {
    super(message);
  }

  static accountRequired(): CredentialSettingsError {
    return new CredentialSettingsError('请输入教务账号。');
  }

  static passwordRequiredForChangedAccount(): CredentialSettingsError {
    return new CredentialSettingsError('更换教务账号时必须输入新密码。');
  }

  static accountDataResetFailed(): CredentialSettingsError {
    return new CredentialSettingsError('无法清除原账号的课表与空教室缓存，账号未更改。');
  }

  static calendarImportInProgress(): CredentialSettingsError {
    return new CredentialSettingsError('系统日历正在同步，请完成后再更换账号。');
  }

  static invalidTermStartDate(): CredentialSettingsError {
    return new CredentialSettingsError('第一周周一日期格式不正确，请使用 yyyy-MM-dd。');
  }

  static invalidTermID(): CredentialSettingsError {
    return new CredentialSettingsError('学期编号格式不正确，请使用 YYYY-YYYY-1/2。');
  }
}

enum CredentialSaveActionKind {
  preserve = 0,
  replace = 1,
  clear = 2
}

class CredentialSaveAction {
  readonly kind: CredentialSaveActionKind;
  readonly credentials: Credentials | null;

  private constructor(kind: CredentialSaveActionKind, credentials: Credentials | null) {
    this.kind = kind;
    this.credentials = credentials;
  }

  static preserve(): CredentialSaveAction {
    return new CredentialSaveAction(CredentialSaveActionKind.preserve, null);
  }

  static replace(credentials: Credentials): CredentialSaveAction {
    return new CredentialSaveAction(CredentialSaveActionKind.replace, credentials);
  }

  static clear(): CredentialSaveAction {
    return new CredentialSaveAction(CredentialSaveActionKind.clear, null);
  }
}

export class CredentialSettingsLogic {
  static saveAction(
    inputAccount: string, inputPassword: string, storedAccount: string | null,
    hasStoredPassword: boolean
  ): CredentialSaveAction {
    const account: string = CredentialSettingsLogic.normalizedAccount(inputAccount);
    if (account.length === 0) {
      if (inputPassword.length === 0) {
        return CredentialSaveAction.clear();
      }
      throw CredentialSettingsError.accountRequired();
    }
    if (inputPassword.length > 0) {
      return CredentialSaveAction.replace(new Credentials(account, inputPassword));
    }
    if (hasStoredPassword && CredentialSettingsLogic.normalizedAccount(storedAccount ?? '') === account) {
      return CredentialSaveAction.preserve();
    }
    throw CredentialSettingsError.passwordRequiredForChangedAccount();
  }

  static credentialsForRequest(
    inputAccount: string, inputPassword: string, storedCredentials: Credentials | null
  ): Credentials {
    const action: CredentialSaveAction = CredentialSettingsLogic.saveAction(
      inputAccount, inputPassword, storedCredentials?.account ?? null,
      storedCredentials !== null && storedCredentials.password.length > 0);
    if (action.kind === CredentialSaveActionKind.replace && action.credentials !== null) {
      return action.credentials;
    }
    if (action.kind === CredentialSaveActionKind.preserve) {
      if (storedCredentials === null) {
        throw CredentialSettingsError.passwordRequiredForChangedAccount();
      }
      return new Credentials(
        CredentialSettingsLogic.normalizedAccount(inputAccount), storedCredentials.password);
    }
    throw CredentialSettingsError.accountRequired();
  }

  static normalizedAccount(account: string): string {
    return account.trim();
  }
}

class CachedRoomForecast {
  static readonly ttlMs: number = 5 * 60 * 1000;
  readonly result: RoomForecast;
  readonly fetchedAt: number;

  constructor(result: RoomForecast, fetchedAt: number) {
    this.result = result;
    this.fetchedAt = fetchedAt;
  }
}

class HolidayLoadState {
  private tokensByYear: Map<number, number> = new Map<number, number>();
  private retryByYear: Map<number, number> = new Map<number, number>();
  private nextToken: number = 0;

  begin(year: number, nowMillis: number): number | null {
    const wait: number = (this.retryByYear.get(year) ?? 0) - nowMillis;
    if (this.tokensByYear.has(year) || (wait > 0 && wait <= 24 * HolidayDefaults.failureRetryMs)) {
      return null;
    }
    const token: number = ++this.nextToken;
    this.tokensByYear.set(year, token);
    return token;
  }

  owns(year: number, token: number): boolean { return this.tokensByYear.get(year) === token; }

  retryAfter(year: number, deadline: number): void { this.retryByYear.set(year, deadline); }

  success(year: number): void { this.retryByYear.delete(year); }

  finish(year: number, token: number): void {
    const current: number | undefined = this.tokensByYear.get(year);
    if (current === undefined || current !== token) {
      return;
    }
    this.tokensByYear.delete(year);
  }

  reset(): void {
    this.tokensByYear.clear();
    this.retryByYear.clear();
  }
}

// Cosmetic/general preferences may fail independently. Security consent and
// ASSET remain on their explicit fail-closed paths, never this fallback reader.
class LaunchPreferenceReader {
  private readonly store: PreferencesStore;
  private readonly failed: () => void;
  constructor(store: PreferencesStore, failed: () => void) { this.store = store; this.failed = failed; }
  private async read<T>(work: () => Promise<T>, fallback: T): Promise<T> {
    try { return await work(); } catch (e) { this.failed(); return fallback; }
  }
  getString(key: string): Promise<string | null> {
    return this.read<string | null>((): Promise<string | null> => this.store.getString(key), null);
  }
  getBool(key: string, fallback: boolean): Promise<boolean> {
    return this.read<boolean>((): Promise<boolean> => this.store.getBool(key, fallback), fallback);
  }
  getNumber(key: string, fallback: number): Promise<number> {
    return this.read<number>((): Promise<number> => this.store.getNumber(key, fallback), fallback);
  }
  getNumberArray(key: string): Promise<number[]> {
    return this.read<number[]>((): Promise<number[]> => this.store.getNumberArray(key), []);
  }
}

@ObservedV2
export class AppModel implements CalendarViewportPreloadTarget {
  readonly sharedScheduleStore: SharedScheduleStore = new SharedScheduleStore();
  @Trace personalActivityStore: PersonalActivityStore = new PersonalActivityStore();
  readonly releaseUpdates: ReleaseUpdateSession;
  @Trace localHydrationReady: boolean = false;
  @Trace isSavingAccountSettings: boolean = false;
  @Trace newAssignmentNotice: NewAssignmentNotice | null = null;
  @Trace assignmentMomentCatalog: AssignmentDeadlineItem[] = [];
  @Trace assignmentNoticeEpoch: number = 0;
  private readonly newAssignmentStore: NewAssignmentStore = new NewAssignmentStore('ucloud');
  static readonly favoriteDeadlineLimitMessage: string = '收藏已达 500 条上限，请先取消部分收藏。';
  @Trace colorTheme: ColorThemeState = AppTheme.state;
  private readonly colorThemeStore: ColorThemeStore;
  @Trace selectedSection: AppSection = AppSection.planner;
  @Trace account: string = '';
  @Trace password: string = '';
  @Trace hasSavedPassword: boolean = false;
  @Trace cloudPassword: string = '';
  @Trace hasSavedCloudPassword: boolean = false;
  @Trace useAcademicPasswordForCloud: boolean = false;
  @Trace termID: string = ScheduleDefaults.termID;
  @Trace termStartDate: string = ScheduleDefaults.termStartDate;
  // 自动检测当前学期（对应 Android automaticTermDetectionEnabled）：
  // 开启时获取/刷新课表后用教务返回的学期覆盖本地，关闭时保留手动填写值。
  @Trace automaticTermDetection: boolean = true;
  // 桌面小组件显示偏好（对应 Android widgetShowsLocation/widgetShowsTeacher/widgetCourseLimit）。
  @Trace widgetShowsLocation: boolean = true;
  @Trace widgetShowsTeacher: boolean = true;
  @Trace widgetCourseLimit: number = WidgetCoursePreferences.defaultLimit;
  // 日期详情与生活信息开关：与 Apple/Android/Tauri 默认值保持一致。
  @Trace weatherEnabled: boolean = true;
  @Trace qmplusEnabled: boolean = false;
  @Trace cellularAssistEnabled: boolean = false;
  @Trace almanacEnabled: boolean = true;
  @Trace competitionDeadlinesEnabled: boolean = true;
  @Trace conferenceDeadlinesEnabled: boolean = true;
  @Trace schoolContestNoticesEnabled: boolean = true;
  @Trace summerCampDeadlinesEnabled: boolean = true;
  @Trace hackathonDeadlinesEnabled: boolean = true;
  @Trace customDeadlinesEnabled: boolean = false;
  @Trace customDeadlinesURL: string = '';
  @Trace favoriteDeadlines: PublicDeadlineItem[] = [];
  @Trace campusID: string = '01';
  @Trace queryCampusID: string = '01';
  @Trace selectedSlots: Set<number> = new Set<number>();
  @Trace selectedBuildings: Set<string> = new Set<string>();
  @Trace usePersonalSchedule: boolean = true;
  @Trace excludePastClassroomSlots: boolean = false;
  @Trace private pastClassroomSlots: Set<number> = new Set<number>();
  private readonly classroomSlotsRemovedForTime: Set<number> = new Set<number>();
  private classroomSlotFilterDay: string = '';
  @Trace schedule: ScheduleSnapshot | null = null;
  @Trace gradeTerms: AcademicTerm[] = [];
  @Trace gradeTermID: string = '';
  @Trace gradeRecordType: string = '1';
  @Trace gradeSnapshot: GradeSnapshot | null = null;
  @Trace gradeLoading: boolean = false;
  @Trace gradeError: string = '';
  private gradeOptionsLoaded: boolean = false;
  private gradeRequestRevision: number = 0;
  private gradeCache: Map<string, GradeSnapshot> = new Map<string, GradeSnapshot>();
  private readonly gradeClient: GradeFetching;
  @Trace examTerms: AcademicTerm[] = [];
  @Trace examQueryTermID: string = '';
  @Trace examQuerySnapshot: ExamSchedule | null = null;
  @Trace examQueryLoading: boolean = false;
  @Trace examQueryError: string = '';
  private examQueryRevision: number = 0;
  private examQueryCache: Map<string, ExamSchedule> = new Map<string, ExamSchedule>();
  private readonly examClient: ExamFetching;
  @Trace courseRemovals: CourseRemovalRecord[] = [];
  @Trace isUpdatingCourseRemovals: boolean = false;
  private rawSchedule: ScheduleSnapshot | null = null;
  private scheduleAccount: string = '';
  private courseRemovalsLoaded: boolean = false;
  private readonly courseRemovalStore: CourseRemovalStoring;
  @Trace classroomsCache: ClassroomsCache | null = null;
  @Trace classroomForecastDate: string = '';
  @Trace classroomForecast: RoomForecast | null = null;
  @Trace classroomForecastLoading: boolean = false;
  @Trace classroomForecastFailed: boolean = false;
  @Trace private classroomForecastHolidays: Set<string> = new Set<string>();
  private classroomForecastRevision: number = 0;
  private classroomForecastRequestDay: string = '';
  private classroomForecastRequestKey: string = '';
  private classroomForecastDataDay: string = '';
  private classroomForecastCacheDay: string = '';
  private classroomForecastCache: Map<string, CachedRoomForecast> = new Map<string, CachedRoomForecast>();
  private classroomForecastRequests: Map<string, Promise<RoomForecast>> = new Map<string, Promise<RoomForecast>>();
  private liveClassroomSlots: Set<number> = new Set<number>();
  private liveClassroomBuildings: Set<string> = new Set<string>();
  private liveClassroomCampus: string = '';
  @Trace holidaysByYear: Map<number, HolidaysSnapshot> = new Map<number, HolidaysSnapshot>();
  @Trace holidayToday: DateParts = StrictDates.todayParts();
  @Trace weatherByCampus: Map<string, CampusWeather> = new Map<string, CampusWeather>();
  @Trace weatherErrors: Map<string, string> = new Map<string, string>();
  @Trace loadingWeatherCampuses: Set<string> = new Set<string>();
  @Trace almanacByDate: Map<string, AlmanacInfo> = new Map<string, AlmanacInfo>();
  @Trace almanacErrors: Map<string, string> = new Map<string, string>();
  @Trace loadingAlmanacDates: Set<string> = new Set<string>();
  @Trace publicDeadlinesByDate: Map<string, PublicDeadlineSnapshot> =
    new Map<string, PublicDeadlineSnapshot>();
  @Trace publicDeadlineErrors: Map<string, string> = new Map<string, string>();
  @Trace loadingPublicDeadlineDates: Set<string> = new Set<string>();
  @Trace importantEventsCatalog: PublicDeadlineItem[] = [];
  @Trace importantEventsError: string = '';
  @Trace isLoadingImportantEvents: boolean = false;
  @Trace assignmentDeadlinesByDate: Map<string, AssignmentDeadlineItem[]> =
    new Map<string, AssignmentDeadlineItem[]>();
  @Trace assignmentUnavailableByDate: Map<string, string> = new Map<string, string>();
  @Trace loadingAssignmentDates: Set<string> = new Set<string>();
  @Trace assignmentCatalog: AssignmentDeadlineItem[] = [];
  @Trace assignmentCatalogFetchedAt: string = '';
  @Trace assignmentCatalogLoading: boolean = false;
  @Trace assignmentCatalogError: string = '';
  private assignmentCatalogRevision: number = 0;
  @Trace cloudCourses: UCloudCourse[] = [];
  @Trace cloudCoursesLoading: boolean = false;
  @Trace cloudCoursesError: string = '';
  @Trace cloudCoursesFetchedAt: string = '';
  private cloudCoursesFetchedAtMillis: number = 0;
  private cloudCoursesRevision: number = 0;
  @Trace statusMessage: string = '';
  @Trace classroomStatusMessage: string = '';
  @Trace calendarImportStatusMessage: string = '';
  @Trace isRefreshingSchedule: boolean = false;
  @Trace isRefreshingClassrooms: boolean = false;
  @Trace isImportingCalendar: boolean = false;
  @Trace holidayStatusByYear: Map<number, string> = new Map<number, string>();
  @Trace dailyCourseNotificationsEnabled: boolean = false;
  @Trace dailyCourseNotificationMinutes: number = DailyCourseNotificationSettings.defaultMinutes;
  @Trace dailyCourseNotificationStatusMessage: string = '';
  @Trace preClassNotificationsEnabled: boolean = false;
  @Trace preClassNotificationLeadMinutes: number[] = [10];
  @Trace languageSettingRawValue: string = AppLanguage.system;
  @Trace systemLanguageID: string = AppLanguageInfo.systemLanguage();
  @Trace runtimeMode: AppRuntimeMode;

  readonly slots: SlotMetadata[] = SlotMetadata.defaults;

  private readonly credentialStore: CredentialStoring;
  private readonly scheduleStore: ScheduleStoring;
  private readonly schedulePersistence: SchedulePersistenceCoordinator;
  private readonly scheduleClient: ScheduleFetching;
  private readonly classroomStore: ClassroomStoring;
  private readonly classroomPersistence: ClassroomPersistenceCoordinator;
  private readonly classroomClient: ClassroomFetching;
  private readonly forecastFetch: (campus: string, date: string) => Promise<RoomForecast>;
  private readonly classroomToday: () => DateParts;
  private readonly classroomCurrentMinute: () => number;
  private readonly classroomForecastNow: () => number;
  private readonly holidayStore: HolidayStoring;
  private readonly holidayClient: HolidayFetching;
  private readonly weatherClient: WeatherFetching;
  private readonly calendarDailyInfoClient: CalendarDailyInfoFetching = new CalendarDailyInfoClient();
  private readonly assignmentClient: AssignmentDeadlineFetching;
  private readonly courseDTOStore: CourseDTOCacheStore;
  private courseDTOHydration: Promise<void> | null = null;
  private courseDTOScope: string = '';
  private courseDTOGeneration: number = 0;
  private assignmentCatalogFetchedAtMillis: number = 0;
  private warmCourseRefreshStarted: boolean = false;
  private readonly calendarImporter: CalendarImporting;
  private readonly dailyCourseNotificationScheduler: DailyCourseNotificationScheduling;
  private readonly dailyCourseNotificationAuthorizationTimeoutMs: number;
  private readonly statusMessageAutoDismissMs: number;
  private readonly preferences: PreferencesStore;
  private readonly supportsRuntimeModeSwitching: boolean;
  private readonly holidayLoads: HolidayLoadState = new HolidayLoadState();
  private readonly holidayWrites: Set<Promise<void>> = new Set<Promise<void>>();
  private localDataGeneration: number = 0;
  private scheduleRefreshToken: number = 0;
  private classroomRefreshToken: number = 0;
  private calendarImportToken: number = 0;
  private dailyCourseNotificationRevision: number = 0;
  private dailyCourseNotificationPreferenceWrite: Promise<void> = Promise.resolve();
  private favoriteDeadlinePreferenceWrite: Promise<void> = Promise.resolve();
  private favoriteDeadlineClearGeneration: number = 0;
  private favoriteDeadlineClearInProgress: boolean = false;
  private localDataClearWork: Promise<void> | null = null;
  private languagePreferenceWrite: Promise<void> = Promise.resolve();
  private cellularAssistPreferenceWrite: Promise<void> = Promise.resolve();
  private qmplusPreferenceWrite: Promise<void> = Promise.resolve();
  private qmplusPreferenceRevision: number = 0;
  private qmplusClearGeneration: number = 0;
  private qmplusOffSafetyLatch: boolean = false;
  private cellularAssistRevision: number = 0;
  private cellularAssistClearGeneration: number = 0;
  private committedCellularAssistEnabled: boolean = false;
  private cellularAssistOffSafetyLatch: boolean = false;
  private languageSettingRevision: number = 0;
  private committedLanguageRevision: number = 0;
  private languageWidgetRevision: number = 0;
  private languageWidgetAcknowledgedRevision: number = 0;
  private languageNotificationAcknowledgedRevision: number = 0;
  private languageClearGeneration: number = 0;
  private committedLanguageSetting: AppLanguage = AppLanguage.system;
  private statusMessageRevision: number = 0;
  private statusMessageDismissTimer: number | null = null;
  private savedCredentialAccount: string | null = null;
  private credentialDraftRevision: number = 0;
  private accountSettingsSaveWork: Promise<boolean> | null = null;
  private launched: boolean = false;
  private launchPromise: Promise<void> | null = null;
  private readonly preferencesName: string;
  private readonly classroomRefreshTokens: Map<string, number> = new Map<string, number>();
  private weatherRevision: number = 0;
  private weatherDay: string = '';
  @Trace calendarDailyInfoRevision: number = 0;
  private assignmentMarkerLoadingDates: Set<string> = new Set<string>();
  private deadlineMarkerLoadingDates: Set<string> = new Set<string>();
  private publicDeadlinePrewarmInFlight: Promise<void> | null = null;
  private importantEventsLoaded: boolean = false;
  private importantEventsRevision: number = 0;
  private publicDeadlinePreferencesLoaded: boolean = false;
  // 每日课程摘要对账门控（BUG-050 修复）：当日已对账且无变化时不再全量重排提醒。
  private dailyCourseNotificationReconciledDay: string = '';
  private dailyCourseNotificationReconciledTimezoneOffset: number | null = null;
  private dailyCourseNotificationDirty: boolean = true;
  private courseReminderNextFireEpochMs: number | null = null;
  private courseReminderRetryTimer: number | null = null;
  private courseReminderRetryNotBefore: number = 0;

  constructor(
    runtimeMode: AppRuntimeMode = AppRuntimeMode.live(),
    credentialStore: CredentialStoring = new AssetCredentialStore(),
    scheduleStore: ScheduleStoring = new FileScheduleStore(),
    scheduleClient: ScheduleFetching = new SJDScheduleClient(),
    classroomStore: ClassroomStoring = new FileClassroomStore(),
    classroomClient: ClassroomFetching = new TodayClassroomClient(),
    holidayStore: HolidayStoring = new FileHolidayStore(),
    holidayClient: HolidayFetching = new HolidayClient(),
    calendarImporter: CalendarImporting = new HarmonyCalendarImporter(),
    dailyCourseNotificationScheduler: DailyCourseNotificationScheduling = new HarmonyReminderScheduler(),
    preferencesName: string = 'where-to-study',
    weatherClient: WeatherFetching = new UAPIWeatherClient(),
    assignmentClient: AssignmentDeadlineFetching = new UCloudAssignmentClient(),
    preferencesStore: PreferencesStore | null = null,
    courseRemovalStore: CourseRemovalStoring = new FileCourseRemovalStore(),
    gradeClient: GradeFetching = new SJDGradeClient(),
    examClient: ExamFetching = new SJDExamClient(),
    courseDTOStore: CourseDTOCacheStore = new CourseDTOCacheStore(),
    forecastFetch: (campus: string, date: string) => Promise<RoomForecast> = CampusPublicClient.forecast,
    classroomToday: () => DateParts = StrictDates.todayParts,
    classroomCurrentMinute: () => number = (): number => CampusServiceHours.currentMinute(Date.now()),
    classroomForecastNow: () => number = Date.now
  ) {
    this.runtimeMode = runtimeMode;
    this.supportsRuntimeModeSwitching = !runtimeMode.isSample;
    this.credentialStore = credentialStore;
    this.scheduleStore = scheduleStore;
    this.courseRemovalStore = courseRemovalStore;
    this.schedulePersistence = new SchedulePersistenceCoordinator(scheduleStore);
    this.scheduleClient = scheduleClient;
    this.gradeClient = gradeClient;
    this.examClient = examClient;
    this.courseDTOStore = courseDTOStore;
    this.classroomStore = classroomStore;
    this.classroomPersistence = new ClassroomPersistenceCoordinator(classroomStore);
    this.classroomClient = classroomClient;
    this.forecastFetch = forecastFetch;
    this.classroomToday = classroomToday;
    this.classroomCurrentMinute = classroomCurrentMinute;
    this.classroomForecastNow = classroomForecastNow;
    this.holidayStore = holidayStore;
    this.holidayClient = holidayClient;
    this.weatherClient = weatherClient;
    this.assignmentClient = assignmentClient;
    this.assignmentClient.observeCatalogPublications?.((credentials: Credentials): AssignmentCatalogPublicationSink =>
      this.assignmentPublicationSink(credentials));
    this.calendarImporter = calendarImporter;
    this.dailyCourseNotificationScheduler = dailyCourseNotificationScheduler;
    this.dailyCourseNotificationAuthorizationTimeoutMs = 8000;
    this.statusMessageAutoDismissMs = 4000;
    this.preferencesName = preferencesName;
    this.preferences = preferencesStore ?? new PreferencesStore(preferencesName);
    this.releaseUpdates = new ReleaseUpdateSession(this.preferences);
    this.colorThemeStore = new ColorThemeStore(this.colorTheme, this.preferences);
  }

  // 与 iOS 端 AppModel.init 对应的冷启动引导（RootView.aboutToAppear 调用一次）。
  // iOS 端为同步加载，鸿蒙端存储均为异步，因此集中在 launch() 串行完成。
  async launch(): Promise<void> {
    if (this.launchPromise !== null) {
      return this.launchPromise;
    }
    const generation: number = this.localDataGeneration;
    const draftRevision: number = this.credentialDraftRevision;
    this.launchPromise = this.performLaunch().catch(async (): Promise<void> => {
      if (generation !== this.localDataGeneration || this.localDataClearWork !== null) { return; }
      // A nonessential preference failure cannot hide the last valid local
      // schedule. Unexpected failures remain visible and never authorize QM.
      this.localHydrationReady = false;
      this.qmplusEnabled = false;
      await this.loadCredentials(draftRevision, generation);
      await this.loadSchedule();
      await this.loadClassrooms();
      this.synchronizeSelectedSlots();
      throw new Error('数据暂时无法读取。');
    });
    return this.launchPromise;
  }

  private async performLaunch(): Promise<void> {
    if (this.launched) {
      return;
    }
    this.launched = true;
    const dataGeneration: number = this.localDataGeneration;
    const draftRevision: number = this.credentialDraftRevision;
    const languageGeneration: number = this.languageClearGeneration;
    const languageRevision: number = this.languageSettingRevision;
    const cellularGeneration: number = this.cellularAssistClearGeneration;
    const cellularRevision: number = this.cellularAssistRevision;
    const qmplusGeneration: number = this.qmplusClearGeneration;
    const qmplusRevision: number = this.qmplusPreferenceRevision;
    const preferences: LaunchPreferenceReader = new LaunchPreferenceReader(this.preferences, (): void => {
      this.statusMessage = '数据暂时无法读取。';
    });
    // BUG-039 修复：UI 测试偏好域每次启动清空，避免跨测试残留状态。
    await this.prepareForLaunch();
    await this.restoreColorTheme();
    if (!this.isSampleMode()) { await this.restoreQMplusPreference(qmplusGeneration, qmplusRevision); }
    const savedTermID: string | null = await preferences.getString('termID');
    const savedTermStart: string | null = await preferences.getString('termStartDate');
    const savedCampusID: string | null = await preferences.getString('campusID');
    const savedLanguage: string | null = await preferences.getString('appLanguage');
    const notificationsEnabled: boolean = await preferences.getBool(
      DailyCourseNotificationSettings.enabledKey, false);
    this.dailyCourseNotificationMinutes = DailyCourseNotificationSettings.normalizeMinutes(
      await preferences.getNumber(DailyCourseNotificationSettings.minutesKey,
        DailyCourseNotificationSettings.defaultMinutes));
    this.preClassNotificationsEnabled = await preferences.getBool(PreClassNotificationSettings.enabledKey, false);
    this.preClassNotificationLeadMinutes = PreClassNotificationSettings.normalized(
      await preferences.getNumberArray(PreClassNotificationSettings.minutesKey));
    this.automaticTermDetection = await preferences.getBool('automaticTermDetection', true);
    this.widgetShowsLocation = await preferences.getBool('widgetShowsLocation', true);
    this.widgetShowsTeacher = await preferences.getBool('widgetShowsTeacher', true);
    this.widgetCourseLimit = Math.min(Math.max(
      await preferences.getNumber('widgetCourseLimit', WidgetCoursePreferences.defaultLimit),
      1), WidgetCoursePreferences.maximumLimit);
    this.weatherEnabled = await preferences.getBool('weatherEnabled', true);
    const savedCellularAssist: boolean = await preferences.getBool(CellularAssist.preferenceKey, false);
    this.almanacEnabled = await preferences.getBool('almanacEnabled', true);
    this.competitionDeadlinesEnabled = await preferences.getBool(
      'competitionDeadlinesEnabled', true);
    this.conferenceDeadlinesEnabled = await preferences.getBool(
      'conferenceDeadlinesEnabled', true);
    this.schoolContestNoticesEnabled = await preferences.getBool(
      'schoolContestNoticesEnabled', true);
    this.summerCampDeadlinesEnabled = await preferences.getBool(
      'summerCampDeadlinesEnabled', true);
    this.hackathonDeadlinesEnabled = await preferences.getBool(
      'hackathonDeadlinesEnabled', true);
    this.customDeadlinesEnabled = await preferences.getBool('customDeadlinesEnabled', false);
    this.customDeadlinesURL = (await preferences.getString('customDeadlinesURL') ?? '').trim();
    try { await this.restoreFavoriteDeadlines(); } catch (e) {
      this.statusMessage = '数据暂时无法读取。';
    }
    this.publicDeadlinePreferencesLoaded = true;
    this.prewarmPublicDeadlines();
    if (languageGeneration === this.languageClearGeneration &&
      languageRevision === this.languageSettingRevision && this.localDataClearWork === null) {
      this.languageSettingRawValue = AppLanguageInfo.normalize(savedLanguage);
      this.committedLanguageSetting = this.languageSetting();
      this.systemLanguageID = AppLanguageInfo.systemLanguage();
    }
    if (cellularGeneration === this.cellularAssistClearGeneration &&
      cellularRevision === this.cellularAssistRevision && this.localDataClearWork === null &&
      !this.cellularAssistOffSafetyLatch) {
      this.cellularAssistEnabled = savedCellularAssist;
      this.committedCellularAssistEnabled = savedCellularAssist;
      CellularAssist.enabled = savedCellularAssist;
    }
    if (this.automaticTermDetection) {
      const suggested: SemesterSuggestion = SemesterLogic.suggestCurrentPeriod();
      this.termID = suggested.termID;
      this.termStartDate = suggested.termStartDate;
    } else {
      this.termID = savedTermID !== null && savedTermID.length > 0 ? savedTermID : ScheduleDefaults.termID;
      this.termStartDate = savedTermStart !== null && savedTermStart.length > 0 ?
        savedTermStart : ScheduleDefaults.termStartDate;
    }
    this.campusID = savedCampusID !== null && savedCampusID.length > 0 ? savedCampusID : '01';
    this.queryCampusID = this.campusID;
    this.dailyCourseNotificationsEnabled = notificationsEnabled;
    await this.loadCredentials(draftRevision, dataGeneration);
    if (!this.isSampleMode() && this.hasSavedPassword) {
      try { await this.assignmentCredentialsForRequest(); } catch (e) {
        this.statusMessage = '数据暂时无法读取。';
      }
    }
    await this.loadSchedule();
    this.refreshScheduleAutomaticallyAtLaunch();
    await this.loadClassrooms();
    this.synchronizeSelectedSlots();
    this.localHydrationReady = dataGeneration === this.localDataGeneration && this.localDataClearWork === null &&
      SemesterLogic.isValidTermID(this.termID);
    this.prefetchCurrentYearCalendarMarkers();
    if (!this.isSampleMode() && this.hasSavedPassword && !this.warmCourseRefreshStarted) {
      this.warmCourseRefreshStarted = true;
      this.loadCloudCourseDirectory(true).catch(() => {});
      this.loadAssignmentCatalog(true).catch(() => {});
    }
    this.refreshHolidayYears();
    // 冷启动总是对账一次，即使开关已关闭也能移除旧批次。
    this.reconcileDailyCourseNotifications(false);
  }

  private prefetchCurrentYearCalendarMarkers(): void {
    const year: number = StrictDates.todayParts().year;
    const dayCount: number = StrictDates.isLeapYear(year) ? 366 : 365;
    const firstDay: DateParts = new DateParts(year, 1, 1);
    const days: DateParts[] = [];
    for (let offset = 0; offset < dayCount; offset++) {
      days.push(StrictDates.addDays(firstDay, offset));
    }
    this.prefetchCalendarMarkers(days);
  }

  private async prepareForLaunch(): Promise<void> {
    if (this.preferencesName.startsWith('ui-tests')) {
      try {
        await this.preferences.clearAll();
      } catch (e) {
        // 清空失败不阻断启动。
      }
    }
  }

  // ---------- 派生状态 ----------

  isSampleMode(): boolean {
    return this.runtimeMode.isSample;
  }

  isReviewDemo(): boolean {
    return this.runtimeMode.isReviewDemo;
  }

  canExitSampleMode(): boolean {
    return this.isSampleMode() && this.supportsRuntimeModeSwitching;
  }

  canEnterReviewDemo(): boolean {
    return this.supportsRuntimeModeSwitching && !this.isSampleMode() && !this.isImportingCalendar;
  }

  canPreserveSavedPassword(): boolean {
    return this.hasSavedPassword &&
      CredentialSettingsLogic.normalizedAccount(this.account) ===
      CredentialSettingsLogic.normalizedAccount(this.savedCredentialAccount ?? '');
  }

  selectedCampusName(): string {
    return this.queryCampusID === '04' ? '沙河' : '西土城';
  }

  languageSetting(): AppLanguage {
    return AppLanguageInfo.normalize(this.languageSettingRawValue);
  }

  resolvedLanguage(): AppLanguage {
    return AppLanguageInfo.resolved(this.languageSetting(), this.systemLanguageID);
  }

  text(source: string): string {
    return AppLocalization.text(source, this.languageSetting(), this.systemLanguageID);
  }

  refreshSystemLanguage(): void {
    const current: string = AppLanguageInfo.systemLanguage();
    if (current !== this.systemLanguageID) {
      const previous: AppLanguage = this.resolvedLanguage();
      this.systemLanguageID = current;
      if (this.resolvedLanguage() !== previous) {
        this.synchronizeWidgetSchedule();
        this.dailyCourseNotificationDirty = true;
        this.reconcileDailyCourseNotifications(false);
      }
    }
  }

  personalActivitiesOn(date: DateParts): PersonalActivity[] {
    return this.isSampleMode() ? [] : this.personalActivityStore.on(date);
  }

  savePersonalActivity(id: string | null, draft: PersonalActivityDraft): Promise<PersonalActivity> {
    if (this.isSampleMode() || this.localDataClearWork !== null) {
      return Promise.reject(new Error('活动保存失败'));
    }
    return this.personalActivityStore.save(id, draft);
  }

  removePersonalActivity(id: string): Promise<void> {
    if (this.isSampleMode() || this.localDataClearWork !== null) {
      return Promise.reject(new Error('活动删除失败'));
    }
    return this.personalActivityStore.remove(id);
  }

  todayCourses(): Course[] {
    return this.coursesOn(StrictDates.todayParts());
  }

  tomorrowCourses(): Course[] {
    return this.coursesOn(StrictDates.addDays(StrictDates.todayParts(), 1));
  }

  courseTimeText(course: Course): string {
    return course.eventKind === 'exam' && !ScheduleLogic.hasTime(course) ? this.text('无时间') : course.timeRange;
  }

  coursesOn(date: DateParts): Course[] {
    if (this.schedule === null) {
      return [];
    }
    const termStart: DateParts | null = StrictDates.parseDateString(this.schedule.termStartDate);
    if (termStart === null) {
      return [];
    }
    return ScheduleLogic.effectiveCoursesOn(date, this.schedule);
  }

  weekNumberOn(date: DateParts): number | null {
    if (this.schedule === null) {
      return null;
    }
    const termStart: DateParts | null = StrictDates.parseDateString(this.schedule.termStartDate);
    if (termStart === null) {
      return null;
    }
    const week: number = ScheduleLogic.weekNumber(date, termStart);
    let maximumWeek: number = 0;
    for (const course of this.schedule.courses) {
      for (const number of course.weekNumbers) {
        maximumWeek = Math.max(maximumWeek, number);
      }
    }
    return week >= 1 && week <= maximumWeek ? week : null;
  }

  personalBusySlots(): Set<number> {
    if (this.schedule === null) {
      return new Set<number>();
    }
    const termStart: DateParts | null = StrictDates.parseDateString(this.schedule.termStartDate);
    if (termStart === null) {
      return new Set<number>();
    }
    return ScheduleLogic.effectiveBusySlots(this.classroomQueryDate(), this.schedule);
  }

  classroomQueryDate(): DateParts {
    return StrictDates.parseDateString(this.classroomForecastDate) ?? this.classroomToday();
  }

  classroomDateOptions(): string[] {
    return ClassroomForecastCalendar.dates(this.classroomToday(), this.classroomForecastHolidays);
  }

  synchronizeClassroomQueryDay(): void {
    if (this.isSampleMode()) { return; }
    const dates: string[] = this.classroomDateOptions();
    if (this.classroomForecastDate.length === 0) {
      this.removeSelectedBusySlots();
      this.synchronizePastClassroomSlots();
      this.refreshClassroomsIfNeeded();
    } else if (!dates.slice(1).includes(this.classroomForecastDate)) {
      this.selectClassroomDate(dates[0]);
    } else if (this.classroomForecastRequestDay !== dates[0]) {
      this.refreshClassroomForecast(false);
    }
  }

  selectClassroomDate(date: string): void {
    if (this.isSampleMode()) { return; }
    const dates: string[] = this.classroomDateOptions();
    const future: string = dates.slice(1).includes(date) ? date : '';
    if (future === this.classroomForecastDate) { return; }
    if (future.length === 0) {
      this.resetClassroomForecast();
      this.selectedSlots = new Set<number>(this.liveClassroomSlots);
      this.selectedBuildings = this.liveClassroomCampus === this.queryCampusID ?
        new Set<string>(this.liveClassroomBuildings) : new Set<string>();
      this.removeSelectedBusySlots();
      this.synchronizePastClassroomSlots();
      this.updateClassroomRefreshState();
      this.refreshClassroomsIfNeeded();
      return;
    }
    const enteringForecast: boolean = this.classroomForecastDate.length === 0;
    if (enteringForecast) {
      this.synchronizePastClassroomSlots();
      this.liveClassroomSlots = new Set<number>(this.selectedSlots);
      this.liveClassroomBuildings = new Set<string>(this.selectedBuildings);
      this.liveClassroomCampus = this.queryCampusID;
      for (const slot of this.classroomSlotsRemovedForTime) { this.selectedSlots.add(slot); }
    }
    this.classroomForecastDate = future;
    this.removeSelectedBusySlots();
    this.refreshClassroomForecast(false);
  }

  private removeSelectedBusySlots(): void {
    if (!this.usePersonalSchedule) { return; }
    const busy: Set<number> = this.personalBusySlots();
    this.selectedSlots = new Set<number>(Array.from(this.selectedSlots).filter((slot: number): boolean => !busy.has(slot)));
  }

  private resetClassroomForecast(): void {
    this.classroomForecastRevision++;
    this.classroomForecastDate = '';
    this.classroomForecast = null;
    this.classroomForecastLoading = false;
    this.classroomForecastFailed = false;
    this.classroomForecastRequestDay = '';
    this.classroomForecastRequestKey = '';
    this.classroomForecastDataDay = '';
  }

  private applyClassroomForecast(result: RoomForecast, day: string, knownBuildings: string[]): void {
    const includeAll: boolean = knownBuildings.every((building: string): boolean => this.selectedBuildings.has(building));
    this.classroomForecastDataDay = day;
    this.classroomForecast = result;
    if (includeAll) { this.selectedBuildings = new Set<string>(this.campusBuildings()); }
  }

  async refreshClassroomForecast(force: boolean = true): Promise<void> {
    const date: string = this.classroomForecastDate;
    if (date.length === 0 || this.isSampleMode()) { return; }
    const dates: string[] = this.classroomDateOptions();
    const day: string = dates[0];
    if (!dates.slice(1).includes(date)) {
      this.selectClassroomDate(day);
      return;
    }
    const campus: string = this.selectedCampusName();
    const key: string = [day, campus, date].join('/');
    if (this.classroomForecastLoading && this.classroomForecastRequestKey === key) { return; }
    if (this.classroomForecastCacheDay !== day) {
      this.classroomForecastCacheDay = day;
      this.classroomForecastCache.clear();
      this.classroomForecastRequests.clear();
    }
    const revision: number = ++this.classroomForecastRevision;
    const generation: number = this.localDataGeneration;
    const knownBuildings: string[] = this.campusBuildings();
    this.classroomForecastRequestDay = day;
    this.classroomForecastRequestKey = key;
    this.classroomForecastFailed = false;
    const cached: CachedRoomForecast | undefined = this.classroomForecastCache.get(key);
    if (cached !== undefined) {
      this.applyClassroomForecast(cached.result, day, knownBuildings);
      const age: number = this.classroomForecastNow() - cached.fetchedAt;
      if (!force && age >= 0 && age < CachedRoomForecast.ttlMs && !this.classroomForecastRequests.has(key)) {
        this.classroomForecastLoading = false;
        return;
      }
    } else if (this.currentClassroomForecast() === null) {
      this.classroomForecast = null;
      this.classroomForecastDataDay = '';
    }
    this.classroomForecastLoading = true;
    const validDay: () => boolean = (): boolean => generation === this.localDataGeneration &&
      day === this.classroomTodayString() && this.classroomForecastCacheDay === day;
    const current: () => boolean = (): boolean => validDay() && revision === this.classroomForecastRevision &&
      this.classroomForecastDate === date && this.selectedCampusName() === campus;
    let request: Promise<RoomForecast> | undefined = this.classroomForecastRequests.get(key);
    try {
      if (request === undefined) {
        request = this.forecastFetch(campus, date);
        this.classroomForecastRequests.set(key, request);
      }
      const result: RoomForecast = await request;
      if (!validDay()) { return; }
      if (result.campus !== campus || result.date !== date) { throw new Error('空教室预测暂不可用'); }
      if (result.holiday) {
        this.classroomForecastHolidays.add(date);
        for (const cachedKey of this.classroomForecastCache.keys()) {
          if (cachedKey.endsWith('/' + date)) { this.classroomForecastCache.delete(cachedKey); }
        }
        if (this.classroomForecastDate === date) { this.selectClassroomDate(day); }
        return;
      }
      if (!this.classroomDateOptions().slice(1).includes(date)) { return; }
      this.classroomForecastCache.set(key, new CachedRoomForecast(result, this.classroomForecastNow()));
      if (current()) { this.applyClassroomForecast(result, day, knownBuildings); }
    } catch (e) {
      if (current()) { this.classroomForecastFailed = true; }
    } finally {
      if (this.classroomForecastRequests.get(key) === request) { this.classroomForecastRequests.delete(key); }
      if (revision === this.classroomForecastRevision) { this.classroomForecastLoading = false; }
    }
  }

  currentClassroomForecast(): RoomForecast | null {
    const result: RoomForecast | null = this.classroomForecast;
    return result !== null && this.classroomForecastDataDay === this.classroomTodayString() &&
      this.classroomDateOptions().slice(1).includes(result.date) && result.date === this.classroomForecastDate &&
      result.campus === this.selectedCampusName() ? result : null;
  }

  currentClassroomsCache(): ClassroomsCache | null {
    const cache: ClassroomsCache | null = this.classroomsCache;
    return this.isSampleMode() || cache?.targetDate === this.classroomTodayString() ? cache : null;
  }

  currentCampusClassroom(): CampusClassrooms | null {
    const cache: ClassroomsCache | null = this.currentClassroomsCache();
    return ClassroomCacheLogic.campus(cache, cache?.targetDate ?? '', this.queryCampusID);
  }

  classroomResultSource(): string {
    if (this.isSampleMode()) { return ''; }
    if (this.classroomForecastDate.length > 0) {
      return (this.currentClassroomForecast()?.rooms.length ?? 0) > 0 ? '推测' : '';
    }
    return this.currentCampusClassroom()?.realtime === true ? '真实数据' : '';
  }

  classroomResultsAvailable(): boolean {
    if (this.classroomForecastDate.length > 0) {
      return !this.classroomForecastLoading && (this.currentClassroomForecast()?.rooms.length ?? 0) > 0;
    }
    return !this.isRefreshingClassrooms && this.currentCampusClassroom() !== null;
  }

  classroomFetchedAt(): string {
    if (this.isSampleMode() || this.classroomForecastDate.length > 0) { return ''; }
    const campus: CampusClassrooms | null = this.currentCampusClassroom();
    if (campus?.realtime !== true) { return ''; }
    const time: number | null = StrictDates.parseFetchedAt(campus.fetchedAt);
    return time === null ? '' : StrictDates.formatFetchedAt(time).replace('T', ' ');
  }

  campusRooms(): Classroom[] {
    if (this.classroomForecastDate.length > 0) {
      return this.currentClassroomForecast()?.rooms ?? [];
    }
    return this.currentCampusClassroom()?.rooms ?? [];
  }

  campusBuildings(): string[] {
    const configured: string[] = ClassroomDefaults.buildings(this.queryCampusID);
    if (configured.length > 0 && this.classroomForecastDate.length === 0) {
      return configured;
    }
    const seen: Set<string> = new Set<string>(configured);
    for (const room of this.campusRooms()) {
      seen.add(room.building);
    }
    const result: string[] = [];
    for (const building of seen) {
      result.push(building);
    }
    result.sort();
    return result;
  }

  matchingRooms(): Classroom[] {
    if (this.selectedBuildings.size === 0 || this.selectedSlots.size === 0) {
      return [];
    }
    const result: Classroom[] = [];
    for (const room of this.campusRooms()) {
      let allSlotsAvailable: boolean = true;
      for (const slot of this.selectedSlots) {
        if (!room.availableSlots.includes(slot)) {
          allSlotsAvailable = false;
          break;
        }
      }
      if (this.selectedBuildings.has(room.building) && allSlotsAvailable) {
        result.push(room);
      }
    }
    result.sort((lhs: Classroom, rhs: Classroom) => {
      if (lhs.building !== rhs.building) {
        return lhs.building < rhs.building ? -1 : 1;
      }
      return lhs.room < rhs.room ? -1 : (lhs.room > rhs.room ? 1 : 0);
    });
    return result;
  }

  // ---------- 筛选交互 ----------

  isPastClassroomSlot(slot: number): boolean {
    return this.excludePastClassroomSlots && this.classroomForecastDate.length === 0 && this.pastClassroomSlots.has(slot);
  }

  setExcludePastClassroomSlots(enabled: boolean): void {
    if (this.classroomForecastDate.length > 0) { return; }
    this.excludePastClassroomSlots = enabled;
    if (!enabled) {
      this.pastClassroomSlots.clear();
      this.classroomSlotsRemovedForTime.clear();
      this.classroomSlotFilterDay = '';
    }
    this.synchronizePastClassroomSlots();
  }

  synchronizePastClassroomSlots(): void {
    if (!this.excludePastClassroomSlots || this.classroomForecastDate.length > 0) { return; }
    const day: string = this.classroomTodayString();
    if (this.classroomSlotFilterDay.length > 0 && this.classroomSlotFilterDay !== day) {
      const busy: Set<number> = this.usePersonalSchedule ? this.personalBusySlots() : new Set<number>();
      for (const slot of this.classroomSlotsRemovedForTime) {
        if (!busy.has(slot)) { this.selectedSlots.add(slot); }
      }
      this.classroomSlotsRemovedForTime.clear();
    }
    this.classroomSlotFilterDay = day;
    const minute: number = this.classroomCurrentMinute();
    const past: Set<number> = new Set<number>();
    for (const slot of this.slots) {
      const end: number | null = AcademicTime.minute(slot.end);
      if (end === null || end > minute) { continue; }
      past.add(slot.index);
      if (this.selectedSlots.delete(slot.index)) { this.classroomSlotsRemovedForTime.add(slot.index); }
    }
    if (past.size !== this.pastClassroomSlots.size ||
      Array.from(past).some((slot: number): boolean => !this.pastClassroomSlots.has(slot))) {
      this.pastClassroomSlots = past;
    }
  }

  toggleSlot(slot: number): void {
    this.synchronizePastClassroomSlots();
    if (this.isPastClassroomSlot(slot) || (this.usePersonalSchedule && this.personalBusySlots().has(slot))) {
      return;
    }
    if (this.selectedSlots.has(slot)) {
      this.selectedSlots.delete(slot);
    } else {
      this.selectedSlots.add(slot);
    }
    if (this.classroomForecastDate.length === 0) { this.classroomSlotsRemovedForTime.delete(slot); }
  }

  setUsePersonalSchedule(enabled: boolean): void {
    this.usePersonalSchedule = enabled;
    const busy: Set<number> = this.personalBusySlots();
    for (const slot of busy) {
      if (enabled) {
        this.selectedSlots.delete(slot);
        if (this.classroomForecastDate.length === 0) { this.classroomSlotsRemovedForTime.delete(slot); }
      } else {
        this.selectedSlots.add(slot);
      }
    }
    this.synchronizePastClassroomSlots();
  }

  selectFreeSlots(): void {
    const all: Set<number> = new Set<number>();
    for (const slot of this.slots) {
      all.add(slot.index);
    }
    if (this.usePersonalSchedule) {
      const busy: Set<number> = this.personalBusySlots();
      for (const slot of busy) {
        all.delete(slot);
      }
    }
    this.selectedSlots = all;
    if (this.classroomForecastDate.length === 0) { this.classroomSlotsRemovedForTime.clear(); }
    this.synchronizePastClassroomSlots();
  }

  clearSelectedSlots(): void {
    this.selectedSlots.clear();
    if (this.classroomForecastDate.length === 0) { this.classroomSlotsRemovedForTime.clear(); }
  }

  toggleBuilding(building: string): void {
    if (this.selectedBuildings.has(building)) {
      this.selectedBuildings.delete(building);
    } else {
      this.selectedBuildings.add(building);
    }
  }

  selectQueryCampus(id: string): void {
    if (this.queryCampusID === id) {
      return;
    }
    this.queryCampusID = id;
    this.selectedBuildings.clear();
    if (!this.isSampleMode()) {
      this.updateClassroomRefreshState();
      this.classroomStatusMessage = this.isRefreshingClassrooms ? '正在获取当天空教室…' : '';
    }
    if (this.classroomForecastDate.length > 0) {
      this.classroomForecast = null;
      this.refreshClassroomForecast(false);
    } else if (!this.isSampleMode()) {
      this.refreshClassroomsIfNeeded();
    }
  }

  // ---------- 示例模式 ----------

  enterReviewDemo(): void {
    if (!this.canEnterReviewDemo()) {
      return;
    }
    this.invalidatePendingOperations();
    this.localHydrationReady = false;
    this.cancelDailyCourseNotifications().catch(() => {});
    this.releaseUpdates.setContext(false, false);
    this.runtimeMode = AppRuntimeMode.sample(true);
    this.qmplusPreferenceRevision++;
    this.qmplusEnabled = false;

    this.account = '';
    this.password = '';
    this.updateSavedCredentialState(null);
    const sampleSchedule: ScheduleSnapshot = SampleData.schedule();
    this.schedule = sampleSchedule;
    this.synchronizeWidgetSchedule();
    this.classroomsCache = SampleData.classrooms();
    this.termID = sampleSchedule.termID;
    this.termStartDate = sampleSchedule.termStartDate;
    this.campusID = '01';
    this.queryCampusID = '01';
    this.selectedBuildings.clear();
    this.usePersonalSchedule = true;
    this.synchronizeSelectedSlots();
    this.resetWeatherState();
    this.resetCalendarDailyInfoState();
    this.loadWeather(this.queryCampusID);
    this.holidaysByYear.clear();
    this.holidayStatusByYear.clear();
    this.holidayLoads.reset();
    const year: number = StrictDates.todayParts().year;
    const sampleHolidays: HolidaysSnapshot | null = SampleData.holidaysOrNull(year);
    if (sampleHolidays !== null) {
      this.holidaysByYear.set(year, sampleHolidays);
    }
    this.dailyCourseNotificationsEnabled = false;
    this.preClassNotificationsEnabled = false;
    this.statusMessage = '正在展示内置示例课表，未连接北邮服务';
    this.classroomStatusMessage = '正在展示内置示例空教室，未连接北邮服务';
    this.calendarImportStatusMessage = '';
    this.dailyCourseNotificationStatusMessage = '';
  }

  exitReviewDemo(): void {
    if (!this.canExitSampleMode()) {
      return;
    }
    this.invalidatePendingOperations();
    this.runtimeMode = AppRuntimeMode.live();
    this.account = '';
    this.password = '';
    this.schedule = null;
    this.classroomsCache = null;
    this.resetWeatherState();
    this.resetCalendarDailyInfoState();
    this.holidaysByYear.clear();
    this.holidayStatusByYear.clear();
    this.holidayLoads.reset();
    this.statusMessage = '';
    this.classroomStatusMessage = '';
    this.calendarImportStatusMessage = '';
    this.dailyCourseNotificationStatusMessage = '';
    this.dailyCourseNotificationDirty = true;
    const work: Promise<void> = this.restorePersistedSettings();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  private async restorePersistedSettings(): Promise<void> {
    this.localHydrationReady = false;
    const dataGeneration: number = this.localDataGeneration;
    const draftRevision: number = this.credentialDraftRevision;
    try {
      const preferences: LaunchPreferenceReader = new LaunchPreferenceReader(this.preferences, (): void => {
        this.statusMessage = '数据暂时无法读取。';
      });
      const languageGeneration: number = this.languageClearGeneration;
      const languageRevision: number = this.languageSettingRevision;
      const cellularGeneration: number = this.cellularAssistClearGeneration;
      const cellularRevision: number = this.cellularAssistRevision;
      const qmplusGeneration: number = this.qmplusClearGeneration;
      const qmplusRevision: number = this.qmplusPreferenceRevision;
      await this.dailyCourseNotificationPreferenceWrite.catch(() => {});
      await this.languagePreferenceWrite.catch(() => {});
      await this.cellularAssistPreferenceWrite.catch(() => {});
      await this.restoreColorTheme();
      await this.restoreQMplusPreference(qmplusGeneration, qmplusRevision);
      const savedTermID: string | null = await preferences.getString('termID');
      const savedTermStart: string | null = await preferences.getString('termStartDate');
      const savedCampusID: string | null = await preferences.getString('campusID');
      const savedLanguage: string | null = await preferences.getString('appLanguage');
      const notificationsEnabled: boolean = await preferences.getBool(
        DailyCourseNotificationSettings.enabledKey, false);
      this.dailyCourseNotificationMinutes = DailyCourseNotificationSettings.normalizeMinutes(
        await preferences.getNumber(DailyCourseNotificationSettings.minutesKey,
          DailyCourseNotificationSettings.defaultMinutes));
      this.preClassNotificationsEnabled = await preferences.getBool(PreClassNotificationSettings.enabledKey, false);
      this.preClassNotificationLeadMinutes = PreClassNotificationSettings.normalized(
        await preferences.getNumberArray(PreClassNotificationSettings.minutesKey));
      this.automaticTermDetection = await preferences.getBool('automaticTermDetection', true);
      this.widgetShowsLocation = await preferences.getBool('widgetShowsLocation', true);
      this.widgetShowsTeacher = await preferences.getBool('widgetShowsTeacher', true);
      this.widgetCourseLimit = Math.min(Math.max(
        await preferences.getNumber('widgetCourseLimit', WidgetCoursePreferences.defaultLimit),
        1), WidgetCoursePreferences.maximumLimit);
      this.weatherEnabled = await preferences.getBool('weatherEnabled', true);
      const savedCellularAssist: boolean = await preferences.getBool(CellularAssist.preferenceKey, false);
      this.almanacEnabled = await preferences.getBool('almanacEnabled', true);
      this.competitionDeadlinesEnabled = await preferences.getBool(
        'competitionDeadlinesEnabled', true);
      this.conferenceDeadlinesEnabled = await preferences.getBool(
        'conferenceDeadlinesEnabled', true);
      this.schoolContestNoticesEnabled = await preferences.getBool(
        'schoolContestNoticesEnabled', true);
      this.summerCampDeadlinesEnabled = await preferences.getBool(
        'summerCampDeadlinesEnabled', true);
      this.hackathonDeadlinesEnabled = await preferences.getBool(
        'hackathonDeadlinesEnabled', true);
      this.customDeadlinesEnabled = await preferences.getBool('customDeadlinesEnabled', false);
      this.customDeadlinesURL = (await preferences.getString('customDeadlinesURL') ?? '').trim();
      await this.restoreFavoriteDeadlines();
      if (languageGeneration === this.languageClearGeneration &&
        languageRevision === this.languageSettingRevision && this.localDataClearWork === null) {
        this.languageSettingRawValue = AppLanguageInfo.normalize(savedLanguage);
        this.committedLanguageSetting = this.languageSetting();
        this.systemLanguageID = AppLanguageInfo.systemLanguage();
      }
      if (cellularGeneration === this.cellularAssistClearGeneration &&
        cellularRevision === this.cellularAssistRevision && this.localDataClearWork === null &&
        !this.cellularAssistOffSafetyLatch) {
        this.cellularAssistEnabled = savedCellularAssist;
        this.committedCellularAssistEnabled = savedCellularAssist;
        CellularAssist.enabled = savedCellularAssist;
      }
      if (this.automaticTermDetection) {
        const suggested: SemesterSuggestion = SemesterLogic.suggestCurrentPeriod();
        this.termID = suggested.termID;
        this.termStartDate = suggested.termStartDate;
      } else {
        this.termID = savedTermID !== null && savedTermID.length > 0 ? savedTermID : ScheduleDefaults.termID;
        this.termStartDate = savedTermStart !== null && savedTermStart.length > 0 ?
          savedTermStart : ScheduleDefaults.termStartDate;
      }
      this.campusID = savedCampusID !== null && savedCampusID.length > 0 ? savedCampusID : '01';
      this.queryCampusID = this.campusID;
      this.dailyCourseNotificationsEnabled = notificationsEnabled;
    } catch (e) {
      this.statusMessage = '数据暂时无法读取。';
    }
    try {
      await this.loadCredentials(draftRevision, dataGeneration);
    } catch (e) {
    }
    try {
      await this.loadSchedule();
    } catch (e) {
    }
    this.refreshScheduleAutomaticallyAtLaunch();
    try {
      await this.loadClassrooms();
    } catch (e) {
    }
    // 串行完成后再同步节次，避免与 loadSchedule 的写回竞态（BUG-007/009 修复）。
    this.synchronizeSelectedSlots();
    this.localHydrationReady = dataGeneration === this.localDataGeneration && this.localDataClearWork === null &&
      SemesterLogic.isValidTermID(this.termID);
    this.refreshHolidayYears();
    this.loadWeather(this.queryCampusID);
    this.reconcileDailyCourseNotifications(false);
  }

  // ---------- 设置保存 ----------

  private async restoreColorTheme(): Promise<void> {
    try {
      await this.colorThemeStore.restore(this.isSampleMode());
      if (!this.isSampleMode()) {
        WidgetSync.refreshTheme(this.colorTheme.selection);
      }
    } catch (e) {
      // 本地外观读取失败不影响隐私同意状态和数据加载。
    }
  }

  async selectColorTheme(preset: string): Promise<boolean> {
    return this.saveColorTheme(this.colorTheme.selection.selecting(preset));
  }

  async setCustomColorTheme(primary: string, accent: string, selectedDate: string): Promise<boolean> {
    const selection: ColorThemeSelection | null = ColorThemes.custom(primary, accent, selectedDate);
    return selection !== null ? this.saveColorTheme(selection) : false;
  }

  private async saveColorTheme(selection: ColorThemeSelection): Promise<boolean> {
    const sample: boolean = this.isSampleMode();
    try {
      await this.colorThemeStore.save(selection, sample);
      if (!sample) {
        WidgetSync.refreshTheme(selection);
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  editAccount(value: string): void {
    if (value === this.account) { return; }
    this.credentialDraftRevision++;
    if (value.trim() !== this.account.trim()) {
      this.cloudPassword = '';
      this.useAcademicPasswordForCloud = false;
    }
    this.account = value;
  }

  editPassword(value: string): void {
    if (value === this.password) { return; }
    this.credentialDraftRevision++;
    this.password = value;
  }

  editCloudPassword(value: string): void {
    if (value === this.cloudPassword && !this.useAcademicPasswordForCloud) { return; }
    this.credentialDraftRevision++;
    this.cloudPassword = value;
    this.useAcademicPasswordForCloud = false;
  }

  selectAcademicPasswordForCloud(): void {
    if (this.cloudPassword.length === 0 && this.useAcademicPasswordForCloud) { return; }
    this.credentialDraftRevision++;
    this.cloudPassword = '';
    this.useAcademicPasswordForCloud = true;
  }

  async saveSettings(): Promise<boolean> {
    if (this.isSampleMode()) {
      this.statusMessage = '示例模式不会保存账户或设置';
      return false;
    }
    if (this.accountSettingsSaveWork !== null || this.localDataClearWork !== null) { return false; }
    this.isSavingAccountSettings = true;
    const work: Promise<boolean> = this.saveSubmittedSettings();
    this.accountSettingsSaveWork = work;
    let saved: boolean = false;
    try {
      saved = await work;
      return saved;
    } finally {
      if (this.accountSettingsSaveWork === work) {
        this.accountSettingsSaveWork = null;
        this.isSavingAccountSettings = false;
        if (saved && this.account.trim() === (this.savedCredentialAccount ?? '').trim() &&
          this.password.length === 0) {
          this.refreshScheduleAutomaticallyAtLaunch();
        }
        if (saved) { this.refreshClassroomsIfNeeded(); }
      }
    }
  }

  private async saveSubmittedSettings(): Promise<boolean> {
    // Own exactly the input submitted by Save. Later edits remain unsaved
    // drafts and must not change this transaction or be erased by its result.
    const inputAccount: string = this.account;
    const inputPassword: string = this.password;
    const inputCloudPassword: string = this.cloudPassword;
    const useAcademicPassword: boolean = this.useAcademicPasswordForCloud;
    const inputCampusID: string = this.campusID;
    const automaticDetection: boolean = this.automaticTermDetection;
    const draftRevision: number = ++this.credentialDraftRevision;
    let generation: number = this.localDataGeneration;
    const current: () => boolean = (): boolean => generation === this.localDataGeneration &&
      this.localDataClearWork === null && !this.isSampleMode();
    const ensureCurrent: () => void = (): void => {
      if (!current()) { throw new Error('数据暂时无法读取。'); }
    };
    try {
      const normalizedTermID: string = this.termID.trim();
      const normalizedTermStartDate: string = this.termStartDate.trim();
      const automaticTerm: SemesterSuggestion = SemesterLogic.resolveAutomaticLaunchTerm(
        this.schedule?.termID ?? null, this.schedule?.termStartDate ?? null, StrictDates.todayParts());
      const nextTermID: string = automaticDetection ? automaticTerm.termID :
        normalizedTermID;
      const nextTermStartDate: string = automaticDetection ? automaticTerm.termStartDate :
        normalizedTermStartDate;
      if (!SemesterLogic.isValidTermID(nextTermID)) {
        throw CredentialSettingsError.invalidTermID();
      }
      if (StrictDates.parseDateString(nextTermStartDate) === null) {
        throw CredentialSettingsError.invalidTermStartDate();
      }
      if (inputAccount.trim().length === 0 && inputCloudPassword.length > 0) {
        throw CredentialSettingsError.accountRequired();
      }
      const storedCredentials: Credentials | null = await this.credentialStore.load();
      ensureCurrent();
      let credentialAction: CredentialSaveAction = CredentialSettingsLogic.saveAction(
        inputAccount, inputPassword, storedCredentials?.account ?? null,
        storedCredentials !== null && storedCredentials.password.length > 0);
      let nextCredentials: Credentials | null = credentialAction.kind === CredentialSaveActionKind.preserve ?
        storedCredentials : credentialAction.credentials;
      if (nextCredentials !== null) {
        nextCredentials = Credentials.withCloudPasswordDraft(nextCredentials.account,
          nextCredentials.password, storedCredentials, inputCloudPassword, useAcademicPassword);
        credentialAction = CredentialSaveAction.replace(nextCredentials);
      }
      const cloudIdentityChanged: boolean = storedCredentials?.account !== nextCredentials?.account ||
        storedCredentials?.effectiveCloudPassword() !== nextCredentials?.effectiveCloudPassword();
      let nextCredentialAccount: string | null = null;
      if (credentialAction.kind === CredentialSaveActionKind.preserve) {
        nextCredentialAccount = storedCredentials !== null ? storedCredentials.account : null;
      } else if (credentialAction.kind === CredentialSaveActionKind.replace &&
        credentialAction.credentials !== null) {
        nextCredentialAccount = credentialAction.credentials.account;
      }
      const accountChanged: boolean =
        CredentialSettingsLogic.normalizedAccount(storedCredentials?.account ?? '') !==
        CredentialSettingsLogic.normalizedAccount(nextCredentialAccount ?? '');
      const academicPasswordChanged: boolean = storedCredentials?.password !== nextCredentials?.password;
      if (accountChanged || academicPasswordChanged || cloudIdentityChanged) {
        this.assignmentNoticeEpoch++;
        this.newAssignmentStore.clear();
        this.invalidateCourseDTOCache();
        await this.courseDTOStore.clear();
        ensureCurrent();
      }
      if (!accountChanged && academicPasswordChanged) {
        this.invalidatePendingAccountRequests(); generation++; ensureCurrent();
      }
      if (accountChanged) {
        if (this.isImportingCalendar) {
          throw CredentialSettingsError.calendarImportInProgress();
        }
        generation++;
        await this.clearAccountScopedData();
        ensureCurrent();
      }
      if (credentialAction.kind === CredentialSaveActionKind.preserve) {
        this.updateSavedCredentialState(storedCredentials, draftRevision !== this.credentialDraftRevision);
      } else if (credentialAction.kind === CredentialSaveActionKind.replace &&
        credentialAction.credentials !== null) {
        await this.credentialStore.save(credentialAction.credentials);
        ensureCurrent();
        this.updateSavedCredentialState(credentialAction.credentials, draftRevision !== this.credentialDraftRevision);
      } else {
        await this.credentialStore.clear();
        ensureCurrent();
        this.updateSavedCredentialState(null, draftRevision !== this.credentialDraftRevision);
      }
      const submittedDraftUnchanged: boolean = draftRevision === this.credentialDraftRevision;
      if (submittedDraftUnchanged) {
        this.account = CredentialSettingsLogic.normalizedAccount(inputAccount);
        this.password = '';
        this.cloudPassword = '';
        this.useAcademicPasswordForCloud = false;
      }
      this.credentialDraftRevision++;
      if (cloudIdentityChanged) {
        this.resetCalendarDailyInfoState();
      }
      this.termID = nextTermID;
      this.termStartDate = nextTermStartDate;
      await this.preferences.setString('campusID', inputCampusID);
      ensureCurrent();
      await this.preferences.setString('termID', nextTermID);
      ensureCurrent();
      await this.preferences.setString('termStartDate', nextTermStartDate);
      ensureCurrent();
      await this.preferences.setBool('automaticTermDetection', automaticDetection);
      ensureCurrent();
      this.statusMessage = '设置已保存';
      return true;
    } catch (e) {
      if (current()) { this.statusMessage = e instanceof Error ? e.message : '设置保存失败。'; }
      return false;
    }
  }

  // 仅保存学期设置（学期编号/第一周周一/自动检测开关），不涉及账号密码
  // （对应 Android SettingsPage.semesterSurface 的"保存学期设置"按钮）。
  async saveSemesterSettings(): Promise<boolean> {
    if (this.isSampleMode()) {
      this.statusMessage = '示例模式不会保存账户或设置';
      return false;
    }
    const normalizedTermID: string = this.termID.trim();
    const normalizedTermStartDate: string = this.termStartDate.trim();
    const automaticTerm: SemesterSuggestion = SemesterLogic.resolveAutomaticLaunchTerm(
      this.schedule?.termID ?? null, this.schedule?.termStartDate ?? null, StrictDates.todayParts());
    const nextTermID: string = this.automaticTermDetection ? automaticTerm.termID :
      normalizedTermID;
    const nextTermStartDate: string = this.automaticTermDetection ? automaticTerm.termStartDate :
      normalizedTermStartDate;
    if (!SemesterLogic.isValidTermID(nextTermID)) {
      this.statusMessage = CredentialSettingsError.invalidTermID().message;
      return false;
    }
    if (StrictDates.parseDateString(nextTermStartDate) === null) {
      this.statusMessage = CredentialSettingsError.invalidTermStartDate().message;
      return false;
    }
    this.termID = nextTermID;
    this.termStartDate = nextTermStartDate;
    try {
      await this.preferences.setString('termID', this.termID);
      await this.preferences.setString('termStartDate', this.termStartDate);
      await this.preferences.setBool('automaticTermDetection', this.automaticTermDetection);
      this.statusMessage = '学期设置已保存';
      this.refreshScheduleAutomaticallyAtLaunch();
      return true;
    } catch (e) {
      this.statusMessage = e instanceof Error ? e.message : '学期设置保存失败。';
      return false;
    }
  }

  // 桌面小组件偏好：设置页即时生效并刷新全部卡片（对应 Android
  // widgetSurface 的 Switch/Spinner 直接写偏好）。
  async setWidgetShowsLocation(value: boolean): Promise<void> {
    this.widgetShowsLocation = value;
    await this.preferences.setBool('widgetShowsLocation', value);
    this.synchronizeWidgetSchedule();
  }

  async setLanguageSetting(value: AppLanguage): Promise<void> {
    if (this.localDataClearWork !== null) { return; }
    const next: AppLanguage = AppLanguageInfo.normalize(value);
    const nextSystem: string = AppLanguageInfo.systemLanguage();
    if (next === this.languageSetting() && nextSystem === this.systemLanguageID) { return; }
    const previousResolved: AppLanguage = this.resolvedLanguage();
    const revision: number = ++this.languageSettingRevision;
    const generation: number = this.languageClearGeneration;
    this.languageSettingRawValue = next;
    this.systemLanguageID = nextSystem;
    const resolved: AppLanguage = this.resolvedLanguage();
    // review-demo 语言仅作用于本次内存页面，不能写用户偏好或重排真实小组件/提醒。
    if (this.isSampleMode()) { return; }
    const write: Promise<boolean> = this.languagePreferenceWrite.catch(() => {})
      .then(async (): Promise<boolean> => {
        if (generation !== this.languageClearGeneration) { return false; }
        await this.preferences.setString('appLanguage', next);
        return generation === this.languageClearGeneration;
      });
    this.languagePreferenceWrite = write.then((): void => {}, (): void => {});
    try {
      const current: boolean = await write;
      if (!current) { return; }
      this.committedLanguageSetting = next;
      this.committedLanguageRevision = revision;
      if (revision !== this.languageSettingRevision || resolved === previousResolved) { return; }
      this.synchronizeWidgetSchedule();
      this.dailyCourseNotificationDirty = true;
      this.reconcileDailyCourseNotifications(false);
    } catch (e) {
      if (revision === this.languageSettingRevision && generation === this.languageClearGeneration) {
        const beforeRollback: AppLanguage = this.resolvedLanguage();
        this.languageSettingRawValue = this.committedLanguageSetting;
        this.systemLanguageID = AppLanguageInfo.systemLanguage();
        if (this.resolvedLanguage() !== beforeRollback) {
          this.synchronizeWidgetSchedule();
          this.dailyCourseNotificationDirty = true;
          this.reconcileDailyCourseNotifications(false);
        }
        this.statusMessage = '无法保存语言设置';
      }
    }
  }

  languageChangeReady(target: AppLanguage): boolean {
    return this.languageSetting() === target && (this.isSampleMode() ||
      (this.committedLanguageSetting === target && this.committedLanguageRevision === this.languageSettingRevision &&
        this.languageWidgetAcknowledgedRevision === this.languageWidgetRevision &&
        this.languageNotificationAcknowledgedRevision === this.dailyCourseNotificationRevision));
  }

  async setWidgetShowsTeacher(value: boolean): Promise<void> {
    this.widgetShowsTeacher = value;
    await this.preferences.setBool('widgetShowsTeacher', value);
    this.synchronizeWidgetSchedule();
  }

  async setWidgetCourseLimit(value: number): Promise<void> {
    const clamped: number = Math.min(Math.max(value, 1), WidgetCoursePreferences.maximumLimit);
    this.widgetCourseLimit = clamped;
    await this.preferences.setNumber('widgetCourseLimit', clamped);
    this.synchronizeWidgetSchedule();
  }

  // 日期详情与生活信息偏好即时保存；关闭后不再发起对应公开请求。
  async setWeatherEnabled(value: boolean): Promise<void> {
    this.weatherEnabled = value;
    await this.preferences.setBool('weatherEnabled', value);
    if (value) {
      this.loadWeather(this.queryCampusID);
    } else {
      this.resetWeatherState();
    }
  }

  async setCellularAssistEnabled(value: boolean): Promise<boolean> {
    if (this.localDataClearWork !== null) { return false; }
    if (value === this.cellularAssistEnabled && !(this.cellularAssistOffSafetyLatch && !value)) { return true; }
    const revision: number = ++this.cellularAssistRevision;
    const generation: number = this.cellularAssistClearGeneration;
    // 关闭立即生效；开启须等偏好写入成功，失败的关闭绝不回滚启用并产生流量费。
    this.cellularAssistEnabled = value;
    if (!value) { CellularAssist.enabled = false; }
    const write: Promise<boolean> = this.cellularAssistPreferenceWrite.catch(() => {})
      .then(async (): Promise<boolean> => {
        if (generation !== this.cellularAssistClearGeneration || this.localDataClearWork !== null) { return false; }
        await this.preferences.setBool(CellularAssist.preferenceKey, value);
        if (generation !== this.cellularAssistClearGeneration || this.localDataClearWork !== null) { return false; }
        this.committedCellularAssistEnabled = value;
        if (revision === this.cellularAssistRevision) {
          this.cellularAssistOffSafetyLatch = false;
          CellularAssist.enabled = value;
        }
        return true;
      });
    this.cellularAssistPreferenceWrite = write.then((): void => {}, (): void => {});
    try {
      return await write;
    } catch (e) {
      if (revision === this.cellularAssistRevision && generation === this.cellularAssistClearGeneration) {
        if (!value || this.cellularAssistOffSafetyLatch) {
          this.cellularAssistOffSafetyLatch = true;
          this.cellularAssistEnabled = false;
          CellularAssist.enabled = false;
          this.statusMessage = '移动网络辅助已在本次会话中关闭，但设置未保存；下次启动请检查开关。';
        } else {
          this.cellularAssistEnabled = this.committedCellularAssistEnabled;
          CellularAssist.enabled = this.committedCellularAssistEnabled;
          this.statusMessage = '无法保存移动网络设置，请重试。';
        }
      }
      return false;
    }
  }

  private async restoreQMplusPreference(generation: number, revision: number): Promise<void> {
    const work: Promise<void> = this.qmplusPreferenceWrite.catch(() => {})
      .then(async (): Promise<void> => {
        if (generation !== this.qmplusClearGeneration || revision !== this.qmplusPreferenceRevision ||
          this.localDataClearWork !== null || this.isSampleMode() || this.qmplusOffSafetyLatch) { return; }
        const saved: boolean | null = await this.preferences.getOptionalBool('qmplusEnabled');
        // Only the non-secret consent nonce is needed for upgrade migration.
        const enabled: boolean = saved ?? (await this.preferences.getString('qmplusAutoFillAuthorizedRecordID') ?? '').length > 0;
        if (generation !== this.qmplusClearGeneration || revision !== this.qmplusPreferenceRevision ||
          this.localDataClearWork !== null || this.isSampleMode()) { return; }
        if (saved === null) { await this.preferences.setBool('qmplusEnabled', enabled); }
        if (generation === this.qmplusClearGeneration && revision === this.qmplusPreferenceRevision &&
          this.localDataClearWork === null && !this.isSampleMode()) { this.qmplusEnabled = enabled; }
      });
    this.qmplusPreferenceWrite = work.catch(() => {});
    try { await work; } catch (e) {
      if (generation === this.qmplusClearGeneration && revision === this.qmplusPreferenceRevision) {
        this.qmplusEnabled = false;
        this.statusMessage = '数据暂时无法读取。';
      }
    }
  }

  async setQMplusEnabled(value: boolean): Promise<boolean> {
    if (this.isSampleMode() || this.localDataClearWork !== null) { return false; }
    const revision: number = ++this.qmplusPreferenceRevision;
    const generation: number = this.qmplusClearGeneration;
    // Off immediately retires the UI/Web owner; On waits for a durable preference.
    if (!value) { this.qmplusEnabled = false; this.qmplusOffSafetyLatch = true; }
    const work: Promise<boolean> = this.qmplusPreferenceWrite.catch(() => {})
      .then(async (): Promise<boolean> => {
        if (generation !== this.qmplusClearGeneration || this.localDataClearWork !== null) { return false; }
        await this.preferences.setBool('qmplusEnabled', value);
        if (generation !== this.qmplusClearGeneration || this.localDataClearWork !== null) { return false; }
        if (revision === this.qmplusPreferenceRevision && !this.isSampleMode()) {
          this.qmplusEnabled = value;
          this.qmplusOffSafetyLatch = false;
        }
        return true;
      });
    this.qmplusPreferenceWrite = work.then((): void => {}, (): void => {});
    try { return await work; } catch (e) {
      if (revision === this.qmplusPreferenceRevision && generation === this.qmplusClearGeneration) {
        this.statusMessage = '无法保存本地偏好。';
      }
      return false;
    }
  }

  async setAlmanacEnabled(value: boolean): Promise<void> {
    this.almanacEnabled = value;
    await this.preferences.setBool('almanacEnabled', value);
  }

  async setCompetitionDeadlinesEnabled(value: boolean): Promise<void> {
    this.competitionDeadlinesEnabled = value;
    await this.preferences.setBool('competitionDeadlinesEnabled', value);
    if (value) {
      this.prewarmPublicDeadlines();
    }
  }

  async setConferenceDeadlinesEnabled(value: boolean): Promise<void> {
    this.conferenceDeadlinesEnabled = value;
    await this.preferences.setBool('conferenceDeadlinesEnabled', value);
    if (value) {
      this.prewarmPublicDeadlines();
    }
  }

  async setSchoolContestNoticesEnabled(value: boolean): Promise<void> {
    this.schoolContestNoticesEnabled = value;
    await this.preferences.setBool('schoolContestNoticesEnabled', value);
    if (value) {
      this.prewarmPublicDeadlines();
    }
  }

  async setSummerCampDeadlinesEnabled(value: boolean): Promise<void> {
    this.summerCampDeadlinesEnabled = value;
    await this.preferences.setBool('summerCampDeadlinesEnabled', value);
    if (value) {
      this.prewarmPublicDeadlines();
    }
  }

  async setHackathonDeadlinesEnabled(value: boolean): Promise<void> {
    this.hackathonDeadlinesEnabled = value;
    await this.preferences.setBool('hackathonDeadlinesEnabled', value);
    if (value) {
      this.prewarmPublicDeadlines();
    }
  }

  async setCustomDeadlinesURL(value: string): Promise<boolean> {
    const normalized: string = value.trim();
    if (normalized.length > 0 && !CustomDeadlineURLPolicy.allows(normalized)) {
      this.statusMessage = '自定义日程只允许公开、无凭据的 HTTPS URL';
      return false;
    }
    this.customDeadlinesURL = normalized;
    await this.preferences.setString('customDeadlinesURL', normalized);
    this.resetCalendarDailyInfoState();
    if (this.customDeadlinesEnabled && normalized.length > 0) {
      this.prewarmPublicDeadlines(true);
    }
    return true;
  }

  async setCustomDeadlinesEnabled(value: boolean): Promise<boolean> {
    if (value && !CustomDeadlineURLPolicy.allows(this.customDeadlinesURL)) {
      this.statusMessage = '请先填写有效的 HTTPS 自定义日程地址';
      return false;
    }
    this.customDeadlinesEnabled = value;
    await this.preferences.setBool('customDeadlinesEnabled', value);
    this.resetCalendarDailyInfoState();
    if (value) {
      this.prewarmPublicDeadlines(true);
    }
    return true;
  }

  favoriteDeadlineKey(item: PublicDeadlineItem): string {
    return FavoriteDeadlineCodec.key(item);
  }

  isFavoriteDeadline(item: PublicDeadlineItem): boolean {
    const key: string = this.favoriteDeadlineKey(item);
    return this.favoriteDeadlines.some((favorite: PublicDeadlineItem): boolean =>
      this.favoriteDeadlineKey(favorite) === key);
  }

  async toggleFavoriteDeadline(item: PublicDeadlineItem): Promise<boolean> {
    return this.enqueueFavoriteDeadlineUpdate(item, null);
  }

  async removeFavoriteDeadline(item: PublicDeadlineItem): Promise<void> {
    await this.enqueueFavoriteDeadlineUpdate(item, false);
  }

  private async restoreFavoriteDeadlines(): Promise<void> {
    const generation: number = this.favoriteDeadlineClearGeneration;
    if (this.favoriteDeadlineClearInProgress) {
      return;
    }
    const payload: string | null = await this.preferences.getString('favoriteDeadlinesV1');
    if (this.favoriteDeadlineClearInProgress || generation !== this.favoriteDeadlineClearGeneration) {
      // 旧读取即使在删除 key 后才返回，也不能回填已清除的收藏。
      return;
    }
    this.favoriteDeadlines = FavoriteDeadlineCodec.decode(payload);
  }

  // null 表示切换；false 表示管理页的幂等“确保取消收藏”。
  private async enqueueFavoriteDeadlineUpdate(item: PublicDeadlineItem,
    desiredFavorite: boolean | null): Promise<boolean> {
    if (this.favoriteDeadlineClearInProgress) {
      throw new Error('收藏操作已取消');
    }
    // 收藏是跨教务账号保留的公开日程；仅“清除本地数据”使写入失效。
    const generation: number = this.favoriteDeadlineClearGeneration;
    const work: Promise<boolean> = this.favoriteDeadlinePreferenceWrite.catch(() => {})
      .then(async (): Promise<boolean> => {
        if (this.favoriteDeadlineClearInProgress || generation !== this.favoriteDeadlineClearGeneration) {
          throw new Error('收藏操作已取消');
        }
        const key: string = this.favoriteDeadlineKey(item);
        const current: PublicDeadlineItem[] = this.favoriteDeadlines;
        const isFavorite: boolean = current.some((favorite: PublicDeadlineItem): boolean =>
          this.favoriteDeadlineKey(favorite) === key);
        const shouldFavorite: boolean = desiredFavorite === null ? !isFavorite : desiredFavorite;
        if (shouldFavorite === isFavorite) {
          return true;
        }
        const next: PublicDeadlineItem[] = current.filter(
          (favorite: PublicDeadlineItem): boolean => this.favoriteDeadlineKey(favorite) !== key);
        if (shouldFavorite) {
          if (next.length >= FavoriteDeadlineCodec.maximumFavorites) {
            this.setStatusMessage(AppModel.favoriteDeadlineLimitMessage, true);
            return false;
          }
          next.push(item);
        }
        next.sort((left: PublicDeadlineItem, right: PublicDeadlineItem): number =>
          left.deadline === right.deadline ?
            (left.name < right.name ? -1 : (left.name > right.name ? 1 : 0)) :
            (left.deadline < right.deadline ? -1 : 1));
        await this.preferences.setString('favoriteDeadlinesV1', FavoriteDeadlineCodec.encode(next));
        if (this.favoriteDeadlineClearInProgress || generation !== this.favoriteDeadlineClearGeneration) {
          // 清除本地数据会等待本队列再删除偏好；过期写入不得回填 UI。
          throw new Error('收藏操作已取消');
        }
        this.favoriteDeadlines = next;
        return true;
      });
    this.favoriteDeadlinePreferenceWrite = work.then((): void => {}, (): void => {});
    return work;
  }

  deadlineItems(date: string): PublicDeadlineItem[] {
    const current: PublicDeadlineItem[] = [];
    const snapshot: PublicDeadlineSnapshot | undefined = this.publicDeadlinesByDate.get(date);
    if (snapshot !== undefined) {
      for (const item of snapshot.items) {
        if (this.deadlineItemEnabled(item)) {
          current.push(item);
        }
      }
    }
    for (const favorite of this.favoriteDeadlines) {
      if (favorite.deadline.startsWith(date)) {
        current.push(favorite);
      }
    }
    return PublicDeadlineResponseParser.merge([current]);
  }

  prewarmPublicDeadlines(forceRemote: boolean = false): void {
    if (!this.publicDeadlinePreferencesLoaded || this.isSampleMode() ||
      !this.hasEnabledRemoteDeadlines() ||
      this.publicDeadlinePrewarmInFlight !== null) {
      return;
    }
    const date: string = StrictDates.formatDateParts(StrictDates.todayParts());
    const revision: number = this.calendarDailyInfoRevision;
    const work: Promise<void> = (async (): Promise<void> => {
      try {
        const fetched: PublicDeadlineSnapshot = await this.fetchCombinedDeadlines(
          date, forceRemote, true);
        if (revision !== this.calendarDailyInfoRevision) {
          return;
        }
        const deadlines: Map<string, PublicDeadlineSnapshot> =
          new Map<string, PublicDeadlineSnapshot>(this.publicDeadlinesByDate);
        deadlines.set(date, fetched);
        const errors: Map<string, string> = new Map<string, string>(this.publicDeadlineErrors);
        errors.delete(date);
        const materializedDates: string[] = Array.from(deadlines.keys());
        for (const materializedDate of materializedDates) {
          if (materializedDate === date) {
            continue;
          }
          try {
            const refreshed: PublicDeadlineSnapshot = await this.fetchCombinedDeadlines(
              materializedDate, false, false);
            if (revision !== this.calendarDailyInfoRevision) {
              return;
            }
            deadlines.set(materializedDate, refreshed);
            errors.delete(materializedDate);
          } catch (e) {
            // 保留该日期已有的陈旧快照，避免周期刷新失败让日历内容消失。
          }
        }
        this.publicDeadlinesByDate = deadlines;
        this.publicDeadlineErrors = errors;
      } catch (e) {
        // 启动/回前台预热失败不阻塞界面；详情卡片仍可显式点击重试。
      }
    })();
    this.publicDeadlinePrewarmInFlight = work;
    work.finally((): void => {
      if (this.publicDeadlinePrewarmInFlight === work) {
        this.publicDeadlinePrewarmInFlight = null;
      }
    }).catch(() => {
      // 失败已在预热任务内部降级。
    });
  }

  // 查询页和教学日历共用 calendarDailyInfoClient，因此冷启动预热、日历翻页与
  // 查询页不会各自维护一份网络缓存；页面重复进入时也不会重复发起请求。
  loadImportantEvents(forceRemote: boolean = false): void {
    if (this.isLoadingImportantEvents || (!forceRemote && this.importantEventsLoaded)) {
      return;
    }
    this.importantEventsRevision++;
    const revision: number = this.importantEventsRevision;
    this.isLoadingImportantEvents = true;
    this.importantEventsError = '';
    this.calendarDailyInfoClient.fetchImportantEvents(forceRemote)
      .then((items: PublicDeadlineItem[]): void => {
        if (revision !== this.importantEventsRevision) {
          return;
        }
        this.importantEventsCatalog = items;
        this.importantEventsLoaded = true;
      })
      .catch((error: Error): void => {
        if (revision !== this.importantEventsRevision) {
          return;
        }
        this.importantEventsError = error.message.length > 0 ?
          error.message : '重要事件暂时无法读取。';
      })
      .finally((): void => {
        if (revision === this.importantEventsRevision) {
          this.isLoadingImportantEvents = false;
        }
      });
  }

  hasEnabledPublicDeadlines(): boolean {
    return this.hasEnabledRemoteDeadlines() || this.favoriteDeadlines.length > 0;
  }

  private hasEnabledBuiltInDeadlines(): boolean {
    return this.competitionDeadlinesEnabled || this.conferenceDeadlinesEnabled ||
      this.schoolContestNoticesEnabled ||
      this.summerCampDeadlinesEnabled ||
      this.hackathonDeadlinesEnabled;
  }

  private hasEnabledRemoteDeadlines(): boolean {
    return this.hasEnabledBuiltInDeadlines() ||
      (this.customDeadlinesEnabled && CustomDeadlineURLPolicy.allows(this.customDeadlinesURL));
  }

  deadlineItemEnabled(item: PublicDeadlineItem): boolean {
    if (this.isFavoriteDeadline(item)) {
      return true;
    }
    if (item.source === PublicDeadlineSource.custom) {
      return this.customDeadlinesEnabled;
    }
    if (item.source === PublicDeadlineSource.schoolNotice) {
      return this.schoolContestNoticesEnabled;
    }
    const kind: PublicDeadlineKind = item.kind;
    if (kind === PublicDeadlineKind.competition) {
      return this.competitionDeadlinesEnabled;
    }
    if (kind === PublicDeadlineKind.conference ||
      kind === PublicDeadlineKind.journalSpecialIssue) {
      return this.conferenceDeadlinesEnabled;
    }
    if (kind === PublicDeadlineKind.summerCamp || kind === PublicDeadlineKind.preAdmission) {
      return this.summerCampDeadlinesEnabled;
    }
    if (kind === PublicDeadlineKind.hackathon) {
      return this.hackathonDeadlinesEnabled;
    }
    return this.competitionDeadlinesEnabled;
  }

  // ---------- 每日课程摘要与课前提醒（共用系统配额和串行调度器） ----------

  setPreClassNotificationLeadMinutes(values: number[]): boolean {
    if (!PreClassNotificationSettings.valid(values) || (this.isSampleMode() && !this.isReviewDemo())) {
      return false;
    }
    const minutes: number[] = values.slice();
    if (minutes.join(',') === this.preClassNotificationLeadMinutes.join(',')) { return true; }
    this.preClassNotificationLeadMinutes = minutes;
    if (this.isSampleMode()) { return true; }
    this.dailyCourseNotificationPreferenceWrite = this.dailyCourseNotificationPreferenceWrite.catch(() => {})
      .then(async (): Promise<void> => {
        await this.preferences.setNumberArray(PreClassNotificationSettings.minutesKey, minutes);
      });
    this.dailyCourseNotificationPreferenceWrite.catch(() => {});
    this.dailyCourseNotificationDirty = true;
    this.reconcileDailyCourseNotifications(false);
    return true;
  }

  setPreClassNotificationsEnabled(enabled: boolean): void {
    if (this.isSampleMode()) {
      if (this.isReviewDemo()) { this.preClassNotificationsEnabled = enabled; }
      this.dailyCourseNotificationStatusMessage = '示例模式不会申请通知权限';
      return;
    }
    this.preClassNotificationsEnabled = enabled;
    this.dailyCourseNotificationDirty = true;
    this.persistDailyCourseNotificationEnabled().catch(() => {});
    this.reconcileDailyCourseNotifications(enabled);
  }

  setDailyCourseNotificationMinutes(value: number): void {
    if (!Number.isInteger(value) || value < 0 || value > 1439) {
      return;
    }
    const minutes: number = value;
    if (minutes === this.dailyCourseNotificationMinutes ||
      (this.isSampleMode() && !this.isReviewDemo())) {
      return;
    }
    this.dailyCourseNotificationMinutes = minutes;
    if (this.isSampleMode()) {
      return;
    }
    this.dailyCourseNotificationPreferenceWrite = this.dailyCourseNotificationPreferenceWrite.catch(() => {})
      .then(async (): Promise<void> => {
        await this.preferences.setNumber(DailyCourseNotificationSettings.minutesKey, minutes);
      });
    this.dailyCourseNotificationPreferenceWrite.catch(() => {});
    this.dailyCourseNotificationDirty = true;
    this.reconcileDailyCourseNotifications(false);
  }

  setDailyCourseNotificationsEnabled(enabled: boolean): void {
    if (this.isSampleMode()) {
      if (this.isReviewDemo()) {
        this.dailyCourseNotificationsEnabled = enabled;
        this.dailyCourseNotificationStatusMessage = enabled ?
          '示例模式已模拟开启每日课程摘要，未申请通知权限' :
          '示例模式已模拟关闭每日课程摘要';
      } else {
        this.dailyCourseNotificationStatusMessage = '示例模式不会申请通知权限';
      }
      return;
    }
    this.dailyCourseNotificationsEnabled = enabled;
    this.dailyCourseNotificationDirty = true;
    this.persistDailyCourseNotificationEnabled().catch(() => {});
    this.reconcileDailyCourseNotifications(enabled);
  }

  refreshDailyCourseNotificationAuthorization(): void {
    if (this.isSampleMode()) { return; }
    if (Date.now() < this.courseReminderRetryNotBefore) { return; }
    this.reconcileDailyCourseNotifications(false);
    if (!this.dailyCourseNotificationsEnabled && !this.preClassNotificationsEnabled) { return; }
    // 同日返回前台仅轻量检查授权；没有过期请求/偏好变化时不反复取消和发布。
    const revision: number = this.dailyCourseNotificationRevision;
    this.dailyCourseNotificationScheduler.authorizationStatus(this.dailyCourseNotificationAuthorizationTimeoutMs)
      .then((status: DailyCourseNotificationAuthorization): void => {
        if (revision !== this.dailyCourseNotificationRevision || this.isSampleMode()) { return; }
        if (status !== DailyCourseNotificationAuthorization.authorized) {
          this.dailyCourseNotificationDirty = true;
          this.reconcileDailyCourseNotifications(false);
        }
      }).catch(() => { this.dailyCourseNotificationDirty = true; });
  }

  private persistDailyCourseNotificationEnabled(): Promise<void> {
    this.dailyCourseNotificationPreferenceWrite = this.dailyCourseNotificationPreferenceWrite.catch(() => {})
      .then(async (): Promise<void> => {
        // 读取当前开关而非旧授权回调快照；和改时／清除操作共用写入顺序。
        await this.preferences.setBool(DailyCourseNotificationSettings.enabledKey,
          this.dailyCourseNotificationsEnabled);
        await this.preferences.setBool(PreClassNotificationSettings.enabledKey,
          this.preClassNotificationsEnabled);
      });
    return this.dailyCourseNotificationPreferenceWrite;
  }

  private reconcileDailyCourseNotifications(requestPermissionIfNeeded: boolean, retryCount: number = 0): void {
    if (this.isSampleMode()) {
      return;
    }
    // 当日已对账且无变化时跳过，避免每次回前台都全量取消并重发提醒（BUG-050 修复）。
    const today: string = StrictDates.formatDateParts(StrictDates.todayParts());
    const timezoneOffset: number = new Date().getTimezoneOffset();
    if (!requestPermissionIfNeeded && !this.dailyCourseNotificationDirty &&
      this.dailyCourseNotificationReconciledDay === today &&
      this.dailyCourseNotificationReconciledTimezoneOffset === timezoneOffset &&
      !CourseReminderRefill.needed(this.courseReminderNextFireEpochMs, Date.now())) {
      return;
    }
    this.clearCourseReminderRetry();
    this.dailyCourseNotificationDirty = false;
    this.dailyCourseNotificationReconciledDay = today;
    this.dailyCourseNotificationReconciledTimezoneOffset = timezoneOffset;
    this.dailyCourseNotificationRevision++;
    const revision: number = this.dailyCourseNotificationRevision;
    this.courseReminderNextFireEpochMs = null;
    // 在权限或存储操作前使旧系统队列失效，覆盖改时、删课和刷新期间的迟到授权/发布。
    const cancelled: Promise<boolean> = this.dailyCourseNotificationScheduler.cancelPending(revision).then((): boolean => true).catch((): boolean => {
      if (revision === this.dailyCourseNotificationRevision) { this.dailyCourseNotificationDirty = true; }
      return false;
    });
    if (!this.dailyCourseNotificationsEnabled && !this.preClassNotificationsEnabled) {
      this.dailyCourseNotificationStatusMessage = '课程提醒已关闭';
      void cancelled.then((success: boolean): void => {
        if (success && revision === this.dailyCourseNotificationRevision) { this.languageNotificationAcknowledgedRevision = revision; }
      });
      return;
    }
    this.dailyCourseNotificationStatusMessage = '正在确认通知权限…';
    const coordinator: DailyCourseNotificationCoordinator = new DailyCourseNotificationCoordinator(
      this.dailyCourseNotificationScheduler, this.dailyCourseNotificationAuthorizationTimeoutMs,
      this.resolvedLanguage());
    const work: Promise<void> = (async (): Promise<void> => {
      let complete: boolean = false;
      try {
        const result = await coordinator.reconcile(
          this.dailyCourseNotificationsEnabled, requestPermissionIfNeeded, this.hasSavedPassword, this.schedule, revision,
          this.dailyCourseNotificationMinutes, this.preClassNotificationsEnabled, this.preClassNotificationLeadMinutes.slice());
        if (revision !== this.dailyCourseNotificationRevision) {
          return;
        }
        if (result.outcome === DailyCourseNotificationReconcileOutcome.disabled) {
          await this.persistDailyCourseNotificationEnabled();
        } else if (result.outcome === DailyCourseNotificationReconcileOutcome.permissionDenied) {
          this.dailyCourseNotificationsEnabled = false;
          this.preClassNotificationsEnabled = false;
          await this.persistDailyCourseNotificationEnabled();
          if (revision !== this.dailyCourseNotificationRevision) { return; }
          this.dailyCourseNotificationStatusMessage = '通知权限未开启，未安排课程提醒';
        } else if (result.outcome === DailyCourseNotificationReconcileOutcome.waitingForSchedule) {
          await this.persistDailyCourseNotificationEnabled();
          if (revision !== this.dailyCourseNotificationRevision) { return; }
          this.dailyCourseNotificationStatusMessage = '课程提醒已开启，获取课表后自动安排';
        } else {
          await this.persistDailyCourseNotificationEnabled();
          if (revision !== this.dailyCourseNotificationRevision) { return; }
          this.courseReminderNextFireEpochMs = result.nextFireEpochMs;
          this.dailyCourseNotificationStatusMessage = result.partiallyScheduled ?
            '已安排 ' + result.scheduledCount.toString() + ' 条课程提醒，部分提醒暂时未能安排' : result.scheduledCount === 0 ?
            '课程提醒已开启，当前课表没有待通知课程' :
            '已安排 ' + result.scheduledCount.toString() + ' 条课程提醒';
        }
        complete = !result.partiallyScheduled;
      } catch (e) {
        if (revision !== this.dailyCourseNotificationRevision) {
          return;
        }
        // 查询权限/取消/存储等临时异常不代表用户撤销开关。部分发布失败已在队列内
        // 按条有限重试并返回成功数量；此处不全清已成功请求，也不持久关闭设置。
        this.dailyCourseNotificationDirty = true;
        this.dailyCourseNotificationStatusMessage = '课程提醒安排失败：' +
          (e instanceof Error ? e.message : '');
        if (retryCount < 2) {
          this.courseReminderRetryNotBefore = Date.now() + 1000;
          this.courseReminderRetryTimer = setTimeout(() => {
            this.courseReminderRetryTimer = null;
            if (revision === this.dailyCourseNotificationRevision && !this.isSampleMode()) {
              this.reconcileDailyCourseNotifications(false, retryCount + 1);
            }
          }, 1000);
        } else {
          // 自动恢复最多三次；再次进入前台需冷却，用户改设置/课表会创建新一轮。
          this.courseReminderRetryNotBefore = Date.now() + 30000;
        }
      } finally {
        if (complete && await cancelled && revision === this.dailyCourseNotificationRevision) {
          this.languageNotificationAcknowledgedRevision = revision;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  private cancelDailyCourseNotifications(): Promise<void> {
    this.clearCourseReminderRetry();
    this.dailyCourseNotificationRevision++;
    this.courseReminderNextFireEpochMs = null;
    this.dailyCourseNotificationDirty = true;
    return this.dailyCourseNotificationScheduler.cancelPending(this.dailyCourseNotificationRevision);
  }

  private clearCourseReminderRetry(): void {
    if (this.courseReminderRetryTimer !== null) { clearTimeout(this.courseReminderRetryTimer); }
    this.courseReminderRetryTimer = null;
    this.courseReminderRetryNotBefore = 0;
  }

  // ---------- 清除本地数据 ----------

  removedCoursesForAccount(): CourseRemovalRecord[] {
    const scope: string = CourseRemovalLogic.accountScope(this.savedCredentialAccount ?? '');
    return this.courseRemovals.filter((record: CourseRemovalRecord): boolean => record.accountScope === scope);
  }

  async removeCourse(course: Course, date: DateParts, wholeCourse: boolean,
    expectedTermID: string, expectedAccount: string): Promise<boolean> {
    if (course.eventKind === 'exam' || this.isSampleMode() || this.rawSchedule === null || this.isUpdatingCourseRemovals ||
      this.scheduleAccount.length === 0 || !this.canPreserveSavedPassword() ||
      this.rawSchedule.termID !== expectedTermID || this.scheduleAccount !== expectedAccount.trim()) {
      return false;
    }
    const current: Course[] = this.coursesOn(date);
    if (!current.some((item: Course): boolean => item.id === course.id)) {
      return false;
    }
    const record: CourseRemovalRecord = CourseRemovalLogic.create(this.scheduleAccount,
      this.rawSchedule, course, date, wholeCourse);
    const records: CourseRemovalRecord[] = this.courseRemovals.filter(
      (item: CourseRemovalRecord): boolean => item.id !== record.id);
    records.push(record);
    return this.saveCourseRemovals(records, '课程已从个人课表删除，可在设置中恢复。');
  }

  async restoreCourse(record: CourseRemovalRecord): Promise<boolean> {
    if (this.isSampleMode() || this.isUpdatingCourseRemovals ||
      !this.removedCoursesForAccount().some((item: CourseRemovalRecord): boolean => item.id === record.id)) {
      return false;
    }
    return this.saveCourseRemovals(this.courseRemovals.filter(
      (item: CourseRemovalRecord): boolean => item.id !== record.id), '课程删除记录已恢复。');
  }

  private async saveCourseRemovals(records: CourseRemovalRecord[], message: string): Promise<boolean> {
    this.isUpdatingCourseRemovals = true;
    const generation: number = this.localDataGeneration;
    try {
      await this.courseRemovalStore.save(records);
      if (generation !== this.localDataGeneration) {
        // 账号切换后重新读完整文件，保留刚刚完成写入的原账号记录。
        this.courseRemovalsLoaded = false;
        return false;
      }
      this.courseRemovals = records;
      this.applyCourseRemovals();
      this.synchronizeWidgetSchedule();
      this.synchronizeSelectedSlots();
      this.dailyCourseNotificationDirty = true;
      this.reconcileDailyCourseNotifications(false);
      this.setStatusMessage(message);
      return true;
    } catch (e) {
      this.setStatusMessage('课程修改未保存，请重试。');
      return false;
    } finally {
      this.isUpdatingCourseRemovals = false;
    }
  }

  private async loadCourseRemovals(): Promise<void> {
    if (this.isSampleMode()) {
      return;
    }
    if (!this.courseRemovalsLoaded) {
      this.courseRemovals = await this.courseRemovalStore.load();
      this.courseRemovalsLoaded = true;
    }
  }

  private applyCourseRemovals(): void {
    this.schedule = this.rawSchedule === null ? null : CourseRemovalLogic.apply(
      this.rawSchedule, this.scheduleAccount, this.courseRemovals);
  }

  async clearLocalData(): Promise<void> {
    this.assignmentNoticeEpoch++;
    this.newAssignmentStore.clear();
    if (this.isSampleMode()) {
      this.statusMessage = '示例模式不读写真实本地数据';
      return;
    }
    if (this.localDataClearWork !== null) {
      return this.localDataClearWork;
    }
    this.localHydrationReady = false;
    this.favoriteDeadlineClearInProgress = true;
    this.releaseUpdates.beginClear();
    this.favoriteDeadlineClearGeneration++;
    this.languageClearGeneration++;
    this.languageSettingRevision++;
    this.qmplusClearGeneration++;
    this.qmplusPreferenceRevision++;
    this.qmplusEnabled = false;
    this.qmplusOffSafetyLatch = true;
    this.cellularAssistClearGeneration++;
    this.cellularAssistRevision++;
    this.cellularAssistOffSafetyLatch = true;
    this.cellularAssistEnabled = false;
    CellularAssist.enabled = false;
    this.invalidatePendingOperations();
    const work: Promise<void> = this.clearLocalDataAfterFavoriteWrites();
    this.localDataClearWork = work;
    try {
      await work;
    } finally {
      if (this.localDataClearWork === work) {
        this.localDataClearWork = null;
        this.favoriteDeadlineClearInProgress = false;
        this.releaseUpdates.endClear();
      }
    }
  }

  private async clearLocalDataAfterFavoriteWrites(): Promise<void> {
    const failures: string[] = [];
    try { await this.releaseUpdates.clearPreferences(); } catch (e) { failures.push('自动检查更新'); }
    // Clearing already advanced localDataGeneration. Drain an in-progress
    // secure/pref write before deletion, so it cannot recreate cleared data.
    await this.accountSettingsSaveWork?.catch(() => false);
    // 先排空已开始的收藏写入，再删 key；旧 Promise 不可能在删除后重建它。
    await this.favoriteDeadlinePreferenceWrite.catch(() => {});
    await this.qmplusPreferenceWrite.catch(() => {});
    await this.preferences.setBool('qmplusEnabled', false);
    this.qmplusOffSafetyLatch = false;
    await this.preferences.remove('favoriteDeadlinesV1');
    this.favoriteDeadlines = [];
    this.dailyCourseNotificationsEnabled = false;
    this.dailyCourseNotificationMinutes = DailyCourseNotificationSettings.defaultMinutes;
    this.preClassNotificationsEnabled = false;
    this.preClassNotificationLeadMinutes = [10];
    this.dailyCourseNotificationStatusMessage = '';
    // 先同步增加提醒 revision，再开始异步偏好清理，防止旧授权回调恢复开启状态。
    // 等待提醒取消完成再清空凭据/课表，避免残留提醒（BUG-060 修复）。
    try {
      await this.cancelDailyCourseNotifications();
    } catch (e) {
      // 取消失败由下次对账兜底。
    }
    await this.dailyCourseNotificationPreferenceWrite.catch(() => {});
    await this.preferences.remove(DailyCourseNotificationSettings.minutesKey);
    await this.preferences.remove(DailyCourseNotificationSettings.enabledKey);
    await this.preferences.remove(PreClassNotificationSettings.minutesKey);
    await this.preferences.remove(PreClassNotificationSettings.enabledKey);

    try { await this.sharedScheduleStore.clear(); } catch (e) { failures.push('好友课表'); }
    try { await this.personalActivityStore.clear(); } catch (e) { failures.push('个人活动'); }
    try { await this.courseDTOStore.clear(); } catch (e) { failures.push('课程作业缓存'); }

    try {
      await this.credentialStore.clear();
    } catch (e) {
      failures.push('账户密码');
    }
    this.account = '';
    this.password = '';
    this.updateSavedCredentialState(null);

    this.schedule = null;
    this.rawSchedule = null;
    this.scheduleAccount = '';
    try {
      await this.courseRemovalStore.clear();
      this.courseRemovals = [];
      this.courseRemovalsLoaded = true;
    } catch (e) {
      failures.push('课程删除记录');
    }
    try {
      await WidgetSync.clear();
    } catch (e) {
      failures.push('卡片课表');
    }
    this.calendarImportStatusMessage = '';
    try {
      await this.schedulePersistence.clear();
    } catch (e) {
      failures.push('个人课表');
    }

    try {
      await this.classroomPersistence.clear();
      this.classroomsCache = null;
      this.classroomStatusMessage = '';
    } catch (e) {
      failures.push('空教室缓存');
    }

    try {
      this.holidayLoads.reset();
      for (const write of this.holidayWrites) { await write.catch((): void => {}); }
      await this.holidayStore.clear();
      this.holidaysByYear.clear();
      this.holidayStatusByYear.clear();
    } catch (e) {
      failures.push('节假日缓存');
    }

    this.resetWeatherState();
    this.resetCalendarDailyInfoState();

    await this.preferences.remove('campusID');
    await this.preferences.remove('termID');
    await this.preferences.remove('termStartDate');
    await this.preferences.remove('automaticTermDetection');
    this.automaticTermDetection = true;
    await this.preferences.remove('widgetShowsLocation');
    await this.preferences.remove('widgetShowsTeacher');
    await this.preferences.remove('widgetCourseLimit');
    await this.preferences.remove('weatherEnabled');
    await this.cellularAssistPreferenceWrite.catch(() => {});
    await this.preferences.remove(CellularAssist.preferenceKey);
    this.committedCellularAssistEnabled = false;
    this.cellularAssistOffSafetyLatch = false;
    await this.preferences.remove('almanacEnabled');
    await this.preferences.remove('competitionDeadlinesEnabled');
    await this.preferences.remove('conferenceDeadlinesEnabled');
    await this.preferences.remove('schoolContestNoticesEnabled');
    await this.preferences.remove('summerCampDeadlinesEnabled');
    await this.preferences.remove('hackathonDeadlinesEnabled');
    await this.preferences.remove('customDeadlinesEnabled');
    await this.preferences.remove('customDeadlinesURL');
    await this.languagePreferenceWrite.catch(() => {});
    await this.preferences.remove('appLanguage');
    this.committedLanguageSetting = AppLanguage.system;
    this.languageSettingRawValue = AppLanguage.system;
    this.systemLanguageID = AppLanguageInfo.systemLanguage();
    await this.colorThemeStore.save(new ColorThemeSelection(), false);
    WidgetSync.refreshTheme(this.colorTheme.selection);
    this.widgetShowsLocation = true;
    this.widgetShowsTeacher = true;
    this.widgetCourseLimit = WidgetCoursePreferences.defaultLimit;
    this.weatherEnabled = true;
    this.almanacEnabled = true;
    this.competitionDeadlinesEnabled = true;
    this.conferenceDeadlinesEnabled = true;
    this.schoolContestNoticesEnabled = true;
    this.summerCampDeadlinesEnabled = true;
    this.hackathonDeadlinesEnabled = true;
    this.customDeadlinesEnabled = false;
    this.customDeadlinesURL = '';
    this.campusID = '01';
    this.queryCampusID = '01';
    this.termID = ScheduleDefaults.termID;
    this.termStartDate = ScheduleDefaults.termStartDate;
    this.selectedBuildings.clear();
    this.usePersonalSchedule = true;
    this.setExcludePastClassroomSlots(false);
    this.synchronizeSelectedSlots();

    this.statusMessage = failures.length === 0 ?
      '本地数据已清除' :
      '以下本地数据未能清除：' + failures.join('、');
  }

  // ---------- 课表刷新 ----------

  resetGradeState(): void {
    this.gradeRequestRevision++;
    this.gradeCache.clear();
    this.gradeOptionsLoaded = false;
    this.gradeTerms = [];
    this.gradeTermID = '';
    this.gradeRecordType = '1';
    this.gradeSnapshot = null;
    this.gradeLoading = false;
    this.gradeError = '';
    this.examQueryRevision++;
    this.examQueryCache.clear();
    this.examTerms = [];
    this.examQueryTermID = '';
    this.examQuerySnapshot = null;
    this.examQueryLoading = false;
    this.examQueryError = '';
  }

  selectExamQueryTerm(termID: string): void {
    this.examQueryRevision++;
    this.examQueryLoading = false;
    this.examQueryTermID = termID;
    this.examQuerySnapshot = this.examQueryCache.get(termID) ?? null;
    this.examQueryError = '';
  }

  async loadExamQuery(refresh: boolean = false): Promise<void> {
    if (this.examQueryLoading) { return; }
    if (this.isSampleMode()) { this.examQueryError = '示例模式不查询真实考试。'; return; }
    const revision: number = ++this.examQueryRevision;
    const generation: number = this.localDataGeneration;
    const account: string = this.account.trim();
    const password: string = this.password;
    const current: () => boolean = (): boolean => revision === this.examQueryRevision &&
      generation === this.localDataGeneration && account === this.account.trim() && password === this.password;
    this.examQueryLoading = true;
    this.examQueryError = '';
    try {
      const credentials: Credentials | null = await this.credentialStore.load();
      if (!current()) { return; }
      if (credentials === null || credentials.account.trim() !== account) { throw CredentialSettingsError.accountRequired(); }
      if (this.examTerms.length === 0) {
        const options: GradeOptions = await this.gradeClient.options(credentials);
        if (!current()) { return; }
        this.examTerms = options.terms;
        if (this.examQueryTermID.length === 0) { this.examQueryTermID = options.currentTermID; }
      }
      const term: string = this.examQueryTermID;
      const cached: ExamSchedule | undefined = this.examQueryCache.get(term);
      if (!refresh && cached !== undefined) { this.examQuerySnapshot = cached; return; }
      const snapshot: ExamSchedule = await this.examClient.fetch(credentials, term);
      if (!current()) { return; }
      if (this.examQueryCache.size >= 12) { this.examQueryCache.delete(Array.from(this.examQueryCache.keys())[0]); }
      this.examQueryCache.set(term, snapshot);
      this.examQuerySnapshot = snapshot;
    } catch (e) {
      if (current()) { this.examQueryError = '考试安排暂时无法获取。'; }
    } finally {
      if (revision === this.examQueryRevision) { this.examQueryLoading = false; }
    }
  }

  private assignmentPublicationSink(credentials: Credentials): AssignmentCatalogPublicationSink {
    // Capture the owner's scope before the shared request starts. Every calendar,
    // day and assignment-list consumer receives the same single publication.
    const term: string = this.termID;
    const generation: number = this.localDataGeneration;
    const noticeEpoch: number = this.assignmentNoticeEpoch;
    const scope: string = credentials.cacheScope;
    const account: string = credentials.account.trim();
    return (items: AssignmentDeadlineItem[], complete: boolean, cached: boolean,
      networkCurrent: () => boolean): void => {
      const current: () => boolean = (): boolean => networkCurrent() && !this.isSampleMode() &&
        generation === this.localDataGeneration && noticeEpoch === this.assignmentNoticeEpoch &&
        term === this.termID && account === this.account.trim() && scope === this.courseDTOScope;
      if (!current()) { return; }
      this.assignmentMomentCatalog = items;
      this.newAssignmentStore.accept(scope, term,
        items.map((item: AssignmentDeadlineItem): string => (item.courseID ?? '') + '|' + item.id),
        complete, cached, current, (ids: string[]): void => {
          const fresh: Set<string> = new Set<string>(ids);
          const preview: string[] = [];
          for (const item of items) {
            if (!fresh.has((item.courseID ?? '') + '|' + item.id)) { continue; }
            preview.push(item.title + '\n' + (item.courseName ?? this.text('课程')) + '\n' + item.deadline);
            if (preview.length >= NewAssignmentNotice.previewLimit) { break; }
          }
          this.newAssignmentNotice = NewAssignmentNotice.merge(this.newAssignmentNotice,
            new NewAssignmentNotice('ucloud', scope + '|' + noticeEpoch.toString(), term, ids.length, preview));
        }).catch(() => {});
    };
  }

  async loadAssignmentCatalog(refresh: boolean = false): Promise<void> {
    if (this.assignmentCatalogLoading || (!refresh && this.assignmentCatalogFetchedAt.length > 0)) { return; }
    if (this.isSampleMode()) { this.assignmentCatalogError = '示例模式不查询真实作业。'; return; }
    const revision: number = ++this.assignmentCatalogRevision;
    const generation: number = this.localDataGeneration;
    const account: string = this.account.trim();
    const password: string = this.password;
    const cloudPassword: string = this.cloudPassword;
    const term: string = this.termID;
    const current: () => boolean = (): boolean => revision === this.assignmentCatalogRevision &&
      generation === this.localDataGeneration && account === this.account.trim() &&
      password === this.password && cloudPassword === this.cloudPassword && term === this.termID;
    this.assignmentCatalogLoading = true;
    this.assignmentCatalogError = '';
    try {
      const credentials: Credentials = await this.assignmentCredentialsForRequest();
      if (!current()) { return; }
      const items: AssignmentDeadlineItem[] = await this.assignmentClient.fetchCatalog(credentials, refresh);
      if (!current()) { return; }
      this.assignmentCatalog = items;
      this.assignmentCatalogFetchedAtMillis = Date.now();
      this.assignmentCatalogFetchedAt = StrictDates.formatFetchedAt(this.assignmentCatalogFetchedAtMillis);
      const byDate: Map<string, AssignmentDeadlineItem[]> = new Map<string, AssignmentDeadlineItem[]>();
      for (const item of items) {
        const date: string = item.deadline.substring(0, 10);
        const dated: AssignmentDeadlineItem[] = byDate.get(date) ?? [];
        dated.push(item);
        byDate.set(date, dated);
      }
      this.assignmentDeadlinesByDate = byDate;
      this.assignmentUnavailableByDate = new Map<string, string>();
      this.persistCourseDTO(credentials);
    } catch (e) {
      if (current()) { this.assignmentCatalogError = '课程作业获取失败。'; }
    } finally {
      if (revision === this.assignmentCatalogRevision) { this.assignmentCatalogLoading = false; }
    }
  }

  async loadCloudCourseDirectory(refresh: boolean = false): Promise<void> {
    if (this.cloudCoursesLoading || (!refresh && this.cloudCoursesFetchedAtMillis > 0 &&
      Date.now() - this.cloudCoursesFetchedAtMillis < 10 * 60 * 1000)) { return; }
    if (this.isSampleMode()) {
      this.cloudCoursesError = '示例模式不查询真实课程。';
      return;
    }
    const revision: number = ++this.cloudCoursesRevision;
    const generation: number = this.localDataGeneration;
    const account: string = this.account.trim();
    const password: string = this.password;
    const cloudPassword: string = this.cloudPassword;
    const current: () => boolean = (): boolean => revision === this.cloudCoursesRevision &&
      generation === this.localDataGeneration && account === this.account.trim() &&
      password === this.password && cloudPassword === this.cloudPassword;
    this.cloudCoursesLoading = true;
    this.cloudCoursesError = '';
    try {
      const credentials: Credentials = await this.assignmentCredentialsForRequest();
      if (!current()) { return; }
      if (this.assignmentClient.fetchCourseDirectory === undefined) {
        throw new Error('教学云课程目录暂时不可用。');
      }
      const courses: UCloudCourse[] = await this.assignmentClient.fetchCourseDirectory(credentials, refresh);
      if (!current()) { return; }
      this.cloudCourses = courses;
      this.cloudCoursesFetchedAtMillis = Date.now();
      this.cloudCoursesFetchedAt = StrictDates.formatFetchedAt(this.cloudCoursesFetchedAtMillis);
      this.persistCourseDTO(credentials);
    } catch (e) {
      if (current()) {
        this.cloudCoursesError = e instanceof Error ? e.message : '教学云课程目录暂时不可用。';
      }
    } finally {
      if (revision === this.cloudCoursesRevision) { this.cloudCoursesLoading = false; }
    }
  }

  async selectGradeTerm(termID: string): Promise<void> {
    this.gradeTermID = termID;
    await this.loadGrades(false);
  }

  async selectGradeRecordType(recordType: string): Promise<void> {
    this.gradeRecordType = recordType;
    await this.loadGrades(false);
  }

  async loadGrades(refresh: boolean = false): Promise<void> {
    const revision: number = ++this.gradeRequestRevision;
    const generation: number = this.localDataGeneration;
    const account: string = this.account.trim();
    const draftPassword: string = this.password;
    const current: () => boolean = (): boolean => revision === this.gradeRequestRevision &&
      generation === this.localDataGeneration && account === this.account.trim() &&
      draftPassword === this.password;
    if (this.isSampleMode()) {
      this.gradeSnapshot = null;
      this.gradeError = '示例模式不查询真实成绩。';
      return;
    }
    this.gradeLoading = true;
    this.gradeError = '';
    // 换学期立即移除旧学期卡片；同一学期手动刷新保留旧值并明确错误状态。
    if (this.gradeSnapshot?.termID !== this.gradeTermID ||
      this.gradeSnapshot?.recordType !== this.gradeRecordType) { this.gradeSnapshot = null; }
    try {
      const credentials: Credentials | null = await this.credentialStore.load();
      if (credentials === null || credentials.account.trim() !== account || credentials.password.length === 0) {
        throw CredentialSettingsError.accountRequired();
      }
      if (!current()) { return; }
      if (!this.gradeOptionsLoaded) {
        const options: GradeOptions = await this.gradeClient.options(credentials);
        if (!current()) { return; }
        this.gradeTerms = options.terms;
        this.gradeTermID = options.currentTermID;
        this.gradeOptionsLoaded = true;
      }
      const term: string = this.gradeTermID;
      const type: string = this.gradeRecordType;
      const key: string = generation.toString() + '|' + account + '|' + term + '|' + type;
      const cached: GradeSnapshot | undefined = this.gradeCache.get(key);
      if (!refresh && cached !== undefined) { this.gradeSnapshot = cached; return; }
      const snapshot: GradeSnapshot = await this.gradeClient.fetch(credentials, term, type);
      if (!current()) { return; }
      if (this.gradeCache.size >= 12) {
        const keys: string[] = Array.from(this.gradeCache.keys());
        this.gradeCache.delete(keys[0]);
      }
      this.gradeCache.set(key, snapshot);
      this.gradeSnapshot = snapshot;
    } catch (e) {
      if (current()) { this.gradeError = account.length === 0 || !this.hasSavedPassword ?
        '请先在账户设置中保存教务账号和密码。' : '成绩查询失败，请稍后刷新。'; }
    } finally {
      if (revision === this.gradeRequestRevision) { this.gradeLoading = false; }
    }
  }

  examStatusMessage(): string {
    const synced: ExamSchedule | null = this.schedule?.examSchedule ?? null;
    const matchingTerm: boolean = synced !== null &&
      (this.examQueryTermID.length === 0 || this.examQueryTermID === synced.termID);
    const exams: ExamSchedule | null = this.examQuerySnapshot ?? (matchingTerm ? synced : null);
    if (exams === null) { return ''; }
    if (this.examQueryError.length > 0 || this.examQueryLoading ||
      (this.examQuerySnapshot !== null && exams.items.length === 0 && exams.status === 'fresh')) { return ''; }
    const state: string = exams.status === 'stale' ? '考试刷新失败，正在显示此前安排。' :
      exams.status === 'failed' ? '考试安排暂时无法获取。' :
      exams.items.length === 0 ? '本学期暂无考试安排。' : '考试安排已同步。';
    return this.text(state);
  }

  async refreshSchedule(): Promise<void> {
    if (this.isSampleMode()) {
      this.statusMessage = '正在展示内置示例课表，未连接北邮服务';
      return;
    }
    if (this.isRefreshingSchedule || this.isSavingAccountSettings || this.localDataClearWork !== null) {
      return;
    }
    // 在第一个异步凭据读取前占用门控，避免冷启动自动刷新与用户点击同时发起请求。
    this.isRefreshingSchedule = true;
    const generation: number = this.localDataGeneration;
    const savedAccount: string = (this.savedCredentialAccount ?? '').trim();
    this.scheduleRefreshToken++;
    const refreshToken: number = this.scheduleRefreshToken;
    const current: () => boolean = (): boolean => generation === this.localDataGeneration &&
      refreshToken === this.scheduleRefreshToken && savedAccount === (this.savedCredentialAccount ?? '').trim();
    let credentials: Credentials;
    try {
      const stored: Credentials | null = await this.credentialStore.load();
      if (!current()) {
        if (refreshToken === this.scheduleRefreshToken) { this.isRefreshingSchedule = false; }
        return;
      }
      if (stored === null || savedAccount.length === 0 || stored.account.trim() !== savedAccount ||
        stored.password.length === 0) {
        throw new CredentialSettingsError('请先在账户设置中保存教务账号和密码。');
      }
      credentials = stored;
    } catch (e) {
      if (!current()) { return; }
      this.isRefreshingSchedule = false;
      this.setStatusMessage(e instanceof Error ? e.message : '');
      return;
    }
    this.setStatusMessage('正在获取个人课表…');
    const usesAutomaticTermDetection: boolean = this.automaticTermDetection;
    const automaticFallback: SemesterSuggestion = SemesterLogic.resolveAutomaticLaunchTerm(
      this.schedule?.termID ?? null, this.schedule?.termStartDate ?? null, StrictDates.todayParts());
    const fallbackTermID: string = usesAutomaticTermDetection ? automaticFallback.termID :
      this.termID.trim();
    const fallbackTermStart: string = usesAutomaticTermDetection ? automaticFallback.termStartDate :
      this.termStartDate.trim();
    if (!SemesterLogic.isValidTermID(fallbackTermID)) {
      this.isRefreshingSchedule = false;
      this.setStatusMessage(CredentialSettingsError.invalidTermID().message);
      return;
    }
    if (StrictDates.parseDateString(fallbackTermStart) === null) {
      this.isRefreshingSchedule = false;
      this.setStatusMessage(CredentialSettingsError.invalidTermStartDate().message);
      return;
    }

    const work: Promise<void> = (async (): Promise<void> => {
      try {
        await this.loadCourseRemovals();
        const fetched: ScheduleSnapshot = await this.scheduleClient.fetch(
          credentials, fallbackTermID, fallbackTermStart, usesAutomaticTermDetection ? '' : fallbackTermID);
        if (!current()) {
          return;
        }
        const resolvedTerm: SemesterSuggestion = SemesterLogic.resolveFetchedTerm(
          usesAutomaticTermDetection, fetched.termID, fetched.termStartDate,
          fallbackTermID, fallbackTermStart);
        const accountKey: string = CourseRemovalLogic.accountScope(savedAccount);
        const resolved: ScheduleSnapshot = new ScheduleSnapshot(
          resolvedTerm.termID, resolvedTerm.termStartDate, fetched.fetchedAt, fetched.courses,
          ExamSchedule.resolveRefresh(fetched.examSchedule, this.rawSchedule?.examSchedule ?? null,
            resolvedTerm.termID, accountKey), accountKey);
        const persisted: boolean = await this.schedulePersistence.saveIfCurrent(
          resolved, current);
        if (!persisted || !current()) {
          return;
        }
        this.rawSchedule = resolved;
        this.scheduleAccount = savedAccount;
        this.applyCourseRemovals();
        this.synchronizeWidgetSchedule();
        this.calendarImportStatusMessage = '';
        if (usesAutomaticTermDetection) {
          // 自动检测开启时用教务返回的学期覆盖本地（对应 Android
          // automaticTermDetectionEnabled）；关闭时保留手动填写值。
          this.termID = resolved.termID;
          this.termStartDate = resolved.termStartDate;
          await this.preferences.setString('termID', this.termID);
          await this.preferences.setString('termStartDate', this.termStartDate);
        }
        this.synchronizeSelectedSlots();
        this.dailyCourseNotificationDirty = true;
        this.reconcileDailyCourseNotifications(false);
        this.setStatusMessage('个人课表已更新，共 ' + (this.schedule?.courses.length ?? 0).toString() + ' 门课程', true);
      } catch (e) {
        if (!current()) {
          return;
        }
        this.setStatusMessage(e instanceof Error ? e.message : '');
      } finally {
        if (refreshToken === this.scheduleRefreshToken) {
          this.isRefreshingSchedule = false;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  // ---------- 系统日历导入 ----------

  async importScheduleToCalendar(): Promise<void> {
    if (this.isSampleMode()) {
      if (this.isReviewDemo() && this.schedule !== null) {
        try {
          const count: number = CalendarImportLogic.eventDrafts(this.schedule).length;
          this.calendarImportStatusMessage = '示例模式已模拟同步 ' + count.toString() +
            ' 个课程日期，未写入系统日历';
        } catch (e) {
          this.calendarImportStatusMessage = e instanceof Error ? e.message : '';
        }
      } else {
        this.calendarImportStatusMessage = '示例模式不会访问系统日历';
      }
      return;
    }
    if (this.isImportingCalendar) {
      return;
    }
    if (this.schedule === null) {
      this.calendarImportStatusMessage = CalendarImportError.noSchedule().message;
      return;
    }
    this.isImportingCalendar = true;
    this.calendarImportToken++;
    const importToken: number = this.calendarImportToken;
    this.calendarImportStatusMessage = '正在导入系统日历…';
    const generation: number = this.localDataGeneration;
    const schedule: ScheduleSnapshot = this.schedule;

    const work: Promise<void> = (async (): Promise<void> => {
      try {
        const result: CalendarImportResult = await this.calendarImporter.importSchedule(schedule);
        if (generation !== this.localDataGeneration || importToken !== this.calendarImportToken) {
          return;
        }
        if (result.total() === 0) {
          this.calendarImportStatusMessage = '课表中没有可导入的课程日期';
        } else {
          this.calendarImportStatusMessage = '日历同步完成：新增 ' + result.inserted.toString() +
            '，更新 ' + result.updated.toString() + '，删除 ' + result.deleted.toString() +
            '，已存在 ' + result.unchanged.toString();
        }
      } catch (e) {
        if (generation !== this.localDataGeneration || importToken !== this.calendarImportToken) {
          return;
        }
        this.calendarImportStatusMessage = e instanceof Error ? e.message : '';
      } finally {
        if (importToken === this.calendarImportToken) {
          this.isImportingCalendar = false;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  async importFavoritesToCalendar(): Promise<void> {
    if (this.favoriteDeadlines.length === 0) {
      this.calendarImportStatusMessage = '暂无已收藏日程。';
      return;
    }
    if (this.isSampleMode()) {
      this.calendarImportStatusMessage = '示例模式已模拟导入 ' +
        this.favoriteDeadlines.length.toString() + ' 条收藏日程，未写入系统日历';
      return;
    }
    if (this.isImportingCalendar) {
      return;
    }
    this.isImportingCalendar = true;
    this.calendarImportToken++;
    const importToken: number = this.calendarImportToken;
    this.calendarImportStatusMessage = '正在导入已收藏日程…';
    const generation: number = this.localDataGeneration;
    const favorites: PublicDeadlineItem[] = this.favoriteDeadlines.slice();
    const work: Promise<void> = (async (): Promise<void> => {
      try {
        const result: CalendarImportResult = await this.calendarImporter.importFavorites(favorites);
        if (generation !== this.localDataGeneration || importToken !== this.calendarImportToken) {
          return;
        }
        this.calendarImportStatusMessage = '收藏日程同步完成：新增 ' + result.inserted.toString() +
          '，更新 ' + result.updated.toString() + '，删除 ' + result.deleted.toString() +
          '，已存在 ' + result.unchanged.toString();
      } catch (e) {
        if (generation !== this.localDataGeneration || importToken !== this.calendarImportToken) {
          return;
        }
        this.calendarImportStatusMessage = e instanceof Error ? e.message : '';
      } finally {
        if (importToken === this.calendarImportToken) {
          this.isImportingCalendar = false;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  // ---------- 空教室刷新 ----------

  private classroomRefreshKey(day: string, campusID: string): string {
    return day + '/' + campusID;
  }

  private updateClassroomRefreshState(): void {
    this.isRefreshingClassrooms = this.classroomRefreshTokens.has(
      this.classroomRefreshKey(this.classroomTodayString(), this.queryCampusID));
    if (!this.isRefreshingClassrooms && this.classroomStatusMessage === '正在获取当天空教室…') {
      this.classroomStatusMessage = '';
    }
  }

  refreshClassroomsIfNeeded(): void {
    if (this.isSampleMode()) {
      return;
    }
    if (this.classroomForecastDate.length > 0) {
      this.synchronizeClassroomQueryDay();
      return;
    }
    const work: Promise<void> = (async (): Promise<void> => {
      // 等待 launch 完成（凭据/缓存就绪），避免启动竞态误报与重复请求。
      if (this.launchPromise !== null) {
        await this.launchPromise.catch(() => {});
      }
      if (this.classroomForecastDate.length > 0 || this.currentCampusClassroom() !== null) {
        return;
      }
      await this.refreshClassrooms(false);
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  async refreshClassrooms(force: boolean = true): Promise<void> {
    this.synchronizePastClassroomSlots();
    if (this.isSampleMode()) {
      this.classroomStatusMessage = '正在展示内置示例空教室，未连接北邮服务';
      return;
    }
    const campusID: string = this.queryCampusID;
    const targetDate: string = this.classroomTodayString();
    const scope: string = this.classroomRefreshKey(targetDate, campusID);
    if (this.classroomForecastDate.length > 0 || this.classroomRefreshTokens.has(scope) ||
      this.localDataClearWork !== null || this.isSavingAccountSettings) {
      return;
    }
    if (!force && ClassroomCacheLogic.campus(this.classroomsCache, targetDate, campusID) !== null) {
      return;
    }
    // 不同校区可独立完成，同日同校区在读取凭据前即去重。
    const refreshToken: number = ++this.classroomRefreshToken;
    this.classroomRefreshTokens.set(scope, refreshToken);
    this.updateClassroomRefreshState();
    this.classroomStatusMessage = '正在获取当天空教室…';
    const generation: number = this.localDataGeneration;
    const isCurrent: () => boolean = (): boolean => generation === this.localDataGeneration &&
      this.classroomRefreshTokens.get(scope) === refreshToken && targetDate === this.classroomTodayString() &&
      !this.isSampleMode() && !this.isSavingAccountSettings && this.localDataClearWork === null;
    const isSelectedCampus: () => boolean = (): boolean => this.queryCampusID === campusID;

    try {
      await this.launchPromise?.catch(() => {});
      if (!isCurrent()) { return; }
      if (!force && ClassroomCacheLogic.campus(this.classroomsCache, targetDate, campusID) !== null) {
        if (isSelectedCampus()) { this.classroomStatusMessage = ''; }
        return;
      }
      const credentials: Credentials | null = await this.credentialStore.load().catch(() => null);
      if (!isCurrent()) { return; }
      const fetched: ClassroomsCache = await this.classroomClient.fetch(credentials, targetDate, isCurrent, campusID);
      if (!isCurrent() || fetched.targetDate !== targetDate) { return; }
      if (ClassroomCacheLogic.campus(fetched, targetDate, campusID) === null) {
        throw new Error('当天空教室获取失败');
      }
      await this.classroomPersistence.mergeIfCurrent(fetched, isCurrent,
        (): ClassroomsCache | null => this.classroomsCache, (merged: ClassroomsCache): void => {
          this.classroomsCache = merged;
        });
      if (!isCurrent() || !isSelectedCampus()) { return; }
      this.classroomStatusMessage = '当天空教室已更新';
      if (this.classroomForecastDate.length > 0) { return; }
      this.synchronizePastClassroomSlots();
      const buildings: Set<string> = new Set<string>(this.campusBuildings());
      this.selectedBuildings = new Set<string>(Array.from(this.selectedBuildings)
        .filter((building: string): boolean => buildings.has(building)));
    } catch (e) {
      if (!isCurrent() || !isSelectedCampus()) { return; }
      this.classroomStatusMessage = e instanceof Error ? e.message : '';
    } finally {
      if (this.classroomRefreshTokens.get(scope) === refreshToken) {
        this.classroomRefreshTokens.delete(scope);
        this.updateClassroomRefreshState();
        if (targetDate !== this.classroomTodayString() && this.classroomForecastDate.length === 0) {
          this.refreshClassroomsIfNeeded();
        }
      }
    }
  }

  // ---------- 校区天气 ----------

  private resetWeatherState(): void {
    this.weatherRevision++;
    this.weatherDay = '';
    this.weatherByCampus = new Map<string, CampusWeather>();
    this.weatherErrors = new Map<string, string>();
    this.loadingWeatherCampuses = new Set<string>();
  }

  loadWeather(campusID: string, force: boolean = false): void {
    if (!this.weatherEnabled) {
      return;
    }
    // The planner's selected date may be in the future. Weather always uses
    // the current Beijing day, including when the app resumes after midnight.
    const day: DateParts = this.classroomToday();
    const today: string = StrictDates.formatDateParts(day);
    if (today !== this.weatherDay) {
      if (this.weatherDay.length > 0) { this.resetWeatherState(); }
      this.weatherDay = today;
    }
    if (!force && this.weatherByCampus.has(campusID)) {
      return;
    }
    if (this.loadingWeatherCampuses.has(campusID)) {
      return;
    }
    if (this.isSampleMode()) {
      const sampleWeather: Map<string, CampusWeather> =
        new Map<string, CampusWeather>(this.weatherByCampus);
      sampleWeather.set(campusID, SampleData.weather(campusID));
      this.weatherByCampus = sampleWeather;
      return;
    }

    const loading: Set<string> = new Set<string>(this.loadingWeatherCampuses);
    loading.add(campusID);
    this.loadingWeatherCampuses = loading;
    const errors: Map<string, string> = new Map<string, string>(this.weatherErrors);
    errors.delete(campusID);
    this.weatherErrors = errors;
    const revision: number = this.weatherRevision;

    const work: Promise<void> = (async (): Promise<void> => {
      try {
        const fetched: CampusWeather = await this.weatherClient.fetchWeather(campusID);
        if (revision !== this.weatherRevision || today !== this.classroomTodayString()) { return; }
        if (fetched.campusID !== campusID || fetched.days.length < 2 || fetched.days[0].date !== today ||
          fetched.days[1].date !== StrictDates.formatDateParts(StrictDates.addDays(day, 1))) {
          throw new Error('天气获取失败');
        }
        const next: Map<string, CampusWeather> = new Map<string, CampusWeather>(this.weatherByCampus);
        next.set(campusID, fetched);
        this.weatherByCampus = next;
      } catch (e) {
        if (revision !== this.weatherRevision || today !== this.classroomTodayString()) { return; }
        const nextErrors: Map<string, string> = new Map<string, string>(this.weatherErrors);
        nextErrors.set(campusID, e instanceof Error ? e.message : '天气获取失败。');
        this.weatherErrors = nextErrors;
      } finally {
        if (revision === this.weatherRevision) {
          const nextLoading: Set<string> = new Set<string>(this.loadingWeatherCampuses);
          nextLoading.delete(campusID);
          this.loadingWeatherCampuses = nextLoading;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  // ---------- 月视图日期详情（作业 / 黄历 / DDL） ----------

  private resetCalendarDailyInfoState(): void {
    this.newAssignmentNotice = null;
    this.assignmentMomentCatalog = [];
    this.calendarDailyInfoRevision++;
    this.assignmentCatalogRevision++;
    this.cloudCoursesRevision++;
    this.assignmentCatalog = [];
    this.assignmentCatalogFetchedAt = '';
    this.assignmentCatalogFetchedAtMillis = 0;
    this.assignmentCatalogLoading = false;
    this.assignmentCatalogError = '';
    this.cloudCourses = [];
    this.cloudCoursesLoading = false;
    this.cloudCoursesError = '';
    this.cloudCoursesFetchedAt = '';
    this.cloudCoursesFetchedAtMillis = 0;
    this.almanacByDate = new Map<string, AlmanacInfo>();
    this.almanacErrors = new Map<string, string>();
    this.loadingAlmanacDates = new Set<string>();
    this.publicDeadlinesByDate = new Map<string, PublicDeadlineSnapshot>();
    this.publicDeadlineErrors = new Map<string, string>();
    this.loadingPublicDeadlineDates = new Set<string>();
    this.assignmentDeadlinesByDate = new Map<string, AssignmentDeadlineItem[]>();
    this.assignmentUnavailableByDate = new Map<string, string>();
    this.loadingAssignmentDates = new Set<string>();
    this.assignmentMarkerLoadingDates.clear();
    this.deadlineMarkerLoadingDates.clear();
    this.assignmentClient.reset();
    this.courseDTOHydration = null;
    this.courseDTOScope = '';
    this.courseDTOGeneration++;
  }

  // 月格/年格标记的批量预取与视图动画分离。作业和公开 DDL 是两个完全
  // 独立的任务：两者同时启动，各自复用客户端的全量 single-flight，并在
  // 自己完成时立即提交 Map，公开 DDL 不等待 UCloud 登录或课程遍历。
  prefetchCalendarMarkers(days: DateParts[]): void {
    const assignmentDates: string[] = [];
    const deadlineDates: string[] = [];
    const seen: Set<string> = new Set<string>();
    for (const day of days) {
      const date: string = StrictDates.formatDateParts(day);
      if (seen.has(date)) {
        continue;
      }
      seen.add(date);
      const needsAssignments: boolean = !this.assignmentDeadlinesByDate.has(date) &&
        !this.assignmentUnavailableByDate.has(date) &&
        !this.assignmentMarkerLoadingDates.has(date);
      const needsDeadlines: boolean = this.hasEnabledRemoteDeadlines() &&
        !this.publicDeadlinesByDate.has(date) &&
        !this.deadlineMarkerLoadingDates.has(date);
      if (needsAssignments) {
        assignmentDates.push(date);
        this.assignmentMarkerLoadingDates.add(date);
      }
      if (needsDeadlines) {
        deadlineDates.push(date);
        this.deadlineMarkerLoadingDates.add(date);
      }
    }
    if (assignmentDates.length === 0 && deadlineDates.length === 0) {
      return;
    }
    const revision: number = this.calendarDailyInfoRevision;
    const assignmentWork: Promise<void> = this.prefetchAssignmentMarkers(
      assignmentDates, revision);
    const deadlineWork: Promise<void> = this.prefetchPublicDeadlineMarkers(
      deadlineDates, revision);
    assignmentWork.finally((): void => {
      for (const date of assignmentDates) {
        this.assignmentMarkerLoadingDates.delete(date);
      }
    }).catch(() => {
      // 作业源在内部降级，不让预取失败泄漏为未处理 Promise。
    });
    deadlineWork.finally((): void => {
      for (const date of deadlineDates) {
        this.deadlineMarkerLoadingDates.delete(date);
      }
    }).catch(() => {
      // 公开 DDL 源在内部降级，不让预取失败泄漏为未处理 Promise。
    });
  }

  prewarmCalendarViewport(selectedDate: DateParts, markerDays: DateParts[],
    holidayYears: number[]): void {
    for (const year of holidayYears) {
      this.ensureHolidays(year, false);
    }
    this.prefetchCalendarMarkers(markerDays);
    this.loadCalendarDailyInfo(StrictDates.formatDateParts(selectedDate));
  }

  private async prefetchAssignmentMarkers(dates: string[], revision: number): Promise<void> {
    if (dates.length === 0) {
      return;
    }
    const results: Map<string, AssignmentDeadlineItem[]> =
      new Map<string, AssignmentDeadlineItem[]>();
    if (this.isSampleMode()) {
      for (const date of dates) {
        const parts: DateParts | null = StrictDates.parseDateString(date);
        results.set(date, parts !== null && parts.day % 5 === 3 ?
          [new AssignmentDeadlineItem(
            'sample-assignment', '示例课程作业', '示例课程', date + ' 23:59:00', '未提交')] : []);
      }
    } else {
      try {
        const credentials: Credentials = await this.assignmentCredentialsForRequest();
        if (revision !== this.calendarDailyInfoRevision) { return; }
        const requests: Promise<void>[] = [];
        for (const date of dates) {
          const request: Promise<void> = this.assignmentClient.fetch(credentials, date)
            .then((items: AssignmentDeadlineItem[]): void => {
              results.set(date, items);
            })
            .catch((): void => {
              // 单日筛选失败不阻塞同批其他日期，也不影响公开 DDL 任务。
            });
          requests.push(request);
        }
        await Promise.all(requests);
      } catch (e) {
        // 未登录或凭据不可用时公开 DDL 任务仍独立运行并提交。
      }
    }
    if (revision !== this.calendarDailyInfoRevision || results.size === 0) {
      return;
    }
    const assignments: Map<string, AssignmentDeadlineItem[]> =
      new Map<string, AssignmentDeadlineItem[]>(this.assignmentDeadlinesByDate);
    results.forEach((items: AssignmentDeadlineItem[], date: string) => {
      assignments.set(date, items);
    });
    this.assignmentDeadlinesByDate = assignments;
  }

  private async prefetchPublicDeadlineMarkers(dates: string[], revision: number): Promise<void> {
    if (dates.length === 0 || !this.hasEnabledRemoteDeadlines()) {
      return;
    }
    const results: Map<string, PublicDeadlineSnapshot> =
      new Map<string, PublicDeadlineSnapshot>();
    if (this.isSampleMode()) {
      for (const date of dates) {
        const parts: DateParts | null = StrictDates.parseDateString(date);
        const items: PublicDeadlineItem[] = parts !== null && parts.day % 7 === 2 ?
          [new PublicDeadlineItem(
            'sample-competition', '全国大学生示例竞赛', PublicDeadlineKind.competition,
            PublicDeadlineSource.contestDDL, date + 'T23:59:00+08:00', '示例组委会', null)] : [];
        results.set(date, new PublicDeadlineSnapshot(date, items,
          'https://nemoyuzx.github.io/contest-ddl/data/competitions.json', false));
      }
    } else {
      const requests: Promise<void>[] = [];
      for (const date of dates) {
        const request: Promise<void> = this.fetchCombinedDeadlines(date, false, false)
          .then((snapshot: PublicDeadlineSnapshot): void => {
            results.set(date, snapshot);
          })
          .catch((): void => {
            // 标记预取静默降级；选中日期详情仍会提供可重试错误。
          });
        requests.push(request);
      }
      await Promise.all(requests);
    }
    if (revision !== this.calendarDailyInfoRevision || results.size === 0) {
      return;
    }
    const deadlines: Map<string, PublicDeadlineSnapshot> =
      new Map<string, PublicDeadlineSnapshot>(this.publicDeadlinesByDate);
    results.forEach((snapshot: PublicDeadlineSnapshot, date: string) => {
      deadlines.set(date, snapshot);
    });
    this.publicDeadlinesByDate = deadlines;
  }

  loadCalendarDailyInfo(date: string, forceAlmanac: boolean = false,
    forceDeadlines: boolean = false): void {
    if (StrictDates.parseDateString(date) === null) {
      return;
    }
    this.loadAssignments(date, false);
    if (this.almanacEnabled) {
      this.loadAlmanac(date, forceAlmanac);
    }
    if (this.hasEnabledRemoteDeadlines()) {
      this.loadPublicDeadlines(date, forceDeadlines);
    }
  }

  retryAssignments(date: string): void {
    this.loadAssignments(date, true);
  }

  private loadAssignments(date: string, force: boolean): void {
    if ((!force && (this.assignmentDeadlinesByDate.has(date) ||
      this.assignmentUnavailableByDate.has(date))) || this.loadingAssignmentDates.has(date)) {
      return;
    }
    const assignments: Map<string, AssignmentDeadlineItem[]> =
      new Map<string, AssignmentDeadlineItem[]>(this.assignmentDeadlinesByDate);
    const unavailable: Map<string, string> = new Map<string, string>(this.assignmentUnavailableByDate);
    if (this.isSampleMode()) {
      assignments.set(date, [new AssignmentDeadlineItem(
        'sample-assignment', '示例课程作业', '示例课程', date + ' 23:59:00', '未提交')]);
      unavailable.delete(date);
      this.assignmentDeadlinesByDate = assignments;
      this.assignmentUnavailableByDate = unavailable;
      return;
    }
    this.assignmentDeadlinesByDate = assignments;
    unavailable.set(date, '正在同步云课堂作业…');
    this.assignmentUnavailableByDate = unavailable;
    const loading: Set<string> = new Set<string>(this.loadingAssignmentDates);
    loading.add(date);
    this.loadingAssignmentDates = loading;
    const revision: number = this.calendarDailyInfoRevision;
    const work: Promise<void> = (async (): Promise<void> => {
      try {
        const credentials: Credentials = await this.assignmentCredentialsForRequest();
        if (revision !== this.calendarDailyInfoRevision) { return; }
        const fetched: AssignmentDeadlineItem[] = await this.assignmentClient.fetch(credentials, date);
        if (revision !== this.calendarDailyInfoRevision) {
          return;
        }
        const nextAssignments: Map<string, AssignmentDeadlineItem[]> =
          new Map<string, AssignmentDeadlineItem[]>(this.assignmentDeadlinesByDate);
        nextAssignments.set(date, fetched);
        this.assignmentDeadlinesByDate = nextAssignments;
        const nextUnavailable: Map<string, string> =
          new Map<string, string>(this.assignmentUnavailableByDate);
        nextUnavailable.delete(date);
        this.assignmentUnavailableByDate = nextUnavailable;
      } catch (e) {
        if (revision !== this.calendarDailyInfoRevision) {
          return;
        }
        const nextAssignments: Map<string, AssignmentDeadlineItem[]> =
          new Map<string, AssignmentDeadlineItem[]>(this.assignmentDeadlinesByDate);
        nextAssignments.set(date, []);
        this.assignmentDeadlinesByDate = nextAssignments;
        const nextUnavailable: Map<string, string> =
          new Map<string, string>(this.assignmentUnavailableByDate);
        nextUnavailable.set(date, e instanceof Error ? e.message : '课程作业获取失败。');
        this.assignmentUnavailableByDate = nextUnavailable;
      } finally {
        if (revision === this.calendarDailyInfoRevision) {
          const nextLoading: Set<string> = new Set<string>(this.loadingAssignmentDates);
          nextLoading.delete(date);
          this.loadingAssignmentDates = nextLoading;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  private loadAlmanac(date: string, force: boolean): void {
    if (!this.almanacEnabled || (!force && this.almanacByDate.has(date)) ||
      this.loadingAlmanacDates.has(date)) {
      return;
    }
    if (this.isSampleMode()) {
      const sample: Map<string, AlmanacInfo> = new Map<string, AlmanacInfo>(this.almanacByDate);
      sample.set(date, new AlmanacInfo(
        date, '星期六', '七月初十', '丙午', '丙申', '戊辰', '马',
        null, null, null, '学习、交流、制定计划', '拖延、熬夜'));
      this.almanacByDate = sample;
      return;
    }
    const loading: Set<string> = new Set<string>(this.loadingAlmanacDates);
    loading.add(date);
    this.loadingAlmanacDates = loading;
    const errors: Map<string, string> = new Map<string, string>(this.almanacErrors);
    errors.delete(date);
    this.almanacErrors = errors;
    const revision: number = this.calendarDailyInfoRevision;
    const work: Promise<void> = (async (): Promise<void> => {
      try {
        const fetched: AlmanacInfo = await this.calendarDailyInfoClient.fetchAlmanac(date);
        if (revision !== this.calendarDailyInfoRevision) {
          return;
        }
        const next: Map<string, AlmanacInfo> = new Map<string, AlmanacInfo>(this.almanacByDate);
        next.set(date, fetched);
        this.almanacByDate = next;
      } catch (e) {
        if (revision !== this.calendarDailyInfoRevision) {
          return;
        }
        const nextErrors: Map<string, string> = new Map<string, string>(this.almanacErrors);
        nextErrors.set(date, e instanceof Error ? e.message : '黄历获取失败。');
        this.almanacErrors = nextErrors;
      } finally {
        if (revision === this.calendarDailyInfoRevision) {
          const nextLoading: Set<string> = new Set<string>(this.loadingAlmanacDates);
          nextLoading.delete(date);
          this.loadingAlmanacDates = nextLoading;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  private loadPublicDeadlines(date: string, force: boolean): void {
    if (!this.hasEnabledRemoteDeadlines() ||
      (!force && this.publicDeadlinesByDate.has(date)) ||
      this.loadingPublicDeadlineDates.has(date)) {
      return;
    }
    if (this.isSampleMode()) {
      const sample: Map<string, PublicDeadlineSnapshot> =
        new Map<string, PublicDeadlineSnapshot>(this.publicDeadlinesByDate);
      sample.set(date, new PublicDeadlineSnapshot(date, [new PublicDeadlineItem(
        'sample-competition', '全国大学生示例竞赛', PublicDeadlineKind.competition,
        PublicDeadlineSource.contestDDL, date + 'T23:59:00+08:00', '示例组委会', null)],
      'https://nemoyuzx.github.io/contest-ddl/data/competitions.json', false));
      this.publicDeadlinesByDate = sample;
      return;
    }
    const loading: Set<string> = new Set<string>(this.loadingPublicDeadlineDates);
    loading.add(date);
    this.loadingPublicDeadlineDates = loading;
    const errors: Map<string, string> = new Map<string, string>(this.publicDeadlineErrors);
    errors.delete(date);
    this.publicDeadlineErrors = errors;
    const revision: number = this.calendarDailyInfoRevision;
    const work: Promise<void> = (async (): Promise<void> => {
      try {
        const fetched: PublicDeadlineSnapshot = await this.fetchCombinedDeadlines(
          date, force, force);
        if (revision !== this.calendarDailyInfoRevision) {
          return;
        }
        const next: Map<string, PublicDeadlineSnapshot> =
          new Map<string, PublicDeadlineSnapshot>(this.publicDeadlinesByDate);
        next.set(date, fetched);
        this.publicDeadlinesByDate = next;
      } catch (e) {
        if (revision !== this.calendarDailyInfoRevision) {
          return;
        }
        const nextErrors: Map<string, string> = new Map<string, string>(this.publicDeadlineErrors);
        nextErrors.set(date, e instanceof Error ? e.message : 'DDL 获取失败。');
        this.publicDeadlineErrors = nextErrors;
      } finally {
        if (revision === this.calendarDailyInfoRevision) {
          const nextLoading: Set<string> = new Set<string>(this.loadingPublicDeadlineDates);
          nextLoading.delete(date);
          this.loadingPublicDeadlineDates = nextLoading;
        }
      }
    })();
    work.catch(() => {
      // 已在内部处理。
    });
  }

  private async fetchCombinedDeadlines(date: string, forceRemote: boolean,
    prewarmBuiltIn: boolean): Promise<PublicDeadlineSnapshot> {
    const groups: PublicDeadlineItem[][] = [];
    const errors: string[] = [];
    let source: string = this.customDeadlinesURL;
    let usedBackup: boolean = false;
    if (this.hasEnabledBuiltInDeadlines()) {
      try {
        const builtIn: PublicDeadlineSnapshot = prewarmBuiltIn ?
          await this.calendarDailyInfoClient.prewarmDeadlines(date, forceRemote) :
          await this.calendarDailyInfoClient.fetchDeadlines(date);
        groups.push(builtIn.items);
        source = builtIn.source;
        usedBackup = builtIn.usedBackup;
      } catch (e) {
        errors.push(e instanceof Error ? e.message : '公开 DDL 获取失败。');
      }
    }
    if (this.customDeadlinesEnabled && CustomDeadlineURLPolicy.allows(this.customDeadlinesURL)) {
      try {
        const custom: PublicDeadlineSnapshot = await this.calendarDailyInfoClient
          .fetchCustomDeadlines(this.customDeadlinesURL, date, forceRemote, prewarmBuiltIn);
        groups.push(custom.items);
        if (source.length === 0) {
          source = custom.source;
        }
      } catch (e) {
        errors.push(e instanceof Error ? e.message : '自定义日程获取失败。');
      }
    }
    if (groups.length === 0) {
      throw new Error(errors.length > 0 ? errors.join('；') : '当前没有启用的日程来源。');
    }
    return new PublicDeadlineSnapshot(
      date, PublicDeadlineResponseParser.merge(groups), source, usedBackup);
  }

  // ---------- 节假日 ----------

  holidayItems(year: number): HolidayItem[] {
    const snapshot: HolidaysSnapshot | undefined = this.holidaysByYear.get(year);
    return snapshot === undefined ? [] : snapshot.items;
  }

  holidayDayState(date: DateParts): HolidayDayState {
    const snapshot: HolidaysSnapshot | undefined = this.holidaysByYear.get(date.year);
    if (snapshot === undefined) { return HolidayDayState.unknown; }
    const day: string = StrictDates.formatDateParts(date);
    const item: HolidayItem | undefined = snapshot.items.find((value: HolidayItem): boolean => value.date === day);
    if (item === undefined) { return HolidayDayState.ordinary; }
    return item.type === 'holiday' ? HolidayDayState.holiday : HolidayDayState.workday;
  }

  refreshHolidayYears(nowMillis: number = Date.now()): void {
    const today: DateParts = StrictDates.todayParts(nowMillis);
    if (!today.equals(this.holidayToday)) { this.holidayToday = today; }
    void this.ensureHolidays(today.year, false, nowMillis);
    void this.ensureHolidays(today.year + 1, false, nowMillis);
  }

  async ensureHolidays(year: number, force: boolean = false, nowMillis: number = Date.now()): Promise<void> {
    if (!HolidayDefaults.supportsYear(year) || this.localDataClearWork !== null) { return; }
    if (this.isSampleMode()) {
      if (!this.holidaysByYear.has(year)) {
        const sample: HolidaysSnapshot | null = SampleData.holidaysOrNull(year);
        if (sample !== null) { this.holidaysByYear.set(year, sample); }
      }
      return;
    }
    const current: HolidaysSnapshot | undefined = this.holidaysByYear.get(year);
    if (!force && current !== undefined && AppModel.isFreshHolidaySnapshot(current, nowMillis)) { return; }
    const token: number | null = this.holidayLoads.begin(year, nowMillis);
    if (token === null) { return; }
    const generation: number = this.localDataGeneration;
    const ownsRequest: () => boolean = (): boolean => this.holidayLoads.owns(year, token) &&
      generation === this.localDataGeneration && this.localDataClearWork === null;

    const fallback: HolidaysSnapshot | null = HolidayOfflineFallback.snapshot(year);
    try {
      if (current === undefined) {
        let cached: HolidaysSnapshot | null = null;
        try {
          cached = await this.holidayStore.load(year);
        } catch (e) {
          // Invalid or missing disk data must not stop a remote refresh.
        }
        if (!ownsRequest()) { return; }
        if (cached !== null && cached.year === year && AppModel.isTrustedHolidayCacheSource(cached) &&
          HolidayAnnualCoverage.isComplete(cached)) {
          this.holidaysByYear.set(year, cached);
          if (!force && AppModel.isFreshHolidaySnapshot(cached, nowMillis)) {
            this.holidayStatusByYear.delete(year);
            return;
          }
        } else if (fallback !== null) {
          this.holidaysByYear.set(year, fallback);
        }
      }

      let retryAt: number | null = null;
      try { retryAt = await this.holidayStore.loadRetryAt?.(year) ?? null; } catch (e) {}
      if (!ownsRequest()) { return; }
      if (retryAt !== null && retryAt > nowMillis && retryAt - nowMillis <= 24 * HolidayDefaults.failureRetryMs) {
        this.holidayLoads.retryAfter(year, retryAt);
        this.showHolidayFailure(year, fallback);
        return;
      }

      const fetched: HolidaysSnapshot = await this.holidayClient.fetch(year);
      if (!ownsRequest()) { return; }
      if (fetched.year !== year || !HolidayAnnualCoverage.isComplete(fetched)) {
        throw new Error('节假日数据暂不可用');
      }
      this.holidaysByYear.set(year, fetched);
      this.holidayStatusByYear.delete(year);
      this.holidayLoads.success(year);
      // A disk failure must not discard a valid response already shown in memory.
      try { await this.trackHolidayWrite(this.holidayStore.save(fetched)); } catch (e) {}
    } catch (e) {
      if (!ownsRequest()) { return; }
      const retryDelay: number = e instanceof HolidayYearUnpublishedError ?
        StrictDates.millisecondsUntilNextBeijingDay(nowMillis) : HolidayDefaults.failureRetryMs;
      const deadline: number = nowMillis + retryDelay;
      this.holidayLoads.retryAfter(year, deadline);
      this.showHolidayFailure(year, fallback);
      try { await this.trackHolidayWrite(this.holidayStore.saveRetryAt?.(year, deadline)); } catch (e) {}
    } finally {
      this.holidayLoads.finish(year, token);
    }
  }

  private showHolidayFailure(year: number, fallback: HolidaysSnapshot | null): void {
    const displayed: HolidaysSnapshot | undefined = this.holidaysByYear.get(year);
    if (displayed === undefined) {
      this.holidayStatusByYear.set(year, '节假日数据暂不可用');
    } else if (fallback !== null && displayed.source === fallback.source) {
      this.holidayStatusByYear.set(year, '节假日更新失败，正在使用内置数据');
    } else {
      this.holidayStatusByYear.set(year, '节假日更新失败，正在使用本地缓存');
    }
  }

  private async trackHolidayWrite(write: Promise<void> | undefined): Promise<void> {
    if (write === undefined) { return; }
    this.holidayWrites.add(write);
    try { await write; } finally { this.holidayWrites.delete(write); }
  }

  // ---------- 内部实现 ----------

  private async loadCredentials(draftRevision: number = this.credentialDraftRevision,
    generation: number = this.localDataGeneration): Promise<void> {
    if (generation !== this.localDataGeneration || this.localDataClearWork !== null ||
      draftRevision !== this.credentialDraftRevision) { return; }
    try {
      const credentials: Credentials | null = await this.credentialStore.load();
      if (generation !== this.localDataGeneration || this.localDataClearWork !== null ||
        draftRevision !== this.credentialDraftRevision) { return; }
      if (credentials === null) {
        this.password = '';
        this.updateSavedCredentialState(null);
        return;
      }
      this.account = credentials.account;
      this.password = '';
      this.updateSavedCredentialState(credentials);
    } catch (e) {
      if (generation !== this.localDataGeneration || draftRevision !== this.credentialDraftRevision) { return; }
      this.password = '';
      this.updateSavedCredentialState(null);
      this.statusMessage = e instanceof Error ? e.message : '';
    }
  }

  private async assignmentCredentialsForRequest(): Promise<Credentials> {
    const stored: Credentials | null = await this.credentialStore.load();
    if (stored === null || stored.account.trim() !== this.account.trim() || stored.effectiveCloudPassword().length === 0) {
      throw CredentialSettingsError.accountRequired();
    }
    await this.hydrateCourseDTO(stored);
    return stored;
  }

  private invalidateCourseDTOCache(): void {
    this.resetCalendarDailyInfoState();
  }

  private courseDTOScopeCurrent(scope: string, generation: number): boolean {
    return !this.isSampleMode() && this.localDataClearWork === null && scope === this.courseDTOScope &&
      generation === this.courseDTOGeneration && (!(this.credentialStore instanceof AssetCredentialStore) ||
        (this.credentialStore as AssetCredentialStore).currentCacheScope() === scope);
  }

  private async hydrateCourseDTO(credentials: Credentials): Promise<void> {
    const scope: string = credentials.cacheScope;
    if (!/^[0-9a-f]{32}$/.test(scope) || this.isSampleMode()) { return; }
    if (this.courseDTOScope === scope && this.courseDTOHydration !== null) { return await this.courseDTOHydration; }
    this.courseDTOScope = scope;
    const generation: number = this.courseDTOGeneration;
    const work: Promise<void> = (async (): Promise<void> => {
      const cached: CourseDTOCache | null = await this.courseDTOStore.load(scope);
      if (cached === null || !this.courseDTOScopeCurrent(scope, generation)) { return; }
      this.assignmentClient.installValidatedCache?.(credentials, cached.courses, cached.assignments,
        cached.coursesFetchedAt, cached.assignmentsFetchedAt);
      if (cached.courses !== null && this.cloudCoursesFetchedAtMillis === 0) {
        this.cloudCourses = cached.courses;
        this.cloudCoursesFetchedAtMillis = cached.coursesFetchedAt;
        this.cloudCoursesFetchedAt = StrictDates.formatFetchedAt(cached.coursesFetchedAt);
      }
      if (cached.assignments !== null && this.assignmentCatalogFetchedAtMillis === 0) {
        this.assignmentCatalog = cached.assignments;
        this.assignmentCatalogFetchedAtMillis = cached.assignmentsFetchedAt;
        this.assignmentCatalogFetchedAt = StrictDates.formatFetchedAt(cached.assignmentsFetchedAt);
        const byDate: Map<string, AssignmentDeadlineItem[]> = new Map<string, AssignmentDeadlineItem[]>();
        for (const item of cached.assignments) {
          const date: string = item.deadline.substring(0, 10);
          const items: AssignmentDeadlineItem[] = byDate.get(date) ?? [];
          items.push(item); byDate.set(date, items);
        }
        this.assignmentDeadlinesByDate = byDate;
      }
    })();
    this.courseDTOHydration = work;
    await work;
  }

  private persistCourseDTO(credentials: Credentials): void {
    const scope: string = credentials.cacheScope;
    const generation: number = this.courseDTOGeneration;
    if (!/^[0-9a-f]{32}$/.test(scope)) {
      const warning: string = '本次课程数据已读取，但本地缓存未更新。重启后可能显示此前缓存。';
      if (this.cloudCoursesFetchedAtMillis > 0) { this.cloudCoursesError = warning; }
      if (this.assignmentCatalogFetchedAtMillis > 0) { this.assignmentCatalogError = warning; }
      return;
    }
    if (!this.courseDTOScopeCurrent(scope, generation)) { return; }
    const cache: CourseDTOCache = new CourseDTOCache(scope,
      this.cloudCoursesFetchedAtMillis > 0 ? this.cloudCourses : null,
      this.assignmentCatalogFetchedAtMillis > 0 ? this.assignmentCatalog : null,
      this.cloudCoursesFetchedAtMillis, this.assignmentCatalogFetchedAtMillis);
    const warn: () => void = (): void => {
      if (!this.courseDTOScopeCurrent(scope, generation)) { return; }
      const message: string = '本次课程数据已读取，但本地缓存未更新。重启后可能显示此前缓存。';
      if (cache.courses !== null) { this.cloudCoursesError = message; }
      if (cache.assignments !== null) { this.assignmentCatalogError = message; }
    };
    this.courseDTOStore.save(cache, (): boolean => this.courseDTOScopeCurrent(scope, generation))
      .then((saved: boolean): void => { if (!saved) { warn(); } }).catch(warn);
  }

  private updateSavedCredentialState(credentials: Credentials | null, preserveDraft: boolean = false): void {
    this.savedCredentialAccount = credentials !== null ? credentials.account : null;
    this.hasSavedPassword = credentials !== null && credentials.password.length > 0;
    this.hasSavedCloudPassword = credentials !== null && credentials.cloudPassword.length > 0;
    if (!preserveDraft) {
      this.cloudPassword = '';
      this.useAcademicPasswordForCloud = false;
    }
  }

  private async clearAccountScopedData(): Promise<void> {
    this.assignmentNoticeEpoch++;
    this.newAssignmentStore.clear();
    this.invalidatePendingAccountRequests();
    await this.courseDTOStore.clear();
    const cancelWork: Promise<void> = this.cancelDailyCourseNotifications();
    cancelWork.catch(() => {
      // 取消失败由下次对账兜底。
    });
    if (this.dailyCourseNotificationsEnabled || this.preClassNotificationsEnabled) {
      this.dailyCourseNotificationStatusMessage = '账号已更改，获取课表后将重新安排提醒';
    }
    let failed: boolean = false;
    this.schedule = null;
    this.rawSchedule = null;
    this.scheduleAccount = '';
    try {
      await WidgetSync.clear();
    } catch (e) {
      failed = true;
    }
    this.calendarImportStatusMessage = '';
    try {
      await this.schedulePersistence.clear();
    } catch (e) {
      failed = true;
    }
    try {
      await this.classroomPersistence.clear();
    } catch (e) {
      failed = true;
    }
    this.classroomsCache = null;
    this.classroomStatusMessage = '';
    this.resetCalendarDailyInfoState();
    this.selectedBuildings.clear();
    this.synchronizeSelectedSlots();
    if (failed) {
      throw CredentialSettingsError.accountDataResetFailed();
    }
  }

  private invalidatePendingAccountRequests(): void {
    SJDAPIClient.resetSession();
    this.resetCalendarDailyInfoState();
    this.resetGradeState();
    this.localDataGeneration++;
    this.scheduleRefreshToken++;
    this.isRefreshingSchedule = false;
    this.invalidateClassroomRefresh();
    this.resetClassroomForecast();
    this.classroomForecastCacheDay = '';
    this.classroomForecastCache.clear();
    this.classroomForecastRequests.clear();
  }

  private invalidateClassroomRefresh(): void {
    this.classroomRefreshToken++;
    this.classroomRefreshTokens.clear();
    this.isRefreshingClassrooms = false;
    this.classroomStatusMessage = '';
  }

  private invalidatePendingOperations(): void {
    this.invalidatePendingAccountRequests();
    this.calendarImportToken++;
    this.isImportingCalendar = false;
  }

  private async loadSchedule(): Promise<void> {
    const generation: number = this.localDataGeneration;
    try {
      await this.loadCourseRemovals();
      const cached: ScheduleSnapshot | null = await this.scheduleStore.load();
      if (generation !== this.localDataGeneration || this.localDataClearWork !== null) { return; }
      const savedAccount: string = (this.savedCredentialAccount ?? '').trim();
      const accountKey: string = CourseRemovalLogic.accountScope(savedAccount);
      const loaded: ScheduleSnapshot | null = this.isSampleMode() ||
        (savedAccount.length > 0 && cached?.accountKey === accountKey) ? cached : null;
      let shouldClearLoaded: boolean = false;
      if (this.isSampleMode()) {
        this.schedule = loaded;
        if (loaded !== null) {
          this.termID = loaded.termID;
          this.termStartDate = loaded.termStartDate;
        }
      } else if (this.automaticTermDetection) {
        const canUseLoaded: boolean = loaded !== null &&
          SemesterLogic.canUseAutomaticCachedSchedule(
            loaded.termID, loaded.termStartDate, StrictDates.todayParts());
        this.schedule = canUseLoaded ? loaded : null;
        const resolved: SemesterSuggestion = SemesterLogic.resolveAutomaticLaunchTerm(
          loaded?.termID ?? null, loaded?.termStartDate ?? null, StrictDates.todayParts());
        this.termID = resolved.termID;
        this.termStartDate = resolved.termStartDate;
        // The validated cache and its term are authoritative for this launch;
        // preference writeback failure must not skip applying that cache.
        try {
          await this.preferences.setString('termID', this.termID);
          await this.preferences.setString('termStartDate', this.termStartDate);
        } catch (e) { this.statusMessage = '无法保存本地偏好。'; }
        if (generation !== this.localDataGeneration || this.localDataClearWork !== null) { return; }
        shouldClearLoaded = loaded !== null && !canUseLoaded;
      } else {
        // 手动模式继续展示并使用用户明确配置时保存的缓存。
        this.schedule = loaded;
      }
      this.rawSchedule = this.schedule;
      this.scheduleAccount = this.rawSchedule === null ? '' : savedAccount;
      if (this.rawSchedule !== null && this.rawSchedule.examSchedule !== null &&
        (this.scheduleAccount.length === 0 ||
        this.rawSchedule.examSchedule.accountKey !== accountKey ||
        this.rawSchedule.examSchedule.termID !== this.rawSchedule.termID)) {
        this.rawSchedule = new ScheduleSnapshot(this.rawSchedule.termID, this.rawSchedule.termStartDate,
          this.rawSchedule.fetchedAt, this.rawSchedule.courses, null, accountKey);
      }
      if (!this.isSampleMode()) {
        this.applyCourseRemovals();
      }
      // 决策完成后再同步卡片，旧学期缓存从未进入 UI 或卡片归档。
      this.synchronizeWidgetSchedule();
      if (shouldClearLoaded) {
        await this.schedulePersistence.clear();
      }
    } catch (e) {
      if (generation !== this.localDataGeneration) { return; }
      this.statusMessage = '本地课表读取失败：' + (e instanceof Error ? e.message : '');
    }
  }

  private refreshScheduleAutomaticallyAtLaunch(): void {
    if (!SemesterLogic.shouldRefreshAutomatically(
      this.automaticTermDetection, this.hasSavedPassword, this.account)) {
      return;
    }
    // refreshSchedule 自带 isRefreshingSchedule 门控，启动刷新与用户手动刷新不会并发重复。
    this.refreshSchedule();
  }

  private async loadClassrooms(): Promise<void> {
    const generation: number = this.localDataGeneration;
    try {
      const cached: ClassroomsCache | null = await this.classroomStore.load();
      if (generation !== this.localDataGeneration || this.localDataClearWork !== null) { return; }
      if (cached !== null && cached.targetDate === this.classroomTodayString()) {
        this.classroomsCache = cached;
      }
    } catch (e) {
      this.classroomStatusMessage = '本地空教室读取失败：' + (e instanceof Error ? e.message : '');
    }
  }

  private synchronizeSelectedSlots(): void {
    this.selectFreeSlots();
  }

  private setStatusMessage(message: string, autoDismiss: boolean = false): void {
    this.statusMessageRevision++;
    const revision: number = this.statusMessageRevision;
    if (this.statusMessageDismissTimer !== null) {
      clearTimeout(this.statusMessageDismissTimer);
      this.statusMessageDismissTimer = null;
    }
    this.statusMessage = message;
    if (!autoDismiss || message.length === 0) {
      return;
    }
    this.statusMessageDismissTimer = setTimeout(() => {
      if (this.statusMessageRevision === revision && this.statusMessage === message) {
        this.statusMessage = '';
        this.statusMessageDismissTimer = null;
      }
    }, this.statusMessageAutoDismissMs);
  }

  // 对应 iOS 端 synchronizeWidgetSchedule：课表变化后同步“今日课程”卡片。
  private synchronizeWidgetSchedule(): void {
    // 示例状态只用于页面预览，不覆盖桌面卡片中的真实账号归档。
    if (this.isSampleMode()) {
      return;
    }
    const revision: number = ++this.languageWidgetRevision;
    void WidgetSync.refreshTracked(this.schedule, new WidgetCoursePreferences(
      this.widgetShowsLocation, this.widgetShowsTeacher, this.widgetCourseLimit,
      this.resolvedLanguage())).then((success: boolean): void => {
        if (success && revision === this.languageWidgetRevision) { this.languageWidgetAcknowledgedRevision = revision; }
      });
  }

  private classroomTodayString(): string {
    return StrictDates.formatDateParts(this.classroomToday());
  }

  private static isFreshHolidaySnapshot(snapshot: HolidaysSnapshot, nowMillis: number): boolean {
    if (snapshot.source !== HolidayDefaults.sourceForYear(snapshot.year)) { return false; }
    const fetchedAt: number | null = StrictDates.parseFetchedAt(snapshot.fetchedAt);
    if (fetchedAt === null) { return false; }
    const age: number = nowMillis - fetchedAt;
    return age >= 0 && age <= HolidayDefaults.refreshIntervalMs;
  }

  private static isTrustedHolidayCacheSource(snapshot: HolidaysSnapshot): boolean {
    return snapshot.source === HolidayDefaults.sourceForYear(snapshot.year) ||
      (snapshot.year <= 2026 && snapshot.source === 'https://unpkg.com/holiday-calendar@1.3.3/data/CN');
  }
}
