#if os(macOS)
import AppKit
import SwiftUI
import Vision
import XCTest
@testable import WhereToStudyMac

@MainActor
final class CampusPublicQueryRenderingTests: XCTestCase {
    func testSelectedCalendarDayDoesNotSlideAtShanghaiMidnight() throws {
        let before = try XCTUnwrap(QMplusSnapshotPolicy.utcDate("2026-12-14T15:59:00Z"))
        let after = before.addingTimeInterval(120)
        let selection = CampusQueryDateSelection(date: "2026-12-16")
        XCTAssertEqual(selection.day(around: before, through: 6).offset, 2)
        XCTAssertEqual(selection.day(around: after, through: 6).offset, 1)
        XCTAssertEqual(selection.day(around: after, through: 7).id, "2026-12-16")
        selection.date = "2026-12-15"
        XCTAssertEqual(selection.day(around: after, through: 7).offset, 0)
        selection.date = "2026-12-14"
        XCTAssertEqual(selection.day(around: after, through: 7).id, "2026-12-15")
    }

    func testPlannerFetchesTodayOnceWhenTomorrowBecomesTodayInAnOpenWindow() async throws {
        let calendar = Calendar.shanghai
        let midnight = calendar.startOfDay(for: .now)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: midnight))
        let today = StrictContractDateParser.string(from: midnight)
        let classroomClient = RenderingClassroomClient(response: liveClassrooms(date: today))
        let fixture = try RenderingModel(credentials: .init(account: "saved-account", password: "fixture"), classroomClient: classroomClient)
        defer { fixture.cleanUp() }
        fixture.model.classroomsCache = liveClassrooms(date: StrictContractDateParser.string(from: yesterday))
        fixture.model.selectedBuildings = ["教1"]
        fixture.model.selectedSlots = [1]
        fixture.model.setUsePersonalSchedule(false)

        let clock = RenderingClock(now: midnight.addingTimeInterval(-0.8))
        let selectedDay = CampusQueryDateSelection(date: today)
        let forecastClient = CampusPublicDataClient(load: { _ in throw URLError(.notConnectedToInternet) })
        let host = NSHostingView(rootView: PlannerView(client: forecastClient, dateSelection: selectedDay, clock: { clock.now })
            .environmentObject(fixture.model)
            .environmentObject(DailyInfoStore())
            .environment(\.scenePhase, .active)
            .environment(\.locale, AppLanguage.english.locale))
        let window = mount(host, width: 1000, height: 860)
        defer { window.close() }

        let before = try await renderedText(host, waitsFor: "Forecast unavailable", attachment: nil)
        XCTAssertTrue(before.contains("Tomorrow"), before)
        let requestsBeforeMidnight = await classroomClient.dates
        XCTAssertTrue(requestsBeforeMidnight.isEmpty)

        clock.set(midnight)
        let after = try await renderedText(host, waitsFor: "Orchard 101", attachment: "apple-classrooms-midnight-refresh")
        XCTAssertTrue(after.contains("Observed"), after)
        XCTAssertTrue(after.contains("Period 2 08:50-09:35"), after)
        XCTAssertEqual(fixture.model.classroomsCache?.targetDate, today)
        XCTAssertEqual(fixture.model.selectedBuildings, ["教1"])
        XCTAssertEqual(fixture.model.selectedSlots, [1])
        XCTAssertFalse(fixture.model.usePersonalSchedule)

        fixture.model.refreshClassroomsIfNeeded()
        let requestsAfterMidnight = await classroomClient.dates
        XCTAssertEqual(requestsAfterMidnight, [today])
    }

    func testFailedAutomaticRefreshDoesNotRetryOnTheSameDayButManualRefreshCan() async throws {
        let classroomClient = RenderingClassroomClient(response: nil)
        let fixture = try RenderingModel(credentials: .init(account: "saved-account", password: "fixture"), classroomClient: classroomClient)
        defer { fixture.cleanUp() }
        fixture.model.classroomsCache = nil
        fixture.model.refreshClassroomsIfNeeded()
        for _ in 0..<100 where fixture.model.isRefreshingClassrooms { try await Task.sleep(for: .milliseconds(10)) }

        fixture.model.refreshClassroomsIfNeeded()
        fixture.model.refreshClassroomsIfNeeded()
        let automaticRequests = await classroomClient.dates
        XCTAssertEqual(automaticRequests.count, 1)

        fixture.model.refreshClassrooms()
        for _ in 0..<100 where fixture.model.isRefreshingClassrooms { try await Task.sleep(for: .milliseconds(10)) }
        let allRequests = await classroomClient.dates
        XCTAssertEqual(allRequests.count, 2)

        fixture.model.enterReviewDemo()
        fixture.model.refreshClassroomsIfNeeded()
        let requestsAfterDemo = await classroomClient.dates
        XCTAssertEqual(requestsAfterDemo, allRequests)
    }

    func testServiceHoursRenderInANarrowWindowAndManualTimeChangesTheStatus() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        let data = Data(#"""
        {"checkedAt":"2026-12-13T22:55:00Z","serverTime":"2026-12-13T23:30:00Z","status":"healthy",
         "published":"2026-08-19","source":"https://hq.bupt.edu.cn/info/1006/1096.htm","notices":"https://hq.bupt.edu.cn/tzgg.htm",
         "noticeReview":{"candidates":[]},"campuses":[{"campus":"西土城","rows":[
           {"hall":"Canteen","room":"Arbor Hall","weekdaysOnly":false,"periods":[
             {"meal":"早餐","start":"07:00","end":"09:00"},{"meal":"午餐","start":"11:30","end":"13:00"}]}],
          "services":[{"category":"商铺","place":"Cypress Coffee","aliases":"Coffee","location":"North Walk",
            "hours":[{"start":"08:00","end":"18:00","days":[1,2,3,4,5],"label":"周一至周五"},
              {"start":"09:00","end":"15:00","days":[0,6],"label":"周末"}],"source":{"label":"Logistics","url":null}}]},
          {"campus":"沙河","rows":[],"services":[]}]}
        """#.utf8)
        let selection = CampusQueryDateSelection()
        let now = fixture.now
        let host = NSHostingView(rootView: ScrollView {
            CampusServiceHoursView(client: .init(load: { _ in data }), dateSelection: selection, clock: { now })
                .padding(12)
        }
            .environmentObject(fixture.model)
            .environment(\.locale, AppLanguage.english.locale)
            .environment(\.timeZone, TimeZone(identifier: "America/Los_Angeles")!)
            .background(AppTheme.background))
        let window = mount(host, width: 390, height: 920)
        defer { window.close() }

        let live = try await renderedText(host, waitsFor: "Arbor Hall", attachment: "apple-service-hours-narrow-live")
        for expected in ["Service Hours", "Arbor Hall", "Open", "Breakfast", "Lunch", "07:00", "11:30", "Cypress Coffee", "Mon", "Beijing time"] {
            XCTAssertTrue(live.localizedCaseInsensitiveContains(expected), "Missing \(expected): \(live)")
        }
        XCTAssertFalse(live.contains("周一至周五"))

        let picker = try XCTUnwrap(find(NSDatePicker.self, in: host))
        let morning = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-14"))
        picker.dateValue = morning.addingTimeInterval(10 * 3600)
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        let manual = try await renderedText(host, waitsFor: "10:00", attachment: "apple-service-hours-narrow-manual")
        XCTAssertTrue(manual.localizedCaseInsensitiveContains(AppLocalization.string("开门", language: .english)), manual)
        XCTAssertTrue(manual.localizedCaseInsensitiveContains(AppLocalization.string("未开放", language: .english)), manual)

        selection.date = "2026-12-16"
        let future = try await renderedText(host, waitsFor: "2026-12-16", attachment: "apple-service-hours-narrow-future")
        XCTAssertTrue(future.contains("10:00"), future)
    }

    func testPlannerRendersForecastLoadingEmptyErrorAndRejectsAnOlderDateResponse() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        let selection = CampusQueryDateSelection(date: "2026-12-18")
        let responses = ForecastRenderingResponses()
        defer { Task { await responses.releaseOlderResponse() } }
        let now = fixture.now
        let today = StrictContractDateParser.string(from: now)
        fixture.model.classroomsCache = liveClassrooms(date: today)
        fixture.model.selectedBuildings = ["教1"]
        fixture.model.schedule = ScheduleSnapshot(termID: "2026-2027-1", termStartDate: "2026-12-14", fetchedAt: "test", courses: [
            Course(id: "synthetic-course", name: "Friday Seminar", teacher: "", room: "Local Room", weekText: "1",
                   weekNumbers: [1], examWeekNumbers: [], weekday: 5, startSlot: 0, endSlot: 0, sectionText: "", timeRange: "08:00-08:45")
        ])
        let host = NSHostingView(rootView: PlannerView(client: .init(load: { try await responses.load($0) }),
                                                     dateSelection: selection, clock: { now })
            .environmentObject(fixture.model)
            .environmentObject(DailyInfoStore())
            .environment(\.locale, AppLanguage.english.locale)
            .environment(\.colorScheme, .light))
        let window = mount(host, width: 1000, height: 860)
        defer { window.close() }

        let forecast = try await renderedText(host, waitsFor: "Atlas", attachment: "apple-classroom-forecast-wide")
        let predictedSource = AppLocalization.string("推测", language: .english)
        let realSource = AppLocalization.string("真实数据", language: .english)
        XCTAssertNotEqual(predictedSource, "推测")
        XCTAssertNotEqual(realSource, "真实数据")
        for expected in ["Combined Search", "2026-12-18", "Atlas 501", "Period 2-14", "Available Rooms", "Friday Seminar", predictedSource] {
            XCTAssertTrue(forecast.localizedCaseInsensitiveContains(expected), "Missing \(expected): \(forecast)")
        }
        for hidden in ["2026-12-14", "Sample dates", "past records", "Today's Courses", realSource] {
            XCTAssertFalse(forecast.localizedCaseInsensitiveContains(hidden), "Unexpected \(hidden): \(forecast)")
        }
        let liveCache = try XCTUnwrap(fixture.model.classroomsCache)
        selection.date = "2026-12-15"
        for _ in 0..<30 where await !responses.started("2026-12-15") { try await Task.sleep(for: .milliseconds(30)) }
        let olderStarted = await responses.started("2026-12-15")
        XCTAssertTrue(olderStarted)
        let pending = try await renderedText(host, waitsFor: "Loading", attachment: "apple-classroom-forecast-loading")
        XCTAssertTrue(pending.contains("2026-12-15"), pending)
        XCTAssertFalse(pending.contains("Atlas 501"), pending)

        selection.date = "2026-12-16"
        let emptyLabel = AppLocalization.string("暂无预测数据", language: .english)
        let empty = try await renderedText(host, waitsFor: emptyLabel, attachment: "apple-classroom-forecast-empty")
        XCTAssertTrue(empty.contains("2026-12-16"), empty)
        XCTAssertFalse(empty.contains("Atlas 501"), empty)
        await responses.releaseOlderResponse()
        let afterOld = try await renderedText(host, waitsFor: emptyLabel, attachment: nil)
        XCTAssertFalse(afterOld.contains("Obsolete"), afterOld)

        selection.date = "2026-12-17"
        let errorLabel = AppLocalization.string("空教室预测暂不可用", language: .english)
        let failed = try await renderedText(host, waitsFor: errorLabel, attachment: "apple-classroom-forecast-error")
        XCTAssertTrue(failed.contains("2026-12-17"), failed)
        XCTAssertFalse(failed.contains("Atlas 501"), failed)
        XCTAssertEqual(fixture.model.classroomsCache, liveCache)

        selection.date = "2026-12-18"
        window.setContentSize(CGSize(width: 390, height: 1260))
        let narrow = try await renderedText(host, waitsFor: "Atlas", attachment: "apple-classroom-forecast-narrow")
        XCTAssertTrue(narrow.contains("Atlas 501"), narrow)
        XCTAssertTrue(narrow.contains("2026-12-18"), narrow)

        selection.date = nil
        window.setContentSize(CGSize(width: 1000, height: 860))
        let live = try await renderedText(host, waitsFor: "Orchard 101", attachment: "apple-classrooms-real-data")
        XCTAssertTrue(live.localizedCaseInsensitiveContains(realSource), live)
        XCTAssertFalse(live.localizedCaseInsensitiveContains(predictedSource), live)
        XCTAssertFalse(live.contains("Atlas 501"), live)

        fixture.model.classroomsCache = liveClassrooms(date: "2026-12-13")
        let stale = try await renderedText(host, waitsFor: "No local empty-room data", attachment: nil)
        XCTAssertFalse(stale.localizedCaseInsensitiveContains(realSource), stale)
        XCTAssertFalse(stale.contains("Orchard 101"), stale)
    }

    func testForecastTimetableRendersEachStateWithoutDisplayingItsEvidence() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        let room = RoomForecastSnapshot.Room(building: "Atlas", room: "501", size: 120,
            availableSlots: [0], unavailableSlots: [1], predictedSlots: [0, 1, 2],
            sampleCountBySlot: [4, 4, 4] + Array(repeating: 0, count: 11),
            freeCountBySlot: [3, 1, 2] + Array(repeating: 0, count: 11))
        let host = NSHostingView(rootView: ForecastRoomTimetable(room: room)
            .environmentObject(fixture.model)
            .environment(\.locale, AppLanguage.english.locale)
            .padding(16)
            .background(AppTheme.background))
        let window = mount(host, width: 390, height: 420)
        defer { window.close() }
        let detail = try await renderedText(host, waitsFor: "Full-day availability", attachment: "apple-classroom-forecast-timetable")
        for expected in ["08:00", "08:50", "09:50", "Free", "Occupied", "Unknown"] {
            XCTAssertTrue(detail.localizedCaseInsensitiveContains(expected), "Missing \(expected): \(detail)")
        }
        for hidden in ["3/4", "1/4", "2/4", "samples", "observations"] {
            XCTAssertFalse(detail.localizedCaseInsensitiveContains(hidden), "Unexpected \(hidden): \(detail)")
        }
    }

    private func liveClassrooms(date: String) -> ClassroomsCache {
        let room = Classroom(id: "test-live", building: "教1", room: "101", name: "Orchard 101", size: 80,
                             type: "Classroom", availableSlots: Array(SlotMetadata.defaults.indices), source: "fixture")
        let campus = CampusClassrooms(campusID: "01", campusName: "西土城", targetDate: date, fetchedAt: "test",
                                      realtime: true, provider: "fixture", rooms: [room])
        return ClassroomsCache(cacheVersion: ClassroomDefaults.cacheVersion, targetDate: date, fetchedAt: "test",
                               realtime: true, provider: "fixture", campuses: [campus])
    }

    private func mount(_ host: NSView, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        return window
    }

    private func find<Control: NSView>(_ type: Control.Type, in view: NSView) -> Control? {
        if let control = view as? Control { return control }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    private func renderedText(_ view: NSView, waitsFor expected: String, attachment name: String?) async throws -> String {
        var text = ""
        for _ in 0..<16 {
            try await Task.sleep(for: .milliseconds(70))
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = try XCTUnwrap(bitmap.cgImage)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            if text.localizedCaseInsensitiveContains(expected) {
                if let name {
                    let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])),
                                                   uniformTypeIdentifier: "public.png")
                    attachment.name = name
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
                return text
            }
        }
        XCTFail("Missing \(expected) in the rendered view: \(text)")
        return text
    }
}

@MainActor
private struct RenderingModel {
    let suite = "CampusQueryRendering.\(UUID().uuidString)"
    let model: AppModel
    nonisolated let now: Date

    init(credentials: Credentials? = nil, classroomClient: any ClassroomFetching = RenderingClassroomClient(response: nil)) throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defaults.set("en", forKey: AppLocalization.defaultsKey)
        let date = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-14"))
        now = date
        let classrooms = FileClassroomStore(fileURL: directory.appendingPathComponent("classrooms.json"))
        try classrooms.save(SampleData.classrooms())
        model = AppModel(credentialStore: RenderingCredentials(credentials: credentials),
            scheduleStore: FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json")),
            courseDeletionStore: FileCourseDeletionStore(fileURL: directory.appendingPathComponent("course-deletions.json")),
            classroomStore: classrooms, classroomClient: classroomClient,
            holidayStore: FileHolidayStore(directoryURL: directory.appendingPathComponent("holidays")),
            holidayClient: OfflineRenderingHolidays(), dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            now: { date }, defaults: defaults, themeWidgetDefaults: nil,
            reloadWidgetTheme: {})
        model.setWeatherEnabled(false)
    }

    func cleanUp() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
    }
}

private struct RenderingCredentials: CredentialStoring {
    let credentials: Credentials?
    func load() throws -> Credentials? { credentials }
    func save(_: Credentials) throws {}
    func clear() throws {}
}

private final class RenderingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(now: Date) { value = now }
    var now: Date { lock.withLock { value } }
    func set(_ date: Date) { lock.withLock { value = date } }
}

private actor RenderingClassroomClient: ClassroomFetching {
    private(set) var dates: [String] = []
    let response: ClassroomsCache?

    init(response: ClassroomsCache?) { self.response = response }

    func fetch(credentials _: Credentials, targetDate: String) async throws -> ClassroomsCache {
        dates.append(targetDate)
        guard let response else { throw URLError(.notConnectedToInternet) }
        return response
    }
}

private struct OfflineRenderingHolidays: HolidayFetching {
    func fetch(year: Int) async throws -> HolidaysSnapshot { throw URLError(.notConnectedToInternet) }
}

private actor ForecastRenderingResponses {
    private var requestedDates = Set<String>()
    private var olderResponse: CheckedContinuation<Void, Never>?
    private var olderReleased = false

    func started(_ date: String) -> Bool { requestedDates.contains(date) }

    func releaseOlderResponse() {
        olderReleased = true
        olderResponse?.resume()
        olderResponse = nil
    }

    func load(_ request: URLRequest) async throws -> Data {
        let url = try XCTUnwrap(request.url)
        let date = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "date" }?.value)
        requestedDates.insert(date)
        if date == "2026-12-17" { throw URLError(.notConnectedToInternet) }
        if date == "2026-12-16" {
            return Data(#"{"date":"2026-12-16","today":"2026-12-14","campus_name":"西土城","is_holiday":false,"observed_slots":[],"sample_dates":[],"rooms":[]}"#.utf8)
        }
        let building = date == "2026-12-15" ? "Obsolete" : "Atlas"
        if date == "2026-12-15", !olderReleased {
            await withCheckedContinuation { olderResponse = $0 }
        }
        return Data(#"""
        {"date":"\#(date)","today":"2026-12-14","campus_name":"西土城","is_holiday":false,"observed_slots":[],
         "sample_dates":["2026-12-14"],"rooms":[{"building":"\#(building)","room":"501","size":120,
           "available_slots":[0,1,2,3,4,5,6,7,8,9,10,11,12,13],"unavailable_slots":[],"predicted_slots":[0,1,2,3,4,5,6,7,8,9,10,11,12,13],
           "sample_count_by_slot":[1,1,1,1,1,1,1,1,1,1,1,1,1,1],"free_count_by_slot":[1,1,1,1,1,1,1,1,1,1,1,1,1,1]}]}
        """#.utf8)
    }
}
#endif
