import Foundation
import UserNotifications

enum CourseSyncNotificationAuthorizationState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

protocol CourseSyncNotificationAuthorizing: Sendable {
    func authorizationState() async -> CourseSyncNotificationAuthorizationState
    func requestAuthorization() async -> CourseSyncNotificationAuthorizationState
}

struct SystemCourseSyncNotificationAuthorizer: CourseSyncNotificationAuthorizing {
    func authorizationState() async -> CourseSyncNotificationAuthorizationState {
        guard !AppLaunchConfiguration.isXCTestRunning,
              !AppLaunchConfiguration.isUITesting
        else { return .authorized }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return Self.map(settings.authorizationStatus)
    }

    func requestAuthorization() async -> CourseSyncNotificationAuthorizationState {
        guard !AppLaunchConfiguration.isXCTestRunning,
              !AppLaunchConfiguration.isUITesting
        else { return .authorized }
        let center = UNUserNotificationCenter.current()
        let current = Self.map(await center.notificationSettings().authorizationStatus)
        if current != .notDetermined { return current }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { return .authorized }
        let refreshed = Self.map(await center.notificationSettings().authorizationStatus)
        return refreshed == .notDetermined ? .denied : refreshed
    }

    private static func map(_ status: UNAuthorizationStatus) -> CourseSyncNotificationAuthorizationState {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }
}

enum CourseSyncNotificationIdentifiers {
    static let newAssignmentPrefix = "new-assignment-notice."
    static let mfaRequiredPrefix = "course-sync-mfa-required."
}

enum CourseSyncSystemNotifier {
    static func postNewAssignments(
        _ items: [NewAssignmentNotice],
        kind: CourseBusinessCacheKind,
        defaults: UserDefaults = .standard
    ) {
        guard !items.isEmpty,
              !AppLaunchConfiguration.isXCTestRunning,
              !AppLaunchConfiguration.isUITesting,
              !AppLaunchConfiguration.isReviewDemo
        else { return }
        let config = CourseAutoSyncSettings.loadConfiguration(defaults: defaults)
        guard config.newAssignmentNotificationsEnabled else { return }

        let language = AppLocalization.persistedLanguage(defaults: defaults)
        let sourceLabel = kind == .qmplus
            ? "QMplus"
            : AppLocalization.string("教学云", language: language)
        let title: String
        if items.count == 1 {
            title = AppLocalization.format("%@ 发现新作业", language: language, arguments: [sourceLabel])
        } else {
            title = AppLocalization.format("%@ 发现 %d 项新作业", language: language, arguments: [sourceLabel, items.count])
        }

        let first = items[0]
        var parts = [String]()
        if let course = first.course, !course.isEmpty { parts.append(course) }
        parts.append(first.title)
        if let deadline = first.deadline, !deadline.isEmpty {
            parts.append(AppLocalization.format("截止：%@", language: language, arguments: [deadline]))
        }
        var body = parts.joined(separator: " · ")
        if items.count > 1 {
            body += AppLocalization.format(" 等共 %d 项", language: language, arguments: [items.count])
        }

        let identifier = "\(CourseSyncNotificationIdentifiers.newAssignmentPrefix)\(kind.rawValue).\(UUID().uuidString)"
        deliverIfAuthorized(identifier: identifier, title: title, body: body)
    }

    static func postMFARequired(
        source: CourseSyncSource,
        defaults: UserDefaults = .standard
    ) {
        guard !AppLaunchConfiguration.isXCTestRunning,
              !AppLaunchConfiguration.isUITesting,
              !AppLaunchConfiguration.isReviewDemo
        else { return }

        let language = AppLocalization.persistedLanguage(defaults: defaults)
        let title = source == .qmplus
            ? AppLocalization.string("QMplus 需要多因素认证", language: language)
            : AppLocalization.string("教学云需要重新验证", language: language)
        let body = AppLocalization.string(
            "后台自动同步已暂停，请打开应用完成认证后恢复同步。",
            language: language
        )
        let identifier = "\(CourseSyncNotificationIdentifiers.mfaRequiredPrefix)\(source.rawValue)"
        deliverIfAuthorized(identifier: identifier, title: title, body: body)
    }

    static func requestAuthorizationIfNeeded() async -> Bool {
        guard !AppLaunchConfiguration.isXCTestRunning,
              !AppLaunchConfiguration.isUITesting
        else { return true }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    private static func deliverIfAuthorized(identifier: String, title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let allowed: Bool
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                allowed = true
            default:
                allowed = false
            }
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }
}
