import Foundation

enum AppLaunchConfiguration {
    static let uiTestingArgument = "--ui-testing"
    static let uiTestingLiveArgument = "--ui-testing-live"
    static let reviewDemoArgument = "--review-demo"
    static let slowCalendarAnimationArgument = "--ui-test-slow-calendar-animation"
    static let privacyConsentTestingArgument = "--ui-testing-privacy-consent"

    static var usesQMplusToolbarFixture: Bool {
        #if DEBUG
        isUITesting && !isUITestingLive && ProcessInfo.processInfo.arguments.contains("--ui-test-qmplus-toolbar")
        #else
        false
        #endif
    }

    static var campusQueryFixture: CampusQueryFixture? {
        #if DEBUG
        guard isUITesting, !isUITestingLive, ProcessInfo.processInfo.arguments.contains("--ui-test-campus-queries") else { return nil }
        return CampusQueryFixture(now: StrictContractDateParser.date(from: "2026-12-14")!, client: CampusPublicDataClient(load: { request in
            if request.url?.path == "/api/dining-hours" {
                return Data(#"""
                {"checkedAt":"2026-12-13T22:55:00Z","serverTime":"2026-12-13T23:30:00Z","status":"healthy",
                 "published":"2026-08-19","source":"https://hq.bupt.edu.cn/info/1006/1096.htm","notices":"https://hq.bupt.edu.cn/tzgg.htm",
                 "noticeReview":{"candidates":[]},"campuses":[{"campus":"西土城","rows":[
                   {"hall":"Canteen","room":"Arbor Hall","weekdaysOnly":false,"periods":[
                     {"meal":"早餐","start":"07:00","end":"09:00"},{"meal":"午餐","start":"11:30","end":"13:00"}]}],
                  "services":[{"category":"商铺","place":"Cypress Coffee","aliases":"Coffee","location":"North Walk",
                    "hours":[{"start":"07:00","end":"19:00"}],"source":{"label":"Logistics","url":null}},
                    {"category":"体育场馆","place":"Sports Hall","aliases":"Sports","location":"Sport Center",
                    "hours":[{"start":"08:00","end":"22:00"}],"source":{"label":"Logistics","url":null}},
                    {"category":"生活场馆","place":"Bathhouse","aliases":"Shower","location":"Main Campus",
                    "hours":[{"start":"10:00","end":"23:30"}],"source":{"label":"Logistics","url":null}}]},
                  {"campus":"沙河","rows":[],"services":[]}]}
                """#.utf8)
            }
            let parameters = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
            guard request.url?.path == "/api/classrooms/forecast",
                  let date = parameters?.first(where: { $0.name == "date" })?.value,
                  let campus = parameters?.first(where: { $0.name == "campus" })?.value else {
                throw SampleDependencyError.unavailable
            }
            return Data(#"""
            {"date":"\#(date)","today":"2026-12-14","campus_name":"\#(campus)","is_holiday":false,"observed_slots":[],
             "sample_dates":["2026-12-14"],"rooms":[{"building":"教1","room":"Atlas 501","size":120,
               "available_slots":[0,1,2,3,4,5,6,7,8,9,10,11,12,13],"unavailable_slots":[],"predicted_slots":[0,1,2,3,4,5,6,7,8,9,10,11,12,13],
               "sample_count_by_slot":[1,1,1,1,1,1,1,1,1,1,1,1,1,1],"free_count_by_slot":[1,1,1,1,1,1,1,1,1,1,1,1,1,1]}]}
            """#.utf8)
        }))
        #else
        return nil
        #endif
    }

    static var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains(uiTestingArgument)
    }

    static var usesScheduleSharingFixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        isUITesting && !isUITestingLive && ProcessInfo.processInfo.arguments.contains("--ui-test-schedule-sharing")
        #else
        false
        #endif
    }

    static var isReviewDemo: Bool {
        ProcessInfo.processInfo.arguments.contains(reviewDemoArgument)
            || ProcessInfo.processInfo.environment["WHERE_TO_STUDY_REVIEW_DEMO"] == "1"
    }

    static var isUITestingLive: Bool {
        ProcessInfo.processInfo.arguments.contains(uiTestingLiveArgument)
    }

    static var usesSlowCalendarAnimation: Bool {
        ProcessInfo.processInfo.arguments.contains(slowCalendarAnimationArgument)
    }

    static var forcesReducedMotionForUITests: Bool {
        #if DEBUG
        (isUITesting || isReviewDemo)
            && ProcessInfo.processInfo.arguments.contains("--ui-test-reduce-motion")
        #else
        false
        #endif
    }

    static var forcesPrivacyConsent: Bool {
        ProcessInfo.processInfo.arguments.contains(privacyConsentTestingArgument)
    }

    static var bypassesPrivacyConsent: Bool {
        (isUITesting || isUITestingLive || isReviewDemo) && !forcesPrivacyConsent
    }

    static var privacyConsentLanguage: AppLanguage {
        if let language = ProcessInfo.processInfo.environment["WHERE_TO_STUDY_UI_LANGUAGE"],
           let appLanguage = AppLanguage(rawValue: language) {
            return appLanguage
        }
        return AppLocalization.persistedLanguage()
    }

    static var isXCTestRunning: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static var allowsSystemCredentials: Bool {
        !isXCTestRunning && !isUITesting && !isUITestingLive && !isReviewDemo
    }

    static var usesReleaseUpdateFixture: Bool {
        #if DEBUG
        isUITestingLive && ProcessInfo.processInfo.arguments.contains("--ui-test-release-update")
        #else
        false
        #endif
    }

    static var allowsReleaseUpdateRequests: Bool {
        usesReleaseUpdateFixture || (!isXCTestRunning && !isUITesting && !isUITestingLive && !isReviewDemo)
    }

    @MainActor
    static func makeModel() -> AppModel {
        // Hosted XCTest sessions must not launch real account/cache work while
        // their tests exercise isolated models and preferences.
        guard isUITesting || isUITestingLive || isReviewDemo || isXCTestRunning else {
            return AppModel(personalActivityStore: .device, deferLocalDataLoading: true, releaseUpdates: .shared)
        }

        let suiteName: String
        if isReviewDemo {
            suiteName = "com.nemoyu.wheretostudy.native.review-demo"
        } else if isUITestingLive {
            suiteName = "com.nemoyu.wheretostudy.native.ui-tests-live"
        } else {
            suiteName = "com.nemoyu.wheretostudy.native.ui-tests"
        }
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        if let language = ProcessInfo.processInfo.environment["WHERE_TO_STUDY_UI_LANGUAGE"],
           AppLanguage(rawValue: language) != nil {
            defaults.set(language, forKey: AppLocalization.defaultsKey)
        }
        if isUITestingLive {
            let releaseUpdates = usesReleaseUpdateFixture
                ? AppReleaseUpdateStore(defaults: defaults, fetch: {
                    AppReleaseUpdate(version: AppReleaseVersion("99.0.0")!, summary: "Sample release summary.")
                })
                : nil
            let activitiesStore = ProcessInfo.processInfo.environment["WHERE_TO_STUDY_UI_ACTIVITIES_RUN"]
                .flatMap(UUID.init(uuidString:)).map { id in
                    PersonalActivityStore(fileURL: FileManager.default.temporaryDirectory
                        .appendingPathComponent("WTSUITestActivities-\(id.uuidString)/activities.json"))
                }
            return AppModel(
                credentialStore: SampleCredentialStore(),
                scheduleStore: SampleScheduleStore(schedule: nil),
                personalActivityStore: activitiesStore,
                scheduleClient: SampleScheduleClient(),
                classroomStore: SampleClassroomStore(cache: nil),
                classroomClient: SampleClassroomClient(),
                holidayStore: SampleHolidayStore(),
                holidayClient: SampleHolidayClient(),
                calendarImporter: SampleCalendarImporter(),
                dailyCourseNotificationScheduler: SampleDailyCourseNotificationScheduler(),
                defaults: defaults,
                releaseUpdates: releaseUpdates
            )
        }
        return AppModel(
            runtimeMode: .sample(review: isReviewDemo),
            credentialStore: SampleCredentialStore(),
            scheduleStore: SampleScheduleStore(),
            scheduleClient: SampleScheduleClient(),
            classroomStore: SampleClassroomStore(),
            classroomClient: SampleClassroomClient(),
            holidayStore: SampleHolidayStore(),
            holidayClient: SampleHolidayClient(),
            calendarImporter: SampleCalendarImporter(),
            dailyCourseNotificationScheduler: SampleDailyCourseNotificationScheduler(),
            defaults: defaults
        )
    }
}

struct CampusQueryFixture: Sendable {
    let now: Date
    let client: CampusPublicDataClient
}

enum AppRuntimeMode: Equatable, Sendable {
    case live
    case sample(review: Bool)

    var isSample: Bool {
        if case .sample = self { true } else { false }
    }

    var isReviewDemo: Bool {
        if case .sample(review: true) = self { true } else { false }
    }
}

private enum SampleDependencyError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "示例模式不会访问外部服务或系统数据。"
    }
}

private struct SampleCredentialStore: CredentialStoring {
    func load() throws -> Credentials? { nil }
    func save(_: Credentials) throws { throw SampleDependencyError.unavailable }
    func clear() throws {}
}

private struct SampleScheduleStore: ScheduleStoring {
    let schedule: ScheduleSnapshot?

    init(schedule: ScheduleSnapshot? = SampleData.schedule()) {
        self.schedule = schedule
    }

    func load() throws -> ScheduleSnapshot? { schedule }
    func save(_: ScheduleSnapshot) throws { throw SampleDependencyError.unavailable }
    func clear() throws {}
}

private struct SampleScheduleClient: ScheduleFetching {
    func fetch(
        credentials _: Credentials,
        fallbackTermID _: String,
        fallbackTermStartDate _: String
    ) async throws -> ScheduleSnapshot {
        throw SampleDependencyError.unavailable
    }
}

private struct SampleClassroomStore: ClassroomStoring {
    let cache: ClassroomsCache?

    init(cache: ClassroomsCache? = SampleData.classrooms()) {
        self.cache = cache
    }

    func load() throws -> ClassroomsCache? { cache }
    func save(_: ClassroomsCache) throws { throw SampleDependencyError.unavailable }
    func clear() throws {}
}

private struct SampleClassroomClient: ClassroomFetching {
    func fetch(credentials _: Credentials, targetDate _: String, campusID _: String?) async throws -> ClassroomsCache {
        throw SampleDependencyError.unavailable
    }
}

private struct SampleHolidayStore: HolidayStoring {
    func load(year: Int) throws -> HolidaysSnapshot? {
        HolidayOfflineFallback.snapshot(year: year)
            ?? HolidaysSnapshot(
                year: year,
                source: "review-demo",
                fetchedAt: SampleData.timestamp,
                items: []
            )
    }

    func save(_: HolidaysSnapshot) throws { throw SampleDependencyError.unavailable }
    func clear() throws {}
}

private struct SampleHolidayClient: HolidayFetching {
    func fetch(year _: Int) async throws -> HolidaysSnapshot {
        throw SampleDependencyError.unavailable
    }
}

@MainActor
private struct SampleCalendarImporter: CalendarImporting {
    func importSchedule(_: ScheduleSnapshot) async throws -> CalendarImportResult {
        throw SampleDependencyError.unavailable
    }

    func importFavorites(_: [PublicDeadlineItem]) async throws -> CalendarImportResult {
        throw SampleDependencyError.unavailable
    }
}

private struct SampleDailyCourseNotificationScheduler: DailyCourseNotificationScheduling {
    func authorizationStatus(timeout _: Duration) async throws -> DailyCourseNotificationAuthorization { .denied }
    func requestAuthorization(timeout _: Duration) async throws -> Bool { false }
    func replacePending(
        with _: [DailyCourseNotificationRequest],
        revision _: UInt64
    ) async throws {}
    func cancelPending(revision _: UInt64) {}
}

enum SampleData {
    static let timestamp = "2026-01-01T00:00:00+08:00"

    static func schedule(now: Date = .now, calendar: Calendar = .shanghai) -> ScheduleSnapshot {
        let weekday = ((calendar.component(.weekday, from: now) + 5) % 7) + 1
        let weekStart = calendar.date(byAdding: .day, value: 1 - weekday, to: now) ?? now
        let adjacentWeekday = weekday == 7 ? 1 : weekday + 1
        var snapshot = ScheduleSnapshot(
            termID: "review-demo",
            termStartDate: StrictContractDateParser.string(from: weekStart),
            fetchedAt: timestamp,
            courses: [
                Course(
                    id: "sample-data-mining",
                    name: "数据挖掘",
                    teacher: "示例教师",
                    room: "教3-335",
                    weekText: "1-2",
                    weekNumbers: [1, 2],
                    examWeekNumbers: [],
                    weekday: weekday,
                    startSlot: 2,
                    endSlot: 4,
                    sectionText: "3-5节",
                    timeRange: "09:50-12:15"
                ),
                Course(
                    id: "sample-neural-network",
                    name: "神经网络与深度学习",
                    teacher: "示例教师",
                    room: "教3-539",
                    weekText: "1-2",
                    weekNumbers: [1, 2],
                    examWeekNumbers: [],
                    weekday: adjacentWeekday,
                    startSlot: 7,
                    endSlot: 8,
                    sectionText: "8-9节",
                    timeRange: "14:45-16:25"
                )
            ]
        )
        if AppLaunchConfiguration.isUITesting, ProcessInfo.processInfo.arguments.contains("--ui-testing-academic") {
            let date = StrictContractDateParser.string(from: now)
            snapshot.examSchedule = ExamSchedule(termID: "review-demo", accountKey: "demo", fetchedAt: timestamp,
                status: "fresh", message: "", items: [
                    ExamArrangement(id: "demo-exam", name: "示例考试（非真实安排）", date: date,
                                    startTime: "10:10", endTime: "11:40", room: "示例考场", seat: "",
                                    timeText: "\(date) 10:10-11:40"),
                    ExamArrangement(id: "demo-pending-exam", name: "示例待定考试", date: date,
                                    startTime: "", endTime: "", room: "待公布", seat: "", timeText: "时间待定")
                ])
        }
        return snapshot
    }

    static func classrooms(now: Date = .now) -> ClassroomsCache {
        let targetDate = StrictContractDateParser.string(from: now)
        return ClassroomsCache(
            cacheVersion: ClassroomDefaults.cacheVersion,
            targetDate: targetDate,
            fetchedAt: timestamp,
            realtime: false,
            provider: "review-demo",
            campuses: [
                CampusClassrooms(
                    campusID: "01",
                    campusName: "西土城",
                    targetDate: targetDate,
                    fetchedAt: timestamp,
                    realtime: false,
                    provider: "review-demo",
                    rooms: [
                        room("教1", "101", size: 80, slots: Array(0 ... 13)),
                        room("教2", "201", size: 64, slots: [0, 1, 5, 6, 9, 10, 11]),
                        room("主楼", "217-218", size: 60, slots: [0, 1, 7, 8, 9, 10, 11, 12, 13])
                    ]
                ),
                CampusClassrooms(
                    campusID: "04",
                    campusName: "沙河",
                    targetDate: targetDate,
                    fetchedAt: timestamp,
                    realtime: false,
                    provider: "review-demo",
                    rooms: [
                        room("综合教学楼N", "101", size: 90, slots: Array(0 ... 13)),
                        room("智慧教学楼", "305-306", size: 60, slots: [0, 1, 2, 3, 8, 9])
                    ]
                )
            ]
        )
    }

    static func holidays(year: Int) -> HolidaysSnapshot {
        HolidayOfflineFallback.snapshot(year: year)
            ?? HolidaysSnapshot(
                year: year,
                source: "review-demo",
                fetchedAt: timestamp,
                items: []
            )
    }

    private static func room(
        _ building: String,
        _ number: String,
        size: Int,
        slots: [Int]
    ) -> Classroom {
        Classroom(
            id: "\(building)-\(number)",
            building: building,
            room: number,
            name: "\(building)-\(number)",
            size: size,
            type: "",
            availableSlots: slots,
            source: "review-demo"
        )
    }
}
