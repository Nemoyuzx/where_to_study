import Foundation
import Combine
import Network
#if os(macOS)
import AppKit
#endif

enum CourseAutoSyncSettings {
    static let refreshOnAppLaunchKey = "courseAutoSync.refreshOnAppLaunch"
    static let backgroundAutoRefreshKey = "courseAutoSync.backgroundAutoRefreshEnabled"
    static let backgroundRefreshIntervalMinutesKey = "courseAutoSync.backgroundRefreshIntervalMinutes"
    static let accelerateNearDeadlineKey = "courseAutoSync.accelerateNearDeadline"
    static let newAssignmentNotificationsKey = "courseAutoSync.newAssignmentNotificationsEnabled"
    static let lastSuccessfulSyncAtKey = "courseAutoSync.lastSuccessfulSyncAt"
    static let teachingCloudLastSuccessfulSyncAtKey = "courseAutoSync.teachingCloudLastSuccessfulSyncAt"
    static let qmplusLastSuccessfulSyncAtKey = "courseAutoSync.qmplusLastSuccessfulSyncAt"
    static let teachingCloudAuthPausedKey = "courseAutoSync.teachingCloudAuthPaused"
    static let teachingCloudMFAPausedKey = "courseAutoSync.teachingCloudMFAPaused"

    static let allowedBackgroundIntervals = [15, 30, 60]
    static let defaultBackgroundIntervalMinutes = 30

    static func normalizedIntervalMinutes(_ minutes: Int) -> Int {
        allowedBackgroundIntervals.contains(minutes) ? minutes : defaultBackgroundIntervalMinutes
    }

    static func loadConfiguration(defaults: UserDefaults) -> CourseAutoSyncConfiguration {
        let refreshOnAppLaunch = (defaults.object(forKey: refreshOnAppLaunchKey) as? Bool) ?? true
        let backgroundAutoRefresh = (defaults.object(forKey: backgroundAutoRefreshKey) as? Bool) ?? true
        let rawInterval = (defaults.object(forKey: backgroundRefreshIntervalMinutesKey) as? NSNumber)?.intValue
            ?? defaultBackgroundIntervalMinutes
        let accelerateNearDeadline = (defaults.object(forKey: accelerateNearDeadlineKey) as? Bool) ?? true
        let newAssignmentNotifications = (defaults.object(forKey: newAssignmentNotificationsKey) as? Bool) ?? false
        return CourseAutoSyncConfiguration(
            refreshOnAppLaunch: refreshOnAppLaunch,
            backgroundAutoRefreshEnabled: backgroundAutoRefresh,
            backgroundRefreshIntervalMinutes: normalizedIntervalMinutes(rawInterval),
            accelerateNearDeadline: accelerateNearDeadline,
            newAssignmentNotificationsEnabled: newAssignmentNotifications
        )
    }

    static func saveConfiguration(_ configuration: CourseAutoSyncConfiguration, defaults: UserDefaults) {
        defaults.set(configuration.refreshOnAppLaunch, forKey: refreshOnAppLaunchKey)
        defaults.set(configuration.backgroundAutoRefreshEnabled, forKey: backgroundAutoRefreshKey)
        defaults.set(
            normalizedIntervalMinutes(configuration.backgroundRefreshIntervalMinutes),
            forKey: backgroundRefreshIntervalMinutesKey
        )
        defaults.set(configuration.accelerateNearDeadline, forKey: accelerateNearDeadlineKey)
        defaults.set(configuration.newAssignmentNotificationsEnabled, forKey: newAssignmentNotificationsKey)
    }

    static func loadLastSuccessfulSyncAt(defaults: UserDefaults) -> Date? {
        loadTimestamp(forKey: lastSuccessfulSyncAtKey, defaults: defaults)
    }

    static func saveLastSuccessfulSyncAt(_ date: Date?, defaults: UserDefaults) {
        saveTimestamp(date, forKey: lastSuccessfulSyncAtKey, defaults: defaults)
    }

    static func loadLastSuccessfulSyncAt(for source: CourseSyncSource, defaults: UserDefaults) -> Date? {
        loadTimestamp(forKey: sourceTimestampKey(for: source), defaults: defaults)
    }

    static func saveLastSuccessfulSyncAt(_ date: Date?, for source: CourseSyncSource, defaults: UserDefaults) {
        saveTimestamp(date, forKey: sourceTimestampKey(for: source), defaults: defaults)
        let latest = [
            loadLastSuccessfulSyncAt(for: .teachingCloud, defaults: defaults),
            loadLastSuccessfulSyncAt(for: .qmplus, defaults: defaults),
        ].compactMap { $0 }.max()
        saveLastSuccessfulSyncAt(latest, defaults: defaults)
    }

    static func isTeachingCloudAuthPaused(defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: teachingCloudAuthPausedKey)
    }

    static func setTeachingCloudAuthPaused(_ paused: Bool, defaults: UserDefaults) {
        if paused {
            defaults.set(true, forKey: teachingCloudAuthPausedKey)
        } else {
            defaults.removeObject(forKey: teachingCloudAuthPausedKey)
            defaults.removeObject(forKey: teachingCloudMFAPausedKey)
        }
    }

    static func setTeachingCloudAuthPause(requiresMFA: Bool, defaults: UserDefaults) {
        defaults.set(true, forKey: teachingCloudAuthPausedKey)
        if requiresMFA { defaults.set(true, forKey: teachingCloudMFAPausedKey) }
        else { defaults.removeObject(forKey: teachingCloudMFAPausedKey) }
    }

    private static func sourceTimestampKey(for source: CourseSyncSource) -> String {
        switch source {
        case .teachingCloud: teachingCloudLastSuccessfulSyncAtKey
        case .qmplus: qmplusLastSuccessfulSyncAtKey
        }
    }

    private static func loadTimestamp(forKey key: String, defaults: UserDefaults) -> Date? {
        guard let timestamp = defaults.object(forKey: key) as? Double,
              timestamp.isFinite, timestamp > 0
        else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    private static func saveTimestamp(_ date: Date?, forKey key: String, defaults: UserDefaults) {
        if let date {
            defaults.set(date.timeIntervalSince1970, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    static func clear(defaults: UserDefaults) {
        defaults.removeObject(forKey: refreshOnAppLaunchKey)
        defaults.removeObject(forKey: backgroundAutoRefreshKey)
        defaults.removeObject(forKey: backgroundRefreshIntervalMinutesKey)
        defaults.removeObject(forKey: accelerateNearDeadlineKey)
        defaults.removeObject(forKey: newAssignmentNotificationsKey)
        defaults.removeObject(forKey: lastSuccessfulSyncAtKey)
        defaults.removeObject(forKey: teachingCloudLastSuccessfulSyncAtKey)
        defaults.removeObject(forKey: qmplusLastSuccessfulSyncAtKey)
        defaults.removeObject(forKey: teachingCloudAuthPausedKey)
        defaults.removeObject(forKey: teachingCloudMFAPausedKey)
    }
}

struct CourseAutoSyncConfiguration: Equatable, Sendable {
    var refreshOnAppLaunch: Bool = true
    var backgroundAutoRefreshEnabled: Bool = true
    var backgroundRefreshIntervalMinutes: Int = CourseAutoSyncSettings.defaultBackgroundIntervalMinutes
    var accelerateNearDeadline: Bool = true
    var newAssignmentNotificationsEnabled: Bool = false
}

enum CourseSyncTrigger: String, Equatable, Sendable {
    case appLaunch
    case foregroundReturn
    case coursePageEntry
    case foregroundTimer
    case backgroundTimer
    case networkReconnected
    case systemWake
    case manual
    case iosBackgroundAppRefresh

    var isBackgroundExecution: Bool {
        switch self {
        case .backgroundTimer, .iosBackgroundAppRefresh:
            true
        case .appLaunch, .foregroundReturn, .coursePageEntry, .foregroundTimer,
             .networkReconnected, .systemWake, .manual:
            false
        }
    }

    /// Triggers caused by the user entering the app or the course page. They are
    /// governed by the "refresh when entering the app" setting.
    var isEntryTrigger: Bool {
        switch self {
        case .appLaunch, .foregroundReturn, .coursePageEntry:
            true
        case .foregroundTimer, .backgroundTimer, .networkReconnected, .systemWake,
             .manual, .iosBackgroundAppRefresh:
            false
        }
    }

    var bypassesEntryCooldown: Bool {
        !isEntryTrigger
    }
}

enum CourseSyncSource: String, Equatable, Hashable, Sendable {
    case teachingCloud
    case qmplus
}

enum CourseSyncSourceOutcome: Equatable, Sendable {
    case synced(fetchedAt: Date)
    case cacheHit(fetchedAt: Date)
    case skipped
    case networkError(String)
    case authExpired(String)
    case requiresMFA(String)
}

enum CourseSyncSourceState: Equatable, Sendable {
    case ready
    case pausedAuthExpired(since: Date, message: String)
    case pausedMFARequired(since: Date, message: String)
    case backingOff(retryAfter: Date, failures: Int, message: String)

    var isPausedForAuthentication: Bool {
        switch self {
        case .pausedAuthExpired, .pausedMFARequired: true
        case .ready, .backingOff: false
        }
    }

    var requiresMFA: Bool {
        if case .pausedMFARequired = self { return true }
        return false
    }

    var message: String? {
        switch self {
        case .ready: nil
        case let .pausedAuthExpired(_, message),
             let .pausedMFARequired(_, message),
             let .backingOff(_, _, message):
            message
        }
    }
}

enum CourseSyncPolicy {
    static let foregroundInterval: TimeInterval = 15 * 60
    static let nearDeadlineInterval: TimeInterval = 10 * 60
    static let nearDeadlineWindow: TimeInterval = 24 * 60 * 60
    /// Brief deduplication window for same-transition SwiftUI lifecycle bursts
    /// (e.g. scene activation + course view appearance) while keeping intentional
    /// re-entries immediate.
    static let entryCooldown: TimeInterval = 2
    static let initialRetryDelay: TimeInterval = 120

    static func hasUpcomingDeadlineWithin24Hours(_ deadlines: [Date], now: Date) -> Bool {
        deadlines.contains { deadline in
            let remaining = deadline.timeIntervalSince(now)
            return remaining > 0 && remaining <= nearDeadlineWindow
        }
    }

    static func effectiveInterval(
        configuration: CourseAutoSyncConfiguration,
        isForeground: Bool,
        hasNearDeadline: Bool
    ) -> TimeInterval? {
        let baseInterval: TimeInterval
        if isForeground {
            baseInterval = foregroundInterval
        } else {
            guard configuration.backgroundAutoRefreshEnabled else { return nil }
            let minutes = CourseAutoSyncSettings.normalizedIntervalMinutes(configuration.backgroundRefreshIntervalMinutes)
            baseInterval = TimeInterval(minutes * 60)
        }
        if configuration.accelerateNearDeadline && hasNearDeadline {
            return min(baseInterval, nearDeadlineInterval)
        }
        return baseInterval
    }

    static func retryDelay(consecutiveFailures: Int, baseInterval: TimeInterval) -> TimeInterval {
        let exponent = max(0, min(consecutiveFailures - 1, 4))
        let delay = initialRetryDelay * pow(2.0, Double(exponent))
        return min(baseInterval, delay)
    }

    static func shouldRunSource(
        state: CourseSyncSourceState,
        trigger: CourseSyncTrigger,
        isAppForeground: Bool,
        now: Date
    ) -> Bool {
        if trigger == .manual { return true }
        let background = trigger.isBackgroundExecution || !isAppForeground
        switch state {
        case .ready:
            return true
        case .pausedAuthExpired:
            // Never loop background login attempts after session expiry, but allow
            // controlled foreground recovery when the user returns to the app.
            if background { return false }
            return trigger.isEntryTrigger
        case .pausedMFARequired:
            // Preserve ongoing MFA verification; resume only on explicit manual
            // retry or markAuthenticated().
            return false
        case let .backingOff(retryAfter, _, _):
            if background {
                return now >= retryAfter
            }
            return true
        }
    }

    static func classifyTeachingCloudError(_ error: Error) -> CourseSyncSourceOutcome {
        if let storeError = error as? CredentialStoreError {
            return .authExpired(storeError.localizedDescription)
        }
        if let authError = error as? AuthenticationSessionError {
            return .authExpired(authError.localizedDescription)
        }
        if error is CredentialSettingsError {
            return .authExpired(error.localizedDescription)
        }
        if let serviceError = error as? CalendarDeadlineError {
            let message = serviceError.localizedDescription
            switch serviceError {
            case .authenticationRejected:
                return .authExpired(message)
            case .verificationRequired:
                return .requiresMFA(message)
            case .httpStatus(_, 401), .httpStatus(_, 403):
                return .authExpired(message)
            case .service, .httpStatus:
                return .networkError(message)
            }
        }
        let message = (error as? URLError)?.localizedDescription ?? error.localizedDescription
        return .networkError(message)
    }

    static func collectDeadlineDates(
        cloudItems: [AssignmentDeadlineItem],
        qmplusSnapshot: QMplusSnapshot?,
        calendar: Calendar = .shanghai
    ) -> [Date] {
        var dates: [Date] = []
        for item in cloudItems {
            if let parsed = item.deadlineDate {
                dates.append(parsed)
            }
        }
        if let snapshot = qmplusSnapshot {
            let selection = QMplusCourseSelection(snapshot: snapshot, showsOtherTerms: false)
            for activity in selection.activities {
                if let raw = activity.dueAt ?? activity.closesAt ?? activity.cutoffAt,
                   let parsed = QMplusSnapshotPolicy.utcDate(raw)
                {
                    dates.append(parsed)
                }
            }
        }
        return dates
    }

    static func formattedTimestamp(
        _ date: Date,
        now: Date = .now,
        language: AppLanguage = .simplifiedChinese,
        calendar: Calendar = .shanghai
    ) -> String {
        let timeFormatter = DateFormatter()
        timeFormatter.calendar = calendar
        timeFormatter.timeZone = calendar.timeZone
        timeFormatter.dateFormat = "HH:mm"
        let time = timeFormatter.string(from: date)

        if calendar.isDate(date, inSameDayAs: now) {
            return "\(AppLocalization.string("今天", language: language)) \(time)"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow)
        {
            return "\(AppLocalization.string("明天", language: language)) \(time)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "\(AppLocalization.string("昨天", language: language)) \(time)"
        }
        let fullFormatter = DateFormatter()
        fullFormatter.calendar = calendar
        fullFormatter.timeZone = calendar.timeZone
        fullFormatter.locale = language.locale
        fullFormatter.dateFormat = language == .simplifiedChinese || language == .traditionalChinese
            ? "M月d日 HH:mm" : "MMM d HH:mm"
        return fullFormatter.string(from: date)
    }
}

enum CourseSyncBackgroundTask {
    static let identifier = "com.nemoyu.wheretostudy.course-sync"
}

@MainActor
final class CourseSyncScheduler: ObservableObject {
    @Published private(set) var configuration: CourseAutoSyncConfiguration
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSuccessfulSyncAt: Date?
    @Published private(set) var teachingCloudLastSuccessfulSyncAt: Date?
    @Published private(set) var qmplusLastSuccessfulSyncAt: Date?
    @Published private(set) var teachingCloudLastOutcome: CourseSyncSourceOutcome?
    @Published private(set) var qmplusLastOutcome: CourseSyncSourceOutcome?
    @Published private(set) var teachingCloudSyncRevision: UInt64 = 0
    @Published private(set) var nextScheduledSyncAt: Date?
    @Published private(set) var hasNearDeadlineAcceleration = false
    @Published private(set) var teachingCloudState: CourseSyncSourceState = .ready
    @Published private(set) var qmplusState: CourseSyncSourceState = .ready
    @Published private(set) var notificationAuthorizationState: CourseSyncNotificationAuthorizationState = .notDetermined
    @Published private(set) var notificationStatusMessage = ""
    @Published private(set) var isSystemSleeping = false
    @Published private(set) var isAppForeground = true

    private let defaults: UserDefaults
    private let nowProvider: @Sendable () -> Date
    private let notificationAuthorizer: any CourseSyncNotificationAuthorizing
    private var syncTeachingCloudHandler: (@MainActor (CourseSyncTrigger) async -> CourseSyncSourceOutcome)?
    private var syncQMplusHandler: (@MainActor (CourseSyncTrigger) async -> CourseSyncSourceOutcome)?
    private var collectDeadlinesHandler: (@MainActor () async -> [Date])?
    private var onMFARequiredHandler: (@MainActor (CourseSyncSource, String) -> Void)?
    private var onScheduleIOSBackgroundRefreshHandler: (@MainActor (Date?) -> Void)?

    private var manualTeachingCloudGeneration: UInt64?
    private var activeSyncTask: Task<Bool, Never>?
    private var activeSyncID: UUID?
    private var activeSyncWasBackground = false
    private var activeSyncRanQMplusPassively = false
    private var pendingForegroundTriggers: [(waiterID: UUID?, trigger: CourseSyncTrigger)] = []
    private var activeSyncWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var cancelledSyncWaiters: Set<UUID> = []
    private var generation: UInt64 = 0
    private var sourceGenerations: [CourseSyncSource: UInt64] = [
        .teachingCloud: 0,
        .qmplus: 0,
    ]
    private var scheduledTimer: Timer?
    private var lastEntryTriggerFinishedAt: Date?
    private var didNotifyMFAForEpisode: Set<CourseSyncSource> = []
    private var cachedDeadlines: [Date] = []

    private var pathMonitor: NWPathMonitor?
    private var lastNetworkSatisfied: Bool?
    #if os(macOS)
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var appActiveObserver: NSObjectProtocol?
    private var appResignObserver: NSObjectProtocol?
    #endif

    init(
        defaults: UserDefaults = .standard,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        notificationAuthorizer: any CourseSyncNotificationAuthorizing = SystemCourseSyncNotificationAuthorizer()
    ) {
        self.defaults = defaults
        self.nowProvider = nowProvider
        self.notificationAuthorizer = notificationAuthorizer
        self.configuration = CourseAutoSyncSettings.loadConfiguration(defaults: defaults)
        self.teachingCloudLastSuccessfulSyncAt = CourseAutoSyncSettings.loadLastSuccessfulSyncAt(
            for: .teachingCloud,
            defaults: defaults
        )
        self.qmplusLastSuccessfulSyncAt = CourseAutoSyncSettings.loadLastSuccessfulSyncAt(
            for: .qmplus,
            defaults: defaults
        )
        self.lastSuccessfulSyncAt = [teachingCloudLastSuccessfulSyncAt, qmplusLastSuccessfulSyncAt]
            .compactMap { $0 }
            .max() ?? CourseAutoSyncSettings.loadLastSuccessfulSyncAt(defaults: defaults)
        if defaults.bool(forKey: CourseAutoSyncSettings.teachingCloudMFAPausedKey) {
            self.teachingCloudState = .pausedMFARequired(
                since: nowProvider(),
                message: "教学云需要完成验证，请在官方页面完成后手动刷新。"
            )
            self.didNotifyMFAForEpisode.insert(.teachingCloud)
        } else if CourseAutoSyncSettings.isTeachingCloudAuthPaused(defaults: defaults) {
            self.teachingCloudState = .pausedAuthExpired(
                since: nowProvider(),
                message: "教学云登录状态已失效，后台同步已暂停。"
            )
        }
    }

    func configureHandlers(
        syncTeachingCloud: @escaping @MainActor (CourseSyncTrigger) async -> CourseSyncSourceOutcome,
        syncQMplus: @escaping @MainActor (CourseSyncTrigger) async -> CourseSyncSourceOutcome,
        collectDeadlines: @escaping @MainActor () async -> [Date],
        onMFARequired: @escaping @MainActor (CourseSyncSource, String) -> Void,
        onScheduleIOSBackgroundRefresh: @escaping @MainActor (Date?) -> Void = { _ in }
    ) {
        syncTeachingCloudHandler = syncTeachingCloud
        syncQMplusHandler = syncQMplus
        collectDeadlinesHandler = collectDeadlines
        onMFARequiredHandler = onMFARequired
        onScheduleIOSBackgroundRefreshHandler = onScheduleIOSBackgroundRefresh
        rescheduleTimer()
    }

    func startPlatformObservers() {
        startNetworkMonitor()
        #if os(macOS)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        if sleepObserver == nil {
            sleepObserver = workspaceCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.handleSystemWillSleep() }
            }
        }
        if wakeObserver == nil {
            wakeObserver = workspaceCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.handleSystemDidWake() }
            }
        }
        let appCenter = NotificationCenter.default
        if appActiveObserver == nil {
            appActiveObserver = appCenter.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.handleForegroundStateChanged(isForeground: true) }
            }
        }
        if appResignObserver == nil {
            appResignObserver = appCenter.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.handleForegroundStateChanged(isForeground: false) }
            }
        }
        isAppForeground = NSApp?.isActive ?? true
        #endif
        rescheduleTimer()
    }

    func stopPlatformObservers() {
        scheduledTimer?.invalidate()
        scheduledTimer = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        #if os(macOS)
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        if let sleepObserver { workspaceCenter.removeObserver(sleepObserver); self.sleepObserver = nil }
        if let wakeObserver { workspaceCenter.removeObserver(wakeObserver); self.wakeObserver = nil }
        let appCenter = NotificationCenter.default
        if let appActiveObserver { appCenter.removeObserver(appActiveObserver); self.appActiveObserver = nil }
        if let appResignObserver { appCenter.removeObserver(appResignObserver); self.appResignObserver = nil }
        #endif
    }

    func updateConfiguration(_ mutate: (inout CourseAutoSyncConfiguration) -> Void) {
        var next = configuration
        mutate(&next)
        next.backgroundRefreshIntervalMinutes = CourseAutoSyncSettings.normalizedIntervalMinutes(
            next.backgroundRefreshIntervalMinutes
        )
        guard next != configuration else { return }
        configuration = next
        CourseAutoSyncSettings.saveConfiguration(next, defaults: defaults)
        rescheduleTimer()
    }

    func resetAllState() {
        generation &+= 1
        bumpSourceGeneration(for: .teachingCloud)
        bumpSourceGeneration(for: .qmplus)
        let pendingWaiters = Array(activeSyncWaiters.values)
        activeSyncTask?.cancel()
        activeSyncTask = nil
        activeSyncID = nil
        activeSyncWasBackground = false
        activeSyncRanQMplusPassively = false
        pendingForegroundTriggers.removeAll()
        activeSyncWaiters.removeAll()
        cancelledSyncWaiters.removeAll()
        isSyncing = false
        for continuation in pendingWaiters {
            continuation.resume(returning: false)
        }
        scheduledTimer?.invalidate()
        scheduledTimer = nil
        CourseAutoSyncSettings.clear(defaults: defaults)
        configuration = CourseAutoSyncSettings.loadConfiguration(defaults: defaults)
        lastSuccessfulSyncAt = nil
        teachingCloudLastSuccessfulSyncAt = nil
        qmplusLastSuccessfulSyncAt = nil
        teachingCloudLastOutcome = nil
        qmplusLastOutcome = nil
        nextScheduledSyncAt = nil
        hasNearDeadlineAcceleration = false
        teachingCloudState = .ready
        qmplusState = .ready
        notificationStatusMessage = ""
        didNotifyMFAForEpisode.removeAll()
        cachedDeadlines = []
        lastEntryTriggerFinishedAt = nil
    }

    func refreshNotificationAuthorization() async {
        let state = await notificationAuthorizer.authorizationState()
        notificationAuthorizationState = state
        switch state {
        case .authorized:
            if configuration.newAssignmentNotificationsEnabled {
                notificationStatusMessage = ""
            }
        case .denied:
            if configuration.newAssignmentNotificationsEnabled {
                updateConfiguration { $0.newAssignmentNotificationsEnabled = false }
            }
            notificationStatusMessage = "系统通知权限已拒绝，未开启新作业系统通知。请在系统设置中允许通知后重试。"
        case .notDetermined:
            if configuration.newAssignmentNotificationsEnabled {
                notificationStatusMessage = "尚未授予系统通知权限，请点击申请或重新开启开关以授权。"
            } else {
                notificationStatusMessage = ""
            }
        }
    }

    func setNewAssignmentNotificationsEnabled(_ enabled: Bool) async {
        if !enabled {
            updateConfiguration { $0.newAssignmentNotificationsEnabled = false }
            notificationStatusMessage = "新作业系统通知已关闭，应用内新作业提醒不受影响。"
            return
        }
        let state = await notificationAuthorizer.requestAuthorization()
        notificationAuthorizationState = state
        switch state {
        case .authorized:
            updateConfiguration { $0.newAssignmentNotificationsEnabled = true }
            notificationStatusMessage = "新作业系统通知已开启。"
        case .denied:
            updateConfiguration { $0.newAssignmentNotificationsEnabled = false }
            notificationStatusMessage = "系统通知权限已拒绝，未开启新作业系统通知。请在系统设置中允许通知后重试。"
        case .notDetermined:
            updateConfiguration { $0.newAssignmentNotificationsEnabled = false }
            notificationStatusMessage = "尚未授予系统通知权限，请重新开启开关以申请权限。"
        }
    }

    func markAuthenticated(_ source: CourseSyncSource) {
        bumpSourceGeneration(for: source)
        switch source {
        case .teachingCloud:
            teachingCloudState = .ready
            teachingCloudLastOutcome = nil
            teachingCloudLastSuccessfulSyncAt = nil
            CourseAutoSyncSettings.setTeachingCloudAuthPaused(false, defaults: defaults)
        case .qmplus:
            qmplusState = .ready
            qmplusLastOutcome = nil
            qmplusLastSuccessfulSyncAt = nil
        }
        lastSuccessfulSyncAt = [teachingCloudLastSuccessfulSyncAt, qmplusLastSuccessfulSyncAt]
            .compactMap { $0 }
            .max()
        CourseAutoSyncSettings.saveLastSuccessfulSyncAt(nil, for: source, defaults: defaults)
        didNotifyMFAForEpisode.remove(source)
        cachedDeadlines.removeAll()
        rescheduleTimer()
    }

    // Assignment buttons refresh only their own source. Keep their result in
    // the same pause/backoff state machine as automatic and settings syncs.
    func runManualTeachingCloudSync(_ refresh: @MainActor () async -> CourseSyncSourceOutcome) async {
        guard !Task.isCancelled, !isSystemSleeping,
              manualTeachingCloudGeneration != sourceGeneration(for: .teachingCloud) else { return }
        bumpSourceGeneration(for: .teachingCloud)
        let owner = sourceGeneration(for: .teachingCloud)
        manualTeachingCloudGeneration = owner
        defer {
            if manualTeachingCloudGeneration == owner {
                manualTeachingCloudGeneration = nil
                rescheduleTimer()
            }
        }
        let result = await refresh()
        guard !Task.isCancelled, owner == sourceGeneration(for: .teachingCloud) else { return }
        guard applyOutcome(result, for: .teachingCloud, now: nowProvider()),
              let collectDeadlinesHandler else { return }
        let owners = sourceGenerations
        let deadlines = await collectDeadlinesHandler()
        guard !Task.isCancelled, owners == sourceGenerations else { return }
        cachedDeadlines = deadlines
    }

    func recordExternalSyncSuccess(for source: CourseSyncSource, fetchedAt: Date? = nil) {
        let runGeneration = generation
        let expectedSourceGenerations = sourceGenerations
        let timestamp = fetchedAt ?? nowProvider()
        switch source {
        case .teachingCloud:
            teachingCloudState = .ready
            teachingCloudLastOutcome = .synced(fetchedAt: timestamp)
            CourseAutoSyncSettings.setTeachingCloudAuthPaused(false, defaults: defaults)
        case .qmplus:
            qmplusState = .ready
            qmplusLastOutcome = .synced(fetchedAt: timestamp)
        }
        didNotifyMFAForEpisode.remove(source)
        recordSuccessfulSyncTimestamp(timestamp, for: source)
        Task { @MainActor [weak self] in
            guard let self, self.generation == runGeneration,
                  self.sourceGenerations == expectedSourceGenerations else { return }
            if let collectDeadlinesHandler = self.collectDeadlinesHandler {
                let deadlines = await collectDeadlinesHandler()
                guard self.generation == runGeneration,
                      self.sourceGenerations == expectedSourceGenerations else { return }
                self.cachedDeadlines = deadlines
            }
            self.rescheduleTimer()
        }
    }

    func handleForegroundStateChanged(isForeground: Bool) {
        let wasForeground = isAppForeground
        isAppForeground = isForeground
        if isForeground && !wasForeground {
            Task { @MainActor [weak self] in
                await self?.triggerSync(.foregroundReturn)
            }
        } else if !isForeground && wasForeground {
            pendingForegroundTriggers.removeAll { $0.trigger != .manual }
            rescheduleTimer()
            #if os(iOS)
            onScheduleIOSBackgroundRefreshHandler?(nextScheduledSyncAt)
            #endif
        } else {
            rescheduleTimer()
        }
    }

    func handleSystemWillSleep() {
        isSystemSleeping = true
        scheduledTimer?.invalidate()
        scheduledTimer = nil
        nextScheduledSyncAt = nil
        activeSyncTask?.cancel()
    }

    func handleSystemDidWake() {
        isSystemSleeping = false
        Task { @MainActor [weak self] in
            await self?.triggerSync(.systemWake)
        }
    }

    func handleNetworkStatusChanged(isSatisfied: Bool) {
        let previous = lastNetworkSatisfied
        lastNetworkSatisfied = isSatisfied
        if previous == false && isSatisfied {
            Task { @MainActor [weak self] in
                await self?.triggerSync(.networkReconnected)
            }
        }
    }

    private func allowsExecution(_ trigger: CourseSyncTrigger) -> Bool {
        if isSystemSleeping { return false }
        if trigger.isEntryTrigger && (!configuration.refreshOnAppLaunch || !isAppForeground) {
            return false
        }
        return trigger == .manual || configuration.backgroundAutoRefreshEnabled
            || (isAppForeground && !trigger.isBackgroundExecution)
    }

    @discardableResult
    func triggerSync(_ trigger: CourseSyncTrigger) async -> Bool {
        guard !Task.isCancelled, allowsExecution(trigger) else {
            rescheduleTimer()
            return false
        }
        // Single-flight: only one sync task may run at a time.
        if activeSyncTask != nil, let flightID = activeSyncID {
            let qualifiesForForegroundFollowUp = trigger == .manual
                || (isAppForeground
                    && !trigger.isBackgroundExecution
                    && (activeSyncWasBackground || activeSyncRanQMplusPassively))
            return await awaitFlight(flightID: flightID, followUp: qualifiesForForegroundFollowUp ? trigger : nil)
        }
        let now = nowProvider()
        let needsForegroundAuthRecovery = trigger.isEntryTrigger
            && isAppForeground
            && (isAuthExpired(teachingCloudState) || isAuthExpired(qmplusState))
        if !trigger.bypassesEntryCooldown,
           !needsForegroundAuthRecovery,
           let lastFinished = lastEntryTriggerFinishedAt,
           now.timeIntervalSince(lastFinished) < CourseSyncPolicy.entryCooldown
        {
            rescheduleTimer()
            return false
        }

        let runGeneration = generation
        let flightID = UUID()
        activeSyncID = flightID
        activeSyncWasBackground = trigger.isBackgroundExecution || !isAppForeground
        activeSyncRanQMplusPassively = false
        activeSyncWaiters.removeAll()
        cancelledSyncWaiters.removeAll()
        isSyncing = true
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            let succeeded = await self.executeSync(trigger: trigger, runGeneration: runGeneration)
            self.finishFlight(flightID: flightID, runGeneration: runGeneration, succeeded: succeeded)
            return succeeded
        }
        activeSyncTask = task

        return await awaitFlight(flightID: flightID)
    }

    private func finishFlight(flightID: UUID, runGeneration: UInt64, succeeded: Bool) {
        guard generation == runGeneration, activeSyncID == flightID else { return }
        let waiters = Array(activeSyncWaiters.values)
        let followUp = pendingForegroundTriggers.first(where: { $0.trigger == .manual })?.trigger
            ?? pendingForegroundTriggers.last(where: { $0.waiterID != nil })?.trigger
            ?? pendingForegroundTriggers.last?.trigger
        activeSyncTask = nil
        activeSyncID = nil
        activeSyncWasBackground = false
        activeSyncRanQMplusPassively = false
        pendingForegroundTriggers.removeAll()
        activeSyncWaiters.removeAll()
        cancelledSyncWaiters.removeAll()
        isSyncing = false

        if let followUp, followUp == .manual || isAppForeground {
            // The foreground refresh must survive the background waiter's expiration.
            Task { @MainActor [weak self] in
                guard let self, self.generation == runGeneration else { return }
                guard followUp == .manual || self.isAppForeground else {
                    self.rescheduleTimer()
                    return
                }
                await self.triggerSync(followUp)
            }
        } else {
            rescheduleTimer()
        }
        for continuation in waiters {
            continuation.resume(returning: succeeded)
        }
    }

    private func cancelAbandonedFlightIfIdle(flightID: UUID) {
        guard activeSyncID == flightID, activeSyncWaiters.isEmpty else { return }
        let task = activeSyncTask
        activeSyncTask = nil
        activeSyncID = nil
        activeSyncWasBackground = false
        activeSyncRanQMplusPassively = false
        pendingForegroundTriggers.removeAll()
        cancelledSyncWaiters.removeAll()
        isSyncing = false
        task?.cancel()
        rescheduleTimer()
    }

    private func awaitFlight(flightID: UUID, followUp: CourseSyncTrigger? = nil) async -> Bool {
        if Task.isCancelled {
            cancelAbandonedFlightIfIdle(flightID: flightID)
            return false
        }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard self.activeSyncID == flightID else {
                    continuation.resume(returning: false)
                    return
                }
                if self.cancelledSyncWaiters.remove(waiterID) != nil || Task.isCancelled {
                    self.cancelAbandonedFlightIfIdle(flightID: flightID)
                    continuation.resume(returning: false)
                    return
                }
                self.activeSyncWaiters[waiterID] = continuation
                if let followUp {
                    self.pendingForegroundTriggers.append((waiterID, followUp))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.activeSyncID == flightID else { return }
                self.pendingForegroundTriggers.removeAll { $0.waiterID == waiterID }
                if let continuation = self.activeSyncWaiters.removeValue(forKey: waiterID) {
                    // Cancel the underlying flight only when no other caller (e.g. a
                    // shared foreground surface) is still awaiting it.
                    self.cancelAbandonedFlightIfIdle(flightID: flightID)
                    continuation.resume(returning: false)
                } else {
                    self.cancelledSyncWaiters.insert(waiterID)
                    self.cancelAbandonedFlightIfIdle(flightID: flightID)
                }
            }
        }
    }

    func updateCachedDeadlines(_ deadlines: [Date]) {
        cachedDeadlines = deadlines
        let now = nowProvider()
        hasNearDeadlineAcceleration = configuration.accelerateNearDeadline
            && CourseSyncPolicy.hasUpcomingDeadlineWithin24Hours(deadlines, now: now)
        rescheduleTimer()
    }

    private func executeSync(trigger: CourseSyncTrigger, runGeneration: UInt64) async -> Bool {
        guard !Task.isCancelled, allowsExecution(trigger), generation == runGeneration else { return false }
        let now = nowProvider()
        var anySynced = false

        if manualTeachingCloudGeneration != sourceGeneration(for: .teachingCloud),
           let syncTeachingCloudHandler,
           CourseSyncPolicy.shouldRunSource(
               state: teachingCloudState,
               trigger: trigger,
               isAppForeground: isAppForeground,
               now: now
           )
        {
            let cloudGeneration = sourceGeneration(for: .teachingCloud)
            let outcome = await syncTeachingCloudHandler(trigger)
            guard !Task.isCancelled, generation == runGeneration else { return false }
            if sourceGeneration(for: .teachingCloud) == cloudGeneration,
               applyOutcome(outcome, for: .teachingCloud, now: nowProvider())
            {
                anySynced = true
            }
        }

        guard !Task.isCancelled, generation == runGeneration else { return false }

        // On iOS, QMplus only runs for foreground triggers while the app is active;
        // background tasks (and any background network reconnection) refresh Teaching Cloud only.
        #if os(iOS)
        let allowQMplusForPlatform = isAppForeground && !trigger.isBackgroundExecution
        #else
        let allowQMplusForPlatform = trigger != .iosBackgroundAppRefresh
            && (isAppForeground || configuration.backgroundAutoRefreshEnabled || trigger == .manual)
        #endif
        if allowQMplusForPlatform, allowsExecution(trigger),
           let syncQMplusHandler,
           CourseSyncPolicy.shouldRunSource(
               state: qmplusState,
               trigger: trigger,
               isAppForeground: isAppForeground,
               now: nowProvider()
           )
        {
            let qmplusGeneration = sourceGeneration(for: .qmplus)
            let qmplusRanPassively = trigger.isBackgroundExecution || !isAppForeground
            if qmplusRanPassively {
                activeSyncRanQMplusPassively = true
            }
            let outcome = await syncQMplusHandler(trigger)
            guard !Task.isCancelled, generation == runGeneration else { return false }
            if sourceGeneration(for: .qmplus) == qmplusGeneration {
                if applyOutcome(outcome, for: .qmplus, now: nowProvider()) {
                    anySynced = true
                }
                // If QMplus ran passively while the app returned to foreground mid-flight
                // and ended in authExpired (not MFA), schedule one foreground catch-up.
                if qmplusRanPassively, isAppForeground, isAuthExpired(qmplusState) {
                    pendingForegroundTriggers.append((nil, .foregroundReturn))
                }
            }
        }

        guard !Task.isCancelled, generation == runGeneration else { return false }

        if let collectDeadlinesHandler {
            let deadlineSourceGenerations = sourceGenerations
            let deadlines = await collectDeadlinesHandler()
            guard !Task.isCancelled, generation == runGeneration else { return false }
            if sourceGenerations == deadlineSourceGenerations {
                cachedDeadlines = deadlines
            }
        }
        let finishedAt = nowProvider()
        if trigger.isEntryTrigger {
            lastEntryTriggerFinishedAt = finishedAt
        }
        hasNearDeadlineAcceleration = configuration.accelerateNearDeadline
            && CourseSyncPolicy.hasUpcomingDeadlineWithin24Hours(cachedDeadlines, now: finishedAt)

        return anySynced
    }

    @discardableResult
    private func applyOutcome(
        _ outcome: CourseSyncSourceOutcome,
        for source: CourseSyncSource,
        now: Date
    ) -> Bool {
        switch source {
        case .teachingCloud:
            if outcome != .skipped {
                teachingCloudLastOutcome = outcome
            }
        case .qmplus:
            if outcome != .skipped {
                qmplusLastOutcome = outcome
            }
        }

        var didSync = false
        switch outcome {
        case let .synced(fetchedAt):
            setState(.ready, for: source)
            didNotifyMFAForEpisode.remove(source)
            if source == .teachingCloud {
                CourseAutoSyncSettings.setTeachingCloudAuthPaused(false, defaults: defaults)
            }
            recordSuccessfulSyncTimestamp(fetchedAt, for: source)
            didSync = true
        case .cacheHit, .skipped:
            didSync = false
        case let .authExpired(message):
            guard !state(for: source).requiresMFA else { break }
            setState(.pausedAuthExpired(since: now, message: message), for: source)
            if source == .teachingCloud {
                CourseAutoSyncSettings.setTeachingCloudAuthPause(requiresMFA: false, defaults: defaults)
            }
            didSync = false
        case let .requiresMFA(message):
            setState(.pausedMFARequired(since: now, message: message), for: source)
            if source == .teachingCloud {
                CourseAutoSyncSettings.setTeachingCloudAuthPause(requiresMFA: true, defaults: defaults)
            }
            if didNotifyMFAForEpisode.insert(source).inserted {
                onMFARequiredHandler?(source, message)
            }
            didSync = false
        case let .networkError(message):
            guard !state(for: source).requiresMFA else { break }
            let previousFailures: Int
            if case let .backingOff(_, failures, _) = state(for: source) {
                previousFailures = failures
            } else {
                previousFailures = 0
            }
            let nextFailures = previousFailures + 1
            let baseInterval = CourseSyncPolicy.effectiveInterval(
                configuration: configuration,
                isForeground: isAppForeground,
                hasNearDeadline: hasNearDeadlineAcceleration
            ) ?? CourseSyncPolicy.foregroundInterval
            let delay = CourseSyncPolicy.retryDelay(consecutiveFailures: nextFailures, baseInterval: baseInterval)
            setState(
                .backingOff(retryAfter: now.addingTimeInterval(delay), failures: nextFailures, message: message),
                for: source
            )
            didSync = false
        }

        // RootView reads teachingCloudState synchronously when this revision changes.
        // Publish only after the state (and auth-pause flag) already match this outcome,
        // so a recovered sync is not still observed as the previous failure.
        if source == .teachingCloud, outcome != .skipped {
            teachingCloudSyncRevision &+= 1
        }
        return didSync
    }

    private func recordSuccessfulSyncTimestamp(_ date: Date, for source: CourseSyncSource) {
        switch source {
        case .teachingCloud:
            teachingCloudLastSuccessfulSyncAt = date
        case .qmplus:
            qmplusLastSuccessfulSyncAt = date
        }
        lastSuccessfulSyncAt = [teachingCloudLastSuccessfulSyncAt, qmplusLastSuccessfulSyncAt]
            .compactMap { $0 }
            .max()
        CourseAutoSyncSettings.saveLastSuccessfulSyncAt(date, for: source, defaults: defaults)
    }

    private func sourceGeneration(for source: CourseSyncSource) -> UInt64 {
        sourceGenerations[source, default: 0]
    }

    private func bumpSourceGeneration(for source: CourseSyncSource) {
        sourceGenerations[source, default: 0] &+= 1
    }

    private func isAuthExpired(_ state: CourseSyncSourceState) -> Bool {
        if case .pausedAuthExpired = state { return true }
        return false
    }

    private func state(for source: CourseSyncSource) -> CourseSyncSourceState {
        switch source {
        case .teachingCloud: teachingCloudState
        case .qmplus: qmplusState
        }
    }

    private func setState(_ newState: CourseSyncSourceState, for source: CourseSyncSource) {
        switch source {
        case .teachingCloud: teachingCloudState = newState
        case .qmplus: qmplusState = newState
        }
    }

    private func rescheduleTimer() {
        scheduledTimer?.invalidate()
        scheduledTimer = nil

        guard !isSystemSleeping else {
            nextScheduledSyncAt = nil
            return
        }

        let now = nowProvider()
        hasNearDeadlineAcceleration = configuration.accelerateNearDeadline
            && CourseSyncPolicy.hasUpcomingDeadlineWithin24Hours(cachedDeadlines, now: now)

        // If every configured source is paused for authentication in background,
        // do not schedule background timers until foreground re-auth.
        if !isAppForeground && teachingCloudState.isPausedForAuthentication && qmplusState.isPausedForAuthentication {
            nextScheduledSyncAt = nil
            #if os(iOS)
            onScheduleIOSBackgroundRefreshHandler?(nil)
            #endif
            return
        }

        guard let baseInterval = CourseSyncPolicy.effectiveInterval(
            configuration: configuration,
            isForeground: isAppForeground,
            hasNearDeadline: hasNearDeadlineAcceleration
        ) else {
            nextScheduledSyncAt = nil
            #if os(iOS)
            onScheduleIOSBackgroundRefreshHandler?(nil)
            #endif
            return
        }

        // If a source is backing off with a shorter retry delay, honor it.
        var interval = baseInterval
        for sourceState in [teachingCloudState, qmplusState] {
            if case let .backingOff(retryAfter, _, _) = sourceState {
                let remaining = max(15, retryAfter.timeIntervalSince(now))
                interval = min(interval, remaining)
            }
        }

        let targetDate = now.addingTimeInterval(interval)
        nextScheduledSyncAt = targetDate

        #if os(iOS)
        if !isAppForeground {
            onScheduleIOSBackgroundRefreshHandler?(targetDate)
            return
        }
        #endif

        let trigger: CourseSyncTrigger = isAppForeground ? .foregroundTimer : .backgroundTimer
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.triggerSync(trigger)
            }
        }
        // Allow macOS App Nap / energy coalescing while staying responsive.
        timer.tolerance = max(15, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        scheduledTimer = timer
    }

    private func startNetworkMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.handleNetworkStatusChanged(isSatisfied: satisfied)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.nemoyu.wheretostudy.course-sync.network"))
        pathMonitor = monitor
    }
}

/// Restores Teaching Cloud courses and assignments after a sync revision.
///
/// Snapshot `hidesUnconfirmedSubmissionStatus` inside the revision subscriber,
/// before any await. The scheduler publishes `teachingCloudSyncRevision` only
/// after `teachingCloudState` already matches the outcome.
@MainActor
enum TeachingCloudSyncDisplayRefresh {
    static func hidesUnconfirmedSubmissionStatus(_ state: CourseSyncSourceState) -> Bool {
        state != .ready
    }

    static func restore(
        teachingCloudFailed: Bool,
        owner: String,
        courses: TeachingCloudCourseStore,
        deadlines: CalendarDeadlineStore
    ) async {
        await courses.restoreCachedCourses(owner: owner, sampleMode: false)
        await deadlines.restoreCachedAssignments(sampleMode: false)
        if teachingCloudFailed {
            deadlines.markRetainingPreviousAssignments()
        }
    }
}
