import Foundation
import Combine

protocol PublicClassroomFetching: Sendable {
    func fetchTodayClassrooms(targetDate: String) async throws -> ClassroomsCache
}

struct CampusPublicDataClient: PublicClassroomFetching {
    typealias DataLoader = @Sendable (URLRequest) async throws -> Data

    private static let host = "where-to-study.cn"
    private static let baseURL = URL(string: "https://\(host)")!
    private static let maximumBytes = 1_048_576
    static let serviceHoursPage = baseURL.appendingPathComponent("dining")

    private let load: DataLoader

    init(load: @escaping DataLoader = CampusPublicDataClient.loadPublicJSON) {
        self.load = load
    }

    func serviceHours() async throws -> CampusServiceSnapshot {
        let snapshot = try await fetch(CampusServiceSnapshot.self, path: "api/dining-hours")
        guard snapshot.isValid else { throw URLError(.cannotParseResponse) }
        return snapshot
    }

    func fetchTodayClassrooms(targetDate: String) async throws -> ClassroomsCache {
        let snapshot = try await fetch(PublicClassroomSnapshot.self, path: "api/classrooms")
        return try snapshot.classrooms(for: targetDate, now: .now)
    }

    func roomForecast(for query: RoomForecastQuery) async throws -> RoomForecastSnapshot {
        let snapshot = try await fetch(RoomForecastSnapshot.self, path: "api/classrooms/forecast", parameters: [
            URLQueryItem(name: "campus", value: query.campus), URLQueryItem(name: "date", value: query.date)
        ])
        guard snapshot.isValid(for: query) else { throw URLError(.cannotParseResponse) }
        return snapshot
    }

    private func fetch<T: Decodable>(_ type: T.Type, path: String, parameters: [URLQueryItem] = []) async throws -> T {
        var url = URLComponents(url: Self.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !parameters.isEmpty { url.queryItems = parameters }
        var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data = try await load(request)
        guard data.count <= Self.maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
        return try JSONDecoder().decode(type, from: data)
    }

    private static func loadPublicJSON(_ request: URLRequest) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 12
        return try await BoundedPublicDeadlineReceiver(maximumBytes: maximumBytes, allowedScheme: "https", allowedHost: host)
            .load(request: request, configuration: configuration)
    }

    static func sourceLink(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        return url
    }
}

enum RoomForecastCalendar {
    // The published BUPT teaching weeks shared by the supported campus groups.
    private static let teachingWindows = ["2026-09-21"..."2027-01-03", "2027-03-01"..."2027-06-20"]
    // State Council holiday schedules for 2026 and 2027. These overlaps with
    // teaching weeks also apply when the device is offline.
    private static let publicHolidays = ["2026-09-25"..."2026-09-27", "2026-10-01"..."2026-10-07",
        "2027-01-01"..."2027-01-03", "2027-04-03"..."2027-04-05",
        "2027-05-01"..."2027-05-05", "2027-06-09"..."2027-06-09"]

    static func permitsForecast(from today: String, to date: String, additionalHolidays: Set<String> = []) -> Bool {
        teachingWindows.contains { $0.contains(today) && $0.contains(date) }
            && !publicHolidays.contains { $0.contains(today) || $0.contains(date) }
            && !additionalHolidays.contains(today) && !additionalHolidays.contains(date)
    }
}

struct RoomForecastQuery: Equatable, Hashable, Sendable {
    let campus: String
    let date: String
    let today: String

    init?(campusID: String, date: String, now: Date = .now, additionalHolidays: Set<String> = []) {
        let today = StrictContractDateParser.string(from: now)
        guard let target = StrictContractDateParser.date(from: date),
              let offset = Calendar.shanghai.dateComponents([.day], from: Calendar.shanghai.startOfDay(for: now), to: target).day,
              (1...7).contains(offset), RoomForecastCalendar.permitsForecast(from: today, to: date,
                                                                             additionalHolidays: additionalHolidays) else { return nil }
        switch campusID {
        case "01": campus = "西土城"
        case "04": campus = "沙河"
        default: return nil
        }
        self.date = date
        self.today = today
    }
}

@MainActor
final class RoomForecastStore: ObservableObject {
    private struct Entry {
        let snapshot: RoomForecastSnapshot
        let fetchedAt: Date
    }

    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
    }

    static let freshness: TimeInterval = 5 * 60
    @Published private var entries = [RoomForecastQuery: Entry]()
    @Published private var failedQueries = Set<RoomForecastQuery>()
    @Published private var loadingQueries = Set<RoomForecastQuery>()
    @Published private(set) var holidayDates = Set<String>()
    private var flights = [RoomForecastQuery: Flight]()
    private var activeToday: String?
    private let client: CampusPublicDataClient
    private let clock: @Sendable () -> Date

    init(client: CampusPublicDataClient, clock: @escaping @Sendable () -> Date = Date.init) {
        self.client = client
        self.clock = clock
    }

    func snapshot(for query: RoomForecastQuery) -> RoomForecastSnapshot? { entries[query]?.snapshot }
    func hasResponse(for query: RoomForecastQuery) -> Bool { entries[query] != nil || failedQueries.contains(query) }
    func isLoading(_ query: RoomForecastQuery) -> Bool { loadingQueries.contains(query) }

    func load(_ query: RoomForecastQuery, force: Bool = false) async {
        if activeToday != query.today {
            flights.values.forEach { $0.task.cancel() }
            flights.removeAll()
            entries.removeAll()
            failedQueries.removeAll()
            loadingQueries.removeAll()
            holidayDates = holidayDates.filter { $0 >= query.today }
            activeToday = query.today
        }
        if let flight = flights[query] {
            await flight.task.value
            return
        }
        if !force, let entry = entries[query] {
            let age = clock().timeIntervalSince(entry.fetchedAt)
            if age >= 0 && age < Self.freshness { return }
        }

        loadingQueries.insert(query)
        failedQueries.remove(query)
        let id = UUID()
        // This request belongs to the cache, not to a particular date view's
        // cancellable .task. Switching away and back joins the same request.
        let task = Task { [weak self, client] in
            let snapshot = try? await client.roomForecast(for: query)
            self?.finish(query, id: id, snapshot: snapshot)
        }
        flights[query] = Flight(id: id, task: task)
        await task.value
    }

    private func finish(_ query: RoomForecastQuery, id: UUID, snapshot: RoomForecastSnapshot?) {
        guard activeToday == query.today, flights[query]?.id == id else { return }
        flights.removeValue(forKey: query)
        loadingQueries.remove(query)
        if let snapshot {
            entries[query] = Entry(snapshot: snapshot, fetchedAt: clock())
            if snapshot.isHoliday { holidayDates.insert(query.date) }
        } else {
            entries.removeValue(forKey: query)
            failedQueries.insert(query)
        }
    }
}

struct RoomForecastSnapshot: Decodable, Sendable {
    let date: String
    let today: String
    let campusName: String
    let isHoliday: Bool
    let observedSlots: [Int]
    let sampleDates: [String]
    let rooms: [Room]
    private let freeSlotsInEachRoom: [Set<Int>]

    enum CodingKeys: String, CodingKey {
        case date, today, rooms
        case campusName = "campus_name", isHoliday = "is_holiday"
        case observedSlots = "observed_slots", sampleDates = "sample_dates"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        date = try values.decode(String.self, forKey: .date)
        today = try values.decode(String.self, forKey: .today)
        campusName = try values.decode(String.self, forKey: .campusName)
        isHoliday = try values.decode(Bool.self, forKey: .isHoliday)
        observedSlots = try values.decode([Int].self, forKey: .observedSlots)
        sampleDates = try values.decode([String].self, forKey: .sampleDates)
        let rooms = try values.decode([Room].self, forKey: .rooms)
        guard rooms.count <= 1000, Set(rooms.map(\.id)).count == rooms.count, rooms.allSatisfy(\.isValid) else {
            throw DecodingError.dataCorruptedError(forKey: .rooms, in: values, debugDescription: "Invalid classroom forecast rooms")
        }
        // The observations stay fixed while users change the campus filters
        // and selected periods. Interpret each room's votes just once.
        let sortedRooms = rooms.sorted { ($0.building, $0.room) < ($1.building, $1.room) }
        self.rooms = sortedRooms
        freeSlotsInEachRoom = sortedRooms.map { room in Set(room.availableSlots.filter { room.state(at: $0) == .free }) }
    }

    func isValid(for query: RoomForecastQuery) -> Bool {
        date == query.date && campusName == query.campus && today == query.today && date > today
            && observedSlots.isEmpty && sampleDates.count <= 16
            && sampleDates.allSatisfy { StrictContractDateParser.date(from: $0) != nil && $0 <= today }
    }

    var buildings: [String] { Set(rooms.map(\.building)).sorted() }

    func matchingRooms(buildings: Set<String>, slots: Set<Int>) -> [Room] {
        guard !isHoliday, !sampleDates.isEmpty, !slots.isEmpty, !buildings.isEmpty else { return [] }
        return zip(rooms, freeSlotsInEachRoom).compactMap { room, free in
            buildings.contains(room.building) && slots.isSubset(of: free) ? room : nil
        }
    }

    struct Room: Decodable, Identifiable, Sendable {
        enum State: Equatable { case free, occupied, unknown }

        let building: String
        let room: String
        let size: Int?
        let availableSlots: [Int]
        let unavailableSlots: [Int]
        let predictedSlots: [Int]
        let sampleCountBySlot: [Int]
        let freeCountBySlot: [Int]

        enum CodingKeys: String, CodingKey {
            case building, room, size
            case availableSlots = "available_slots", unavailableSlots = "unavailable_slots", predictedSlots = "predicted_slots"
            case sampleCountBySlot = "sample_count_by_slot", freeCountBySlot = "free_count_by_slot"
        }

        var id: String { "\(building.utf8.count):\(building)\(room)" }
        var name: String { "\(building) \(room)" }

        var isValid: Bool {
            let slots = SlotMetadata.defaults.indices
            return !building.isEmpty && !room.isEmpty && building.utf16.count <= 80 && room.utf16.count <= 80
                && sampleCountBySlot.count == slots.count && freeCountBySlot.count == slots.count
                && (availableSlots + unavailableSlots + predictedSlots).allSatisfy(slots.contains)
                && Set(availableSlots).isDisjoint(with: unavailableSlots)
                && zip(sampleCountBySlot, freeCountBySlot).allSatisfy { (0...16).contains($0) && (0...$0).contains($1) }
        }

        func state(at slot: Int) -> State {
            guard sampleCountBySlot.indices.contains(slot), predictedSlots.contains(slot),
                  sampleCountBySlot[slot] > 0 else { return .unknown }
            let votes = freeCountBySlot[slot] * 2 - sampleCountBySlot[slot]
            if votes > 0, availableSlots.contains(slot) { return .free }
            if votes < 0, unavailableSlots.contains(slot) { return .occupied }
            return .unknown
        }
    }
}
