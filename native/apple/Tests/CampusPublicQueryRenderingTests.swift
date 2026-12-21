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
        let classroomClient = RenderingClassroomClient(response: nil)
        let publicClient = RenderingPublicClassrooms(response: liveClassrooms(date: today))
        let fixture = try RenderingModel(classroomClient: classroomClient, publicClassroomClient: publicClient)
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

        let forecastsWereOffered = RoomForecastQuery(campusID: "01", date: today, now: yesterday) != nil
        _ = try await renderedText(host, waitsFor: forecastsWereOffered ? "Forecast unavailable" : "No local empty-room data",
                                   attachment: nil)
        let requestsBeforeMidnight = await publicClient.dates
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
        let requestsAfterMidnight = await publicClient.dates
        XCTAssertEqual(requestsAfterMidnight, [today])
        let schoolRequests = await classroomClient.dates
        XCTAssertTrue(schoolRequests.isEmpty)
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

    func testSavedAccountPrefersSchoolAndOnlyFallsBackOnFailure() async throws {
        let today = StrictContractDateParser.string(from: .now)
        let credentials = Credentials(account: "saved-account", password: "fixture")
        let fetched = liveClassrooms(date: today)
        for schoolResponse in [fetched, nil] {
            let school = RenderingClassroomClient(response: schoolResponse)
            let publicClient = RenderingPublicClassrooms(response: fetched)
            let fixture = try RenderingModel(credentials: credentials, classroomClient: school, publicClassroomClient: publicClient)
            defer { fixture.cleanUp() }

            fixture.model.refreshClassrooms()
            for _ in 0..<100 where fixture.model.isRefreshingClassrooms { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(fixture.model.classroomsCache, fetched)
            let accounts = await school.accounts
            let publicRequests = await publicClient.dates
            XCTAssertEqual(accounts, [credentials.account])
            XCTAssertEqual(publicRequests, schoolResponse == nil ? [today] : [])
            XCTAssertEqual(try fixture.classrooms.load(), fetched)
        }
    }

    func testBothSourcesFailWithoutDiscardingCacheAndCancellationSkipsFallback() async throws {
        let credentials = Credentials(account: "saved-account", password: "fixture")
        for failure in [URLError.Code.notConnectedToInternet, .cancelled] {
            let school = RenderingClassroomClient(response: nil, failure: failure)
            let publicClient = RenderingPublicClassrooms(response: nil)
            let fixture = try RenderingModel(credentials: credentials, classroomClient: school, publicClassroomClient: publicClient)
            defer { fixture.cleanUp() }
            let cached = try fixture.classrooms.load()
            fixture.model.refreshClassrooms()
            for _ in 0..<100 where fixture.model.isRefreshingClassrooms { try await Task.sleep(for: .milliseconds(10)) }
            let requestCount = await publicClient.dates.count
            XCTAssertEqual(requestCount, failure == .cancelled ? 0 : 1)
            XCTAssertEqual(try fixture.classrooms.load(), cached)
            XCTAssertEqual(fixture.model.classroomsCache, cached)
        }
    }

    func testClearingCredentialsWhileSchoolRequestIsInFlightSkipsFallbackAndWriteback() async throws {
        let school = HeldSchoolClassrooms()
        let publicClient = RenderingPublicClassrooms(response: liveClassrooms(date: StrictContractDateParser.string(from: .now)))
        let fixture = try RenderingModel(credentials: .init(account: "saved-account", password: "fixture"), classroomClient: school,
                                         publicClassroomClient: publicClient)
        defer { fixture.cleanUp() }
        fixture.model.refreshClassrooms()
        for _ in 0..<100 {
            if await school.started { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let started = await school.started
        XCTAssertTrue(started)
        fixture.model.clearLocalData()
        await school.fail()
        try await Task.sleep(for: .milliseconds(80))
        let publicRequests = await publicClient.dates
        XCTAssertTrue(publicRequests.isEmpty)
        XCTAssertNil(fixture.model.classroomsCache)
        XCTAssertNil(try fixture.classrooms.load())
    }

    func testServiceHoursUseBeijingCurrentTimeAndRenderWithoutManualTimeOrLocationControls() async throws {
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
        let clock = RenderingClock(now: fixture.now)
        let host = NSHostingView(rootView: ScrollView {
            CampusServiceHoursView(client: .init(load: { _ in data }), dateSelection: selection, clock: { clock.now })
                .padding(12)
        }
            .environmentObject(fixture.model)
            .environment(\.locale, AppLanguage.english.locale)
            .environment(\.timeZone, TimeZone(identifier: "America/Los_Angeles")!)
            .background(AppTheme.background))
        let window = mount(host, width: 390, height: 920)
        defer { window.close() }

        let live = try await renderedText(host, waitsFor: "Arbor Hall", attachment: "apple-service-hours-narrow-live")
        for expected in ["Service Hours", "Arbor Hall", "Closes", "09:00", "Breakfast", "Lunch", "07:00", "11:30",
                         "Cypress Coffee", "Mon", "Beijing time", "Query date", "Search places", "Open only",
                         "Query time", "07:30", "06:00", "24:00", "Visit website"] {
            XCTAssertTrue(live.localizedCaseInsensitiveContains(expected), "Missing \(expected): \(live)")
        }
        XCTAssertFalse(live.contains("周一至周五"))
        for removed in ["Current time", "Location", "15:00"] {
            XCTAssertFalse(live.localizedCaseInsensitiveContains(removed), "Unexpected \(removed): \(live)")
        }
        XCTAssertNil(find(NSDatePicker.self, in: host))

        clock.set(fixture.now.addingTimeInterval(140 * 60))
        selection.date = "2026-12-16"
        let future = try await renderedText(host, waitsFor: "2026-12-16", attachment: "apple-service-hours-narrow-future")
        let futureLines = future.split(whereSeparator: \.isNewline)
        XCTAssertTrue(futureLines.contains { $0.localizedCaseInsensitiveContains("Opens") && $0.contains("11:30") }, future)
        XCTAssertTrue(futureLines.contains { $0.localizedCaseInsensitiveContains("Closes") && $0.contains("18:00") }, future)

        window.setContentSize(CGSize(width: 1000, height: 650))
        let wide = try await renderedText(host, waitsFor: "Arbor Hall", attachment: "apple-service-hours-wide-segments")
        XCTAssertTrue(wide.contains("Service Hours"), wide)
        XCTAssertTrue(wide.contains("Lunch"), wide)
        XCTAssertTrue(wide.localizedCaseInsensitiveContains("Query time"), wide)
        XCTAssertFalse(wide.localizedCaseInsensitiveContains("Current time"), wide)
        let campuses = try XCTUnwrap(find(NSSegmentedControl.self, in: host, matching: { $0.segmentCount == 2 }))
        let categories = try XCTUnwrap(find(NSSegmentedControl.self, in: host, matching: { $0.segmentCount == 3 }))
        let campusFrame = campuses.convert(campuses.bounds, to: host)
        let categoryFrame = categories.convert(categories.bounds, to: host)
        XCTAssertGreaterThan(categoryFrame.minX, campusFrame.maxX)
        XCTAssertEqual(categoryFrame.midY, campusFrame.midY, accuracy: 3)
        XCTAssertEqual(campuses.label(forSegment: 0), "Xitucheng")
        XCTAssertEqual(categories.label(forSegment: 0), "All")
    }

    func testServiceHoursTimelineShowsSelfServiceAndUnconfirmedPeriodsInChinese() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        fixture.model.setAppLanguage(.simplifiedChinese)
        let data = Data(#"""
        {"checkedAt":"2026-12-13T22:55:00Z","serverTime":"2026-12-13T23:30:00Z","status":"healthy",
         "published":"2026-08-19","source":"https://hq.bupt.edu.cn/info/1006/1096.htm","notices":"https://hq.bupt.edu.cn/tzgg.htm",
         "noticeReview":{"candidates":[{"title":"Adjustments","url":"https://hq.bupt.edu.cn/info/1234/5678.htm",
            "published":"2026-12-14","start":"2026-12-14","end":"2026-12-14","campus":"西土城"}]},
         "campuses":[{"campus":"西土城","rows":[
           {"hall":"Canteen","room":"Arbor Hall","weekdaysOnly":true,"periods":[
             {"meal":"早餐","start":"07:00","end":"09:00"},{"meal":"午餐","start":"11:30","end":"13:00"},{"meal":"晚餐","start":"16:30","end":"19:00"}]}],
          "services":[{"category":"商铺","place":"Orchard Store","aliases":"Store","location":"North Walk","selfService":true,
            "hours":[{"start":"08:00","end":"23:30"}],"source":{"label":"Logistics","url":null}},
            {"category":"体育场馆","place":"Pending Studio","aliases":"Studio","location":"North Walk",
            "hours":[],"source":{"label":"Logistics","url":null}}]},
          {"campus":"沙河","rows":[],"services":[]}]}
        """#.utf8)
        let selection = CampusQueryDateSelection()
        let now = fixture.now
        let host = NSHostingView(rootView: ScrollView {
            CampusServiceHoursView(client: .init(load: { _ in data }), dateSelection: selection, clock: { now })
                .padding(12)
        }
            .environmentObject(fixture.model)
            .environment(\.locale, AppLanguage.simplifiedChinese.locale)
            .environment(\.colorScheme, .light)
            .background(AppTheme.background))
        let window = mount(host, width: 320, height: 980)
        window.appearance = NSAppearance(named: .aqua)
        defer { window.close() }
        let live = try await renderedText(host, waitsFor: "Pending Studio", attachment: "apple-service-hours-narrow-chinese-light",
                                          recognitionLanguages: ["zh-Hans", "en-US"])
        for expected in ["Arbor Hall", "Orchard Store", "00:00", "24:00", "07:30", "23:30", "Pending Studio"] {
            XCTAssertTrue(live.contains(expected), "Missing \(expected): \(live)")
        }
        selection.date = "2026-12-19"
        let weekend = try await renderedText(host, waitsFor: "2026-12-19", attachment: "apple-service-hours-weekend-chinese-light",
                                             recognitionLanguages: ["zh-Hans", "en-US"])
        XCTAssertTrue(weekend.contains("Orchard Store"), weekend)
    }

    func testServiceHoursRefreshAtServerMinuteWithoutUserInteractionOrAnotherRequest() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        let requested = expectation(description: "Initial service-hours request")
        requested.assertForOverFulfill = true
        let data = Data(#"""
        {"checkedAt":"2026-12-13T23:55:00Z","serverTime":"2026-12-13T23:59:58.000Z","status":"healthy",
         "published":"2026-08-19","source":"https://hq.bupt.edu.cn/info/1006/1096.htm","notices":"https://hq.bupt.edu.cn/tzgg.htm",
         "noticeReview":{"candidates":[]},"campuses":[{"campus":"西土城","rows":[
           {"hall":"Canteen","room":"Arbor Hall","weekdaysOnly":false,"periods":[
             {"meal":"早餐","start":"08:00","end":"09:00"}]}],"services":[]},
          {"campus":"沙河","rows":[],"services":[]}]}
        """#.utf8)
        let host = NSHostingView(rootView: ScrollView {
            CampusServiceHoursView(client: .init(load: { _ in requested.fulfill(); return data }))
                .padding(12)
        }
            .environmentObject(fixture.model)
            .environment(\.locale, AppLanguage.english.locale)
            .background(AppTheme.background))
        let window = mount(host, width: 600, height: 650)
        defer { window.close() }
        let before = try await renderedText(host, waitsFor: "Opens", attachment: nil)
        XCTAssertTrue(before.contains("07:59"), before)
        try await Task.sleep(for: .seconds(2.1))
        let after = try await renderedText(host, waitsFor: "Closes", attachment: "apple-service-hours-server-minute-refresh")
        XCTAssertTrue(after.contains("08:00"), after)
        await fulfillment(of: [requested], timeout: 1)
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
        for hidden in ["2026-12-14", "Sample dates", "past records", "Today's Courses", realSource, "Free only", "Full-day availability"] {
            XCTAssertFalse(forecast.localizedCaseInsensitiveContains(hidden), "Unexpected \(hidden): \(forecast)")
        }
        let liveCache = try XCTUnwrap(fixture.model.classroomsCache)
        let expectedWeekdays = ["Today", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "Mon"]
        if let weekdays = find(NSSegmentedControl.self, in: host, matching: { $0.segmentCount == 8 }) {
            XCTAssertEqual((0..<weekdays.segmentCount).map { weekdays.label(forSegment: $0) }, expectedWeekdays)
            XCTAssertEqual(weekdays.selectedSegment, 4)
            weekdays.selectedSegment = 1
            XCTAssertTrue(weekdays.sendAction(weekdays.action, to: weekdays.target))
        } else {
            // In the narrow leading column the adaptive rows keep all eight
            // dates visible without the previous horizontal overflow.
            for label in expectedWeekdays {
                XCTAssertNotNil(forecast.range(of: "\\b\(label)\\b", options: .regularExpression), forecast)
            }
            XCTAssertEqual(selection.date, "2026-12-18")
            try HostedMacInteraction.clickLabel("Tue", in: host, window: window)
        }
        for _ in 0..<30 where await !responses.started("2026-12-15") { try await Task.sleep(for: .milliseconds(30)) }
        let olderStarted = await responses.started("2026-12-15")
        XCTAssertTrue(olderStarted)
        let pending = try await renderedText(host, waitsFor: "Loading", attachment: "apple-classroom-forecast-loading")
        XCTAssertTrue(pending.contains("2026-12-15"), pending)
        XCTAssertEqual(selection.date, "2026-12-15")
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
        let repeatedForecastRequests = await responses.count("2026-12-18")
        XCTAssertEqual(repeatedForecastRequests, 1, "Revisiting the same date must reuse the fresh forecast")
        try HostedMacInteraction.clickLabel("Refresh", in: host, window: window)
        for _ in 0..<30 where await responses.count("2026-12-18") < 2 { try await Task.sleep(for: .milliseconds(30)) }
        let manualRequests = await responses.count("2026-12-18")
        XCTAssertEqual(manualRequests, 2, "An explicit refresh bypasses the cache")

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

    func testPlannerKeepsExpandedCurrentCampusWeatherWhileSwitchingForecastDates() async throws {
        let publicClient = RenderingPublicClassrooms(response: nil)
        let fixture = try RenderingModel(publicClassroomClient: publicClient)
        defer { fixture.cleanUp() }
        fixture.model.setWeatherEnabled(true)
        fixture.model.classroomsCache = liveClassrooms(date: "2026-12-14")
        fixture.model.selectedBuildings = ["教1"]
        let selection = CampusQueryDateSelection()
        let responses = ForecastRenderingResponses()
        let weather = RenderingWeatherClient()
        let now = fixture.now
        let host = NSHostingView(rootView: PlannerView(client: .init(load: { try await responses.load($0) }),
            dateSelection: selection, clock: { now })
            .environmentObject(fixture.model).environmentObject(DailyInfoStore(client: weather))
            .environment(\.locale, AppLanguage.english.locale).environment(\.colorScheme, .light))
        let window = mount(host, width: 1000, height: 1150)
        defer { window.close() }
        let current = try await renderedText(host, waitsFor: "Clear", attachment: nil)
        XCTAssertTrue(current.contains("Campus Weather"), current)
        try HostedMacInteraction.clickLabel("Campus Weather", in: host, window: window)
        let expanded = try await renderedText(host, waitsFor: "Tomorrow", attachment: "apple-weather-expanded-today")
        XCTAssertTrue(expanded.contains("12/15"), expanded)
        selection.date = "2026-12-18"
        let future = try await renderedText(host, waitsFor: "2026-12-18", attachment: "apple-weather-expanded-forecast")
        XCTAssertTrue(future.contains("Campus Weather"), future)
        XCTAssertTrue(future.contains("Tomorrow"), future)
        XCTAssertTrue(future.contains("12/15"), future)
        selection.date = nil
        let returned = try await renderedText(host, waitsFor: "Orchard 101", attachment: nil)
        XCTAssertTrue(returned.contains("Tomorrow"), returned)
        let weatherRequests = await weather.campuses
        let todayRequests = await publicClient.dates
        XCTAssertEqual(weatherRequests, ["01"])
        XCTAssertTrue(todayRequests.isEmpty, "Returning to valid observed data does not require another fetch")
    }

    func testPlannerOffersRetryInsteadOfLabelingYesterdayAsToday() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        fixture.model.setWeatherEnabled(true)
        fixture.model.classroomsCache = liveClassrooms(date: "2026-12-14")
        let weather = RenderingWeatherClient(responseDates: [
            ["2026-12-13", "2026-12-14"],
            ["2026-12-14", "2026-12-15"]
        ])
        let now = fixture.now
        let dailyInfo = DailyInfoStore(client: weather)
        let query = CampusWeatherQuery(campusID: "01", now: now, sampleMode: false)
        let host = NSHostingView(rootView: PlannerView(clock: { now })
            .environmentObject(fixture.model).environmentObject(dailyInfo)
            .environment(\.locale, AppLanguage.english.locale).environment(\.colorScheme, .light)
            .transaction { transaction in
                transaction.disablesAnimations = true
                transaction.animation = nil
            })
        let window = mount(host, width: 1000, height: 1150)
        defer { window.close() }
        for _ in 0..<100 where dailyInfo.weatherError(for: query) == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(dailyInfo.weatherError(for: query))
        _ = try await renderedText(host, waitsFor: "Campus Weather", attachment: nil)
        try HostedMacInteraction.clickLabel("Campus Weather", in: host, window: window)
        let languages = ["zh-Hans", "en-US"]
        let stale = try await renderedText(host, waitsFor: "Tap to retry", attachment: "apple-weather-stale-retry",
                                          recognitionLanguages: languages)
        XCTAssertFalse(stale.contains("12/13"), stale)
        XCTAssertFalse(stale.contains("Tomorrow"), stale)

        try HostedMacInteraction.clickLabel("Tap to retry", in: host, window: window, recognitionLanguages: languages)
        let updated = try await renderedText(host, waitsFor: "Tomorrow", attachment: "apple-weather-recovered")
        XCTAssertTrue(updated.contains("12/14"), updated)
        XCTAssertTrue(updated.contains("12/15"), updated)
        let requests = await weather.campuses
        XCTAssertEqual(requests, ["01", "01"])
    }

    func testPlannerUsesTodayWhenTeachingWeeksAreUnknownOrTheForecastReportsAHoliday() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        let responses = ForecastRenderingResponses()
        fixture.model.selectedBuildings = ["教1"]
        for (today, candidate, expectedSegments) in [("2028-12-14", "2028-12-15", false),
                                                      ("2026-10-05", "2026-10-08", false),
                                                      ("2026-12-14", "2026-12-19", true)] {
            fixture.model.classroomsCache = liveClassrooms(date: today)
            let date = try XCTUnwrap(StrictContractDateParser.date(from: today))
            let selection = CampusQueryDateSelection(date: candidate)
            let host = NSHostingView(rootView: PlannerView(client: .init(load: { try await responses.load($0) }),
                                                         dateSelection: selection, clock: { date })
                .environmentObject(fixture.model)
                .environmentObject(DailyInfoStore())
                .environment(\.locale, AppLanguage.english.locale))
            let window = mount(host, width: 1000, height: 860)
            let live = try await renderedText(host, waitsFor: "Orchard 101",
                                              attachment: expectedSegments ? "apple-classrooms-forecast-holiday" : nil)
            XCTAssertTrue(live.contains(today), live)
            XCTAssertTrue(live.contains("Observed"), live)
            XCTAssertFalse(live.contains("Estimated"), live)
            let requested = await responses.started(candidate)
            XCTAssertEqual(requested, expectedSegments)
            if expectedSegments {
                if let weekdays = find(NSSegmentedControl.self, in: host, matching: { $0.segmentCount == 7 }) {
                    XCTAssertFalse((0..<weekdays.segmentCount).contains { weekdays.label(forSegment: $0) == "Sat" })
                } else {
                    for label in ["Today", "Tue", "Wed", "Thu", "Fri", "Sun", "Mon"] {
                        XCTAssertNotNil(live.range(of: "\\b\(label)\\b", options: .regularExpression), live)
                    }
                    XCTAssertNil(live.range(of: #"\bSat\b"#, options: .regularExpression), live)
                }
            } else {
                XCTAssertNil(find(NSSegmentedControl.self, in: host, matching: { $0.segmentCount > 2 }))
            }
            window.close()
        }
    }

    func testSkipPastPeriodsIsOnlyAvailableTodayAndKeepsFuturePeriodsSelectable() async throws {
        let fixture = try RenderingModel()
        defer { fixture.cleanUp() }
        let clock = try XCTUnwrap(QMplusSnapshotPolicy.utcDate("2026-12-14T00:45:00Z"))
        let selectedDay = CampusQueryDateSelection()
        let responses = ForecastRenderingResponses()
        fixture.model.classroomsCache = liveClassrooms(date: "2026-12-14")
        fixture.model.selectedBuildings = ["教1"]
        fixture.model.selectedSlots = [0, 1]
        let host = NSHostingView(rootView: PlannerView(client: .init(load: { try await responses.load($0) }),
                                                     dateSelection: selectedDay, clock: { clock })
            .environmentObject(fixture.model)
            .environmentObject(DailyInfoStore())
            .environment(\.locale, AppLanguage.english.locale))
        let window = mount(host, width: 1000, height: 860)
        defer { window.close() }
        _ = try await renderedText(host, waitsFor: "Period 1-2", attachment: nil)

        let skipLabel = AppLocalization.string("排除已过节次", language: .english)
        try HostedMacInteraction.clickLabel(skipLabel, in: host, window: window)
        let filtered = try await renderedText(host, waitsFor: "Period 2 08:50-09:35", attachment: "apple-classrooms-skip-past")
        XCTAssertTrue(filtered.contains("Orchard 101"), filtered)
        XCTAssertFalse(filtered.contains("Period 1-2"), filtered)

        selectedDay.date = "2026-12-18"
        let future = try await renderedText(host, waitsFor: "Period 1-2", attachment: nil)
        XCTAssertTrue(future.contains("Atlas 501"), future)
        XCTAssertFalse(future.contains(skipLabel), future)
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

    private func find<Control: NSView>(_ type: Control.Type, in view: NSView,
                                       matching: @escaping (Control) -> Bool = { _ in true }) -> Control? {
        if let control = view as? Control, matching(control) { return control }
        return view.subviews.lazy.compactMap { self.find(type, in: $0, matching: matching) }.first
    }

    private func renderedText(_ view: NSView, waitsFor expected: String, attachment name: String?,
                              recognitionLanguages: [String] = ["en-US"]) async throws -> String {
        var text = ""
        for _ in 0..<16 {
            try await Task.sleep(for: .milliseconds(70))
            let (bitmap, lines) = try HostedMacInteraction.recognize(view, languages: recognitionLanguages)
            text = lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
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
enum HostedMacInteraction {
    static func clickLabel(_ label: String, in view: NSView, window: NSWindow,
                           recognitionLanguages: [String] = ["en-US"]) throws {
        let frame = try XCTUnwrap(recognize(view, languages: recognitionLanguages).lines.first {
            $0.topCandidates(1).first?.string.localizedCaseInsensitiveContains(label) == true
        }?.boundingBox)
        let heightFraction = view.isFlipped ? 1 - frame.midY : frame.midY
        let center = NSPoint(x: frame.midX * view.bounds.width, y: heightFraction * view.bounds.height)
        let point = view.convert(center, to: nil)
        let kinds: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp]
        for kind in kinds {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            NSApplication.shared.postEvent(event, atStart: false)
        }
    }

    static func recognize(_ view: NSView, languages: [String] = ["en-US"]) throws
        -> (bitmap: NSBitmapImageRep, lines: [VNRecognizedTextObservation]) {
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = try XCTUnwrap(bitmap.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (bitmap, request.results ?? [])
    }

}

@MainActor
private struct RenderingModel {
    let suite = "CampusQueryRendering.\(UUID().uuidString)"
    let model: AppModel
    let classrooms: FileClassroomStore
    nonisolated let now: Date

    init(credentials: Credentials? = nil, classroomClient: any ClassroomFetching = RenderingClassroomClient(response: nil),
         publicClassroomClient: any PublicClassroomFetching = RenderingPublicClassrooms(response: nil)) throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defaults.set("en", forKey: AppLocalization.defaultsKey)
        let date = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-14"))
        now = date
        classrooms = FileClassroomStore(fileURL: directory.appendingPathComponent("classrooms.json"))
        try classrooms.save(SampleData.classrooms())
        model = AppModel(credentialStore: RenderingCredentials(credentials: credentials),
            scheduleStore: FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json")),
            courseDeletionStore: FileCourseDeletionStore(fileURL: directory.appendingPathComponent("course-deletions.json")),
            classroomStore: classrooms, classroomClient: classroomClient, publicClassroomClient: publicClassroomClient,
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
    private(set) var accounts: [String] = []
    let response: ClassroomsCache?
    let failure: URLError.Code

    init(response: ClassroomsCache?, failure: URLError.Code = .notConnectedToInternet) {
        self.response = response
        self.failure = failure
    }

    func fetch(credentials: Credentials, targetDate: String, campusID _: String?) async throws -> ClassroomsCache {
        dates.append(targetDate)
        accounts.append(credentials.account)
        guard let response else { throw URLError(failure) }
        return response
    }
}

private actor RenderingPublicClassrooms: PublicClassroomFetching {
    private(set) var dates: [String] = []
    let response: ClassroomsCache?

    init(response: ClassroomsCache?) { self.response = response }

    func fetchTodayClassrooms(targetDate: String) async throws -> ClassroomsCache {
        dates.append(targetDate)
        guard let response else { throw URLError(.notConnectedToInternet) }
        return response
    }
}

private actor HeldSchoolClassrooms: ClassroomFetching {
    private var continuation: CheckedContinuation<ClassroomsCache, Error>?
    var started: Bool { continuation != nil }

    func fetch(credentials: Credentials, targetDate: String, campusID _: String?) async throws -> ClassroomsCache {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func fail() {
        continuation?.resume(throwing: URLError(.notConnectedToInternet))
        continuation = nil
    }
}

private struct OfflineRenderingHolidays: HolidayFetching {
    func fetch(year: Int) async throws -> HolidaysSnapshot { throw URLError(.notConnectedToInternet) }
}

private actor ForecastRenderingResponses {
    private var requestedDates = [String: Int]()
    private var olderResponse: CheckedContinuation<Void, Never>?
    private var olderReleased = false

    func started(_ date: String) -> Bool { count(date) > 0 }
    func count(_ date: String) -> Int { requestedDates[date, default: 0] }

    func releaseOlderResponse() {
        olderReleased = true
        olderResponse?.resume()
        olderResponse = nil
    }

    func load(_ request: URLRequest) async throws -> Data {
        let url = try XCTUnwrap(request.url)
        let date = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "date" }?.value)
        requestedDates[date, default: 0] += 1
        if date == "2026-12-17" { throw URLError(.notConnectedToInternet) }
        if date == "2026-12-19" {
            return Data(#"{"date":"2026-12-19","today":"2026-12-14","campus_name":"西土城","is_holiday":true,"observed_slots":[],"sample_dates":[],"rooms":[]}"#.utf8)
        }
        if date == "2026-12-16" {
            return Data(#"{"date":"2026-12-16","today":"2026-12-14","campus_name":"西土城","is_holiday":false,"observed_slots":[],"sample_dates":[],"rooms":[]}"#.utf8)
        }
        let room = date == "2026-12-15" ? "Obsolete 501" : "Atlas 501"
        if date == "2026-12-15", !olderReleased {
            await withCheckedContinuation { olderResponse = $0 }
        }
        return Data(#"""
        {"date":"\#(date)","today":"2026-12-14","campus_name":"西土城","is_holiday":false,"observed_slots":[],
         "sample_dates":["2026-12-14"],"rooms":[{"building":"教1","room":"\#(room)","size":120,
           "available_slots":[0,1,2,3,4,5,6,7,8,9,10,11,12,13],"unavailable_slots":[],"predicted_slots":[0,1,2,3,4,5,6,7,8,9,10,11,12,13],
           "sample_count_by_slot":[1,1,1,1,1,1,1,1,1,1,1,1,1,1],"free_count_by_slot":[1,1,1,1,1,1,1,1,1,1,1,1,1,1]}]}
        """#.utf8)
    }
}

private actor RenderingWeatherClient: DailyInfoFetching {
    private(set) var campuses = [String]()
    private let responseDates: [[String]]

    init(responseDates: [[String]] = [["2026-12-14", "2026-12-15"]]) {
        self.responseDates = responseDates
    }

    func fetchWeather(campusID: String) async throws -> CampusWeather {
        campuses.append(campusID)
        let dates = responseDates[min(campuses.count - 1, responseDates.count - 1)]
        let days = dates.map { date in
            CampusWeatherDay(date: date, weekday: "", weatherDay: "Clear", weatherNight: "Clear",
                             temperatureMaximum: 23, temperatureMinimum: 11, precipitationProbability: nil)
        }
        return CampusWeather(campusID: campusID, campusName: "西土城", district: "Fixture district", currentWeather: "Clear",
                             currentTemperature: 17, reportTime: "Fixture weather", days: days)
    }

    func fetchAlmanac(date: String) async throws -> AlmanacInfo { throw URLError(.notConnectedToInternet) }
}
#endif
