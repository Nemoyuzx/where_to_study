import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

@MainActor
final class ManualTeachingCloudRefreshTests: XCTestCase {
    func testManualRefreshPausesOnVerificationAndRecoversWithoutRunningQMplus() async throws {
        let fixture = try ManualTeachingCloudModel()
        defer { fixture.tearDown() }
        let scheduler = fixture.model.courseSync
        let client = ManualTeachingCloudClient()
        let store = CalendarDeadlineStore(assignmentClient: client)
        var automaticCloudCalls = 0
        var qmplusCalls = 0
        var verificationNotices: [CourseSyncSource] = []
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in automaticCloudCalls += 1; return .skipped },
            syncQMplus: { _ in qmplusCalls += 1; return .skipped },
            collectDeadlines: { [] },
            onMFARequired: { source, _ in verificationNotices.append(source) }
        )

        await fixture.model.refreshTeachingCloudAssignments(in: store)
        XCTAssertEqual(store.displayAssignmentQueryItems?.first?.status, "未提交")
        let previousTimestamp = store.assignmentQueryFetchedAt

        await client.setFailure(.verificationRequired)
        await fixture.model.refreshTeachingCloudAssignments(in: store)
        let verificationMessage = CalendarDeadlineError.verificationRequired.localizedDescription
        XCTAssertEqual(scheduler.teachingCloudLastOutcome, .requiresMFA(verificationMessage))
        XCTAssertTrue(scheduler.teachingCloudState.requiresMFA)
        XCTAssertTrue(fixture.defaults.bool(forKey: CourseAutoSyncSettings.teachingCloudMFAPausedKey))
        XCTAssertEqual(verificationNotices, [.teachingCloud])
        XCTAssertEqual(qmplusCalls, 0)

        await store.restoreCachedAssignments(sampleMode: false)
        XCTAssertEqual(store.assignmentQueryError, verificationMessage)
        XCTAssertEqual(store.assignmentQueryFetchedAt, previousTimestamp)
        XCTAssertNil(store.displayAssignmentQueryItems?.first?.status)

        await scheduler.triggerSync(.foregroundReturn)
        XCTAssertEqual(automaticCloudCalls, 0)
        let qmplusCallsAfterForegroundReturn = qmplusCalls

        await client.setFailure(nil)
        await fixture.model.refreshTeachingCloudAssignments(in: store)
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
        XCTAssertFalse(fixture.defaults.bool(forKey: CourseAutoSyncSettings.teachingCloudMFAPausedKey))
        XCTAssertEqual(store.assignmentQueryError, "")
        XCTAssertEqual(store.displayAssignmentQueryItems?.first?.status, "未提交")
        XCTAssertEqual(qmplusCalls, qmplusCallsAfterForegroundReturn)
        let requests = await client.forcedRequests
        XCTAssertEqual(requests, [true, true, true])
    }

    func testLateManualResultIsDiscardedAfterTheAccountChanges() async throws {
        let fixture = try ManualTeachingCloudModel()
        defer { fixture.tearDown() }
        let model = fixture.model
        let client = ManualTeachingCloudClient(beforeFetch: {
            await MainActor.run { model.account = "another-account" }
        })
        let store = CalendarDeadlineStore(assignmentClient: client)
        await client.setFailure(.verificationRequired)

        await model.refreshTeachingCloudAssignments(in: store)

        XCTAssertEqual(model.account, "another-account")
        XCTAssertEqual(model.courseSync.teachingCloudState, .ready)
        XCTAssertNil(model.courseSync.teachingCloudLastOutcome)
        XCTAssertFalse(fixture.defaults.bool(forKey: CourseAutoSyncSettings.teachingCloudMFAPausedKey))
        XCTAssertEqual(store.assignmentQueryError, "")
    }
}

@MainActor
private struct ManualTeachingCloudModel {
    let suite = "ManualTeachingCloudRefresh.\(UUID().uuidString)"
    let defaults: UserDefaults
    let model: AppModel

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        model = AppModel(
            credentialStore: ManualTeachingCloudCredentials(),
            scheduleStore: FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json")),
            courseDeletionStore: FileCourseDeletionStore(fileURL: directory.appendingPathComponent("deletions.json")),
            classroomStore: FileClassroomStore(fileURL: directory.appendingPathComponent("classrooms.json")),
            holidayStore: FileHolidayStore(directoryURL: directory.appendingPathComponent("holidays")),
            holidayClient: OfflineManualRefreshHolidays(),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults, themeWidgetDefaults: nil
        )
    }

    func tearDown() {
        model.courseSync.stopPlatformObservers()
        defaults.removePersistentDomain(forName: suite)
    }
}

private struct ManualTeachingCloudCredentials: CredentialStoring {
    func load() throws -> Credentials? { .init(account: "fixture-account", password: "fixture-password") }
    func save(_: Credentials) throws {}
    func clear() throws {}
}

private struct OfflineManualRefreshHolidays: HolidayFetching {
    func fetch(year: Int) async throws -> HolidaysSnapshot { throw URLError(.notConnectedToInternet) }
}

private actor ManualTeachingCloudClient: AssignmentDeadlineFetching {
    private let beforeFetch: @Sendable () async -> Void
    private var failure: CalendarDeadlineError?
    private var cache: AssignmentDeadlineResult?
    private(set) var forcedRequests = [Bool]()

    init(beforeFetch: @escaping @Sendable () async -> Void = {}) { self.beforeFetch = beforeFetch }

    func setFailure(_ error: CalendarDeadlineError?) { failure = error }

    func cachedAssignmentResult() async throws -> AssignmentDeadlineResult? { cache }

    func fetchAssignmentResult(force: Bool) async throws -> AssignmentDeadlineResult {
        forcedRequests.append(force)
        await beforeFetch()
        if let failure {
            cache?.retainingPrevious = true
            throw failure
        }
        let assignment = AssignmentDeadlineItem(id: "homework", title: "Coursework", courseName: "Course",
                                                deadline: "2026-12-17 11:00", status: "未提交")
        let result = AssignmentDeadlineResult(items: [assignment], fetchedAt: "2026-12-16T03:00:00Z")
        cache = result
        cache?.fromCache = true
        return result
    }

    func fetch(date: String) async throws -> [AssignmentDeadlineItem] { [] }
    func reset() async { cache = nil }
}
