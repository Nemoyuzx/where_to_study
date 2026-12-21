import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#elseif os(iOS)
@testable import WhereToStudyiOS
#endif

final class DailyInfoClientTests: XCTestCase {
    @MainActor
    func testSwitchingBackToCampusDuringWeatherRequestStillReceivesWeather() async throws {
        let client = ControlledWeatherClient()
        let store = DailyInfoStore(client: client)
        let date = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-21"))
        let xitucheng = CampusWeatherQuery(campusID: "01", now: date, sampleMode: false)
        let shahe = CampusWeatherQuery(campusID: "04", now: date, sampleMode: false)

        let firstSelection = Task { await store.loadWeather(xitucheng) }
        await client.waitUntilStarted(1)
        firstSelection.cancel()
        let otherSelection = Task { await store.loadWeather(shahe) }
        await client.waitUntilStarted(2)
        await client.release(2)
        await otherSelection.value
        XCTAssertEqual(store.weather(for: shahe)?.currentTemperature, 28)

        var newSelectionStarted = false
        let newSelection = Task {
            newSelectionStarted = true
            await store.loadWeather(xitucheng)
        }
        while !newSelectionStarted { await Task.yield() }
        await client.release(1)
        await firstSelection.value
        await newSelection.value
        XCTAssertEqual(store.weather(for: xitucheng)?.currentTemperature, 27)
        XCTAssertNil(store.weatherError(for: xitucheng))
        let requests = await client.requestCount
        XCTAssertEqual(requests, 2, "Returning to a pending campus joins the first request.")
    }

    @MainActor
    func testWeatherCacheRefreshesOnTheNextDayAndIgnoresOlderResponses() async throws {
        let client = ControlledWeatherClient(ignoresCancellation: true, responseDates: [
            ["2026-12-21", "2026-12-22"],
            ["2026-12-22", "2026-12-23"],
            ["2026-12-22", "2026-12-23"]
        ])
        let store = DailyInfoStore(client: client)
        let firstDate = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-21"))
        let nextDate = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-22"))
        let firstDay = CampusWeatherQuery(campusID: "01", now: firstDate, sampleMode: false)
        let nextDay = CampusWeatherQuery(campusID: "01", now: nextDate, sampleMode: false)
        let first = Task { await store.loadWeather(firstDay) }
        await client.waitUntilStarted(1)
        let next = Task { await store.loadWeather(nextDay) }
        await client.waitUntilStarted(2)
        await client.release(2)
        await next.value
        await client.release(1)
        await first.value

        XCTAssertNil(store.weather(for: firstDay))
        XCTAssertNil(store.weatherError(for: firstDay))
        XCTAssertEqual(store.weather(for: nextDay)?.currentTemperature, 28)
        await store.loadWeather(nextDay)
        let cachedRequests = await client.requestCount
        XCTAssertEqual(cachedRequests, 2)
        await store.loadWeather(nextDay, force: true)
        XCTAssertEqual(store.weather(for: nextDay)?.currentTemperature, 29)
    }

    @MainActor
    func testWeatherRejectsYesterdayAndTodayAsTheNewDaysAndAllowsRetry() async throws {
        let client = ControlledWeatherClient(responseDates: [
            ["2026-12-21", "2026-12-22"],
            ["2026-12-21", "2026-12-22"],
            ["2026-12-22", "2026-12-23"]
        ])
        let store = DailyInfoStore(client: client)
        let firstDate = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-21"))
        let nextDate = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-22"))
        let firstDay = CampusWeatherQuery(campusID: "01", now: firstDate, sampleMode: false)
        let nextDay = CampusWeatherQuery(campusID: "01", now: nextDate, sampleMode: false)

        let first = Task { await store.loadWeather(firstDay) }
        await client.waitUntilStarted(1)
        await client.release(1)
        await first.value
        XCTAssertEqual(store.weather(for: firstDay)?.days.map(\.date), ["2026-12-21", "2026-12-22"])

        let stale = Task { await store.loadWeather(nextDay) }
        await client.waitUntilStarted(2)
        await client.release(2)
        await stale.value
        XCTAssertNil(store.weather(for: firstDay))
        XCTAssertNil(store.weather(for: nextDay))
        XCTAssertNotNil(store.weatherError(for: nextDay))
        XCTAssertFalse(store.isWeatherLoading(nextDay))

        await store.loadWeather(nextDay, force: true)
        XCTAssertEqual(store.weather(for: nextDay)?.days.map(\.date), ["2026-12-22", "2026-12-23"])
        XCTAssertNil(store.weatherError(for: nextDay))
    }

    @MainActor
    func testSampleWeatherUsesTheRequestedCurrentDay() async throws {
        let store = DailyInfoStore()
        let date = try XCTUnwrap(StrictContractDateParser.date(from: "2026-12-21"))
        let query = CampusWeatherQuery(campusID: "01", now: date, sampleMode: true)
        await store.loadWeather(query)
        XCTAssertEqual(store.weather(for: query)?.days.map(\.date), ["2026-12-21", "2026-12-22"])
    }

    func testWeatherParserKeepsTodayAndTomorrow() throws {
        let data = Data(#"""
        {
          "district":"海淀区",
          "weather":"多云",
          "temperature":27.4,
          "report_time":"8 分钟前发布",
          "forecast":[
            {"date":"2026-08-22","week":"星期六","temp_max":32.6,"temp_min":22.6,"weather_day":"雷阵雨","weather_night":"雷阵雨","pop":59.6},
            {"date":"2026-08-23","week":"星期日","temp_max":33,"temp_min":23,"weather_day":"多云","weather_night":"多云","pop":20},
            {"date":"2026-08-24","week":"星期一","temp_max":30,"temp_min":22,"weather_day":"晴","weather_night":"晴","pop":0}
          ]
        }
        """#.utf8)

        let parsed = try UAPIDailyInfoClient.parseWeather(
            data: data,
            campusID: "01",
            campusName: "西土城"
        )

        XCTAssertEqual(parsed.district, "海淀区")
        XCTAssertEqual(parsed.currentTemperature, 27)
        XCTAssertEqual(parsed.days.count, 2)
        XCTAssertEqual(parsed.days.last?.date, "2026-08-23")
        XCTAssertEqual(parsed.days.first?.temperatureMaximum, 33)
        XCTAssertEqual(parsed.days.first?.temperatureMinimum, 23)
        XCTAssertEqual(parsed.days.first?.precipitationProbability, 60)
    }

    func testAlmanacParserValidatesRequestedDate() throws {
        let data = Data(#"""
        {
          "datetime":"2026-08-22 12:00:00",
          "weekday_cn":"星期六",
          "lunar_month_cn":"七月",
          "lunar_day_cn":"初十",
          "ganzhi_year":"丙午",
          "ganzhi_month":"丙申",
          "ganzhi_day":"戊辰",
          "zodiac":"马"
        }
        """#.utf8)

        let parsed = try UAPIDailyInfoClient.parseAlmanac(
            data: data,
            requestedDate: "2026-08-22"
        )
        XCTAssertEqual(parsed.lunarDate, "七月初十")
        XCTAssertThrowsError(
            try UAPIDailyInfoClient.parseAlmanac(data: data, requestedDate: "2026-08-23")
        )
    }

    func testTimelessAdviceParserKeepsYiJiAndValidatesDate() throws {
        let data = Data(#"""
        {
          "errno":0,
          "data":{
            "year":2026,
            "month":8,
            "day":22,
            "almanac":{"yi":"学习、交流","ji":"拖延、熬夜"}
          }
        }
        """#.utf8)

        let parsed = try UAPIDailyInfoClient.parseTimelessAdvice(
            data: data,
            requestedDate: "2026-08-22"
        )
        XCTAssertEqual(parsed.yi, "学习、交流")
        XCTAssertEqual(parsed.ji, "拖延、熬夜")
        XCTAssertThrowsError(
            try UAPIDailyInfoClient.parseTimelessAdvice(
                data: data,
                requestedDate: "2026-08-23"
            )
        )
    }
}

private actor ControlledWeatherClient: DailyInfoFetching {
    private(set) var requestCount = 0
    private var startWaiters = [Int: CheckedContinuation<Void, Never>]()
    private var responses = [Int: CheckedContinuation<Void, Never>]()
    private let ignoresCancellation: Bool
    private let responseDates: [[String]]

    init(ignoresCancellation: Bool = false, responseDates: [[String]] = []) {
        self.ignoresCancellation = ignoresCancellation
        self.responseDates = responseDates
    }

    func waitUntilStarted(_ number: Int) async {
        if requestCount >= number { return }
        await withCheckedContinuation { startWaiters[number] = $0 }
    }

    func release(_ number: Int) {
        responses.removeValue(forKey: number)?.resume()
    }

    func fetchWeather(campusID: String) async throws -> CampusWeather {
        requestCount += 1
        let number = requestCount
        if number <= 2 {
            await withCheckedContinuation { continuation in
                responses[number] = continuation
                startWaiters.removeValue(forKey: number)?.resume()
            }
        }
        if !ignoresCancellation { try Task.checkCancellation() }
        let dates = responseDates.indices.contains(number - 1)
            ? responseDates[number - 1] : ["2026-12-21", "2026-12-22"]
        let days = dates.map { date in
            CampusWeatherDay(date: date, weekday: "", weatherDay: "多云", weatherNight: "多云",
                             temperatureMaximum: 27, temperatureMinimum: 13, precipitationProbability: nil)
        }
        return CampusWeather(campusID: campusID, campusName: campusID == "04" ? "沙河" : "西土城",
                             district: campusID == "04" ? "昌平区" : "海淀区", currentWeather: "多云",
                             currentTemperature: 26 + number, reportTime: "Fixture", days: days)
    }

    func fetchAlmanac(date: String) async throws -> AlmanacInfo {
        throw URLError(.notConnectedToInternet)
    }
}
