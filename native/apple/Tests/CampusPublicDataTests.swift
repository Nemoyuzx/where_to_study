import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

final class CampusPublicDataTests: XCTestCase {
    @MainActor
    func testForecastCacheSeparatesDatesCampusesAndExpiresWhileManualRefreshAndFailuresRetry() async throws {
        let today = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-14"))
        let clock = ForecastCacheClock(today)
        let responses = ForecastCacheResponses()
        let store = RoomForecastStore(client: .init(load: { try await responses.load($0) }), clock: { clock.now })
        let first = try XCTUnwrap(RoomForecastQuery(campusID: "01", date: "2026-12-15", now: today))
        let second = try XCTUnwrap(RoomForecastQuery(campusID: "01", date: "2026-12-16", now: today))
        let other = try XCTUnwrap(RoomForecastQuery(campusID: "04", date: first.date, now: today))
        await store.load(first)
        await store.load(second)
        await store.load(other)
        await store.load(first)
        var count = await responses.count(first)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(store.snapshot(for: first)?.campusName, "西土城")
        XCTAssertEqual(store.snapshot(for: other)?.campusName, "沙河")
        XCTAssertEqual(store.snapshot(for: second)?.date, second.date)

        clock.advance(299)
        await store.load(first)
        count = await responses.count(first)
        XCTAssertEqual(count, 1)
        clock.advance(1)
        await store.load(first)
        count = await responses.count(first)
        XCTAssertEqual(count, 2)
        await store.load(first, force: true)
        count = await responses.count(first)
        XCTAssertEqual(count, 3)

        await responses.failNext(first.date)
        await store.load(first, force: true)
        XCTAssertNil(store.snapshot(for: first))
        XCTAssertTrue(store.hasResponse(for: first))
        await store.load(first)
        count = await responses.count(first)
        XCTAssertEqual(count, 5)
        XCTAssertNotNil(store.snapshot(for: first))
    }

    @MainActor
    func testForecastCacheJoinsCancelledViewRequestsAndIgnoresPriorDayResponses() async throws {
        let firstDay = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-14"))
        let nextDay = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-15"))
        let responses = ForecastCacheResponses()
        let store = RoomForecastStore(client: .init(load: { try await responses.load($0) }))
        let first = try XCTUnwrap(RoomForecastQuery(campusID: "01", date: "2026-12-15", now: firstDay))
        let second = try XCTUnwrap(RoomForecastQuery(campusID: "01", date: "2026-12-16", now: firstDay))
        await responses.holdNext(first.date)
        let original = Task { await store.load(first) }
        for _ in 0..<100 where await responses.count(first) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(store.isLoading(first))
        original.cancel()
        let joined = Task { await store.load(first) }
        await store.load(second)
        var count = await responses.count(first)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(store.snapshot(for: second)?.date, second.date)
        await responses.release(first.date)
        await original.value
        await joined.value
        XCTAssertEqual(store.snapshot(for: first)?.date, first.date)
        count = await responses.count(first)
        XCTAssertEqual(count, 1)

        let oldHoliday = try XCTUnwrap(RoomForecastQuery(campusID: "01", date: "2026-12-19", now: firstDay))
        await responses.holdNext(oldHoliday.date)
        let old = Task { await store.load(oldHoliday) }
        for _ in 0..<100 where await responses.count(oldHoliday) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        await responses.setToday("2026-12-15")
        let new = try XCTUnwrap(RoomForecastQuery(campusID: "01", date: second.date, now: nextDay))
        await store.load(new)
        await responses.release(oldHoliday.date)
        await old.value
        XCTAssertNil(store.snapshot(for: oldHoliday))
        XCTAssertFalse(store.holidayDates.contains(oldHoliday.date))
        XCTAssertNil(store.snapshot(for: second))
        XCTAssertEqual(store.snapshot(for: new)?.today, "2026-12-15")
        await store.load(try XCTUnwrap(RoomForecastQuery(campusID: "01", date: oldHoliday.date, now: nextDay)))
        XCTAssertTrue(store.holidayDates.contains(oldHoliday.date))
    }

    func testCompactChineseWeekdayLabelsPreserveTodayAndOtherLanguages() throws {
        let now = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-14"))
        let days = CampusQueryDay.options(around: now, through: 7)
        XCTAssertEqual(days.map { PlannerWeekdayLabel.text(for: $0, language: .simplifiedChinese) },
                       ["今天", "周二", "周三", "周四", "周五", "周六", "周日", "周一"])
        XCTAssertEqual(days.map { PlannerWeekdayLabel.text(for: $0, language: .simplifiedChinese, compactChinese: true) },
                       ["今天", "二", "三", "四", "五", "六", "日", "一"])
        XCTAssertEqual(days.map { PlannerWeekdayLabel.text(for: $0, language: .english, compactChinese: true) },
                       ["Today", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "Mon"])
    }

    func testPreparedForecastFilteringMatchesTheOriginalVotesWithLessRepeatWork() throws {
        let periods = Array(SlotMetadata.defaults.indices)
        let rooms: [[String: Any]] = (0..<180).reversed().map { index in
            let available = index.isMultiple(of: 3) ? periods.filter { $0 != 5 } : periods
            return ["building": "B\(index % 6)", "room": "\(100 + index)", "size": 80,
                "available_slots": available, "unavailable_slots": [Int](), "predicted_slots": periods,
                "sample_count_by_slot": periods.map { _ in 2 }, "free_count_by_slot": periods.map { available.contains($0) ? 2 : 1 }]
        }
        let data = try JSONSerialization.data(withJSONObject: ["date": "2026-12-15", "today": "2026-12-14", "campus_name": "西土城",
            "is_holiday": false, "observed_slots": [Int](), "sample_dates": ["2026-12-14"], "rooms": rooms])
        let snapshot = try JSONDecoder().decode(RoomForecastSnapshot.self, from: data)
        let buildings: Set<String> = ["B0", "B1", "B2", "B3"]
        let selection: [Set<Int>] = [[0, 1], [0, 3, 5], [5, 6, 9], Set(periods)]
        let unsorted = Array(snapshot.rooms.reversed())

        func original(_ slots: Set<Int>) -> [RoomForecastSnapshot.Room] {
            unsorted.filter { room in buildings.contains(room.building) && slots.allSatisfy { room.state(at: $0) == .free } }
                .sorted { ($0.building, $0.room) < ($1.building, $1.room) }
        }
        func prepared(_ slots: Set<Int>) -> [RoomForecastSnapshot.Room] {
            snapshot.matchingRooms(buildings: buildings, slots: slots)
        }
        for slots in selection {
            XCTAssertEqual(prepared(slots).map(\.id), original(slots).map(\.id))
        }

        let clock = ContinuousClock()
        func sample(_ filter: (Set<Int>) -> [RoomForecastSnapshot.Room]) -> (ms: Double, rows: Int) {
            let start = clock.now
            var rows = 0
            for _ in 0..<100 { for slots in selection { rows += filter(slots).count } }
            let elapsed = start.duration(to: clock.now).components
            return (Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15, rows)
        }
        let before = sample(original)
        let after = sample(prepared)
        XCTAssertEqual(after.rows, before.rows)
        XCTAssertLessThan(after.ms, before.ms)
        print("Forecast room filtering (180 rooms, 400 queries): original \(before.ms) ms, prepared \(after.ms) ms")
    }

    func testForecastRequiresPublishedTeachingWeeksAndExcludesStatutoryHolidaysAtBothEnds() throws {
        func mayRequest(_ today: String, _ date: String, holidays: Set<String> = []) throws -> Bool {
            let now = try XCTUnwrap(StrictContractDateParser.date(from: today))
            return RoomForecastQuery(campusID: "01", date: date, now: now, additionalHolidays: holidays) != nil
        }
        XCTAssertTrue(try mayRequest("2026-09-21", "2026-09-24"))
        XCTAssertTrue(try mayRequest("2026-12-14", "2026-12-21"))
        XCTAssertTrue(try mayRequest("2027-03-01", "2027-03-02"))
        XCTAssertTrue(try mayRequest("2027-06-18", "2027-06-20"))
        for (today, date) in [
            ("2026-09-20", "2026-09-21"), ("2026-09-24", "2026-09-25"), ("2026-09-27", "2026-09-28"),
            ("2026-09-30", "2026-10-01"), ("2026-10-07", "2026-10-08"), ("2026-12-31", "2027-01-03"),
            ("2027-01-03", "2027-01-04"), ("2027-01-04", "2027-01-05"), ("2027-02-28", "2027-03-01"),
            ("2027-04-02", "2027-04-03"), ("2027-04-05", "2027-04-06"), ("2027-04-30", "2027-05-05"),
            ("2027-05-05", "2027-05-06"), ("2027-06-08", "2027-06-09"), ("2027-06-09", "2027-06-10"),
            ("2027-06-20", "2027-06-21"), ("2028-12-14", "2028-12-15")
        ] {
            XCTAssertFalse(try mayRequest(today, date), "\(today) → \(date)")
        }
        XCTAssertFalse(try mayRequest("2026-12-14", "2026-12-16", holidays: ["2026-12-14"]))
        XCTAssertFalse(try mayRequest("2026-12-14", "2026-12-16", holidays: ["2026-12-16"]))
    }

    func testElapsedPeriodsUseBeijingEndTimesAndKeepTheCurrentPeriod() throws {
        let slots = SlotMetadata.defaults
        let during = try XCTUnwrap(QMplusSnapshotPolicy.utcDate("2026-12-14T00:44:59Z"))
        let firstEnd = try XCTUnwrap(QMplusSnapshotPolicy.utcDate("2026-12-14T00:45:00Z"))
        let duringSecond = try XCTUnwrap(QMplusSnapshotPolicy.utcDate("2026-12-14T01:20:00Z"))
        XCTAssertEqual(PlannerPastPeriods.elapsed(in: slots, at: during), [])
        XCTAssertEqual(PlannerPastPeriods.nextEnd(in: slots, after: during), firstEnd)
        XCTAssertEqual(PlannerPastPeriods.elapsed(in: slots, at: firstEnd), [0])
        XCTAssertEqual(PlannerPastPeriods.elapsed(in: slots, at: duringSecond), [0])
        XCTAssertEqual(PlannerPastPeriods.nextEnd(in: slots, after: duringSecond),
                       QMplusSnapshotPolicy.utcDate("2026-12-14T01:35:00Z"))
    }

    func testServiceHoursKeepMealBreaksRecurringRulesAndUnknownEstimates() async throws {
        let data = Data(#"""
        {"checkedAt":"2026-12-13T16:00:00Z","serverTime":"2026-12-13T16:30:00Z","status":"healthy",
         "published":"2026-08-19","source":"https://hq.bupt.edu.cn/info/1006/1096.htm","notices":"https://hq.bupt.edu.cn/tzgg.htm",
         "noticeReview":{"candidates":[{"title":"Temporary arrangement","url":"https://hq.bupt.edu.cn/info/1010/1234.htm",
           "published":"2026-12-10","start":"2026-12-15","end":"2026-12-15","campus":"西土城"}]},
         "campuses":[{"campus":"西土城","rows":[{"hall":"学生食堂","room":"一层","weekdaysOnly":true,"periods":[
           {"meal":"早餐","start":"07:00","end":"09:00"},{"meal":"午餐","start":"11:00","end":"13:00"}]}],
          "services":[{"category":"商铺","place":"瑞幸咖啡","aliases":"Luckin coffee","location":"商贸街",
            "hours":[{"start":"07:00","end":"20:00","days":[1,2,3,4,5],"label":"周一至周五"},
              {"start":"08:00","end":"21:00","days":[0,6],"label":"周末"}],"source":{"label":"后勤部","url":null}}]},
          {"campus":"沙河","rows":[],"services":[]}]}
        """#.utf8)
        let client = CampusPublicDataClient(load: { request in
            XCTAssertEqual(request.url?.absoluteString, "https://where-to-study.cn/api/dining-hours")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertFalse(request.httpShouldHandleCookies)
            return data
        })
        let snapshot = try await client.serviceHours()
        let campus = try XCTUnwrap(snapshot.campuses.first)
        let now = try XCTUnwrap(snapshot.serverDate)
        let dining = try XCTUnwrap(campus.entries.first)
        let shop = try XCTUnwrap(campus.entries.last)
        XCTAssertEqual(dining.periods.map(\.meal), ["早餐", "午餐"])
        XCTAssertEqual(shop.periods.count, 2)
        XCTAssertEqual(shop.periods(on: now).map(\.end), ["20:00"])
        let saturday = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-19"))
        let weekdayOnlyShop = CampusServiceSnapshot.Entry(id: "weekday", category: "商铺", title: "Shop", subtitle: "", aliases: "",
            periods: [try XCTUnwrap(shop.periods.first)], weekdaysOnly: false, selfService: false,
            reference: false, note: nil, source: nil)
        let weekend = CampusServiceHours.estimate(weekdayOnlyShop, campus: campus.campus, snapshot: snapshot,
            date: saturday, minute: 540, now: now)
        XCTAssertEqual(weekend.state, .pending)
        let selfServiceShop = CampusServiceSnapshot.Entry(id: "self-service", category: "商铺", title: "Shop", subtitle: "", aliases: "",
            periods: shop.periods, weekdaysOnly: false, selfService: true, reference: false, note: nil, source: nil)
        let overnight = CampusServiceHours.estimate(selfServiceShop, campus: campus.campus, snapshot: snapshot,
            date: now, minute: 23 * 60, now: now)
        XCTAssertEqual(overnight.state, .open)
        XCTAssertTrue(overnight.selfService)
        XCTAssertEqual(overnight.next, .init(date: "2026-12-15", time: "07:00", opens: true))
        let midnight = CampusServiceHours.estimate(selfServiceShop, campus: campus.campus, snapshot: snapshot,
            date: now, minute: 0, now: now)
        XCTAssertEqual(midnight.state, .open)
        XCTAssertTrue(midnight.selfService)
        XCTAssertEqual(midnight.next, .init(date: "2026-12-14", time: "07:00", opens: true))
        let businessHours = CampusServiceHours.estimate(selfServiceShop, campus: campus.campus, snapshot: snapshot,
            date: now, minute: 7 * 60, now: now)
        XCTAssertEqual(businessHours, .init(state: .open, next: .init(date: "2026-12-14", time: "20:00", opens: false)))

        let scale = CampusServiceHours.TimelineScale(campus: campus, matches: [dining, shop])
        XCTAssertEqual(scale.start, 360)
        XCTAssertEqual(scale.ticks, [360, 600, 840, 1080, 1440])
        XCTAssertEqual(scale.position(360), 0)
        XCTAssertEqual(scale.position(900), 0.5)
        XCTAssertEqual(scale.position(1440), 1)
        XCTAssertFalse(scale.contains(359))
        let earlyPeriod = CampusServiceSnapshot.Period(start: "05:30", end: "24:00", meal: nil, label: nil, days: nil)
        let earlyRow = CampusServiceSnapshot.DiningRoom(hall: "Early hall", room: "Room", weekdaysOnly: false, periods: [earlyPeriod])
        let earlyCampus = CampusServiceSnapshot.Campus(campus: campus.campus, rows: campus.rows + [earlyRow], services: campus.services)
        let earlyScale = CampusServiceHours.TimelineScale(campus: earlyCampus, matches: [shop])
        XCTAssertEqual(earlyScale.start, 300)
        XCTAssertEqual(earlyScale.position(300), 0)
        XCTAssertEqual(earlyScale.position(1440), 1)
        XCTAssertTrue(CampusServiceHours.isActive(earlyPeriod, minute: 1439))
        XCTAssertFalse(CampusServiceHours.isActive(earlyPeriod, minute: 1440))
        let fullDayScale = CampusServiceHours.TimelineScale(campus: campus, matches: [selfServiceShop])
        XCTAssertEqual(fullDayScale.start, 0)
        XCTAssertEqual(fullDayScale.ticks, [0, 360, 720, 1080, 1440])
        XCTAssertEqual(fullDayScale.position(720), 0.5)
        XCTAssertEqual(fullDayScale.tickLabelIndices(trackWidth: 320, labelWidths: Array(repeating: 30, count: 5)), [0, 1, 2, 3, 4])
        // The first and last labels are aligned to their edges, so a center-to-center test would miss these collisions.
        XCTAssertEqual(fullDayScale.tickLabelIndices(trackWidth: 320, labelWidths: Array(repeating: 60, count: 5)), [0, 2, 4])
        XCTAssertEqual(fullDayScale.tickLabelIndices(trackWidth: 130, labelWidths: Array(repeating: 60, count: 5)), [0, 4])
        XCTAssertEqual(fullDayScale.tickLabelIndices(trackWidth: 100, labelWidths: Array(repeating: 60, count: 5)), [4])
        XCTAssertEqual(CampusServiceHours.clockText(1440), "24:00")
        XCTAssertTrue(CampusServiceHours.isActive(dining.periods[0], minute: 420))
        XCTAssertFalse(CampusServiceHours.isActive(dining.periods[0], minute: 540))
        XCTAssertEqual(shop.periods(on: saturday).map(\.start), ["08:00"])
        XCTAssertFalse(dining.serves(on: saturday))
        XCTAssertTrue(CampusServiceHours.matches(dining, campus: campus.campus, category: "食堂", query: "海淀 1F"))
        XCTAssertTrue(CampusServiceHours.matches(shop, campus: campus.campus, category: "商铺", query: "LUCKIN"))
        XCTAssertFalse(CampusServiceHours.matches(shop, campus: campus.campus, category: "食堂", query: "coffee"))

        func estimate(_ date: Date, _ minute: Int, serverNow: Date) -> CampusServiceHours.Estimate {
            CampusServiceHours.estimate(dining, campus: campus.campus, snapshot: snapshot, date: date, minute: minute, now: serverNow)
        }
        XCTAssertEqual(estimate(now, 8 * 60, serverNow: now), .init(state: .open, next: .init(date: "2026-12-14", time: "09:00", opens: false)))
        XCTAssertEqual(estimate(now, 9 * 60, serverNow: now), .init(state: .closed, next: .init(date: "2026-12-14", time: "11:00", opens: true)))
        XCTAssertEqual(estimate(now, 15 * 60, serverNow: now), .init(state: .closed, next: nil))
        XCTAssertEqual(estimate(now, 8 * 60, serverNow: now.addingTimeInterval(14_400)).state, .pending)
        let adjusted = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-15"))
        XCTAssertEqual(estimate(adjusted, 8 * 60, serverNow: now).state, .pending)
        let holiday = try XCTUnwrap(StrictContractDateParser.date(from: "2027-01-01"))
        XCTAssertEqual(estimate(holiday, 8 * 60, serverNow: now).state, .pending)
        let dragonBoat = try XCTUnwrap(StrictContractDateParser.date(from: "2027-06-09"))
        let previousDay = try XCTUnwrap(StrictContractDateParser.date(from: "2027-06-08"))
        XCTAssertEqual(CampusServiceHours.estimate(shop, campus: campus.campus, snapshot: snapshot,
            date: dragonBoat, minute: 12 * 60, now: now).state, .pending)
        XCTAssertEqual(CampusServiceHours.estimate(shop, campus: campus.campus, snapshot: snapshot,
            date: previousDay, minute: 12 * 60, now: now).state, .open)
        XCTAssertEqual(CampusServiceHours.minute("24:00"), 1440)
        XCTAssertNil(CampusServiceHours.minute("24:01"))
    }

    func testServiceHoursClockRefreshesAfterTheServerMinuteBoundary() {
        let date = Date(timeIntervalSince1970: 120.0)
        XCTAssertEqual(CampusServiceHours.nextMinuteDelay(from: date), 60.08, accuracy: 0.001)
        XCTAssertEqual(CampusServiceHours.nextMinuteDelay(from: date.addingTimeInterval(-0.25)), 0.33, accuracy: 0.001)
        XCTAssertEqual(CampusServiceHours.nextMinuteDelay(from: date.addingTimeInterval(0.25)), 59.83, accuracy: 0.001)
    }

    func testForecastUsesOnlyMatchingFutureCampusDateAndDistinguishesTiesAndMissingEvidence() async throws {
        let now = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-14"))
        let query = try XCTUnwrap(RoomForecastQuery(campusID: "01", date: "2026-12-21", now: now))
        XCTAssertNil(RoomForecastQuery(campusID: "01", date: "2026-12-14", now: now))
        XCTAssertNil(RoomForecastQuery(campusID: "01", date: "2026-12-22", now: now))
        XCTAssertNil(RoomForecastQuery(campusID: "anything", date: "2026-12-20", now: now))
        let body = #"""
        {"date":"2026-12-21","today":"2026-12-14","campus_name":"西土城","is_holiday":false,"observed_slots":[],
         "sample_dates":["2026-12-14","2026-12-07"],"rooms":[{"building":"教2","room":"201","size":180,
         "available_slots":[0],"unavailable_slots":[2],"predicted_slots":[0,1,2,3],
         "sample_count_by_slot":[2,2,2,0,0,0,0,0,0,0,0,0,0,0],"free_count_by_slot":[2,1,0,0,0,0,0,0,0,0,0,0,0,0]}]}
        """#
        let client = CampusPublicDataClient(load: { request in
            let url = try XCTUnwrap(request.url)
            let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(url.host, "where-to-study.cn")
            XCTAssertEqual(url.path, "/api/classrooms/forecast")
            XCTAssertEqual(parameters, [.init(name: "campus", value: "西土城"), .init(name: "date", value: "2026-12-21")])
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return Data(body.utf8)
        })
        let forecast = try await client.roomForecast(for: query)
        let room = try XCTUnwrap(forecast.rooms.first)
        XCTAssertEqual(forecast.matchingRooms(buildings: ["教2"], slots: [0]).map(\.id), [room.id])
        XCTAssertTrue(forecast.matchingRooms(buildings: ["教3"], slots: [0]).isEmpty)
        XCTAssertTrue(forecast.matchingRooms(buildings: ["教2"], slots: [0, 1]).isEmpty)
        XCTAssertEqual([0, 1, 2, 3].map(room.state(at:)), [.free, .unknown, .occupied, .unknown])

        let wrongCampus = CampusPublicDataClient(load: { _ in Data(body.replacingOccurrences(of: "西土城", with: "沙河").utf8) })
        do {
            _ = try await wrongCampus.roomForecast(for: query)
            XCTFail("A forecast for the other campus must be rejected")
        } catch let error as URLError { XCTAssertEqual(error.code, .cannotParseResponse) }

        let emptyClient = CampusPublicDataClient(load: { _ in
            Data(#"{"date":"2026-12-21","today":"2026-12-14","campus_name":"西土城","is_holiday":false,"observed_slots":[],"sample_dates":[],"rooms":[]}"#.utf8)
        })
        let empty = try await emptyClient.roomForecast(for: query)
        XCTAssertTrue(empty.rooms.isEmpty)
        XCTAssertTrue(empty.sampleDates.isEmpty)
    }
}

private final class ForecastCacheClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ date: Date) { value = date }
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

private actor ForecastCacheResponses {
    private struct Request: Equatable {
        let date: String
        let campus: String
        let today: String
    }
    private var today = "2026-12-14"
    private var requests: [Request] = []
    private var hold = Set<String>()
    private var pending = [String: CheckedContinuation<Void, Never>]()
    private var failures = Set<String>()

    func setToday(_ date: String) { today = date }
    func holdNext(_ date: String) { hold.insert(date) }
    func failNext(_ date: String) { failures.insert(date) }
    func release(_ date: String) { pending.removeValue(forKey: date)?.resume() }
    func count(_ query: RoomForecastQuery) -> Int {
        requests.filter { $0 == .init(date: query.date, campus: query.campus, today: query.today) }.count
    }

    func load(_ request: URLRequest) async throws -> Data {
        let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems
        let campus = try XCTUnwrap(items?.first(where: { $0.name == "campus" })?.value)
        let date = try XCTUnwrap(items?.first(where: { $0.name == "date" })?.value)
        let responseToday = today
        requests.append(.init(date: date, campus: campus, today: responseToday))
        if failures.remove(date) != nil { throw URLError(.notConnectedToInternet) }
        if hold.remove(date) != nil { await withCheckedContinuation { pending[date] = $0 } }
        return try JSONSerialization.data(withJSONObject: ["date": date, "today": responseToday, "campus_name": campus,
            "is_holiday": date == "2026-12-19", "sample_dates": [String](), "observed_slots": [Int](), "rooms": [[String: Any]]()])
    }
}
