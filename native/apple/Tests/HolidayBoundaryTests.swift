import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#elseif os(iOS)
@testable import WhereToStudyiOS
#endif

final class HolidayBoundaryTests: XCTestCase {
    func testEmptyNameAndInvalidDateAreRejectedBeforeUnknownTypeIsSkipped() {
        assertParserRejects(
            source(dates: #"[{"date":"2026-01-01","name":"  ","type":"future-type"}]"#),
            message: "节假日名称不能为空。"
        )
        assertParserRejects(
            source(dates: #"[{"date":"invalid","name":"测试","type":"future-type"}]"#),
            message: "节假日数据日期格式不正确。"
        )
    }

    func testEmptyAndAllUnknownResponsesAreRejected() {
        assertParserRejects(
            source(dates: "[]"),
            message: "节假日数据没有可识别的法定节假日或调休记录。"
        )
        assertParserRejects(
            source(dates: #"[{"date":"2026-01-01","name":"测试","type":"future-type"}]"#),
            message: "节假日数据没有可识别的法定节假日或调休记录。"
        )
    }

    func testTransportMetadataUsesLicensedHTTPSSource() {
        XCTAssertEqual(
            HolidayDefaults.source,
            "https://unpkg.com/holiday-calendar@1.5.0/data/CN"
        )
        XCTAssertEqual(HolidayDefaults.source(for: 2000), HolidayDefaults.source)
        XCTAssertEqual(HolidayDefaults.source(for: 2027), HolidayDefaults.source)
        XCTAssertEqual(HolidayDefaults.source(for: 2028),
                       "https://unpkg.com/holiday-calendar@latest/data/CN")
    }

    func testLatestRedirectAllowsOnlyUnauthenticatedHTTPSOnTheSameHost() throws {
        let requestURL = try XCTUnwrap(URL(string: "\(HolidayDefaults.latestSource)/2028.json"))
        let redirected = try XCTUnwrap(URL(string: "/holiday-calendar@1.5.1/data/CN/2028.json",
                                          relativeTo: requestURL)).absoluteURL
        let response = try XCTUnwrap(HTTPURLResponse(url: requestURL, statusCode: 302, httpVersion: nil,
            headerFields: ["Location": "/holiday-calendar@1.5.1/data/CN/2028.json"]))
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: requestURL)
        HolidayRedirectDelegate().urlSession(session, task: task, willPerformHTTPRedirection: response,
                                            newRequest: URLRequest(url: redirected)) { request in
            XCTAssertEqual(request?.url, redirected)
        }
        for address in ["http://unpkg.com/a", "https://unpkg.com:444/a", "https://unpkg.com.example.org/a",
                        "https://name:password@unpkg.com/a", "https://other.example/a"] {
            let target = try XCTUnwrap(URL(string: address))
            HolidayRedirectDelegate().urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                newRequest: URLRequest(url: target)) { request in
                XCTAssertNil(request, address)
            }
        }
    }

    func testRejectedRemotePayloadDoesNotReplaceValidCache() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cached = snapshot(
            source: "cached-source",
            fetchedAt: "2026-01-01T00:00:00Z",
            items: [HolidayItem(date: "2026-01-01", name: "缓存假期", type: "holiday")]
        )
        try store.save(cached)
        let originalData = try Data(contentsOf: cacheURL(in: directory, year: 2026))

        XCTAssertThrowsError(try parse(source(dates: "[]")))

        XCTAssertEqual(try store.load(year: 2026), cached)
        XCTAssertEqual(try Data(contentsOf: cacheURL(in: directory, year: 2026)), originalData)
    }

    func test2026OfflineFallbackMatchesContractAndRustDataset() throws {
        let fallback = try XCTUnwrap(HolidayOfflineFallback.snapshot(
            year: 2026,
            fetchedAt: "2026-01-05T08:00:00+08:00"
        ))

        XCTAssertEqual(fallback.year, 2026)
        XCTAssertEqual(
            fallback.source,
            "https://www.gov.cn/yaowen/liebiao/202511/content_7047099.htm"
        )
        XCTAssertEqual(fallback.items.count, 39)
        XCTAssertEqual(fallback.items.first, HolidayItem(
            date: "2026-01-01",
            name: "元旦",
            type: "holiday"
        ))
        XCTAssertTrue(fallback.items.contains(HolidayItem(
            date: "2026-02-28",
            name: "春节补班",
            type: "workday"
        )))
        XCTAssertTrue(fallback.items.contains(HolidayItem(
            date: "2026-10-07",
            name: "国庆节",
            type: "holiday"
        )))
        XCTAssertEqual(fallback.items.last, HolidayItem(
            date: "2026-10-10",
            name: "国庆节补班",
            type: "workday"
        ))

        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.save(fallback)
        XCTAssertEqual(try store.load(year: 2026), fallback)
        XCTAssertNil(HolidayOfflineFallback.snapshot(year: 2025))
        XCTAssertNil(HolidayOfflineFallback.snapshot(year: 2028))
    }

    func test2027OfflineFallbackHasOfficialCoverageAndDoesNotPretendToBeFetched() throws {
        let fallback = try XCTUnwrap(HolidayOfflineFallback.snapshot(year: 2027))
        XCTAssertEqual(fallback.source, "https://www.gov.cn/zhengce/zhengceku/202611/content_7085102.htm")
        XCTAssertTrue(fallback.fetchedAt.isEmpty)
        let holidays = Set(fallback.items.filter { $0.type == "holiday" }.map(\.date))
        let workdays = Set(fallback.items.filter { $0.type == "workday" }.map(\.date))
        XCTAssertEqual(holidays.count, 29)
        XCTAssertTrue(["2027-01-03", "2027-02-05", "2027-02-13", "2027-04-05", "2027-05-05",
                       "2027-06-09", "2027-09-15", "2027-10-07"].allSatisfy(holidays.contains))
        XCTAssertEqual(workdays, ["2027-01-31", "2027-02-14", "2027-05-08", "2027-09-26", "2027-10-09"])
        XCTAssertTrue(HolidayAnnualCoverage.isComplete(fallback))
        let partial = snapshot(year: 2027, items: [fallback.items[0]])
        XCTAssertFalse(HolidayDisplayLogic.isUsable(partial))
        let tomorrow = try XCTUnwrap(StrictContractDateParser.date(from: "2027-01-03"))
        XCTAssertEqual(HolidayDisplayLogic.dayStatus(on: tomorrow, snapshot: partial), .holiday)

        let recent = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T00:00:00Z"))
        let oldSource = snapshot(year: 2027, source: HolidayDefaults.legacySource,
                                 fetchedAt: "2026-12-28T00:00:00Z", items: fallback.items)
        let fresh = snapshot(year: 2027, fetchedAt: oldSource.fetchedAt, items: fallback.items)
        XCTAssertFalse(HolidayDisplayLogic.isUsable(oldSource))
        let offline2026 = try XCTUnwrap(HolidayOfflineFallback.snapshot(year: 2026))
        let legacy2026 = snapshot(year: 2026, source: HolidayDefaults.legacySource, items: offline2026.items)
        XCTAssertTrue(HolidayDisplayLogic.isUsable(legacy2026))
        XCTAssertFalse(HolidayDisplayLogic.isFresh(oldSource, now: recent))
        XCTAssertFalse(HolidayDisplayLogic.isFresh(fallback, now: recent))
        XCTAssertTrue(HolidayDisplayLogic.isFresh(fresh, now: recent))
        XCTAssertFalse(HolidayDisplayLogic.isFresh(fresh, now: recent.addingTimeInterval(7 * 86_400 + 1)))
    }

    func testModernCoverageRequiresElevenDistinctRestDaysAndThreeAnchorDates() throws {
        let dates = ["01-01", "02-10", "02-11", "02-12", "02-13", "02-14",
                     "05-01", "05-02", "10-01", "10-02", "10-03"]
        let days = dates.map { HolidayItem(date: "2028-\($0)", name: "测试", type: "holiday") }
        let complete = snapshot(year: 2028, source: HolidayDefaults.latestSource, items: days)
        XCTAssertTrue(HolidayAnnualCoverage.isComplete(complete))
        XCTAssertTrue(HolidayDisplayLogic.isUsable(complete))
        XCTAssertFalse(HolidayAnnualCoverage.isComplete(snapshot(year: 2028, items: Array(days.dropLast()))))
        XCTAssertFalse(HolidayAnnualCoverage.isComplete(snapshot(year: 2028, items: days + [days[0]])))
        XCTAssertFalse(HolidayAnnualCoverage.isComplete(snapshot(year: 2028, items: days + [
            HolidayItem(date: days[0].date, name: "冲突", type: "workday")
        ])))
        let lacksAnchor = Array(days.dropFirst()) + [HolidayItem(date: "2028-01-02", name: "测试", type: "holiday")]
        XCTAssertFalse(HolidayAnnualCoverage.isComplete(snapshot(year: 2028, items: lacksAnchor)))
        let newYear = try XCTUnwrap(StrictContractDateParser.date(from: "2028-01-01"))
        XCTAssertEqual(HolidayDisplayLogic.dayStatus(on: newYear, snapshot: nil), .unknown)
        XCTAssertEqual(HolidayDisplayLogic.dayStatus(on: newYear, snapshot: complete), .holiday)
        for source in ["https://others.example/holidays", HolidayDefaults.source, HolidayDefaults.legacySource,
                       HolidayOfflineFallback.source2027, DeviceCalendarHolidayLogic.sourceLabel, "review-demo"] {
            let forged = snapshot(year: 2028, source: source, items: days)
            XCTAssertTrue(HolidayAnnualCoverage.isComplete(forged), source)
            XCTAssertFalse(HolidayDisplayLogic.isUsable(forged), source)
            XCTAssertEqual(HolidayDisplayLogic.dayStatus(on: newYear, snapshot: forged), .unknown, source)
        }
    }

    func testBeijingRolloverAndPerYearRetryLimits() throws {
        let clock = ISO8601DateFormatter()
        let before = try XCTUnwrap(clock.date(from: "2026-12-31T15:59:59Z"))
        let after = before.addingTimeInterval(1)
        XCTAssertEqual(HolidayDefaults.currentAndNextYears(on: before), [2026, 2027])
        XCTAssertEqual(HolidayDefaults.currentAndNextYears(on: after), [2027, 2028])
        var loads = HolidayLoadState()
        let failed = try XCTUnwrap(loads.begin(year: 2027, now: before))
        loads.recordFailure(year: 2027, token: failed, now: before, interval: HolidayDefaults.retryInterval)
        loads.finish(year: 2027, token: failed)
        XCTAssertNil(loads.begin(year: 2027, now: after))
        let future = try XCTUnwrap(loads.begin(year: 2028, now: after))
        loads.recordFailure(year: 2028, token: future, now: after, interval: HolidayDefaults.unpublishedRetryInterval)
        loads.finish(year: 2028, token: future)
        XCTAssertNotNil(loads.begin(year: 2027, now: before.addingTimeInterval(3_600)))
        XCTAssertNil(loads.begin(year: 2028, now: after.addingTimeInterval(86_399)))
        XCTAssertNotNil(loads.begin(year: 2028, now: after.addingTimeInterval(86_400)))
    }

    func testMismatchedYearAndMalformedEnvelopeAreRejected() {
        assertParserRejects(
            #"{"year":2025,"region":"CN","dates":[]}"#,
            message: "节假日数据年份与请求不一致。"
        )
        assertParserRejects(
            #"{"year":2026,"region":"CN","dates":{}}"#,
            message: "节假日数据格式不正确。"
        )
        assertParserRejects(
            source(dates: #"[{"date":"2025-12-31","name":"跨年","type":"public_holiday"}]"#),
            message: "节假日数据包含其他年份的日期。"
        )
    }

    func testHolidayStoreRoundTripsMaximumContractValues() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = String(repeating: "n", count: HolidaySourceLimits.maximumNameLength)
        let item = HolidayItem(date: "2026-01-01", name: name, type: "holiday")
        let expected = snapshot(
            source: String(repeating: "s", count: 512),
            fetchedAt: "2026-01-05T00:00:00Z",
            items: Array(repeating: item, count: HolidaySourceLimits.maximumExpandedItems)
        )

        try store.save(expected)

        XCTAssertEqual(try store.load(year: 2026), expected)
        let size = try Data(contentsOf: cacheURL(in: directory, year: 2026)).count
        XCTAssertLessThanOrEqual(size, HolidaySourceLimits.maximumPayloadBytes)
    }

    func testHolidayStoreAcceptsSupportedYearBoundaries() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        for year in [HolidayDefaults.supportedYears.lowerBound, HolidayDefaults.supportedYears.upperBound] {
            let expected = snapshot(
                year: year,
                items: [HolidayItem(date: "\(year)-01-01", name: "边界", type: "workday")]
            )
            try store.save(expected)
            XCTAssertEqual(try store.load(year: year), expected)
        }
    }

    func testHolidayStoreRejectsInvalidRequestedAndSnapshotYears() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        assertError(
            message: "节假日年份不在支持范围内。",
            expression: { try store.load(year: 1899) }
        )
        assertError(
            message: "节假日年份不在支持范围内。",
            expression: { try store.load(year: 2101) }
        )
        assertSaveRejects(
            snapshot(year: 1899, items: []),
            store: store,
            message: "本地节假日缓存的年份不在支持范围内。"
        )
        assertSaveRejects(
            snapshot(year: 2101, items: []),
            store: store,
            message: "本地节假日缓存的年份不在支持范围内。"
        )

        var mismatched = validRoot
        mismatched["year"] = 2025
        try writeCache(mismatched, to: directory, requestedYear: 2026)
        assertError(
            message: "本地节假日缓存年份与请求不一致。",
            expression: { try store.load(year: 2026) }
        )
    }

    func testHolidayStoreRejectsContractViolationsOnSave() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let validItem = HolidayItem(date: "2026-01-01", name: "测试", type: "holiday")

        let cases: [(HolidaysSnapshot, String)] = [
            (snapshot(source: " "), "本地节假日缓存的数据源不正确。"),
            (snapshot(source: String(repeating: "s", count: 513)), "本地节假日缓存的数据源不正确。"),
            (snapshot(fetchedAt: "2026-01-05T08:00:00.1+08:00"), "本地节假日缓存的获取时间不正确。"),
            (snapshot(fetchedAt: String(repeating: "x", count: 65)), "本地节假日缓存的获取时间不正确。"),
            (snapshot(fetchedAt: "2026-02-30T08:00:00+08:00"), "本地节假日缓存的获取时间不正确。"),
            (snapshot(fetchedAt: "2026-01-05T24:00:00+08:00"), "本地节假日缓存的获取时间不正确。"),
            (snapshot(fetchedAt: "2026-01-05T08:00:00+24:00"), "本地节假日缓存的获取时间不正确。"),
            (
                snapshot(items: Array(
                    repeating: validItem,
                    count: HolidaySourceLimits.maximumExpandedItems + 1
                )),
                "本地节假日缓存的条目数量超过限制。"
            ),
            (
                snapshot(items: [HolidayItem(date: "2026-02-30", name: "测试", type: "holiday")]),
                "本地节假日缓存的日期不正确。"
            ),
            (
                snapshot(items: [HolidayItem(date: "2025-12-31", name: "测试", type: "holiday")]),
                "本地节假日缓存包含其他年份的日期。"
            ),
            (
                snapshot(items: [HolidayItem(date: "2026-01-01", name: "  ", type: "holiday")]),
                "本地节假日缓存的名称不正确。"
            ),
            (
                snapshot(items: [HolidayItem(
                    date: "2026-01-01",
                    name: String(repeating: "节", count: HolidaySourceLimits.maximumNameLength + 1),
                    type: "holiday"
                )]),
                "本地节假日缓存的名称不正确。"
            ),
            (
                snapshot(items: [HolidayItem(date: "2026-01-01", name: "测试", type: "workingday")]),
                "本地节假日缓存的类型不正确。"
            )
        ]

        for (invalidSnapshot, message) in cases {
            assertSaveRejects(invalidSnapshot, store: store, message: message)
        }
    }

    func testHolidayStoreRejectsContractViolationsOnLoad() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let validItem = validItemRoot

        var cases = [(Any, String)]()
        var root = validRoot
        root["source"] = " "
        cases.append((root, "本地节假日缓存的数据源不正确。"))
        root = validRoot
        root["source"] = String(repeating: "s", count: 513)
        cases.append((root, "本地节假日缓存的数据源不正确。"))
        root = validRoot
        root["fetched_at"] = "2026-01-05T08:00:00.1+08:00"
        cases.append((root, "本地节假日缓存的获取时间不正确。"))
        root = validRoot
        root["fetched_at"] = String(repeating: "x", count: 65)
        cases.append((root, "本地节假日缓存的获取时间不正确。"))
        root = validRoot
        root["fetched_at"] = "2026-02-30T08:00:00+08:00"
        cases.append((root, "本地节假日缓存的获取时间不正确。"))
        root = validRoot
        root["fetched_at"] = "2026-01-05T24:00:00+08:00"
        cases.append((root, "本地节假日缓存的获取时间不正确。"))
        root = validRoot
        root["fetched_at"] = "2026-01-05T08:00:00+24:00"
        cases.append((root, "本地节假日缓存的获取时间不正确。"))
        root = validRoot
        root["items"] = Array(repeating: validItem, count: HolidaySourceLimits.maximumExpandedItems + 1)
        cases.append((root, "本地节假日缓存的条目数量超过限制。"))
        root = validRoot
        root["items"] = [["date": "2026-02-30", "name": "测试", "type": "holiday"]]
        cases.append((root, "本地节假日缓存的日期不正确。"))
        root = validRoot
        root["items"] = [["date": "2025-12-31", "name": "测试", "type": "holiday"]]
        cases.append((root, "本地节假日缓存包含其他年份的日期。"))
        root = validRoot
        root["items"] = [["date": "2026-01-01", "name": " ", "type": "holiday"]]
        cases.append((root, "本地节假日缓存的名称不正确。"))
        root = validRoot
        root["items"] = [[
            "date": "2026-01-01",
            "name": String(repeating: "节", count: HolidaySourceLimits.maximumNameLength + 1),
            "type": "holiday"
        ]]
        cases.append((root, "本地节假日缓存的名称不正确。"))
        root = validRoot
        root["items"] = [["date": "2026-01-01", "name": "测试", "type": "workingday"]]
        cases.append((root, "本地节假日缓存的类型不正确。"))

        for (object, message) in cases {
            try writeCache(object, to: directory, requestedYear: 2026)
            assertError(message: message, expression: { try store.load(year: 2026) })
        }
    }

    func testHolidayStoreRejectsUnknownRootAndItemFields() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        var root = validRoot
        root["unexpected"] = true
        try writeCache(root, to: directory, requestedYear: 2026)
        assertError(
            message: "本地节假日缓存字段不正确。",
            expression: { try store.load(year: 2026) }
        )

        var item = validItemRoot
        item["unexpected"] = true
        root = validRoot
        root["items"] = [item]
        try writeCache(root, to: directory, requestedYear: 2026)
        assertError(
            message: "本地节假日缓存的条目字段不正确。",
            expression: { try store.load(year: 2026) }
        )
    }

    private func parse(_ value: String) throws -> HolidaysSnapshot {
        try HolidaySourceParser.parse(
            data: Data(value.utf8),
            year: 2026,
            source: HolidayDefaults.source,
            fetchedAt: "2026-01-05T08:00:00+08:00"
        )
    }

    private func source(dates: String) -> String {
        #"{"year":2026,"region":"CN","dates":\#(dates)}"#
    }

    private func assertParserRejects(
        _ value: String,
        message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try parse(value), file: file, line: line) { error in
            XCTAssertEqual(error.localizedDescription, message, file: file, line: line)
        }
    }

    private func snapshot(
        year: Int = 2026,
        source: String = HolidayDefaults.source,
        fetchedAt: String = "2026-01-05T08:00:00+08:00",
        items: [HolidayItem]? = nil
    ) -> HolidaysSnapshot {
        HolidaysSnapshot(
            year: year,
            source: source,
            fetchedAt: fetchedAt,
            items: items ?? [HolidayItem(date: "2026-01-01", name: "测试", type: "holiday")]
        )
    }

    private var validRoot: [String: Any] {
        [
            "year": 2026,
            "source": HolidayDefaults.source,
            "fetched_at": "2026-01-05T08:00:00+08:00",
            "items": [validItemRoot]
        ]
    }

    private var validItemRoot: [String: Any] {
        ["date": "2026-01-01", "name": "测试", "type": "holiday"]
    }

    private func makeStore() throws -> (FileHolidayStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (FileHolidayStore(directoryURL: directory), directory)
    }

    private func cacheURL(in directory: URL, year: Int) -> URL {
        directory.appendingPathComponent("holidays_\(year).json", isDirectory: false)
    }

    private func writeCache(_ object: Any, to directory: URL, requestedYear: Int) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: cacheURL(in: directory, year: requestedYear), options: .atomic)
    }

    private func assertSaveRejects(
        _ snapshot: HolidaysSnapshot,
        store: FileHolidayStore,
        message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertError(
            message: message,
            file: file,
            line: line,
            expression: { try store.save(snapshot) }
        )
    }

    private func assertError<T>(
        message: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        expression: () throws -> T
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            XCTAssertEqual(error.localizedDescription, message, file: file, line: line)
        }
    }
}
