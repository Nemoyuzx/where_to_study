import Foundation
import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#elseif os(iOS)
@testable import WhereToStudyiOS
#endif

@MainActor
final class ClassroomScopeTests: XCTestCase {
    func testClientRequestsSelectedCampusAndKeepsDefaultBothCampuses() async throws {
        let transport = ClassroomTransport()
        let client = SJDClassroomClient(transport: transport)
        let day = SJDClassroomClient.contractDate()
        let credentials = Credentials(account: "synthetic-classroom", password: "fixture")

        let one = try await client.fetch(credentials: credentials, targetDate: day, campusID: "04")
        XCTAssertEqual(one.campuses.map(\.campusID), ["04"])
        let first = await transport.campusRequests
        XCTAssertEqual(first, ["04"])
        XCTAssertEqual(one.campuses.first?.rooms.first?.name, "综合教学楼N-101")

        let all = try await client.fetch(credentials: credentials, targetDate: day)
        let requests = await transport.campusRequests
        let logins = await transport.loginCount
        XCTAssertEqual(requests.dropFirst().sorted(), ["01", "04"])
        XCTAssertEqual(logins, 1)
        XCTAssertEqual(all.campuses.map(\.campusID), ["01", "04"])
    }

    func testClientRejectsInvalidCampusBeforeLoginAndRejectsMalformedData() async throws {
        let transport = ClassroomTransport()
        let client = SJDClassroomClient(transport: transport)
        let day = SJDClassroomClient.contractDate()
        let credentials = Credentials(account: "synthetic-classroom", password: "fixture")
        do {
            _ = try await client.fetch(credentials: credentials, targetDate: day, campusID: "unknown")
            XCTFail("Unknown campus must be rejected")
        } catch {}
        let logins = await transport.loginCount
        XCTAssertEqual(logins, 0)

        let invalid = Data(#"{"code":"1","data":[]}"#.utf8)
        XCTAssertThrowsError(try SJDClassroomParser.parse(payloads: ["04": invalid], targetDate: day,
                                                         fetchedAt: day + "T11:00:00+08:00", campusID: "04"))
    }

    func testOlderSnapshotCannotOverwriteNewerCampusOrNextDay() {
        let day = "2026-12-20"
        let latest = scopeCache(day: day, campusID: "01", timestamp: day + "T11:00:00+08:00", roomID: "new")
        let older = scopeCache(day: day, campusID: "01", timestamp: day + "T10:00:00+08:00", roomID: "old")
        let other = scopeCache(day: day, campusID: "04", timestamp: day + "T09:00:00+08:00", roomID: "other")
        let delayed = ClassroomsCache.merging(other, with: older)
        for merged in [ClassroomsCache.merging(latest, with: delayed), ClassroomsCache.merging(delayed, with: latest)] {
            XCTAssertEqual(merged.campuses.map(\.campusID), ["01", "04"])
            XCTAssertEqual(merged.campuses.compactMap { $0.rooms.first?.id }, ["new", "other"])
            XCTAssertEqual(merged.fetchedAt, latest.fetchedAt)
        }
        let tomorrow = scopeCache(day: "2026-12-21", campusID: "04", timestamp: "2026-12-21T01:00:00+08:00", roomID: "tomorrow")
        XCTAssertEqual(ClassroomsCache.merging(tomorrow, with: delayed), tomorrow)
    }

    func testCampusSwitchPublishesWithoutWaitingForOtherCampus() async throws {
        let client = HeldCampusClassrooms()
        let fixture = try CampusFixture(client: client)
        defer { fixture.cleanUp() }
        let model = fixture.model
        let day = SJDClassroomClient.contractDate()
        model.refreshClassroomsIfNeeded()
        try await waitUntil { await client.started("01") }
        model.selectQueryCampus("04")
        model.refreshClassroomsIfNeeded()
        try await waitUntil { await client.started("04") }
        XCTAssertTrue(model.isRefreshingClassrooms(campusID: "01"))
        XCTAssertTrue(model.isRefreshingClassrooms(campusID: "04"))

        let shahe = scopeCache(day: day, campusID: "04", timestamp: day + "T10:00:00+08:00", roomID: "shahe")
        await client.complete("04", with: shahe)
        try await waitUntil { !model.isRefreshingClassrooms(campusID: "04") }
        XCTAssertTrue(model.isRefreshingClassrooms(campusID: "01"))
        XCTAssertEqual(model.classroomsCache, shahe)
        XCTAssertEqual(try fixture.store.load(), shahe)
        XCTAssertEqual(model.classroomStatusMessage, "当天空教室已更新")

        let xitucheng = scopeCache(day: day, campusID: "01", timestamp: day + "T09:00:00+08:00", roomID: "xitucheng")
        await client.complete("01", with: xitucheng)
        try await waitUntil { !model.isRefreshingClassrooms }
        XCTAssertEqual(model.classroomsCache?.campuses.map(\.campusID), ["01", "04"])
        XCTAssertEqual(model.classroomsCache?.campus("04", on: day), shahe.campuses.first)
        XCTAssertEqual(try fixture.store.load(), model.classroomsCache)
        XCTAssertEqual(model.classroomStatusMessage, "当天空教室已更新")
        let requested = await client.requested
        XCTAssertEqual(requested, ["01", "04"])
    }

    func testFailedSecondCampusKeepsSuccessfulCampusInMemoryAndDisk() async throws {
        let client = HeldCampusClassrooms()
        let fixture = try CampusFixture(client: client)
        defer { fixture.cleanUp() }
        let model = fixture.model
        let day = SJDClassroomClient.contractDate()
        model.refreshClassroomsIfNeeded()
        try await waitUntil { await client.started("01") }
        let first = scopeCache(day: day, campusID: "01", timestamp: day + "T09:00:00+08:00", roomID: "first")
        await client.complete("01", with: first)
        try await waitUntil { !model.isRefreshingClassrooms }
        model.selectQueryCampus("04")
        model.refreshClassroomsIfNeeded()
        try await waitUntil { await client.started("04") }
        await client.fail("04")
        try await waitUntil { !model.isRefreshingClassrooms }

        XCTAssertEqual(model.classroomsCache, first)
        XCTAssertEqual(try fixture.store.load(), first)
        XCTAssertNil(model.classroomsCache?.campus("04", on: day))
        XCTAssertFalse(model.classroomStatusMessage.isEmpty)
        model.selectQueryCampus("01")
        XCTAssertEqual(model.classroomStatusMessage, "当天空教室已更新")
    }

    func testAnonymousCampusRequestsShareOneFullPublicSnapshot() async throws {
        let school = HeldCampusClassrooms()
        let publicClient = HeldScopePublicClassrooms()
        let fixture = try CampusFixture(client: school, publicClient: publicClient, credentials: nil)
        defer { fixture.cleanUp() }
        let model = fixture.model
        let day = SJDClassroomClient.contractDate()
        model.refreshClassroomsIfNeeded()
        try await waitUntil { await publicClient.started }
        model.selectQueryCampus("04")
        model.refreshClassroomsIfNeeded()
        try await waitUntil { model.isRefreshingClassrooms(campusID: "04") }

        let first = scopeCache(day: day, campusID: "01", timestamp: day + "T09:00:00+08:00", roomID: "first")
        let second = scopeCache(day: day, campusID: "04", timestamp: day + "T09:00:00+08:00", roomID: "second")
        let full = ClassroomsCache.merging(first, with: second)
        await publicClient.complete(with: full)
        try await waitUntil { !model.isRefreshingClassrooms }

        let publicRequests = await publicClient.requestCount
        let schoolRequests = await school.requested
        XCTAssertEqual(publicRequests, 1)
        XCTAssertTrue(schoolRequests.isEmpty)
        XCTAssertEqual(model.classroomsCache, full)
        XCTAssertEqual(try fixture.store.load(), full)
    }

    func testSlowOtherCampusDoesNotPinFailedOrSuccessfulPublicResponseForManualRetry() async throws {
        let day = SJDClassroomClient.contractDate()
        let earlier = scopeCache(day: day, campusID: "04", timestamp: day + "T09:00:00+08:00", roomID: "early")
        let later = scopeCache(day: day, campusID: "04", timestamp: day + "T10:00:00+08:00", roomID: "late")
        let other = scopeCache(day: day, campusID: "01", timestamp: day + "T08:00:00+08:00", roomID: "other")
        for first in [nil, ClassroomsCache.merging(other, with: earlier)] as [ClassroomsCache?] {
            let school = HeldCampusClassrooms()
            let publicClient = RetryScopePublicClassrooms(responses: [first, ClassroomsCache.merging(other, with: later)])
            let fixture = try CampusFixture(client: school, publicClient: publicClient)
            defer { fixture.cleanUp() }
            let model = fixture.model
            model.refreshClassrooms(force: true, campusID: "01")
            try await waitUntil { await school.started("01") }
            model.selectQueryCampus("04")
            model.refreshClassrooms()
            try await waitUntil { await school.started("04") }
            await school.fail("04")
            try await waitUntil { !model.isRefreshingClassrooms(campusID: "04") }
            XCTAssertTrue(model.isRefreshingClassrooms(campusID: "01"))

            model.refreshClassrooms()
            try await waitUntil { await school.started("04") }
            await school.fail("04")
            try await waitUntil { !model.isRefreshingClassrooms(campusID: "04") }
            let count = await publicClient.requestCount
            XCTAssertEqual(count, 2)
            XCTAssertEqual(model.classroomsCache?.campus("04", on: day), later.campuses.first)

            await school.complete("01", with: other)
            try await waitUntil { !model.isRefreshingClassrooms }
            XCTAssertEqual(try fixture.store.load()?.campus("04", on: day), later.campuses.first)
        }
    }

    func testLiveCampusRoomsRejectPreviousDayCache() throws {
        let fixture = try CampusFixture(client: HeldCampusClassrooms())
        defer { fixture.cleanUp() }
        let yesterday = try XCTUnwrap(Calendar.shanghai.date(byAdding: .day, value: -1, to: .now))
        let day = SJDClassroomClient.contractDate(yesterday)
        fixture.model.classroomsCache = scopeCache(day: day, campusID: "01",
                                                   timestamp: day + "T09:00:00+08:00", roomID: "expired")
        fixture.model.selectedBuildings = ["教1"]
        fixture.model.selectedSlots = [0]
        XCTAssertTrue(fixture.model.campusRooms.isEmpty)
        XCTAssertTrue(fixture.model.matchingRooms.isEmpty)
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw URLError(.timedOut)
    }
}

private actor ClassroomTransport: SJDHTTPTransport {
    private(set) var campusRequests: [String] = []
    private(set) var loginCount = 0

    func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        let body: String
        if url.path.hasSuffix("/login") {
            loginCount += 1
            body = #"{"code":"1","data":{"token":"fixture-token"}}"#
        } else {
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(url.path, "/bjyddx/todayClassrooms")
            let campusID = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "campusId" })?.value)
            campusRequests.append(campusID)
            let room = campusID == "01" ? "教3-201(60)" : "综合教学楼N-101(60)"
            body = #"{"code":"1","data":[{"NODENAME":"第1节","CLASSROOMS":"__ROOM__"}]}"#
                .replacingOccurrences(of: "__ROOM__", with: room)
        }
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

private actor HeldCampusClassrooms: ClassroomFetching {
    private(set) var requested = [String]()
    private var pending = [String: CheckedContinuation<ClassroomsCache, Error>]()

    func fetch(credentials: Credentials, targetDate: String, campusID: String?) async throws -> ClassroomsCache {
        let campusID = try XCTUnwrap(campusID)
        requested.append(campusID)
        return try await withCheckedThrowingContinuation { pending[campusID] = $0 }
    }

    func started(_ campusID: String) -> Bool { pending[campusID] != nil }

    func complete(_ campusID: String, with cache: ClassroomsCache) {
        pending.removeValue(forKey: campusID)?.resume(returning: cache)
    }

    func fail(_ campusID: String) {
        pending.removeValue(forKey: campusID)?.resume(throwing: URLError(.notConnectedToInternet))
    }
}

private func scopeCache(day: String, campusID: String, timestamp: String, roomID: String) -> ClassroomsCache {
    let room = Classroom(id: roomID, building: campusID == "01" ? "教1" : "综合教学楼N",
                         room: "101", name: roomID, size: 60, type: "", availableSlots: [0], source: "sjd")
    let campus = CampusClassrooms(campusID: campusID, campusName: campusID, targetDate: day,
                                  fetchedAt: timestamp, realtime: true, provider: "sjd", rooms: [room])
    return ClassroomsCache(cacheVersion: ClassroomDefaults.cacheVersion, targetDate: day, fetchedAt: timestamp,
                           realtime: true, provider: "sjd", campuses: [campus])
}

@MainActor
private struct CampusFixture {
    let model: AppModel
    let store: FileClassroomStore
    private let suite: String
    private let directory: URL

    init(client: any ClassroomFetching, publicClient: any PublicClassroomFetching = OfflineScopePublicClassrooms(),
         credentials: Credentials? = Credentials(account: "synthetic-campus", password: "fixture")) throws {
        suite = "CampusScopeTests.\(UUID().uuidString)"
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("01", forKey: "campusID")
        store = FileClassroomStore(fileURL: directory.appendingPathComponent("classrooms.json"))
        model = AppModel(credentialStore: ScopeCredentials(credentials: credentials),
                         scheduleStore: FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json")),
                         courseDeletionStore: FileCourseDeletionStore(fileURL: directory.appendingPathComponent("deletions.json")),
                         classroomStore: store, classroomClient: client, publicClassroomClient: publicClient,
                         holidayStore: FileHolidayStore(directoryURL: directory.appendingPathComponent("holidays")),
                         holidayClient: OfflineScopeHolidays(), dailyCourseNotificationScheduler: NoopNotificationScheduler(),
                         defaults: defaults, themeWidgetDefaults: nil, reloadWidgetTheme: {})
    }

    func cleanUp() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

private struct ScopeCredentials: CredentialStoring {
    let credentials: Credentials?
    func load() throws -> Credentials? { credentials }
    func save(_: Credentials) throws {}
    func clear() throws {}
}

private actor RetryScopePublicClassrooms: PublicClassroomFetching {
    private(set) var requestCount = 0
    private var responses: [ClassroomsCache?]

    init(responses: [ClassroomsCache?]) { self.responses = responses }

    func fetchTodayClassrooms(targetDate: String) async throws -> ClassroomsCache {
        requestCount += 1
        guard !responses.isEmpty, let response = responses.removeFirst() else {
            throw URLError(.notConnectedToInternet)
        }
        return response
    }
}

private actor HeldScopePublicClassrooms: PublicClassroomFetching {
    private(set) var requestCount = 0
    private var pending = [CheckedContinuation<ClassroomsCache, Error>]()
    private var response: ClassroomsCache?
    var started: Bool { !pending.isEmpty }

    func fetchTodayClassrooms(targetDate: String) async throws -> ClassroomsCache {
        requestCount += 1
        if let response { return response }
        return try await withCheckedThrowingContinuation { pending.append($0) }
    }

    func complete(with cache: ClassroomsCache) {
        response = cache
        pending.forEach { $0.resume(returning: cache) }
        pending.removeAll()
    }
}

private struct OfflineScopePublicClassrooms: PublicClassroomFetching {
    func fetchTodayClassrooms(targetDate: String) async throws -> ClassroomsCache {
        throw URLError(.notConnectedToInternet)
    }
}

private struct OfflineScopeHolidays: HolidayFetching {
    func fetch(year: Int) async throws -> HolidaysSnapshot { throw URLError(.notConnectedToInternet) }
}
