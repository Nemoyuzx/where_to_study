import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

enum CredentialSettingsError: LocalizedError, Equatable {
    case accountRequired
    case passwordRequiredForChangedAccount
    case accountDataResetFailed
    case calendarImportInProgress
    case invalidTermID
    case invalidTermStartDate

    var errorDescription: String? {
        let language = AppLocalization.persistedLanguage()
        return switch self {
        case .accountRequired:
            AppLocalization.string("请输入教务账号。", language: language)
        case .passwordRequiredForChangedAccount:
            AppLocalization.string("更换教务账号时必须输入新密码。", language: language)
        case .accountDataResetFailed:
            AppLocalization.string("无法清除原账号的课表与空教室缓存，账号未更改。", language: language)
        case .calendarImportInProgress:
            AppLocalization.string("系统日历正在同步，请完成后再更换账号。", language: language)
        case .invalidTermID:
            AppLocalization.string("学期编号格式不正确，请使用 yyyy-yyyy-1 或 yyyy-yyyy-2。", language: language)
        case .invalidTermStartDate:
            AppLocalization.string("第一周周一日期格式不正确，请使用 yyyy-MM-dd。", language: language)
        }
    }
}

enum CredentialSaveAction: Equatable {
    case preserve
    case replace(Credentials)
    case clear
}

enum CredentialSettingsLogic {
    static func saveAction(
        account: String,
        password: String,
        teachingCloudPassword: String,
        useAcademicPassword: Bool,
        storedCredentials: Credentials?
    ) throws -> CredentialSaveAction {
        let action = try saveAction(
            account: account, password: password,
            storedAccount: storedCredentials?.account,
            hasStoredPassword: !(storedCredentials?.password.isEmpty ?? true)
        )
        guard action != .clear else {
            guard teachingCloudPassword.isEmpty else { throw CredentialSettingsError.accountRequired }
            return .clear
        }
        var next: Credentials
        switch action {
        case .preserve:
            guard let storedCredentials else { throw CredentialSettingsError.passwordRequiredForChangedAccount }
            next = storedCredentials
        case let .replace(credentials): next = credentials
        case .clear: return .clear
        }
        let sameAccount = normalizedAccount(storedCredentials?.account ?? "") == next.account
        next.teachingCloudPassword = useAcademicPassword ? nil
            : (!teachingCloudPassword.isEmpty ? teachingCloudPassword
                : (sameAccount ? storedCredentials?.teachingCloudPassword : nil))
        return next == storedCredentials ? .preserve : .replace(next)
    }

    static func saveAction(
        account inputAccount: String,
        password inputPassword: String,
        storedAccount: String?,
        hasStoredPassword: Bool
    ) throws -> CredentialSaveAction {
        let account = normalizedAccount(inputAccount)
        if account.isEmpty {
            guard inputPassword.isEmpty else { throw CredentialSettingsError.accountRequired }
            return .clear
        }
        if !inputPassword.isEmpty {
            return .replace(Credentials(account: account, password: inputPassword))
        }
        if hasStoredPassword, normalizedAccount(storedAccount ?? "") == account {
            return .preserve
        }
        throw CredentialSettingsError.passwordRequiredForChangedAccount
    }

    static func credentialsForRequest(
        account inputAccount: String,
        password inputPassword: String,
        storedCredentials: Credentials?
    ) throws -> Credentials {
        let action = try saveAction(
            account: inputAccount,
            password: inputPassword,
            storedAccount: storedCredentials?.account,
            hasStoredPassword: !(storedCredentials?.password.isEmpty ?? true)
        )
        switch action {
        case let .replace(credentials):
            return credentials
        case .preserve:
            guard let storedCredentials else {
                throw CredentialSettingsError.passwordRequiredForChangedAccount
            }
            return Credentials(
                account: normalizedAccount(inputAccount),
                password: storedCredentials.password
            )
        case .clear:
            throw CredentialSettingsError.accountRequired
        }
    }

    static func normalizedAccount(_ account: String) -> String {
        account.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case planner
    case calendar
    case courses
    case queries
    case settings

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .planner: "空教室"
        case .calendar: "教学日历"
        case .courses: "课程"
        case .queries: "查询"
        case .settings: "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .planner: "house"
        case .calendar: "calendar"
        case .courses: "books.vertical"
        case .queries: "magnifyingglass"
        case .settings: "gearshape"
        }
    }

    var accessibilityIdentifier: String {
        "navigation.\(rawValue)"
    }

    var keyboardShortcutDigit: Character {
        switch self {
        case .planner: "1"
        case .calendar: "2"
        case .courses: "3"
        case .queries: "4"
        case .settings: "5"
        }
    }
}

struct HolidayLoadState {
    private var tokensByYear = [Int: UUID]()
    private var failuresByYear = [Int: (failedAt: Date, retryAt: Date)]()

    mutating func begin(year: Int, now: Date = .now) -> UUID? {
        guard tokensByYear[year] == nil else { return nil }
        if let failure = failuresByYear[year], now >= failure.failedAt, now < failure.retryAt { return nil }
        let token = UUID()
        tokensByYear[year] = token
        return token
    }

    mutating func recordFailure(year: Int, token: UUID, now: Date, interval: TimeInterval) {
        guard tokensByYear[year] == token else { return }
        failuresByYear[year] = (now, now.addingTimeInterval(interval))
    }

    mutating func recordSuccess(year: Int, token: UUID) {
        guard tokensByYear[year] == token else { return }
        failuresByYear.removeValue(forKey: year)
    }

    mutating func finish(year: Int, token: UUID) {
        guard tokensByYear[year] == token else { return }
        tokensByYear.removeValue(forKey: year)
    }

    mutating func reset() {
        tokensByYear.removeAll()
        failuresByYear.removeAll()
    }
}

enum AutomaticScheduleRefreshLogic {
    static func shouldRequest(
        isSampleMode: Bool,
        automaticTermDetectionEnabled: Bool,
        hasSavedPassword: Bool,
        alreadyRequested: Bool
    ) -> Bool {
        !isSampleMode
            && automaticTermDetectionEnabled
            && hasSavedPassword
            && !alreadyRequested
    }
}

enum HolidayDisplayLogic {
    enum DayStatus: Equatable {
        case holiday
        case ordinary
        case unknown
    }

    static func isAuthoritativeRestDaySource(_ snapshot: HolidaysSnapshot) -> Bool {
        guard HolidayDefaults.supportedYears.contains(snapshot.year) else { return false }
        return snapshot.source == HolidayDefaults.source(for: snapshot.year)
            || snapshot.source == HolidayOfflineFallback.officialSource(for: snapshot.year)
            || (snapshot.year <= 2026 && snapshot.source == HolidayDefaults.legacySource)
    }

    static func isUsable(_ snapshot: HolidaysSnapshot) -> Bool {
        isAuthoritativeRestDaySource(snapshot) && HolidayAnnualCoverage.isComplete(snapshot)
    }

    static func isFresh(_ snapshot: HolidaysSnapshot, now: Date) -> Bool {
        guard isUsable(snapshot), snapshot.source == HolidayDefaults.source(for: snapshot.year),
              let fetchedAt = ISO8601DateFormatter().date(from: snapshot.fetchedAt) else { return false }
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age <= HolidayDefaults.refreshInterval
    }

    static func dayStatus(on date: Date, snapshot: HolidaysSnapshot?) -> DayStatus {
        let year = Calendar.shanghai.component(.year, from: date)
        let key = StrictContractDateParser.string(from: date)
        if let snapshot, snapshot.year == year, isUsable(snapshot) {
            return snapshot.items.contains { $0.date == key && $0.type == "holiday" } ? .holiday : .ordinary
        }
        guard HolidayOfflineFallback.years.contains(year) else { return .unknown }
        return HolidayOfflineFallback.restDates.contains(key) ? .holiday : .ordinary
    }
}

extension CourseSyncPolicy {
    static func teachingCloudOutcome(for result: AssignmentDeadlineResult, now: Date = .now) -> CourseSyncSourceOutcome {
        if result.partial || result.retainingPrevious || !result.coversAllCourses {
            return .networkError("教学云同步不完整，将稍后重试。")
        }
        let fetchedAt = QMplusSnapshotPolicy.utcDate(result.fetchedAt) ?? now
        return result.fromCache ? .cacheHit(fetchedAt: fetchedAt) : .synced(fetchedAt: fetchedAt)
    }
}

@MainActor
final class AppModel: ObservableObject {
    let navigation = PrimaryNavigationState()
    let gradeStore: GradeQueryStore
    let qmplus: QMplusStore
    let courseSync: CourseSyncScheduler
    @Published private(set) var colorTheme: ColorThemeConfiguration
    @Published var account = "" {
        didSet {
            if CredentialSettingsLogic.normalizedAccount(account) != CredentialSettingsLogic.normalizedAccount(oldValue) {
                teachingCloudPassword = ""
                useAcademicPasswordForTeachingCloud = false
            }
        }
    }
    @Published var password = ""
    @Published var teachingCloudPassword = "" {
        didSet { if !teachingCloudPassword.isEmpty { useAcademicPasswordForTeachingCloud = false } }
    }
    @Published private(set) var hasSavedPassword = false
    @Published private(set) var credentialAccessPaused = false
    #if os(macOS)
    @Published private(set) var isReauthorizingCredentials = false
    #endif
    @Published private(set) var hasSavedTeachingCloudPassword = false
    @Published private(set) var useAcademicPasswordForTeachingCloud = false
    @Published private(set) var assignmentCredentialRevision = 0 {
        didSet {
            if assignmentCredentialRevision != oldValue { cancelCalendarShareSelection() }
        }
    }
    @Published private(set) var courseDataClearRevision = 0
    @Published var termID: String
    @Published var termStartDate: String
    @Published private(set) var automaticTermDetectionEnabled: Bool
    @Published var campusID: String
    @Published private(set) var queryCampusID: String
    @Published var selectedSlots = Set(SlotMetadata.defaults.indices)
    @Published var selectedBuildings = Set<String>()
    @Published var usePersonalSchedule = true
    @Published var schedule: ScheduleSnapshot? {
        didSet {
            if schedule != oldValue { cancelCalendarShareSelection() }
        }
    }
    @Published private(set) var courseDeletions: [CourseDeletion] = []
    @Published private(set) var receivedSchedules: [ReceivedSchedule] = []
    @Published private(set) var personalActivitiesByDate: [String: [PersonalActivity]] = [:]
    @Published private(set) var personalActivityLoadFailed = false
    private var personalActivityRevision = 0
    @Published private(set) var calendarShareSelection = CalendarShareSelection()
    private var calendarShareSuppressedTap: (id: CalendarShareOccurrence.ID, token: UUID)?
    private var receivedScheduleRevision = 0
    @Published var classroomsCache: ClassroomsCache?
    @Published private(set) var holidaysByYear = [Int: HolidaysSnapshot]()
    @Published var statusMessage = ""
    @Published private var classroomGeneralStatusMessage = ""
    @Published private var classroomStatuses: [String: (date: String, message: String)] = [:]
    var classroomStatusMessage: String {
        if let status = classroomStatuses[queryCampusID], status.date == Self.todayString {
            return status.message
        }
        return classroomGeneralStatusMessage
    }
    @Published var calendarImportStatusMessage = ""
    @Published var isRefreshingSchedule = false
    @Published private var classroomRefreshDays = [String: String]()
    var isRefreshingClassrooms: Bool { !classroomRefreshDays.isEmpty }

    func isRefreshingClassrooms(campusID: String) -> Bool {
        classroomRefreshDays[campusID] == Self.todayString
    }
    @Published var isImportingCalendar = false
    @Published private(set) var holidayStatusByYear = [Int: String]()
    @Published private(set) var dailyCourseNotificationsEnabled = false
    @Published private(set) var dailyCourseNotificationMinutes = DailyCourseNotificationSettings.defaultMinutes
    @Published private(set) var dailyCourseNotificationStatusMessage = ""
    @Published private(set) var preClassNotificationsEnabled = false
    @Published private(set) var preClassNotificationOffsets = PreClassNotificationSettings.defaultOffsets
    @Published private(set) var preClassNotificationStatusMessage = ""
    @Published private(set) var widgetShowsLocation: Bool
    @Published private(set) var widgetShowsTeacher: Bool
    @Published private(set) var widgetCourseLimit: Int
    @Published private(set) var weatherEnabled: Bool
    @Published private(set) var qmplusEnabled: Bool
    @Published private(set) var almanacEnabled: Bool
    @Published private(set) var competitionDeadlinesEnabled: Bool
    @Published private(set) var schoolContestNoticesEnabled: Bool
    @Published private(set) var conferenceDeadlinesEnabled: Bool
    @Published private(set) var summerCampDeadlinesEnabled: Bool
    @Published private(set) var hackathonDeadlinesEnabled: Bool
    @Published private(set) var customDeadlinesEnabled: Bool
    @Published var customDeadlinesURL: String
    @Published private(set) var savedCustomDeadlinesURL: String
    @Published private(set) var favoriteDeadlines: [PublicDeadlineItem]
    @Published private(set) var appLanguage: AppLanguage

    let slots = SlotMetadata.defaults
    let releaseUpdates: AppReleaseUpdateStore
    let releaseUpdateSceneID = UUID()
    @Published private(set) var runtimeMode: AppRuntimeMode
    private let credentialStore: any CredentialStoring
    private let scheduleStore: any ScheduleStoring
    private let personalActivityStore: PersonalActivityStore?
    private let courseDeletionStore: any CourseDeletionStoring
    private var rawSchedule: ScheduleSnapshot?
    private var courseDeletionRevision = 0
    private var courseDeletionLoadFailed = false
    private let scheduleClient: any ScheduleFetching
    private let classroomStore: any ClassroomStoring
    private let classroomClient: any ClassroomFetching
    private let publicClassroomClient: any PublicClassroomFetching
    private let holidayStore: any HolidayStoring
    private let holidayClient: any HolidayFetching
    private let calendarImporter: any CalendarImporting
    private let dailyCourseNotificationScheduler: any DailyCourseNotificationScheduling
    private let dailyCourseNotificationAuthorizationTimeout: Duration
    private let statusMessageAutoDismissDelay: Duration
    private let now: @Sendable () -> Date
    private let defaults: UserDefaults
    private let themeWidgetDefaults: UserDefaults?
    private let reloadWidgetTheme: @MainActor () -> Void
    private let supportsRuntimeModeSwitching: Bool
    private let deferLocalDataLoading: Bool
    private let localDataPersistence = LocalDataPersistence()
    private let widgetDataPersistence = LocalDataPersistence()
    private var widgetDataGeneration = 0
    private var initialLocalDataTask: Task<Void, Never>?
    private var holidayLoads = HolidayLoadState()
    private var localDataGeneration = 0
    // Presentation tasks must discard frozen account data at the same boundary
    // as disk/network work, even when the selected date has not changed.
    var calendarDataOwnerRevision: Int {
        localDataGeneration + courseDeletionRevision + assignmentCredentialRevision + receivedScheduleRevision + personalActivityRevision
    }
    var calendarShareOwnerRevision: Int {
        localDataGeneration &+ courseDeletionRevision &+ assignmentCredentialRevision &+
            Int(truncatingIfNeeded: qmplus.credentialAuthorization.credentialRevision)
    }
    private var scheduleRefreshToken = 0
    private var classroomRefreshToken = 0
    private var classroomRefreshTasks = [String: Task<Void, Never>]()
    private var classroomRefreshTokens = [String: Int]()
    private var publicClassroomRequest: (owner: Int, day: String, eligible: Set<Int>, completed: Bool,
                                         task: Task<ClassroomsCache, Error>)?
    private var calendarImportToken = 0
    private var dailyCourseNotificationRevision: UInt64 = 0
    private var courseNotificationTask: Task<Void, Never>?
    private var widgetPersistenceTask: Task<Bool, Never>?
    private var languageUpdateTask: Task<Void, Never>?
    private var languageUpdateRevision: UInt64 = 0
    // Read by the transition barrier; publishing this would re-render the
    // whole app again merely because the completion badge changed.
    private(set) var languageUpdatePending = false
    private(set) var languageUpdateSucceeded = true
    private var courseNotificationCompletedRevision: UInt64?
    private var dailyClassroomRefreshTask: Task<Void, Never>?
    private var statusMessageDismissTask: Task<Void, Never>?
    private var statusMessageRevision: UInt64 = 0
    private var savedCredentialAccount: String?
    private var hasRequestedAutomaticScheduleRefresh = false
    private var lastAutomaticClassroomRefreshDates = [String: String]()

    init(
        runtimeMode: AppRuntimeMode = .live,
        credentialStore: any CredentialStoring = AcademicCredentials.shared,
        scheduleStore: any ScheduleStoring = FileScheduleStore(),
        courseDeletionStore: any CourseDeletionStoring = FileCourseDeletionStore(),
        personalActivityStore: PersonalActivityStore? = nil,
        scheduleClient: any ScheduleFetching = SJDScheduleClient(),
        gradeClient: any GradeFetching = SJDGradeClient(),
        classroomStore: any ClassroomStoring = FileClassroomStore(),
        classroomClient: any ClassroomFetching = SJDClassroomClient(),
        publicClassroomClient: any PublicClassroomFetching = CampusPublicDataClient(),
        holidayStore: any HolidayStoring = FileHolidayStore(),
        holidayClient: any HolidayFetching = HolidayClient(),
        calendarImporter: any CalendarImporting = EventKitCalendarImporter(),
        dailyCourseNotificationScheduler: any DailyCourseNotificationScheduling = UserNotificationCourseScheduler(),
        dailyCourseNotificationAuthorizationTimeout: Duration = .seconds(8),
        statusMessageAutoDismissDelay: Duration = .seconds(4),
        now: @escaping @Sendable () -> Date = Date.init,
        defaults: UserDefaults = .standard,
        themeWidgetDefaults: UserDefaults? = AppLaunchConfiguration.isXCTestRunning
            ? nil : UserDefaults(suiteName: TodayCourseWidgetData.appGroupIdentifier),
        reloadWidgetTheme: @escaping @MainActor () -> Void = {
            guard !AppLaunchConfiguration.isXCTestRunning else { return }
            WidgetCenter.shared.reloadAllTimelines()
        },
        deferLocalDataLoading: Bool = false,
        releaseUpdates: AppReleaseUpdateStore? = nil
    ) {
        self.runtimeMode = runtimeMode
        supportsRuntimeModeSwitching = runtimeMode == .live
        self.credentialStore = credentialStore
        self.scheduleStore = scheduleStore
        self.courseDeletionStore = courseDeletionStore
        self.personalActivityStore = personalActivityStore
        self.scheduleClient = scheduleClient
        gradeStore = GradeQueryStore(client: gradeClient)
        qmplus = QMplusStore(defaults: defaults, allowsCredentialStorage: !runtimeMode.isSample
            && AppLaunchConfiguration.allowsSystemCredentials)
        courseSync = CourseSyncScheduler(defaults: defaults, nowProvider: now)
        self.releaseUpdates = releaseUpdates ?? AppReleaseUpdateStore(defaults: defaults, now: now)
        self.classroomStore = classroomStore
        self.classroomClient = classroomClient
        self.publicClassroomClient = publicClassroomClient
        self.holidayStore = holidayStore
        self.holidayClient = holidayClient
        self.calendarImporter = calendarImporter
        self.dailyCourseNotificationScheduler = dailyCourseNotificationScheduler
        self.dailyCourseNotificationAuthorizationTimeout = dailyCourseNotificationAuthorizationTimeout
        self.statusMessageAutoDismissDelay = statusMessageAutoDismissDelay
        self.now = now
        self.defaults = defaults
        self.themeWidgetDefaults = themeWidgetDefaults
        self.reloadWidgetTheme = reloadWidgetTheme
        colorTheme = runtimeMode.isSample ? .default : ColorThemeConfiguration.load(defaults: defaults)
        receivedSchedules = runtimeMode.isSample ? [] : Self.readReceivedSchedules(from: defaults)
        self.deferLocalDataLoading = deferLocalDataLoading
        appLanguage = AppLocalization.persistedLanguage(defaults: defaults)
        let initialAutomaticTermDetection = defaults.object(
            forKey: Self.automaticTermDetectionKey
        ) as? Bool ?? true
        automaticTermDetectionEnabled = initialAutomaticTermDetection
        let initialTerm = SemesterLogic.resolveSettings(
            automaticDetectionEnabled: initialAutomaticTermDetection,
            persistedTermID: defaults.string(forKey: "termID"),
            persistedTermStartDate: defaults.string(forKey: "termStartDate"),
            for: now()
        )
        termID = initialTerm.termID
        termStartDate = initialTerm.termStartDate
        let savedCampusID = defaults.string(forKey: "campusID") ?? "01"
        campusID = savedCampusID
        queryCampusID = savedCampusID
        dailyCourseNotificationsEnabled = defaults.bool(forKey: Self.dailyCourseNotificationsKey)
        dailyCourseNotificationMinutes = DailyCourseNotificationSettings.loadMinutes(defaults: defaults)
        preClassNotificationsEnabled = defaults.bool(forKey: PreClassNotificationSettings.enabledKey)
        preClassNotificationOffsets = PreClassNotificationSettings.loadOffsets(defaults: defaults)
        widgetShowsLocation = defaults.object(forKey: Self.widgetShowsLocationKey) as? Bool ?? true
        widgetShowsTeacher = defaults.object(forKey: Self.widgetShowsTeacherKey) as? Bool ?? true
        let savedWidgetCourseLimit = defaults.integer(forKey: Self.widgetCourseLimitKey)
        widgetCourseLimit = savedWidgetCourseLimit == 0
            ? TodayCourseWidgetData.Preferences.default.courseLimit
            : min(max(savedWidgetCourseLimit, 1), TodayCourseWidgetData.maximumCourseLimit)
        weatherEnabled = defaults.object(forKey: Self.weatherEnabledKey) as? Bool ?? true
        qmplusEnabled = runtimeMode.isSample ? false : Self.loadQMplusEnabled(defaults: defaults)
        almanacEnabled = defaults.object(forKey: Self.almanacEnabledKey) as? Bool ?? true
        competitionDeadlinesEnabled = defaults.object(
            forKey: Self.competitionDeadlinesEnabledKey
        ) as? Bool ?? true
        schoolContestNoticesEnabled = defaults.object(
            forKey: Self.schoolContestNoticesEnabledKey
        ) as? Bool ?? true
        conferenceDeadlinesEnabled = defaults.object(
            forKey: Self.conferenceDeadlinesEnabledKey
        ) as? Bool ?? true
        summerCampDeadlinesEnabled = defaults.object(
            forKey: Self.summerCampDeadlinesEnabledKey
        ) as? Bool ?? true
        hackathonDeadlinesEnabled = defaults.object(
            forKey: Self.hackathonDeadlinesEnabledKey
        ) as? Bool ?? true
        if runtimeMode.isSample {
            customDeadlinesEnabled = false
            customDeadlinesURL = ""
            savedCustomDeadlinesURL = ""
            favoriteDeadlines = []
        } else {
            customDeadlinesEnabled = defaults.object(
                forKey: Self.customDeadlinesEnabledKey
            ) as? Bool ?? false
            let storedCustomDeadlinesURL = defaults.string(
                forKey: Self.customDeadlinesURLKey
            ) ?? ""
            customDeadlinesURL = storedCustomDeadlinesURL
            savedCustomDeadlinesURL = storedCustomDeadlinesURL
            favoriteDeadlines = Self.loadFavoriteDeadlines(defaults: defaults)
        }
        qmplus.setFeatureEnabled(qmplusEnabled)
        configureCourseSync()
        #if os(macOS)
        if !isSampleMode, let store = credentialStore as? MacAcademicCredentialStore {
            store.observePause { [weak self, weak store] in
                Task { @MainActor in
                    guard let self, !self.isSampleMode, store?.isPaused == true else { return }
                    self.pauseCredentialAccess()
                }
            }
        }
        #endif
        loadCredentials()
        loadCourseDeletions()
        loadInitialLocalData()
    }

    private func configureCourseSync() {
        qmplus.onSynchronizationSucceeded = { [weak self] in
            guard let self else { return }
            let fetchedAt = self.qmplus.snapshot.flatMap { QMplusSnapshotPolicy.utcDate($0.fetchedAt) }
            self.courseSync.recordExternalSyncSuccess(for: .qmplus, fetchedAt: fetchedAt)
        }
        courseSync.configureHandlers(
            syncTeachingCloud: { [weak self] trigger in
                guard let self, !self.isSampleMode, !self.credentialAccessPaused, self.hasSavedPassword else {
                    return .skipped
                }
                let force = trigger != .appLaunch
                do {
                    // fetchAssignmentResult already refreshes current courses via accountWideItems().
                    let result = try await UCloudAssignmentClient.shared.fetchAssignmentResult(force: force)
                    return CourseSyncPolicy.teachingCloudOutcome(for: result, now: self.now())
                } catch is CancellationError {
                    return .skipped
                } catch {
                    return CourseSyncPolicy.classifyTeachingCloudError(error)
                }
            },
            syncQMplus: { [weak self] trigger in
                guard let self, !self.isSampleMode, self.qmplusEnabled else {
                    return .skipped
                }
                if !trigger.isBackgroundExecution && self.courseSync.isAppForeground {
                    return await self.qmplus.performForegroundRefresh(sampleMode: false, canStart: { [weak self] in
                        guard let self else { return false }
                        return !self.isSampleMode && self.qmplusEnabled && self.courseSync.isAppForeground
                    })
                }
                return await self.qmplus.performPassiveBackgroundSync(sampleMode: false)
            },
            collectDeadlines: { [weak self] in
                guard let self, !self.isSampleMode else { return [] }
                let cloudItems = (try? await UCloudAssignmentClient.shared.cachedAssignmentResult()?.items) ?? []
                return CourseSyncPolicy.collectDeadlineDates(
                    cloudItems: cloudItems,
                    qmplusSnapshot: self.qmplusEnabled ? self.qmplus.snapshot : nil
                )
            },
            onMFARequired: { [weak self] source, _ in
                guard let self, !self.isSampleMode else { return }
                CourseSyncSystemNotifier.postMFARequired(source: source, defaults: self.defaults)
            },
            onScheduleIOSBackgroundRefresh: { earliestBeginDate in
                #if os(iOS)
                IOSBackgroundCourseSyncCoordinator.shared.scheduleRefresh(earliestBeginDate: earliestBeginDate)
                #else
                _ = earliestBeginDate
                #endif
            }
        )
        #if os(iOS)
        if !AppLaunchConfiguration.isXCTestRunning && !AppLaunchConfiguration.isUITesting && !runtimeMode.isSample {
            IOSBackgroundCourseSyncCoordinator.shared.attach(scheduler: courseSync)
        }
        #endif
        if !AppLaunchConfiguration.isXCTestRunning && !AppLaunchConfiguration.isUITesting && !runtimeMode.isSample {
            courseSync.startPlatformObservers()
        }
        reloadPersonalActivities()
    }

    func refreshCoursesAndAssignmentsNow() {
        guard !isSampleMode else { return }
        Task { @MainActor [weak self] in
            await self?.courseSync.triggerSync(.manual)
        }
    }

    func refreshTeachingCloudAssignments(in store: CalendarDeadlineStore) async {
        if isSampleMode {
            await store.loadAssignmentQuery(sampleMode: true, force: true)
            return
        }
        let requestAccount = account
        let credentialRevision = assignmentCredentialRevision
        let dataGeneration = localDataGeneration
        func isCurrent() -> Bool {
            account == requestAccount && assignmentCredentialRevision == credentialRevision
                && localDataGeneration == dataGeneration && !isSampleMode
        }
        await courseSync.runManualTeachingCloudSync {
            await store.loadAssignmentQuery(sampleMode: false, force: true, isCurrent: isCurrent)
        }
    }

    var selectedCampusName: String {
        queryCampusID == "04" ? "沙河" : "西土城"
    }

    var isSampleMode: Bool {
        runtimeMode.isSample
    }

    var isReviewDemo: Bool {
        runtimeMode.isReviewDemo
    }

    var canExitSampleMode: Bool {
        isSampleMode && supportsRuntimeModeSwitching
    }

    var canEnterReviewDemo: Bool {
        supportsRuntimeModeSwitching && !isSampleMode && !isImportingCalendar
    }

    var canPreserveSavedPassword: Bool {
        hasSavedPassword
            && CredentialSettingsLogic.normalizedAccount(account)
                == CredentialSettingsLogic.normalizedAccount(savedCredentialAccount ?? "")
    }

    var canPreserveSavedTeachingCloudPassword: Bool {
        canPreserveSavedPassword && hasSavedTeachingCloudPassword && !useAcademicPasswordForTeachingCloud
    }

    func useAcademicPasswordForAssignments() {
        teachingCloudPassword = ""
        useAcademicPasswordForTeachingCloud = true
    }

    var currentCourseDeletions: [CourseDeletion] {
        guard !isSampleMode else { return [] }
        return courseDeletions.filter {
            $0.accountScope == CourseDeletionLogic.accountKey(savedCredentialAccount ?? "")
                && $0.termID == (rawSchedule?.termID ?? termID)
        }
    }

    @discardableResult
    func deleteCourse(_ course: Course, on date: Date, scope: CourseDeletionScope) -> Bool {
        guard !isSampleMode, !course.isExam, !course.isSharedSchedule, !courseDeletionLoadFailed,
              let snapshot = rawSchedule, let savedCredentialAccount,
              snapshot.courses.contains(where: { $0.id == course.id })
        else {
            statusMessage = "课程删除失败，请重新获取课表后重试"
            return false
        }
        if scope == .occurrence {
            guard let termStart = StrictContractDateParser.date(from: snapshot.termStartDate),
                  Calendar.shanghai.component(.weekday, from: termStart) == 2,
                  ScheduleLogic.courses(on: date, termStart: termStart, courses: snapshot.courses)
                    .contains(where: { $0.id == course.id })
            else {
                statusMessage = "课程删除失败，请重新获取课表后重试"
                return false
            }
        }
        let deletion = CourseDeletion(account: savedCredentialAccount, termID: snapshot.termID,
                                      course: course, date: date, scope: scope)
        do {
            let updated = courseDeletions + [deletion]
            try courseDeletionStore.save(updated)
            courseDeletions = updated
            refreshEffectiveSchedule()
            statusMessage = "课程已从本地课表删除，可在个人账户中恢复"
            return true
        } catch {
            statusMessage = "课程删除未保存，请重试"
            return false
        }
    }

    @discardableResult
    func restoreCourseDeletion(_ deletion: CourseDeletion) -> Bool {
        guard !courseDeletionLoadFailed,
              currentCourseDeletions.contains(where: { $0.id == deletion.id }) else { return false }
        do {
            let updated = courseDeletions.filter { $0.id != deletion.id }
            try courseDeletionStore.save(updated)
            courseDeletions = updated
            refreshEffectiveSchedule()
            statusMessage = "课程删除记录已恢复"
            return true
        } catch {
            statusMessage = "课程恢复未保存，请重试"
            return false
        }
    }

    private func loadCourseDeletions() {
        guard !isSampleMode else { return }
        do {
            courseDeletions = try courseDeletionStore.load()
            courseDeletionLoadFailed = false
        } catch {
            courseDeletionLoadFailed = true
            schedule = nil
            synchronizeWidgetSchedule()
            cancelDailyCourseNotifications()
            statusMessage = "本地课程删除记录读取失败"
        }
    }

    private func assignSchedule(_ snapshot: ScheduleSnapshot?) {
        rawSchedule = snapshot
        guard isSampleMode || (!courseDeletionLoadFailed && !credentialAccessPaused && ownsSchedule(snapshot)) else {
            schedule = nil
            return
        }
        schedule = snapshot.map {
            var scoped = $0
            if !isSampleMode, let exams = scoped.examSchedule,
               exams.accountKey != CourseDeletionLogic.accountKey(savedCredentialAccount ?? "") || exams.termID != scoped.termID
                    || !["fresh", "stale", "failed"].contains(exams.status) {
                scoped.examSchedule = nil
            }
            return isSampleMode ? scoped : CourseDeletionLogic.applying(courseDeletions, to: scoped, account: savedCredentialAccount ?? "")
        }
    }

    private func ownsSchedule(_ snapshot: ScheduleSnapshot?) -> Bool {
        guard hasSavedPassword, let savedCredentialAccount else { return false }
        return snapshot?.ownerAccountKey == CourseDeletionLogic.accountKey(savedCredentialAccount)
    }

    private func refreshEffectiveSchedule() {
        courseDeletionRevision &+= 1
        assignSchedule(rawSchedule)
        guard !credentialAccessPaused else { return }
        synchronizeWidgetSchedule()
        synchronizeSelectedSlots()
        cancelDailyCourseNotifications()
        reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
    }

    var todayCourses: [Course] {
        courses(on: .now)
    }

    var tomorrowCourses: [Course] {
        guard let tomorrow = Calendar.shanghai.date(byAdding: .day, value: 1, to: .now) else { return [] }
        return courses(on: tomorrow)
    }

    func courses(on date: Date) -> [Course] {
        guard
            let schedule,
            let termStart = StrictContractDateParser.date(from: schedule.termStartDate)
        else { return [] }
        return ScheduleLogic.courses(on: date, termStart: termStart, courses: schedule.courses, exams: schedule.examSchedule)
    }

    var allowsReceivedSchedules: Bool { !isSampleMode || AppLaunchConfiguration.usesScheduleSharingFixture }

    var visibleReceivedScheduleOverlays: [ReceivedSchedule] {
        allowsReceivedSchedules ? receivedSchedules.filter(\.overlayEnabled) : []
    }

    func receivedScheduleCourses(on date: Date) -> [Course] {
        visibleReceivedScheduleOverlays.flatMap { $0.courses(on: date, language: appLanguage) }
    }

    var allowsPersonalActivities: Bool { !isSampleMode && personalActivityStore != nil }

    func personalActivities(on date: Date) -> [PersonalActivity] {
        personalActivitiesByDate[StrictContractDateParser.string(from: date)] ?? []
    }

    func savePersonalActivity(_ activity: PersonalActivity, editing: Bool) throws {
        guard allowsPersonalActivities, let personalActivityStore, !personalActivityLoadFailed else {
            throw CocoaError(.fileWriteUnknown)
        }
        let checked = try activity.validated()
        var activities = try personalActivityStore.load()
        if let index = activities.firstIndex(where: { $0.id == checked.id }) {
            guard editing else { throw CocoaError(.fileWriteFileExists) }
            activities[index] = checked
        } else {
            guard !editing else { throw CocoaError(.fileNoSuchFile) }
            activities.append(checked)
        }
        try personalActivityStore.save(activities)
        assignPersonalActivities(activities)
    }

    func deletePersonalActivity(id: UUID) throws {
        guard allowsPersonalActivities, let personalActivityStore, !personalActivityLoadFailed else {
            throw CocoaError(.fileWriteUnknown)
        }
        let activities = try personalActivityStore.load().filter { $0.id != id }
        try personalActivityStore.save(activities)
        assignPersonalActivities(activities)
    }

    func reloadPersonalActivities() {
        guard allowsPersonalActivities, let personalActivityStore else {
            personalActivityLoadFailed = false
            assignPersonalActivities([])
            return
        }
        do {
            assignPersonalActivities(try personalActivityStore.load())
            personalActivityLoadFailed = false
        } catch {
            assignPersonalActivities([])
            personalActivityLoadFailed = true
        }
    }

    private func assignPersonalActivities(_ activities: [PersonalActivity]) {
        let byDate = Dictionary(grouping: activities, by: \.date).mapValues { items in
            items.sorted { ($0.startTime ?? "", $0.title, $0.id.uuidString)
                < ($1.startTime ?? "", $1.title, $1.id.uuidString) }
        }
        guard byDate != personalActivitiesByDate else { return }
        cancelCalendarShareSelection()
        personalActivityRevision &+= 1
        personalActivitiesByDate = byDate
    }

    func calendarShareOccurrence(_ activity: PersonalActivity) -> CalendarShareOccurrence? {
        guard personalActivitiesByDate[activity.date]?.contains(activity) == true else { return nil }
        return .init(id: .init(kind: .personalActivity, sourceID: activity.id.uuidString, date: activity.date),
                     ownerRevision: calendarShareOwnerRevision, title: activity.title,
                     time: activity.timeRange ?? localized("全天"), course: nil)
    }

    func isCalendarShareEligible(_ course: Course) -> Bool {
        schedule != nil && !course.isSharedSchedule
    }

    private func calendarShareOccurrenceID(_ course: Course, on date: Date) -> CalendarShareOccurrence.ID {
        .init(kind: course.isExam ? .exam : .course, sourceID: course.id, date: StrictContractDateParser.string(from: date))
    }

    func isCalendarShareSelected(_ course: Course, on date: Date) -> Bool {
        calendarShareSelection.contains(calendarShareOccurrenceID(course, on: date))
    }

    func calendarShareOccurrence(_ course: Course, on date: Date) -> CalendarShareOccurrence? {
        guard isCalendarShareEligible(course) else { return nil }
        let id = calendarShareOccurrenceID(course, on: date)
        if course.isExam {
            let time = course.minuteInterval != nil ? "\(course.startTime ?? "")–\(course.endTime ?? "")" : ""
            return .init(id: id, ownerRevision: calendarShareOwnerRevision, title: course.name, time: time, course: nil)
        }
        guard let week = weekNumber(on: date), course.weekNumbers.contains(week),
              SlotMetadata.defaults.indices.contains(course.startSlot), SlotMetadata.defaults.indices.contains(course.endSlot) else { return nil }
        let row = SharedScheduleCourse(n: course.name, t: course.teacher, r: course.room, d: course.weekday,
                                       s: course.startSlot, e: course.endSlot, w: [week])
        return .init(id: id, ownerRevision: calendarShareOwnerRevision, title: course.name, time: row.period, course: row)
    }

    func calendarShareOccurrence(_ event: CalendarAllDayEvent, on date: Date) -> CalendarShareOccurrence? {
        if let activity = event.personalActivity { return calendarShareOccurrence(activity) }
        if event.kind == .exam {
            guard let exam = courses(on: date).first(where: { $0.isExam && $0.id == event.id }) else { return nil }
            return calendarShareOccurrence(exam, on: date)
        }
        let kind: CalendarShareOccurrence.Kind
        let sourceID: String
        var eventDate = date
        var time = event.time ?? ""
        switch event.kind {
        case .assignment:
            kind = .assignment
            sourceID = event.assignmentItem?.teachingCloudDisplayID.eventID ?? event.id
        case .customDeadline:
            kind = .custom
            sourceID = event.deadlineItem?.favoriteID ?? event.id
            if let deadline = event.deadlineItem?.deadline, let explicit = CalendarDeadlineMomentLogic.explicitDate(deadline) {
                eventDate = explicit
                let parts = Calendar.shanghai.dateComponents([.hour, .minute], from: explicit)
                time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            }
        default: return nil
        }
        return .init(id: .init(kind: kind, sourceID: sourceID, date: StrictContractDateParser.string(from: eventDate)), ownerRevision: calendarShareOwnerRevision, title: event.title,
                     time: AcademicTime.minute(time) != nil ? time : "", course: nil)
    }

    func calendarShareOccurrence(_ item: AssignmentDeadlineItem) -> CalendarShareOccurrence? {
        guard let date = StrictContractDateParser.date(from: item.deadlineDay) else { return nil }
        let event = CalendarAllDayEvent(id: item.teachingCloudDisplayID.eventID, title: item.title,
                                        time: item.deadlineTime, kind: .assignment, assignmentItem: item)
        return calendarShareOccurrence(event, on: date)
    }

    func calendarShareOccurrence(_ item: PublicDeadlineItem) -> CalendarShareOccurrence? {
        guard item.source == .custom else { return nil }
        let explicit = CalendarDeadlineMomentLogic.explicitDate(item.deadline)
        guard let date = explicit ?? StrictContractDateParser.date(from: String(item.deadline.prefix(10))) else { return nil }
        let time = explicit.map { value in
            let parts = Calendar.shanghai.dateComponents([.hour, .minute], from: value)
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        return calendarShareOccurrence(.init(id: item.id, title: item.name, time: time, kind: .customDeadline, deadlineItem: item), on: date)
    }

    @discardableResult
    func toggleCalendarShareEvent(_ event: CalendarAllDayEvent, on date: Date) -> Bool {
        guard let occurrence = calendarShareOccurrence(event, on: date) else { return false }
        return toggleCalendarShareOccurrence(occurrence)
    }

    @discardableResult
    func beginCalendarShareSelection(_ course: Course, on date: Date) -> Bool {
        guard let occurrence = calendarShareOccurrence(course, on: date) else { return false }
        return beginCalendarShareSelection(occurrence)
    }

    @discardableResult
    func beginCalendarShareSelection(_ occurrence: CalendarShareOccurrence) -> Bool {
        guard canShareCalendarOccurrence(occurrence) else { return false }
        var selection = calendarShareSelection
        selection.isActive = true
        if !selection.contains(occurrence.id) { selection.occurrences.append(occurrence) }
        calendarShareSelection = selection
        return true
    }

    func beginCalendarShareSelectionFromLongPress(_ occurrence: CalendarShareOccurrence) {
        guard beginCalendarShareSelection(occurrence) else { return }
        calendarShareSuppressedTap = (occurrence.id, UUID())
    }

    func endCalendarShareLongPress(_ occurrence: CalendarShareOccurrence) {
        guard let suppressed = calendarShareSuppressedTap, suppressed.id == occurrence.id else { return }
        // A SwiftUI Button can also deliver its tap when a simultaneous long
        // press is released. Consume that tap, then allow subsequent taps.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            if self?.calendarShareSuppressedTap?.token == suppressed.token { self?.calendarShareSuppressedTap = nil }
        }
    }

    @discardableResult
    func toggleCalendarShareOccurrence(_ course: Course, on date: Date) -> Bool {
        guard calendarShareSelection.isActive, let occurrence = calendarShareOccurrence(course, on: date) else { return false }
        return toggleCalendarShareOccurrence(occurrence)
    }

    @discardableResult
    func toggleCalendarShareOccurrence(_ occurrence: CalendarShareOccurrence) -> Bool {
        guard calendarShareSelection.isActive, canShareCalendarOccurrence(occurrence) else { return false }
        if calendarShareSuppressedTap?.id == occurrence.id {
            calendarShareSuppressedTap = nil
            return true
        }
        if let index = calendarShareSelection.occurrences.firstIndex(where: { $0.id == occurrence.id }) {
            calendarShareSelection.occurrences.remove(at: index)
        } else {
            calendarShareSelection.occurrences.append(occurrence)
        }
        return true
    }

    private func canShareCalendarOccurrence(_ occurrence: CalendarShareOccurrence) -> Bool {
        guard occurrence.ownerRevision == calendarShareOwnerRevision else { return false }
        if occurrence.id.kind == .personalActivity {
            guard let current = personalActivitiesByDate[occurrence.id.date]?.first(where: {
                $0.id.uuidString == occurrence.id.sourceID
            }) else { return false }
            return calendarShareOccurrence(current) == occurrence
        }
        guard occurrence.id.kind == .course || occurrence.id.kind == .exam else { return true }
        guard let date = StrictContractDateParser.date(from: occurrence.id.date),
              let current = courses(on: date).first(where: { $0.id == occurrence.id.sourceID }),
              !current.isSharedSchedule else { return false }
        return calendarShareOccurrence(current, on: date) == occurrence
    }

    func cancelCalendarShareSelection() {
        calendarShareSuppressedTap = nil
        guard calendarShareSelection.isActive else { return }
        calendarShareSelection = CalendarShareSelection()
    }

    func calendarShareText() throws -> String {
        guard calendarShareSelection.isActive, !calendarShareSelection.occurrences.isEmpty,
              calendarShareSelection.occurrences.allSatisfy(canShareCalendarOccurrence) else {
            throw ScheduleSharingError.unavailable
        }
        if calendarShareSelection.isCourseOnly {
            guard let schedule else { throw ScheduleSharingError.unavailable }
            return try ScheduleSharingCodec.encode(.init(v: 1, start: schedule.termStartDate,
                courses: calendarShareSelection.occurrences.compactMap(\.course)))
        }
        return calendarShareSelection.orderedForSharing.map { $0.textLine(language: appLanguage) }.joined(separator: "\n")
    }

    func addReceivedSchedule(_ payload: SharedSchedulePayload, name: String) throws {
        guard allowsReceivedSchedules else { throw ScheduleSharingError.unavailable }
        let checked = try ScheduleSharingCodec.validated(payload)
        let name = try ScheduleSharingCodec.name(name)
        var schedules = Self.readReceivedSchedules(from: defaults)
        let signature = try Self.receivedScheduleSignature(checked)
        let duplicate = try schedules.contains { schedule in
            guard schedule.payload.start == checked.start else { return false }
            return try Self.receivedScheduleSignature(schedule.payload) == signature
        }
        guard !duplicate else {
            throw ScheduleSharingError.duplicate
        }
        schedules.append(.init(id: UUID(), name: name, payload: checked, overlayEnabled: false))
        try writeReceivedSchedules(schedules)
    }

    private static func receivedScheduleSignature(_ payload: SharedSchedulePayload) throws -> [Data] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Data preserves the UTF-8 spelling, unlike Swift String equality.
        // Sorting permits reordered rows while retaining their multiplicity.
        return try payload.courses.map { try encoder.encode($0) }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    func setReceivedScheduleOverlay(_ id: UUID, enabled: Bool) throws {
        guard allowsReceivedSchedules else { throw ScheduleSharingError.unavailable }
        var schedules = Self.readReceivedSchedules(from: defaults)
        guard let index = schedules.firstIndex(where: { $0.id == id }) else { return }
        schedules[index].overlayEnabled = enabled
        try writeReceivedSchedules(schedules)
    }

    func deleteReceivedSchedule(_ id: UUID) throws {
        guard allowsReceivedSchedules else { throw ScheduleSharingError.unavailable }
        try writeReceivedSchedules(Self.readReceivedSchedules(from: defaults).filter { $0.id != id })
    }

    private static func readReceivedSchedules(from defaults: UserDefaults) -> [ReceivedSchedule] {
        guard let data = defaults.data(forKey: receivedSchedulesKey),
              let schedules = try? JSONDecoder().decode([ReceivedSchedule].self, from: data) else { return [] }
        return schedules.filter {
            (try? ScheduleSharingCodec.name($0.name)) != nil && (try? ScheduleSharingCodec.validated($0.payload)) != nil
        }
    }

    private func writeReceivedSchedules(_ schedules: [ReceivedSchedule]) throws {
        if schedules.isEmpty { defaults.removeObject(forKey: Self.receivedSchedulesKey) }
        else { defaults.set(try JSONEncoder().encode(schedules), forKey: Self.receivedSchedulesKey) }
        receivedScheduleRevision &+= 1
        receivedSchedules = schedules
    }

    func weekNumber(on date: Date) -> Int? {
        guard
            let schedule,
            let termStart = StrictContractDateParser.date(from: schedule.termStartDate)
        else { return nil }
        return ScheduleLogic.weekNumber(on: date, termStart: termStart)
    }

    var personalBusySlots: Set<Int> { personalBusySlots(on: .now) }

    func personalBusySlots(on date: Date) -> Set<Int> {
        guard
            let schedule,
            let termStart = StrictContractDateParser.date(from: schedule.termStartDate)
        else { return [] }
        return ScheduleLogic.busySlots(on: date, termStart: termStart, courses: schedule.courses, exams: schedule.examSchedule)
    }

    var campusRooms: [Classroom] {
        if isSampleMode {
            return classroomsCache?.campuses.first { $0.campusID == queryCampusID }?.rooms ?? []
        }
        return classroomsCache?.campus(queryCampusID, on: Self.todayString)?.rooms ?? []
    }

    var campusBuildings: [String] {
        let configuredBuildings = ClassroomDefaults.buildings(for: queryCampusID)
        return configuredBuildings.isEmpty
            ? Array(Set(campusRooms.map(\.building))).sorted()
            : configuredBuildings
    }

    var matchingRooms: [Classroom] {
        matchingRooms(during: selectedSlots)
    }

    func matchingRooms(during slots: Set<Int>, among rooms: [Classroom]? = nil) -> [Classroom] {
        guard !selectedBuildings.isEmpty, !slots.isEmpty else { return [] }
        return (rooms ?? campusRooms).filter { room in
            selectedBuildings.contains(room.building)
                && slots.allSatisfy(room.availableSlots.contains)
        }.sorted { ($0.building, $0.room) < ($1.building, $1.room) }
    }

    func toggleSlot(_ slot: Int) {
        guard !(usePersonalSchedule && personalBusySlots.contains(slot)) else { return }
        if selectedSlots.contains(slot) {
            selectedSlots.remove(slot)
        } else {
            selectedSlots.insert(slot)
        }
    }

    func setUsePersonalSchedule(_ enabled: Bool) {
        usePersonalSchedule = enabled
        if enabled {
            selectedSlots.subtract(personalBusySlots)
        } else {
            selectedSlots.formUnion(personalBusySlots)
        }
    }

    func selectFreeSlots(excluding excludedSlots: Set<Int> = []) {
        selectedSlots = Set(slots.indices).subtracting(excludedSlots)
        if usePersonalSchedule { selectedSlots.subtract(personalBusySlots) }
    }

    func clearSelectedSlots() {
        selectedSlots.removeAll()
    }

    func toggleBuilding(_ building: String) {
        if !selectedBuildings.insert(building).inserted {
            selectedBuildings.remove(building)
        }
    }

    func selectQueryCampus(_ id: String) {
        guard queryCampusID != id else { return }
        queryCampusID = id
        selectedBuildings.removeAll()
    }

    func enterReviewDemo() {
        guard canEnterReviewDemo else { return }
        releaseUpdates.updateScene(releaseUpdateSceneID, active: false, canPresentNotice: false)
        #if os(macOS)
        (credentialStore as? MacAcademicCredentialStore)?.setSampleMode(true)
        credentialAccessPaused = false
        #endif
        invalidatePendingOperations()
        dailyCourseNotificationRevision &+= 1
        courseNotificationTask?.cancel()
        dailyCourseNotificationScheduler.invalidate(revision: dailyCourseNotificationRevision)
        dailyClassroomRefreshTask?.cancel()
        dailyClassroomRefreshTask = nil
        runtimeMode = .sample(review: true)
        reloadPersonalActivities()
        qmplusEnabled = false
        qmplus.setFeatureEnabled(false)
        qmplus.suspend()
        colorTheme = .default

        account = ""
        password = ""
        updateSavedCredentialState(nil)
        assignSchedule(SampleData.schedule())
        classroomsCache = SampleData.classrooms()
        termID = schedule?.termID ?? "review-demo"
        termStartDate = schedule?.termStartDate ?? ScheduleDefaults.termStartDate
        campusID = "01"
        queryCampusID = "01"
        selectedBuildings.removeAll()
        usePersonalSchedule = true
        synchronizeSelectedSlots()
        holidaysByYear.removeAll()
        holidayStatusByYear.removeAll()
        holidayLoads.reset()
        let year = Calendar.shanghai.component(.year, from: .now)
        holidaysByYear[year] = SampleData.holidays(year: year)
        dailyCourseNotificationsEnabled = false
        statusMessage = "正在展示内置示例课表，未连接北邮服务"
        dailyCourseNotificationMinutes = DailyCourseNotificationSettings.defaultMinutes
        preClassNotificationsEnabled = false
        preClassNotificationOffsets = PreClassNotificationSettings.defaultOffsets
        preClassNotificationStatusMessage = ""
        classroomGeneralStatusMessage = "正在展示内置示例空教室，未连接北邮服务"
        calendarImportStatusMessage = ""
        dailyCourseNotificationStatusMessage = ""
        customDeadlinesEnabled = false
        customDeadlinesURL = ""
        savedCustomDeadlinesURL = ""
        favoriteDeadlines = []
        synchronizeWidgetSchedule()
    }

    func exitReviewDemo() {
        guard canExitSampleMode else { return }
        #if os(macOS)
        (credentialStore as? MacAcademicCredentialStore)?.setSampleMode(false)
        #endif
        invalidatePendingOperations()
        runtimeMode = .live
        reloadPersonalActivities()
        colorTheme = ColorThemeConfiguration.load(defaults: defaults)
        qmplusEnabled = Self.loadQMplusEnabled(defaults: defaults)
        qmplus.setFeatureEnabled(qmplusEnabled)

        account = ""
        password = ""
        assignSchedule(nil)
        classroomsCache = nil
        holidaysByYear.removeAll()
        holidayStatusByYear.removeAll()
        holidayLoads.reset()
        statusMessage = ""
        classroomGeneralStatusMessage = ""
        calendarImportStatusMessage = ""
        dailyCourseNotificationStatusMessage = ""
        restoreTermSettingsFromDefaults()
        campusID = defaults.string(forKey: "campusID") ?? "01"
        queryCampusID = campusID
        dailyCourseNotificationsEnabled = defaults.bool(forKey: Self.dailyCourseNotificationsKey)
        dailyCourseNotificationMinutes = DailyCourseNotificationSettings.loadMinutes(defaults: defaults)
        preClassNotificationsEnabled = defaults.bool(forKey: PreClassNotificationSettings.enabledKey)
        preClassNotificationOffsets = PreClassNotificationSettings.loadOffsets(defaults: defaults)
        preClassNotificationStatusMessage = ""
        widgetShowsLocation = defaults.object(forKey: Self.widgetShowsLocationKey) as? Bool ?? true
        widgetShowsTeacher = defaults.object(forKey: Self.widgetShowsTeacherKey) as? Bool ?? true
        let savedWidgetCourseLimit = defaults.integer(forKey: Self.widgetCourseLimitKey)
        widgetCourseLimit = savedWidgetCourseLimit == 0
            ? TodayCourseWidgetData.Preferences.default.courseLimit
            : min(max(savedWidgetCourseLimit, 1), TodayCourseWidgetData.maximumCourseLimit)
        customDeadlinesEnabled = defaults.object(
            forKey: Self.customDeadlinesEnabledKey
        ) as? Bool ?? false
        customDeadlinesURL = defaults.string(forKey: Self.customDeadlinesURLKey) ?? ""
        savedCustomDeadlinesURL = customDeadlinesURL
        favoriteDeadlines = Self.loadFavoriteDeadlines(defaults: defaults)
        selectedBuildings.removeAll()
        usePersonalSchedule = true
        loadCredentials()
        loadInitialLocalData()
        #if os(macOS)
        startDailyClassroomRefresh()
        #endif
    }

    func selectColorTheme(_ preset: ColorThemePreset) {
        setColorTheme(colorTheme.selecting(preset))
    }

    @discardableResult
    func setCustomColorTheme(primary: String, accent: String, selectedDate: String) -> Bool {
        guard let next = colorTheme.editing(primary: primary, accent: accent, selectedDate: selectedDate) else { return false }
        setColorTheme(next)
        return true
    }

    func restoreDefaultColorTheme() {
        // Keep the custom seeds so a later return to Custom restores the edit.
        setColorTheme(colorTheme.selecting(.default))
    }

    private func setColorTheme(_ next: ColorThemeConfiguration) {
        guard colorTheme != next else { return }
        colorTheme = next
        // The demo remains isolated from real preferences and widgets.
        guard !isSampleMode else { return }
        next.save(defaults: defaults)
        if let themeWidgetDefaults { next.save(defaults: themeWidgetDefaults) }
        reloadWidgetTheme()
    }

    @discardableResult
    func saveSettings() -> Bool {
        guard !isSampleMode else {
            statusMessage = "示例模式不会保存账户或设置"
            return false
        }
        do {
            let normalizedTermID = termID.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedTermStartDate = termStartDate.trimmingCharacters(in: .whitespacesAndNewlines)
            let manualTermID = normalizedTermID
            let manualTermStartDate = normalizedTermStartDate
            guard automaticTermDetectionEnabled || SemesterLogic.isValidTermID(manualTermID) else {
                throw CredentialSettingsError.invalidTermID
            }
            guard automaticTermDetectionEnabled
                    || StrictContractDateParser.date(from: manualTermStartDate) != nil
            else {
                throw CredentialSettingsError.invalidTermStartDate
            }

            let storedCredentials = try credentialStore.load()
            let hadStoredPassword = !(storedCredentials?.password.isEmpty ?? true)
            let credentialAction = try CredentialSettingsLogic.saveAction(
                account: account,
                password: password,
                teachingCloudPassword: teachingCloudPassword,
                useAcademicPassword: useAcademicPasswordForTeachingCloud,
                storedCredentials: storedCredentials
            )
            let nextCredentialAccount: String? = switch credentialAction {
            case .preserve:
                storedCredentials?.account
            case let .replace(credentials):
                credentials.account
            case .clear:
                nil
            }
            let accountChanged = CredentialSettingsLogic.normalizedAccount(
                storedCredentials?.account ?? ""
            ) != CredentialSettingsLogic.normalizedAccount(nextCredentialAccount ?? "")
            if accountChanged {
                guard !isImportingCalendar else {
                    throw CredentialSettingsError.calendarImportInProgress
                }
                try clearAccountScopedData()
            }
            switch credentialAction {
            case .preserve:
                updateSavedCredentialState(storedCredentials)
            case let .replace(credentials):
                try CourseBusinessCacheStorage.shared.mutateUCloudCredentials {
                    try credentialStore.save(credentials)
                }
                SJDAPIClient.sessions.reset()
                UCloudAssignmentClient.resetSessions()
                if !accountChanged, storedCredentials?.password != credentials.password { invalidatePendingAccountRequests() }
                gradeStore.reset()
                updateSavedCredentialState(credentials)
                assignmentCredentialRevision &+= 1
                courseSync.markAuthenticated(.teachingCloud)
            case .clear:
                try CourseBusinessCacheStorage.shared.mutateUCloudCredentials {
                    try credentialStore.clear()
                }
                SJDAPIClient.sessions.reset()
                UCloudAssignmentClient.resetSessions()
                gradeStore.reset()
                updateSavedCredentialState(nil)
                assignmentCredentialRevision &+= 1
                courseSync.markAuthenticated(.teachingCloud)
            }
            let credentialsBecameAvailable = !hadStoredPassword && hasSavedPassword
            if accountChanged || credentialsBecameAvailable {
                hasRequestedAutomaticScheduleRefresh = false
            }
            account = CredentialSettingsLogic.normalizedAccount(account)
            password = ""
            teachingCloudPassword = ""
            useAcademicPasswordForTeachingCloud = false
            if automaticTermDetectionEnabled {
                let automaticTerm = accountChanged
                    ? SemesterLogic.resolveSettings(
                        automaticDetectionEnabled: true,
                        persistedTermID: nil,
                        persistedTermStartDate: nil,
                        for: now()
                    )
                    : automaticTermSettings()
                termID = automaticTerm.termID
                termStartDate = automaticTerm.termStartDate
            } else {
                termID = manualTermID
                termStartDate = manualTermStartDate
            }
            defaults.set(campusID, forKey: "campusID")
            defaults.set(termID, forKey: "termID")
            defaults.set(termStartDate, forKey: "termStartDate")
            defaults.set(automaticTermDetectionEnabled, forKey: Self.automaticTermDetectionKey)
            if dailyCourseNotificationsEnabled || preClassNotificationsEnabled {
                if !accountChanged { cancelDailyCourseNotifications() }
                reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
            }
            setStatusMessage("设置已保存", autoDismiss: true)
            if automaticTermDetectionEnabled && (accountChanged || credentialsBecameAvailable) {
                refreshScheduleAutomaticallyIfNeeded()
            }
            return true
        } catch {
            statusMessage = error.localizedDescription
            return false
        }
    }

    func setDailyCourseNotificationsEnabled(_ enabled: Bool) {
        guard !isSampleMode else {
            if isReviewDemo {
                dailyCourseNotificationsEnabled = enabled
                dailyCourseNotificationStatusMessage = enabled
                    ? "示例模式已模拟开启每日课程摘要，未申请通知权限"
                    : "示例模式已模拟关闭每日课程摘要"
            } else {
                dailyCourseNotificationStatusMessage = "示例模式不会申请通知权限"
            }
            return
        }
        dailyCourseNotificationsEnabled = enabled
        if enabled {
            dailyCourseNotificationStatusMessage = "正在确认通知权限…"
            reconcileDailyCourseNotifications(requestPermissionIfNeeded: true)
        } else {
            defaults.set(false, forKey: Self.dailyCourseNotificationsKey)
            dailyCourseNotificationStatusMessage = "每日课程摘要已关闭"
            if preClassNotificationsEnabled {
                cancelCourseNotificationCategory(.dailySummary, includingDelivered: true)
                reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
            } else {
                cancelDailyCourseNotifications(includingDelivered: true)
            }
        }
    }

    @discardableResult
    func setDailyCourseNotificationMinutes(_ minutes: Int) -> Bool {
        guard (0 ... 1439).contains(minutes) else { return false }
        guard !isSampleMode || isReviewDemo else { return false }
        guard dailyCourseNotificationMinutes != minutes else { return true }
        dailyCourseNotificationMinutes = minutes
        guard !isSampleMode else { return true }
        defaults.set(minutes, forKey: DailyCourseNotificationSettings.minutesKey)
        // Invalidate old requests before awaiting authorization: they may be
        // seconds from delivery while the system permission lookup is delayed.
        cancelCourseNotificationCategory(.dailySummary)
        reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
        return true
    }

    func setPreClassNotificationsEnabled(_ enabled: Bool) {
        guard !isSampleMode else {
            if isReviewDemo {
                preClassNotificationsEnabled = enabled
                preClassNotificationStatusMessage = enabled
                    ? "示例模式已模拟开启课前提醒，未申请通知权限"
                    : "示例模式已模拟关闭课前提醒"
            } else {
                preClassNotificationStatusMessage = "示例模式不会申请通知权限"
            }
            return
        }
        preClassNotificationsEnabled = enabled
        if enabled {
            preClassNotificationStatusMessage = "正在确认通知权限…"
            reconcileDailyCourseNotifications(requestPermissionIfNeeded: true)
        } else {
            defaults.set(false, forKey: PreClassNotificationSettings.enabledKey)
            preClassNotificationStatusMessage = "课前提醒已关闭"
            if dailyCourseNotificationsEnabled {
                cancelCourseNotificationCategory(.preClass, includingDelivered: true)
                reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
            } else {
                cancelDailyCourseNotifications(includingDelivered: true)
            }
        }
    }

    @discardableResult
    func setPreClassNotificationOffsets(_ offsets: [Int]) -> Bool {
        guard PreClassNotificationSettings.isValid(offsets), !isSampleMode || isReviewDemo else { return false }
        guard preClassNotificationOffsets != offsets else { return true }
        preClassNotificationOffsets = offsets
        guard !isSampleMode else { return true }
        defaults.set(offsets, forKey: PreClassNotificationSettings.offsetsKey)
        cancelCourseNotificationCategory(.preClass)
        reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
        return true
    }

    func setAutomaticTermDetectionEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        let wasEnabled = automaticTermDetectionEnabled
        automaticTermDetectionEnabled = enabled
        defaults.set(enabled, forKey: Self.automaticTermDetectionKey)
        if enabled {
            if let schedule,
               SemesterLogic.acceptedCachedSettings(
                   termID: schedule.termID,
                   termStartDate: schedule.termStartDate,
                   for: now()
               ) == nil {
                assignSchedule(nil)
                synchronizeWidgetSchedule()
                synchronizeSelectedSlots()
            }
            let automaticTerm = automaticTermSettings()
            termID = automaticTerm.termID
            termStartDate = automaticTerm.termStartDate
            defaults.set(termID, forKey: "termID")
            defaults.set(termStartDate, forKey: "termStartDate")
            if !wasEnabled {
                hasRequestedAutomaticScheduleRefresh = false
                refreshScheduleAutomaticallyIfNeeded()
            }
        } else if wasEnabled {
            termID = ScheduleDefaults.termID
            termStartDate = ScheduleDefaults.termStartDate
            defaults.set(termID, forKey: "termID")
            defaults.set(termStartDate, forKey: "termStartDate")
        }
    }

    func setWidgetShowsLocation(_ enabled: Bool) {
        guard !isSampleMode else { return }
        widgetShowsLocation = enabled
        defaults.set(enabled, forKey: Self.widgetShowsLocationKey)
        synchronizeWidgetSchedule()
    }

    func setWidgetShowsTeacher(_ enabled: Bool) {
        guard !isSampleMode else { return }
        widgetShowsTeacher = enabled
        defaults.set(enabled, forKey: Self.widgetShowsTeacherKey)
        synchronizeWidgetSchedule()
    }

    func setWidgetCourseLimit(_ limit: Int) {
        guard !isSampleMode else { return }
        let normalized = min(max(limit, 1), TodayCourseWidgetData.maximumCourseLimit)
        widgetCourseLimit = normalized
        defaults.set(normalized, forKey: Self.widgetCourseLimitKey)
        synchronizeWidgetSchedule()
    }

    func setWeatherEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        weatherEnabled = enabled
        defaults.set(enabled, forKey: Self.weatherEnabledKey)
    }

    func setQMplusEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        if qmplusEnabled != enabled { cancelCalendarShareSelection() }
        qmplusEnabled = enabled
        qmplus.setFeatureEnabled(enabled)
        defaults.set(enabled, forKey: Self.qmplusEnabledKey)
    }

    func setAlmanacEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        almanacEnabled = enabled
        defaults.set(enabled, forKey: Self.almanacEnabledKey)
    }

    func setCompetitionDeadlinesEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        competitionDeadlinesEnabled = enabled
        defaults.set(enabled, forKey: Self.competitionDeadlinesEnabledKey)
    }

    func setSchoolContestNoticesEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        schoolContestNoticesEnabled = enabled
        defaults.set(enabled, forKey: Self.schoolContestNoticesEnabledKey)
    }

    func setConferenceDeadlinesEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        conferenceDeadlinesEnabled = enabled
        defaults.set(enabled, forKey: Self.conferenceDeadlinesEnabledKey)
    }

    func setSummerCampDeadlinesEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        summerCampDeadlinesEnabled = enabled
        defaults.set(enabled, forKey: Self.summerCampDeadlinesEnabledKey)
    }

    func setHackathonDeadlinesEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        hackathonDeadlinesEnabled = enabled
        defaults.set(enabled, forKey: Self.hackathonDeadlinesEnabledKey)
    }

    func setCustomDeadlinesEnabled(_ enabled: Bool) {
        guard !isSampleMode else { return }
        customDeadlinesEnabled = enabled
        defaults.set(enabled, forKey: Self.customDeadlinesEnabledKey)
    }

    @discardableResult
    func saveCustomDeadlineSettings() throws -> URL? {
        guard !isSampleMode else {
            throw CalendarDeadlineError.service("示例模式不会保存自定义日程设置。")
        }
        let normalized = customDeadlinesURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty {
            guard !customDeadlinesEnabled else {
                throw CalendarDeadlineError.service("请先填写自定义日程 HTTPS 地址。")
            }
            customDeadlinesURL = ""
            savedCustomDeadlinesURL = ""
            defaults.removeObject(forKey: Self.customDeadlinesURLKey)
            return nil
        }
        let url = try CustomDeadlineFeedURLValidator.validatedURL(normalized)
        customDeadlinesURL = url.absoluteString
        savedCustomDeadlinesURL = customDeadlinesURL
        defaults.set(customDeadlinesURL, forKey: Self.customDeadlinesURLKey)
        defaults.set(customDeadlinesEnabled, forKey: Self.customDeadlinesEnabledKey)
        return url
    }

    var customDeadlineSourceURL: URL? {
        guard customDeadlinesEnabled else { return nil }
        return try? CustomDeadlineFeedURLValidator.validatedURL(savedCustomDeadlinesURL)
    }

    func isFavorite(_ item: PublicDeadlineItem) -> Bool {
        favoriteDeadlines.contains { $0.favoriteID == item.favoriteID }
    }

    func setFavorite(_ item: PublicDeadlineItem, isFavorite: Bool) {
        let key = item.favoriteID
        var updated = favoriteDeadlines.filter { $0.favoriteID != key }
        if isFavorite {
            updated.insert(item, at: 0)
            updated = Array(updated.prefix(Self.maximumFavoriteDeadlines))
        }
        favoriteDeadlines = updated
        guard !isSampleMode else { return }
        persistFavoriteDeadlines()
    }

    func favoriteDeadlineItems(on date: Date) -> [PublicDeadlineItem] {
        favoriteDeadlineItems(on: StrictContractDateParser.string(from: date))
    }

    func favoriteDeadlineItems(on date: String) -> [PublicDeadlineItem] {
        favoriteDeadlines.filter { String($0.deadline.prefix(10)) == date }
    }

    func isDeadlineEnabled(_ item: PublicDeadlineItem) -> Bool {
        CalendarDeadlinePresentation.isVisible(
            item,
            competitionEnabled: competitionDeadlinesEnabled,
            schoolNoticeEnabled: schoolContestNoticesEnabled,
            conferenceEnabled: conferenceDeadlinesEnabled,
            summerCampEnabled: summerCampDeadlinesEnabled,
            hackathonEnabled: hackathonDeadlinesEnabled,
            customEnabled: customDeadlinesEnabled
        )
    }

    func visibleDeadlineItems(
        liveItems: [PublicDeadlineItem],
        on date: String
    ) -> [PublicDeadlineItem] {
        visibleDeadlineItems(
            liveItems: liveItems,
            favoriteItems: favoriteDeadlineItems(on: date)
        )
    }

    func visibleDeadlineItems(
        liveItems: [PublicDeadlineItem],
        favoriteItems: [PublicDeadlineItem]
    ) -> [PublicDeadlineItem] {
        var seen = Set<String>()
        var result = [PublicDeadlineItem]()
        for item in liveItems.filter(isDeadlineEnabled) + favoriteItems {
            if seen.insert(item.favoriteID).inserted {
                result.append(item)
            }
        }
        return result.sorted { ($0.deadline, $0.name) < ($1.deadline, $1.name) }
    }

    func setAppLanguage(_ language: AppLanguage) {
        guard appLanguage != language else { return }
        languageUpdateRevision &+= 1
        let revision = languageUpdateRevision
        languageUpdateTask?.cancel()
        languageUpdatePending = true
        languageUpdateSucceeded = false
        appLanguage = language
        defaults.set(language.rawValue, forKey: AppLocalization.defaultsKey)
        synchronizeWidgetSchedule()
        if !isSampleMode, dailyCourseNotificationsEnabled || preClassNotificationsEnabled {
            cancelDailyCourseNotifications()
            reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
        }
        // Completion covers this application's local language work, not the
        // OS's eventual display of a Widget/notification outside the app.
        languageUpdateTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled && revision == self.languageUpdateRevision && self.appLanguage == language {
                let widgetGeneration = self.widgetDataGeneration
                let notificationRevision = self.dailyCourseNotificationRevision
                let widgetWork = self.widgetPersistenceTask
                let notificationWork = self.courseNotificationTask
                let widgetSucceeded = await widgetWork?.value ?? true
                await notificationWork?.value
                let removalSucceeded = await self.dailyCourseNotificationScheduler.awaitLocalRemovals(revision: notificationRevision)
                guard !Task.isCancelled, revision == self.languageUpdateRevision, self.appLanguage == language else { return }
                if widgetGeneration == self.widgetDataGeneration && notificationRevision == self.dailyCourseNotificationRevision {
                    let notificationsRequired = !self.isSampleMode &&
                        (self.dailyCourseNotificationsEnabled || self.preClassNotificationsEnabled)
                    self.languageUpdateSucceeded = widgetSucceeded && removalSucceeded &&
                        (!notificationsRequired || self.courseNotificationCompletedRevision == notificationRevision)
                    self.languageUpdatePending = false
                    return
                }
            }
        }
    }

    func localized(_ key: String) -> String {
        AppLocalization.string(key, language: appLanguage)
    }

    func localizedFormat(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: localized(key), locale: appLanguage.locale, arguments: arguments)
    }

    var hasEnabledBuiltInPublicDeadlines: Bool {
        competitionDeadlinesEnabled || schoolContestNoticesEnabled
            || conferenceDeadlinesEnabled || summerCampDeadlinesEnabled
            || hackathonDeadlinesEnabled
    }

    var hasEnabledPublicDeadlines: Bool {
        hasEnabledBuiltInPublicDeadlines || customDeadlineSourceURL != nil
    }

    var hasCalendarDeadlinesToDisplay: Bool {
        hasEnabledPublicDeadlines || !favoriteDeadlines.isEmpty
    }

    func refreshDailyCourseNotificationAuthorization() {
        reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
    }

    func clearLocalData() {
        guard !isSampleMode else {
            statusMessage = "示例模式不读写真实本地数据"
            return
        }
        invalidatePendingOperations()
        courseSync.resetAllState()
        releaseUpdates.clearLocalData()
        setQMplusEnabled(false)
        qmplus.disconnect()
        if !qmplus.credentialAuthorization.removalNeedsAttention {
            qmplus.credentialDraft.resetSavingPreference()
        }
        courseDataClearRevision &+= 1
        dailyClassroomRefreshTask?.cancel()
        dailyClassroomRefreshTask = nil
        dailyCourseNotificationsEnabled = false
        defaults.removeObject(forKey: Self.dailyCourseNotificationsKey)
        defaults.removeObject(forKey: DailyCourseNotificationSettings.minutesKey)
        dailyCourseNotificationMinutes = DailyCourseNotificationSettings.defaultMinutes
        dailyCourseNotificationStatusMessage = ""
        preClassNotificationsEnabled = false
        defaults.removeObject(forKey: PreClassNotificationSettings.enabledKey)
        defaults.removeObject(forKey: PreClassNotificationSettings.offsetsKey)
        preClassNotificationOffsets = PreClassNotificationSettings.defaultOffsets
        preClassNotificationStatusMessage = ""
        cancelDailyCourseNotifications(includingDelivered: true)
        var failures = [String]()
        do {
            try personalActivityStore?.clear()
            assignPersonalActivities([])
            personalActivityLoadFailed = false
        } catch {
            failures.append(localized("个人活动"))
        }
        if qmplus.credentialAuthorization.removalNeedsAttention { failures.append(localized("QMplus 登录信息")) }

        do {
            try CourseBusinessCacheStorage.shared.mutateUCloudCredentials {
                try credentialStore.clear()
            }
            credentialAccessPaused = false
        } catch {
            failures.append("账户密码")
        }
        account = ""
        password = ""
        updateSavedCredentialState(nil)

        do {
            try courseDeletionStore.clear()
            courseDeletions = []
            courseDeletionLoadFailed = false
        } catch {
            failures.append("课程删除记录")
        }

        do {
            try scheduleStore.clear()
            assignSchedule(nil)
            synchronizeWidgetSchedule()
            calendarImportStatusMessage = ""
        } catch {
            failures.append("个人课表")
        }

        do {
            try classroomStore.clear()
            classroomsCache = nil
            classroomGeneralStatusMessage = ""
        } catch {
            failures.append("空教室缓存")
        }

        do {
            try holidayStore.clear()
            holidaysByYear.removeAll()
            holidayStatusByYear.removeAll()
            holidayLoads.reset()
        } catch {
            failures.append("节假日缓存")
        }

        defaults.removeObject(forKey: "campusID")
        defaults.removeObject(forKey: "termID")
        defaults.removeObject(forKey: "termStartDate")
        defaults.removeObject(forKey: Self.automaticTermDetectionKey)
        defaults.removeObject(forKey: Self.widgetShowsLocationKey)
        defaults.removeObject(forKey: Self.widgetShowsTeacherKey)
        defaults.removeObject(forKey: Self.widgetCourseLimitKey)
        defaults.removeObject(forKey: Self.weatherEnabledKey)
        defaults.removeObject(forKey: Self.almanacEnabledKey)
        defaults.removeObject(forKey: Self.competitionDeadlinesEnabledKey)
        defaults.removeObject(forKey: Self.schoolContestNoticesEnabledKey)
        defaults.removeObject(forKey: Self.conferenceDeadlinesEnabledKey)
        defaults.removeObject(forKey: Self.summerCampDeadlinesEnabledKey)
        defaults.removeObject(forKey: Self.hackathonDeadlinesEnabledKey)
        defaults.removeObject(forKey: Self.customDeadlinesEnabledKey)
        defaults.removeObject(forKey: Self.customDeadlinesURLKey)
        defaults.removeObject(forKey: Self.favoriteDeadlinesKey)
        defaults.removeObject(forKey: Self.receivedSchedulesKey)
        receivedScheduleRevision &+= 1
        receivedSchedules = []
        defaults.removeObject(forKey: AppLocalization.defaultsKey)
        defaults.removeObject(forKey: ColorThemeConfiguration.defaultsKey)
        themeWidgetDefaults?.removeObject(forKey: ColorThemeConfiguration.defaultsKey)
        colorTheme = .default
        campusID = "01"
        queryCampusID = "01"
        automaticTermDetectionEnabled = true
        let clearedTerm = SemesterLogic.resolveSettings(
            automaticDetectionEnabled: true,
            persistedTermID: nil,
            persistedTermStartDate: nil,
            for: now()
        )
        termID = clearedTerm.termID
        termStartDate = clearedTerm.termStartDate
        widgetShowsLocation = true
        widgetShowsTeacher = true
        widgetCourseLimit = TodayCourseWidgetData.Preferences.default.courseLimit
        weatherEnabled = true
        almanacEnabled = true
        competitionDeadlinesEnabled = true
        schoolContestNoticesEnabled = true
        conferenceDeadlinesEnabled = true
        summerCampDeadlinesEnabled = true
        hackathonDeadlinesEnabled = true
        customDeadlinesEnabled = false
        customDeadlinesURL = ""
        savedCustomDeadlinesURL = ""
        favoriteDeadlines = []
        appLanguage = .system
        selectedBuildings.removeAll()
        usePersonalSchedule = true
        synchronizeSelectedSlots()
        reloadWidgetTheme()
        synchronizeWidgetSchedule()

        statusMessage = failures.isEmpty
            ? "本地数据已清除"
            : localized("以下本地数据未能清除：") + failures.joined(separator: "、")
    }

    func refreshSchedule() {
        guard !isSampleMode else {
            statusMessage = "正在展示内置示例课表，未连接北邮服务"
            return
        }
        guard !isRefreshingSchedule else { return }
        if let initialLocalDataTask {
            let generation = localDataGeneration
            Task {
                await initialLocalDataTask.value
                guard generation == localDataGeneration else { return }
                refreshSchedule()
            }
            return
        }
        let previousRules = courseDeletions
        let wasUnavailable = courseDeletionLoadFailed
        loadCourseDeletions()
        if wasUnavailable || courseDeletionLoadFailed || previousRules != courseDeletions {
            refreshEffectiveSchedule()
        }
        guard !courseDeletionLoadFailed else { return }
        let credentials: Credentials
        do {
            credentials = try credentialsForRequest()
        } catch {
            setStatusMessage(error.localizedDescription)
            return
        }
        isRefreshingSchedule = true
        cancelCalendarShareSelection()
        scheduleRefreshToken &+= 1
        let refreshToken = scheduleRefreshToken
        setStatusMessage("正在获取个人课表…")
        let usesAutomaticTermDetection = automaticTermDetectionEnabled
        let automaticFallback = automaticTermSettings()
        let normalizedTermID = termID.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTermStartDate = termStartDate.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTermID = usesAutomaticTermDetection
            ? automaticFallback.termID
            : normalizedTermID
        let fallbackTermStart = usesAutomaticTermDetection
            ? automaticFallback.termStartDate
            : normalizedTermStartDate
        guard usesAutomaticTermDetection || SemesterLogic.isValidTermID(fallbackTermID) else {
            isRefreshingSchedule = false
            setStatusMessage(CredentialSettingsError.invalidTermID.localizedDescription)
            return
        }
        guard StrictContractDateParser.date(from: fallbackTermStart) != nil else {
            isRefreshingSchedule = false
            setStatusMessage(CredentialSettingsError.invalidTermStartDate.localizedDescription)
            return
        }
        let generation = localDataGeneration

        Task {
            defer {
                if refreshToken == scheduleRefreshToken { isRefreshingSchedule = false }
            }
            guard generation == localDataGeneration, refreshToken == scheduleRefreshToken else { return }
            do {
                let fetched = try await scheduleClient.fetch(
                    credentials: credentials,
                    fallbackTermID: fallbackTermID,
                    fallbackTermStartDate: fallbackTermStart
                )
                guard generation == localDataGeneration, refreshToken == scheduleRefreshToken else { return }
                var resolvedSchedule = usesAutomaticTermDetection ? fetched : ScheduleSnapshot(
                    termID: fallbackTermID,
                    termStartDate: fallbackTermStart,
                    fetchedAt: fetched.fetchedAt,
                    courses: fetched.courses,
                    examSchedule: fetched.examSchedule.map { exams in exams.termID == fallbackTermID ? exams : ExamSchedule(
                        termID: fallbackTermID, accountKey: CourseDeletionLogic.accountKey(credentials.account),
                        fetchedAt: fetched.fetchedAt, status: "failed",
                        message: "考试安排的学期与手动课表学期不一致，请启用自动学期后重试。", items: []
                    ) }
                )
                resolvedSchedule.accountKey = CourseDeletionLogic.accountKey(credentials.account)
                resolvedSchedule.examSchedule = ExamScheduleCachePolicy.resolve(
                    resolvedSchedule.examSchedule, previous: rawSchedule?.examSchedule,
                    termID: resolvedSchedule.termID, accountKey: CourseDeletionLogic.accountKey(credentials.account)
                )
                let saved = try await localDataPersistence.saveSchedule(
                    resolvedSchedule, to: scheduleStore, generation: generation
                )
                guard saved, generation == localDataGeneration,
                      refreshToken == scheduleRefreshToken else { return }
                assignSchedule(resolvedSchedule)
                synchronizeWidgetSchedule()
                calendarImportStatusMessage = ""
                termID = resolvedSchedule.termID
                termStartDate = resolvedSchedule.termStartDate
                defaults.set(termID, forKey: "termID")
                defaults.set(termStartDate, forKey: "termStartDate")
                synchronizeSelectedSlots()
                cancelDailyCourseNotifications()
                reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
                setStatusMessage(
                    localizedFormat(
                        "个人课表已更新，共 %d 门课程",
                        resolvedSchedule.courses.count
                    ),
                    autoDismiss: true
                )
            } catch {
                guard generation == localDataGeneration, refreshToken == scheduleRefreshToken else { return }
                setStatusMessage(error.localizedDescription)
            }
        }
    }

    func refreshScheduleAutomaticallyIfNeeded() {
        guard AutomaticScheduleRefreshLogic.shouldRequest(
            isSampleMode: isSampleMode,
            automaticTermDetectionEnabled: automaticTermDetectionEnabled,
            hasSavedPassword: hasSavedPassword,
            alreadyRequested: hasRequestedAutomaticScheduleRefresh
        ) else { return }
        hasRequestedAutomaticScheduleRefresh = true
        refreshSchedule()
    }

    func loadGrades(termID: String? = nil, recordType: String = "1", force: Bool = false) async {
        if isSampleMode {
            await gradeStore.loadSample(termID: termID, recordType: recordType)
            return
        }
        do {
            let credentials = try credentialsForRequest()
            await gradeStore.load(credentials: credentials, ownerRevision: localDataGeneration + assignmentCredentialRevision,
                                  termID: termID, recordType: recordType, force: force)
        } catch {
            gradeStore.fail(message: "请先在个人账户中保存教务账号和密码。")
        }
    }

    private func setStatusMessage(_ message: String, autoDismiss: Bool = false) {
        statusMessageRevision &+= 1
        let revision = statusMessageRevision
        statusMessageDismissTask?.cancel()
        statusMessageDismissTask = nil
        let displayedMessage = localized(message)
        statusMessage = displayedMessage

        guard autoDismiss, !message.isEmpty else { return }
        statusMessageDismissTask = Task { [weak self] in
            do {
                try await Task.sleep(for: self?.statusMessageAutoDismissDelay ?? .seconds(4))
            } catch {
                return
            }
            guard
                let self,
                self.statusMessageRevision == revision,
                self.statusMessage == displayedMessage
            else { return }
            self.statusMessage = ""
            self.statusMessageDismissTask = nil
        }
    }

    func importScheduleToCalendar() {
        guard !isSampleMode else {
            if isReviewDemo, let schedule {
                let count = (try? CalendarImportLogic.eventDrafts(from: schedule).count) ?? 0
                calendarImportStatusMessage = localizedFormat(
                    "示例模式已模拟同步 %d 个课程日期，未写入系统日历",
                    count
                )
            } else {
                calendarImportStatusMessage = "示例模式不会访问系统日历"
            }
            return
        }
        guard !isImportingCalendar else { return }
        guard let schedule else {
            calendarImportStatusMessage = CalendarImportError.noSchedule.localizedDescription
            return
        }
        isImportingCalendar = true
        calendarImportToken &+= 1
        let importToken = calendarImportToken
        calendarImportStatusMessage = "正在导入系统日历…"
        let generation = localDataGeneration

        Task {
            defer {
                if importToken == calendarImportToken { isImportingCalendar = false }
            }
            do {
                let result = try await calendarImporter.importSchedule(schedule)
                guard generation == localDataGeneration, importToken == calendarImportToken else { return }
                if result.total == 0 {
                    calendarImportStatusMessage = "课表中没有可导入的课程日期"
                } else {
                    calendarImportStatusMessage = localizedFormat(
                        "日历同步完成：新增 %d，更新 %d，删除 %d，已存在 %d",
                        result.inserted,
                        result.updated,
                        result.deleted,
                        result.unchanged
                    )
                }
            } catch {
                guard generation == localDataGeneration, importToken == calendarImportToken else { return }
                calendarImportStatusMessage = error.localizedDescription
            }
        }
    }

    func importFavoriteDeadlinesToCalendar() {
        let items = favoriteDeadlines
        guard !items.isEmpty else {
            calendarImportStatusMessage = "暂无已收藏日程可导入"
            return
        }
        guard !isSampleMode else {
            calendarImportStatusMessage = localizedFormat(
                "示例模式已模拟同步 %d 个收藏日程，未写入系统日历",
                items.count
            )
            return
        }
        guard !isImportingCalendar else { return }
        isImportingCalendar = true
        calendarImportToken &+= 1
        let importToken = calendarImportToken
        calendarImportStatusMessage = "正在导入已收藏日程…"
        let generation = localDataGeneration

        Task {
            defer {
                if importToken == calendarImportToken { isImportingCalendar = false }
            }
            do {
                let result = try await calendarImporter.importFavorites(items)
                guard generation == localDataGeneration, importToken == calendarImportToken else { return }
                calendarImportStatusMessage = localizedFormat(
                    "收藏日程同步完成：新增 %d，更新 %d，删除 %d，已存在 %d",
                    result.inserted,
                    result.updated,
                    result.deleted,
                    result.unchanged
                )
            } catch {
                guard generation == localDataGeneration, importToken == calendarImportToken else { return }
                calendarImportStatusMessage = error.localizedDescription
            }
        }
    }

    func shouldRefreshClassroomsAutomatically(on date: String, campusID: String? = nil) -> Bool {
        let campusID = campusID ?? queryCampusID
        return !isSampleMode && date == Self.todayString && classroomRefreshDays[campusID] != date
            && classroomsCache?.campus(campusID, on: date) == nil
            && lastAutomaticClassroomRefreshDates[campusID] != date
    }

    func refreshClassroomsIfNeeded(campusID: String? = nil) {
        let campusID = campusID ?? queryCampusID
        guard shouldRefreshClassroomsAutomatically(on: Self.todayString, campusID: campusID) else { return }
        refreshClassrooms(force: false, campusID: campusID)
    }

    func refreshClassrooms(force: Bool = true, campusID: String? = nil) {
        let campusID = campusID ?? queryCampusID
        guard !isSampleMode else {
            classroomGeneralStatusMessage = "正在展示内置示例空教室，未连接北邮服务"
            return
        }
        guard ClassroomDefaults.campuses.contains(where: { $0.id == campusID }) else { return }
        let targetDate = Self.todayString
        guard classroomRefreshDays[campusID] != targetDate else { return }
        if let initialLocalDataTask {
            let generation = localDataGeneration
            Task {
                await initialLocalDataTask.value
                guard generation == localDataGeneration, targetDate == Self.todayString else { return }
                refreshClassrooms(force: force, campusID: campusID)
            }
            return
        }
        guard force || shouldRefreshClassroomsAutomatically(on: targetDate, campusID: campusID) else { return }
        let credentials: Credentials?
        if hasSavedPassword && !credentialAccessPaused {
            do {
                credentials = try credentialsForRequest()
            } catch {
                guard !Self.isClassroomCancellation(error) else { return }
                credentials = nil
            }
        } else {
            credentials = nil
        }
        if !force { lastAutomaticClassroomRefreshDates[campusID] = targetDate }
        classroomRefreshTasks[campusID]?.cancel()
        classroomRefreshToken &+= 1
        let refreshToken = classroomRefreshToken
        classroomRefreshTokens[campusID] = refreshToken
        classroomRefreshDays[campusID] = targetDate
        classroomGeneralStatusMessage = ""
        classroomStatuses[campusID] = (targetDate, "正在获取当天空教室…")
        let generation = localDataGeneration

        classroomRefreshTasks[campusID] = Task {
            defer {
                if classroomRefreshTokens[campusID] == refreshToken {
                    classroomRefreshTokens.removeValue(forKey: campusID)
                    classroomRefreshTasks.removeValue(forKey: campusID)
                    classroomRefreshDays.removeValue(forKey: campusID)
                    if publicClassroomRequest?.day == targetDate,
                       !classroomRefreshDays.values.contains(targetDate) {
                        publicClassroomRequest = nil
                    }
                    if classroomStatuses[campusID]?.message == "正在获取当天空教室…" {
                        classroomStatuses.removeValue(forKey: campusID)
                    }
                }
            }
            @MainActor
            func isCurrent() -> Bool {
                !Task.isCancelled && generation == localDataGeneration
                    && classroomRefreshTokens[campusID] == refreshToken && targetDate == Self.todayString
            }
            guard isCurrent() else { return }
            do {
                let fetched: ClassroomsCache
                if let credentials {
                    do {
                        fetched = try await classroomClient.fetch(credentials: credentials, targetDate: targetDate, campusID: campusID)
                    } catch {
                        guard isCurrent(), !Self.isClassroomCancellation(error) else { return }
                        fetched = try await fetchPublicClassrooms(targetDate: targetDate, refreshToken: refreshToken)
                    }
                } else {
                    fetched = try await fetchPublicClassrooms(targetDate: targetDate, refreshToken: refreshToken,
                                                               reuseCompletedAnonymousRequest: true)
                }
                guard isCurrent() else { return }
                guard fetched.campus(campusID, on: targetDate) != nil else {
                    throw ClassroomClientError.service("当日校区空教室数据不完整。")
                }
                let saved = try await localDataPersistence.mergeClassrooms(
                    fetched, fallback: classroomsCache, to: classroomStore, generation: generation
                )
                guard let saved, isCurrent() else { return }
                classroomsCache = ClassroomsCache.merging(classroomsCache, with: saved)
                if queryCampusID == campusID {
                    selectedBuildings.formIntersection(Set(campusBuildings))
                }
                classroomStatuses[campusID] = (targetDate, "当天空教室已更新")
            } catch {
                guard isCurrent(), !Self.isClassroomCancellation(error) else { return }
                classroomStatuses[campusID] = (targetDate, "当天空教室获取失败")
            }
        }
    }

    // Share a live anonymous request. Only anonymous attempts already registered
    // before it completed may reuse that snapshot; a retry or a delayed school
    // fallback must be able to make a fresh request.
    private func fetchPublicClassrooms(targetDate: String, refreshToken: Int,
                                       reuseCompletedAnonymousRequest: Bool = false) async throws -> ClassroomsCache {
        if let request = publicClassroomRequest, request.day == targetDate,
           !request.completed || (reuseCompletedAnonymousRequest && request.eligible.contains(refreshToken)) {
            return try await request.task.value
        }
        publicClassroomRequest?.task.cancel()
        let task = Task { [publicClassroomClient] in
            defer {
                if self.publicClassroomRequest?.owner == refreshToken {
                    self.publicClassroomRequest?.eligible = Set(self.classroomRefreshTokens.compactMap { campus, token in
                        self.classroomRefreshDays[campus] == targetDate ? token : nil
                    })
                    self.publicClassroomRequest?.completed = true
                }
            }
            return try await publicClassroomClient.fetchTodayClassrooms(targetDate: targetDate)
        }
        publicClassroomRequest = (refreshToken, targetDate, [], false, task)
        return try await task.value
    }

    private static func isClassroomCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    func startDailyClassroomRefresh() {
        guard !isSampleMode else { return }
        guard dailyClassroomRefreshTask == nil else { return }
        dailyClassroomRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                let now = Date()
                let next = DailyRefreshLogic.nextRefresh(after: now)
                let delay = max(1, next.timeIntervalSince(now))
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                let currentCampus = self.queryCampusID
                self.refreshClassrooms(force: true, campusID: currentCampus)
                for campus in ClassroomDefaults.campuses where campus.id != currentCampus {
                    self.refreshClassrooms(force: true, campusID: campus.id)
                }
            }
        }
    }

    func holidayItems(for year: Int) -> [HolidayItem] {
        holidaysByYear[year]?.items ?? []
    }

    private func fetchHolidaySnapshot(year: Int) async throws -> HolidaysSnapshot {
        // Only the statutory-holiday dataset is authoritative for 休/班.
        // Device holiday calendars also contain ordinary festivals, so using
        // them here incorrectly labels every festival as a rest day on iOS.
        let snapshot = try await holidayClient.fetch(year: year)
        guard snapshot.year == year, HolidayDisplayLogic.isUsable(snapshot) else { throw HolidayClientError.unpublished }
        return snapshot
    }

    func ensureCurrentAndNextYearHolidays() {
        HolidayDefaults.currentAndNextYears(on: now()).forEach { ensureHolidays(for: $0) }
    }

    func ensureHolidays(for year: Int, force: Bool = false) {
        guard HolidayDefaults.supportedYears.contains(year) else { return }
        if isSampleMode {
            if holidaysByYear[year] == nil {
                holidaysByYear[year] = SampleData.holidays(year: year)
            }
            return
        }
        if !force, let cached = holidaysByYear[year], HolidayDisplayLogic.isFresh(cached, now: now()) {
            return
        }
        guard let loadToken = holidayLoads.begin(year: year, now: now()) else { return }
        let generation = localDataGeneration

        Task {
            defer { holidayLoads.finish(year: year, token: loadToken) }
            guard generation == localDataGeneration else { return }
            if holidaysByYear[year] == nil {
                let result = await LocalDataLoading.holidaySnapshot(from: holidayStore, year: year)
                guard generation == localDataGeneration else { return }
                applyCachedHolidays(result, year: year)
            }
            if !force, let cached = holidaysByYear[year], HolidayDisplayLogic.isFresh(cached, now: now()) {
                return
            }
            if holidaysByYear[year] == nil {
                holidaysByYear[year] = HolidayOfflineFallback.snapshot(year: year)
            }
            do {
                let fetched = try await fetchHolidaySnapshot(year: year)
                guard generation == localDataGeneration else { return }
                holidaysByYear[year] = fetched
                holidayStatusByYear.removeValue(forKey: year)
                holidayLoads.recordSuccess(year: year, token: loadToken)
                // A disk failure must not prevent this session from using a verified response.
                _ = try? await localDataPersistence.saveHolidays(fetched, to: holidayStore, generation: generation)
            } catch {
                guard generation == localDataGeneration else { return }
                let interval: TimeInterval
                if case .unpublished? = error as? HolidayClientError {
                    interval = HolidayDefaults.unpublishedRetryInterval
                } else {
                    interval = HolidayDefaults.retryInterval
                }
                holidayLoads.recordFailure(year: year, token: loadToken, now: now(), interval: interval)
                if let cached = holidaysByYear[year] {
                    holidayStatusByYear[year] = cached.source == HolidayOfflineFallback.officialSource(for: year)
                        ? "节假日更新失败，正在使用内置数据"
                        : "节假日更新失败，正在使用本地缓存"
                } else {
                    holidayStatusByYear[year] = "节假日数据暂不可用"
                }
            }
        }
    }

    private func loadCredentials() {
        guard !isSampleMode else { return }
        do {
            guard let credentials = try credentialStore.load() else {
                password = ""
                updateSavedCredentialState(nil)
                return
            }
            account = credentials.account
            password = ""
            updateSavedCredentialState(credentials)
        } catch CredentialStoreError.authorizationRequired {
            pauseCredentialAccess()
        } catch {
            password = ""
            updateSavedCredentialState(nil)
            statusMessage = error.localizedDescription
        }
    }

    private func pauseCredentialAccess() {
        guard !credentialAccessPaused else { return }
        credentialAccessPaused = true
        if hasSavedPassword {
            invalidatePendingAccountRequests()
            courseNotificationTask?.cancel()
            dailyCourseNotificationRevision &+= 1
            dailyCourseNotificationScheduler.invalidate(revision: dailyCourseNotificationRevision)
        }
        hasSavedPassword = false
        hasSavedTeachingCloudPassword = false
        hasRequestedAutomaticScheduleRefresh = false
        if schedule != nil {
            schedule = nil
            synchronizeSelectedSlots()
            synchronizeWidgetSchedule()
            cancelDailyCourseNotifications(includingDelivered: true)
        }
    }

    #if os(macOS)
    func reauthorizeCredentials() async {
        guard !isSampleMode, credentialAccessPaused, !isReauthorizingCredentials,
              let store = credentialStore as? MacAcademicCredentialStore else { return }
        isReauthorizingCredentials = true
        defer { isReauthorizingCredentials = false }
        let generation = localDataGeneration
        let revision = assignmentCredentialRevision
        let previousAccount = savedCredentialAccount
        do {
            await awaitInitialLocalData()
            guard !isSampleMode, generation == localDataGeneration,
                  revision == assignmentCredentialRevision else { return }
            let knownAccountKey = previousAccount.map(CourseDeletionLogic.accountKey) ?? rawSchedule?.ownerAccountKey
            let credentials = try await Task.detached(priority: .userInitiated) {
                try store.reauthorize(knownAccountKey: knownAccountKey)
            }.value
            guard !isSampleMode, generation == localDataGeneration,
                  revision == assignmentCredentialRevision else { return }
            credentialAccessPaused = false
            if (account.isEmpty || account == previousAccount) && password.isEmpty && teachingCloudPassword.isEmpty {
                account = credentials?.account ?? ""
            }
            updateSavedCredentialState(credentials, preserveDraft: true)
            assignmentCredentialRevision &+= 1
            courseSync.markAuthenticated(.teachingCloud)
            setStatusMessage("")
            assignSchedule(rawSchedule)
            synchronizeSelectedSlots()
            synchronizeWidgetSchedule()
            reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
            if canPreserveSavedPassword && password.isEmpty { refreshScheduleAutomaticallyIfNeeded() }
        } catch {
            guard !isSampleMode, generation == localDataGeneration,
                  revision == assignmentCredentialRevision else { return }
            setStatusMessage(CredentialStoreError.pausedMessage)
        }
    }
    #endif

    private func credentialsForRequest() throws -> Credentials {
        guard let credentials = try credentialStore.load(), !credentials.password.isEmpty,
              let savedCredentialAccount,
              CredentialSettingsLogic.normalizedAccount(credentials.account)
                == CredentialSettingsLogic.normalizedAccount(savedCredentialAccount) else {
            throw CredentialSettingsError.accountRequired
        }
        return credentials
    }

    private func updateSavedCredentialState(_ credentials: Credentials?, preserveDraft: Bool = false) {
        savedCredentialAccount = credentials?.account
        hasSavedPassword = !(credentials?.password.isEmpty ?? true)
        hasSavedTeachingCloudPassword = !(credentials?.teachingCloudPassword?.isEmpty ?? true)
        guard !preserveDraft else { return }
        teachingCloudPassword = ""
        useAcademicPasswordForTeachingCloud = false
    }

    private func clearAccountScopedData() throws {
        try CourseBusinessCacheStorage.shared.rotateUCloudEpoch()
        invalidatePendingAccountRequests()
        courseDataClearRevision &+= 1
        cancelDailyCourseNotifications(includingDelivered: true)
        if dailyCourseNotificationsEnabled {
            dailyCourseNotificationStatusMessage = "账号已更改，获取课表后将重新安排摘要"
        }
        if preClassNotificationsEnabled {
            preClassNotificationStatusMessage = "账号已更改，获取课表后将重新安排课前提醒"
        }
        var failed = false
        do {
            try scheduleStore.clear()
        } catch {
            failed = true
        }
        assignSchedule(nil)
        synchronizeWidgetSchedule()
        calendarImportStatusMessage = ""
        do {
            try classroomStore.clear()
        } catch {
            failed = true
        }
        classroomsCache = nil
        classroomGeneralStatusMessage = ""
        selectedBuildings.removeAll()
        synchronizeSelectedSlots()
        if failed { throw CredentialSettingsError.accountDataResetFailed }
    }

    private func invalidatePendingAccountRequests() {
        cancelCalendarShareSelection()
        SJDAPIClient.sessions.reset()
        UCloudAssignmentClient.resetSessions()
        gradeStore.reset()
        localDataGeneration &+= 1
        localDataPersistence.invalidate(generation: localDataGeneration)
        initialLocalDataTask?.cancel()
        initialLocalDataTask = nil
        scheduleRefreshToken &+= 1
        classroomRefreshToken &+= 1
        classroomRefreshTasks.values.forEach { $0.cancel() }
        classroomRefreshTasks.removeAll()
        classroomRefreshTokens.removeAll()
        classroomRefreshDays.removeAll()
        classroomStatuses.removeAll()
        classroomGeneralStatusMessage = ""
        lastAutomaticClassroomRefreshDates.removeAll()
        publicClassroomRequest?.task.cancel()
        publicClassroomRequest = nil
        isRefreshingSchedule = false
    }

    private func invalidatePendingOperations() {
        invalidatePendingAccountRequests()
        calendarImportToken &+= 1
        isImportingCalendar = false
    }

    func awaitInitialLocalData() async {
        while let task = initialLocalDataTask {
            await task.value
        }
    }

    private func loadInitialLocalData() {
        let year = Calendar.shanghai.component(.year, from: now())
        if !deferLocalDataLoading || isSampleMode {
            applyCachedSchedule(LocalDataLoading.schedule(from: scheduleStore))
            applyCachedClassrooms(LocalDataLoading.classrooms(from: classroomStore))
            if !isSampleMode {
                applyCachedHolidays(LocalDataLoading.holidays(from: holidayStore, year: year), year: year)
            }
            synchronizeSelectedSlots()
            ensureCurrentAndNextYearHolidays()
            reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
            return
        }

        let generation = localDataGeneration
        let initialTermID = termID
        let initialTermStartDate = termStartDate
        let initialAutomaticDetection = automaticTermDetectionEnabled
        let scheduleStore = scheduleStore
        let classroomStore = classroomStore
        initialLocalDataTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let snapshots = await LocalDataLoading.initialSnapshots(
                scheduleStore: scheduleStore, classroomStore: classroomStore
            )
            guard let self, generation == self.localDataGeneration, !Task.isCancelled else { return }
            // A settings edit while disk IO is in progress takes precedence over
            // the launch snapshot, just like edits after a synchronous load.
            if self.termID == initialTermID,
               self.termStartDate == initialTermStartDate,
               self.automaticTermDetectionEnabled == initialAutomaticDetection {
                self.applyCachedSchedule(snapshots.schedule)
                self.synchronizeSelectedSlots()
            }
            self.applyCachedClassrooms(snapshots.classrooms)
            self.initialLocalDataTask = nil
            self.reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
        }
        ensureCurrentAndNextYearHolidays()
        // Reconcile enabled notifications after their cached courses arrive.
        // A disabled setting can clear an old batch immediately on launch.
        if !dailyCourseNotificationsEnabled && !preClassNotificationsEnabled {
            reconcileDailyCourseNotifications(requestPermissionIfNeeded: false)
        }
    }

    private func applyCachedHolidays(_ result: Result<HolidaysSnapshot?, Error>, year: Int) {
        do {
            if let stored = try result.get(), stored.year == year, HolidayDisplayLogic.isUsable(stored) {
                holidaysByYear[year] = stored
            }
        } catch {
            holidayStatusByYear[year] = "本地节假日读取失败"
        }
    }

    private func applyCachedSchedule(_ result: Result<ScheduleSnapshot?, Error>) {
        do {
            let cachedSchedule = try result.get()
            if isSampleMode {
                assignSchedule(cachedSchedule)
                if let cachedSchedule {
                    termID = cachedSchedule.termID
                    termStartDate = cachedSchedule.termStartDate
                }
            } else if automaticTermDetectionEnabled {
                let currentDate = now()
                let validCachedSettings = SemesterLogic.acceptedCachedSettings(
                    termID: cachedSchedule?.termID,
                    termStartDate: cachedSchedule?.termStartDate,
                    for: currentDate
                )
                let acceptedSettings = ownsSchedule(cachedSchedule) ? validCachedSettings : nil
                assignSchedule(validCachedSettings == nil ? nil : cachedSchedule)
                let automaticTerm = acceptedSettings ?? SemesterLogic.resolveSettings(
                    automaticDetectionEnabled: true,
                    persistedTermID: defaults.string(forKey: "termID"),
                    persistedTermStartDate: defaults.string(forKey: "termStartDate"),
                    for: currentDate
                )
                termID = automaticTerm.termID
                termStartDate = automaticTerm.termStartDate
                if acceptedSettings != nil {
                    defaults.set(termID, forKey: "termID")
                    defaults.set(termStartDate, forKey: "termStartDate")
                }
            } else {
                assignSchedule(cachedSchedule)
            }
            if !credentialAccessPaused { synchronizeWidgetSchedule() }
        } catch {
            assignSchedule(nil)
            synchronizeWidgetSchedule()
            statusMessage = localized("本地课表读取失败：") + error.localizedDescription
        }
    }

    private func restoreTermSettingsFromDefaults() {
        automaticTermDetectionEnabled = defaults.object(
            forKey: Self.automaticTermDetectionKey
        ) as? Bool ?? true
        let restoredTerm = SemesterLogic.resolveSettings(
            automaticDetectionEnabled: automaticTermDetectionEnabled,
            persistedTermID: defaults.string(forKey: "termID"),
            persistedTermStartDate: defaults.string(forKey: "termStartDate"),
            for: now()
        )
        termID = restoredTerm.termID
        termStartDate = restoredTerm.termStartDate
    }

    private func automaticTermSettings() -> SemesterLogic.Settings {
        SemesterLogic.resolveSettings(
            automaticDetectionEnabled: true,
            persistedTermID: defaults.string(forKey: "termID"),
            persistedTermStartDate: defaults.string(forKey: "termStartDate"),
            cachedTermID: schedule?.termID,
            cachedTermStartDate: schedule?.termStartDate,
            for: now()
        )
    }

    private func synchronizeWidgetSchedule() {
        #if canImport(WidgetKit)
        let snapshot = schedule
        let preferences = TodayCourseWidgetData.Preferences(
            showsLocation: widgetShowsLocation,
            showsTeacher: widgetShowsTeacher,
            courseLimit: widgetCourseLimit
        )
        let languageRawValue = appLanguage.rawValue
        widgetDataGeneration &+= 1
        let generation = widgetDataGeneration
        let persistence = widgetDataPersistence
        persistence.invalidate(generation: generation)
        widgetPersistenceTask = Task.detached(priority: .utility) {
            do {
                return try persistence.perform(ifGeneration: generation) {
                    try Self.writeWidgetSchedule(
                    snapshot,
                    preferences: preferences,
                    languageRawValue: languageRawValue
                    )
                }
            } catch {
                return false
            }
        }
        #endif
    }

    #if canImport(WidgetKit)
    nonisolated private static func writeWidgetSchedule(
        _ schedule: ScheduleSnapshot?,
        preferences: TodayCourseWidgetData.Preferences,
        languageRawValue: String
    ) throws {
        guard !AppLaunchConfiguration.isXCTestRunning else { return }
        guard TodayCourseWidgetData.saveLanguage(rawValue: languageRawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try TodayCourseWidgetData.save(preferences: preferences)
        if let schedule {
            try TodayCourseWidgetData.save(schedule: schedule)
        } else {
            guard TodayCourseWidgetData.clearTracked() else { throw CocoaError(.fileWriteUnknown) }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "TodayCourseWidget")
    }
    #endif

    private func applyCachedClassrooms(_ result: Result<ClassroomsCache?, Error>) {
        do {
            guard let cached = try result.get(), cached.targetDate == Self.todayString else {
                return
            }
            classroomsCache = cached
        } catch {
            classroomGeneralStatusMessage = localized("本地空教室读取失败：") + error.localizedDescription
        }
    }

    private func synchronizeSelectedSlots() {
        selectedSlots = Set(slots.indices)
        if usePersonalSchedule { selectedSlots.subtract(personalBusySlots) }
    }

    private func reconcileDailyCourseNotifications(requestPermissionIfNeeded: Bool) {
        guard !isSampleMode else {
            dailyCourseNotificationsEnabled = false
            preClassNotificationsEnabled = false
            return
        }
        courseNotificationTask?.cancel()
        dailyCourseNotificationRevision &+= 1
        let revision = dailyCourseNotificationRevision
        courseNotificationCompletedRevision = nil
        dailyCourseNotificationScheduler.invalidate(revision: revision)
        guard dailyCourseNotificationsEnabled || preClassNotificationsEnabled else {
            dailyCourseNotificationScheduler.cancelPending(revision: revision)
            return
        }
        // A locked Keychain does not mean the user removed the account.
        guard !credentialAccessPaused else { return }
        guard !courseDeletionLoadFailed else {
            dailyCourseNotificationScheduler.clearPending(revision: revision)
            dailyCourseNotificationStatusMessage = "本地课程删除记录读取失败"
            preClassNotificationStatusMessage = "本地课程删除记录读取失败"
            return
        }
        // Freeze one combined plan before suspension. Every account, settings,
        // language, or schedule change invalidates this same scheduler revision.
        let dailyEnabled = dailyCourseNotificationsEnabled
        let preClassEnabled = preClassNotificationsEnabled
        let snapshot = schedule
        let credentialsAvailable = hasSavedPassword
        let minutes = dailyCourseNotificationMinutes
        let offsets = preClassNotificationOffsets
        let language = appLanguage
        courseNotificationTask = Task { [weak self] in
            guard let self, revision == dailyCourseNotificationRevision, !Task.isCancelled else { return }
            do {
                let outcome = try await DailyCourseNotificationCoordinator(
                    scheduler: dailyCourseNotificationScheduler,
                    authorizationTimeout: dailyCourseNotificationAuthorizationTimeout
                ).reconcile(
                    enabled: dailyEnabled,
                    requestPermissionIfNeeded: requestPermissionIfNeeded,
                    hasCredentials: credentialsAvailable,
                    schedule: snapshot,
                    dailyCourseNotificationMinutes: minutes,
                    preClassEnabled: preClassEnabled,
                    preClassOffsets: offsets,
                    language: language,
                    now: now(),
                    revision: revision,
                    onAuthorized: { [weak self] in
                        guard let self, revision == self.dailyCourseNotificationRevision else { return }
                        // Persist before the first request can be delivered.
                        // Foreground presentation reads these same preferences.
                        self.defaults.set(dailyEnabled, forKey: Self.dailyCourseNotificationsKey)
                        self.defaults.set(preClassEnabled, forKey: PreClassNotificationSettings.enabledKey)
                    }
                )
                guard revision == dailyCourseNotificationRevision else { return }
                switch outcome {
                case .disabled:
                    defaults.set(false, forKey: Self.dailyCourseNotificationsKey)
                case .permissionDenied:
                    dailyCourseNotificationsEnabled = false
                    preClassNotificationsEnabled = false
                    defaults.set(false, forKey: Self.dailyCourseNotificationsKey)
                    defaults.set(false, forKey: PreClassNotificationSettings.enabledKey)
                    dailyCourseNotificationStatusMessage = "通知权限未开启，未安排课程摘要"
                    preClassNotificationStatusMessage = "通知权限未开启，未安排课前提醒"
                case .permissionRequired:
                    defaults.set(dailyEnabled, forKey: Self.dailyCourseNotificationsKey)
                    defaults.set(preClassEnabled, forKey: PreClassNotificationSettings.enabledKey)
                    if dailyEnabled { dailyCourseNotificationStatusMessage = "尚未授予通知权限，请重新开启提醒以申请权限" }
                    if preClassEnabled { preClassNotificationStatusMessage = "尚未授予通知权限，请重新开启提醒以申请权限" }
                case .waitingForSchedule:
                    defaults.set(dailyEnabled, forKey: Self.dailyCourseNotificationsKey)
                    defaults.set(preClassEnabled, forKey: PreClassNotificationSettings.enabledKey)
                    if dailyEnabled { dailyCourseNotificationStatusMessage = "每日课程摘要已开启，获取课表后自动安排" }
                    if preClassEnabled { preClassNotificationStatusMessage = "课前提醒已开启，获取课表后自动安排" }
                case let .scheduled(count):
                    defaults.set(true, forKey: Self.dailyCourseNotificationsKey)
                    dailyCourseNotificationStatusMessage = count == 0
                        ? "每日课程摘要已开启，当前课表没有待通知课程"
                        : localizedFormat("已安排未来 %d 个有课日的课程摘要", count)
                case let .scheduledReminders(daily, preClass):
                    defaults.set(dailyEnabled, forKey: Self.dailyCourseNotificationsKey)
                    defaults.set(preClassEnabled, forKey: PreClassNotificationSettings.enabledKey)
                    if dailyEnabled {
                        dailyCourseNotificationStatusMessage = localizedFormat("已安排未来 %d 个有课日的课程摘要", daily)
                    }
                    preClassNotificationStatusMessage = preClass == 0
                        ? "课前提醒已开启，当前没有待提醒的课程或考试"
                        : localizedFormat("已安排 %d 条课前提醒，重新打开应用时自动补充", preClass)
                }
                courseNotificationCompletedRevision = revision
            } catch {
                guard revision == dailyCourseNotificationRevision else { return }
                if error is DailyCourseNotificationAuthorizationError {
                    // A timeout is not a denial. Keep the user's choices, but
                    // do not leave a queue active with unconfirmed permission.
                    dailyCourseNotificationScheduler.clearPending(revision: revision)
                }
                // A transient add failure must not erase another category
                // or turn the user's choice off. Refill on next foreground.
                defaults.set(dailyEnabled, forKey: Self.dailyCourseNotificationsKey)
                defaults.set(preClassEnabled, forKey: PreClassNotificationSettings.enabledKey)
                if dailyEnabled {
                    dailyCourseNotificationStatusMessage = localized("课程摘要安排失败：") + localized(error.localizedDescription)
                }
                if preClassEnabled {
                    preClassNotificationStatusMessage = "部分课前提醒暂未安排，重新打开应用时重试"
                }
            }
        }
    }

    private func cancelDailyCourseNotifications(includingDelivered: Bool = false) {
        courseNotificationTask?.cancel()
        dailyCourseNotificationRevision &+= 1
        if includingDelivered {
            dailyCourseNotificationScheduler.cancelPending(revision: dailyCourseNotificationRevision)
        } else {
            dailyCourseNotificationScheduler.clearPending(revision: dailyCourseNotificationRevision)
        }
    }

    private func cancelCourseNotificationCategory(_ category: CourseNotificationCategory, includingDelivered: Bool = false) {
        courseNotificationTask?.cancel()
        dailyCourseNotificationRevision &+= 1
        dailyCourseNotificationScheduler.cancelPending(category: category, revision: dailyCourseNotificationRevision,
                                                      includingDelivered: includingDelivered)
    }

    private static var todayString: String {
        StrictContractDateParser.string(from: .now)
    }

    private static let dailyCourseNotificationsKey = DailyCourseNotificationSettings.enabledKey
    private static let automaticTermDetectionKey = "automaticTermDetectionEnabled"
    private static let widgetShowsLocationKey = "widgetShowsLocation"
    private static let widgetShowsTeacherKey = "widgetShowsTeacher"
    private static let widgetCourseLimitKey = "widgetCourseLimit"
    private static let weatherEnabledKey = "weatherEnabled"
    static var qmplusEnabledKey: String { QMplusCredentialBackend.current.preferenceKey("qmplusEnabled") }
    private static let almanacEnabledKey = "almanacEnabled"
    private static let competitionDeadlinesEnabledKey = "competitionDeadlinesEnabled"
    private static let schoolContestNoticesEnabledKey = "schoolContestNoticesEnabled"
    private static let conferenceDeadlinesEnabledKey = "conferenceDeadlinesEnabled"
    private static let summerCampDeadlinesEnabledKey = "summerCampDeadlinesEnabled"
    private static let hackathonDeadlinesEnabledKey = "hackathonDeadlinesEnabled"
    private static let customDeadlinesEnabledKey = "customDeadlinesEnabled"
    private static let customDeadlinesURLKey = "customDeadlinesURL"
    private static let favoriteDeadlinesKey = "favoriteDeadlines.v1"
    private static let receivedSchedulesKey = "receivedSchedules.v1"
    static let maximumFavoriteDeadlines = 500

    static func loadQMplusEnabled(defaults: UserDefaults) -> Bool {
        let backend = QMplusCredentialBackend.current
        guard backend.isSupported else { return false }
        if let enabled = defaults.object(forKey: qmplusEnabledKey) as? Bool { return enabled }
        // Upgrade evidence is non-secret metadata; never load a saved password.
        let hadSession = defaults.string(forKey: backend.profileIdentifierKey)
            .flatMap(UUID.init(uuidString:)) != nil
        let hadAuthorization = (try? QMplusDefaultsAuthorizationJournal(defaults: defaults, backend: backend).load()) != nil
        let enabled = hadSession || hadAuthorization
        defaults.set(enabled, forKey: qmplusEnabledKey)
        return enabled
    }

    private static func loadFavoriteDeadlines(defaults: UserDefaults) -> [PublicDeadlineItem] {
        guard let data = defaults.data(forKey: favoriteDeadlinesKey),
              let decoded = try? JSONDecoder().decode([PublicDeadlineItem].self, from: data)
        else { return [] }
        var seen = Set<String>()
        return Array(decoded.filter { seen.insert($0.favoriteID).inserted }
            .prefix(maximumFavoriteDeadlines))
    }

    private func persistFavoriteDeadlines() {
        guard let data = try? JSONEncoder().encode(favoriteDeadlines) else { return }
        defaults.set(data, forKey: Self.favoriteDeadlinesKey)
    }
}

enum DailyRefreshLogic {
    static func nextRefresh(
        after date: Date,
        hour: Int = 7,
        minute: Int = 0,
        calendar: Calendar = .shanghai
    ) -> Date {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let candidate = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: day.year,
            month: day.month,
            day: day.day,
            hour: hour,
            minute: minute
        )) ?? date.addingTimeInterval(60)
        if candidate > date { return candidate }
        return calendar.date(byAdding: .day, value: 1, to: candidate)
            ?? date.addingTimeInterval(24 * 60 * 60)
    }
}
