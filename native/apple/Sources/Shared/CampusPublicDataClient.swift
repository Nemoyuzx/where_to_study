import Foundation

struct CampusPublicDataClient: Sendable {
    typealias DataLoader = @Sendable (URLRequest) async throws -> Data

    private static let host = "where-to-study.cn"
    private static let baseURL = URL(string: "https://\(host)")!
    private static let maximumBytes = 1_048_576
    static let serviceHoursPage = baseURL.appendingPathComponent("dining")
    static let classroomsPage = baseURL.appendingPathComponent("classrooms")

    private let load: DataLoader

    init(load: @escaping DataLoader = CampusPublicDataClient.loadPublicJSON) {
        self.load = load
    }

    func serviceHours() async throws -> CampusServiceSnapshot {
        let snapshot = try await fetch(CampusServiceSnapshot.self, path: "api/dining-hours")
        guard snapshot.isValid else { throw URLError(.cannotParseResponse) }
        return snapshot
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

struct RoomForecastQuery: Equatable, Hashable, Sendable {
    let campus: String
    let date: String
    let today: String

    init?(campusID: String, date: String, now: Date = .now) {
        guard let target = StrictContractDateParser.date(from: date),
              let offset = Calendar.shanghai.dateComponents([.day], from: Calendar.shanghai.startOfDay(for: now), to: target).day,
              (1...7).contains(offset) else { return nil }
        switch campusID {
        case "01": campus = "西土城"
        case "04": campus = "沙河"
        default: return nil
        }
        self.date = date
        today = StrictContractDateParser.string(from: now)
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

    enum CodingKeys: String, CodingKey {
        case date, today, rooms
        case campusName = "campus_name", isHoliday = "is_holiday"
        case observedSlots = "observed_slots", sampleDates = "sample_dates"
    }

    func isValid(for query: RoomForecastQuery) -> Bool {
        guard date == query.date, campusName == query.campus, today == query.today, date > today,
              observedSlots.isEmpty, sampleDates.count <= 16, rooms.count <= 1000,
              sampleDates.allSatisfy({ StrictContractDateParser.date(from: $0) != nil && $0 <= today }),
              Set(rooms.map(\.id)).count == rooms.count else { return false }
        return rooms.allSatisfy(\.isValid)
    }

    var buildings: [String] { Set(rooms.map(\.building)).sorted() }

    func matchingRooms(buildings: Set<String>, slots: Set<Int>) -> [Room] {
        guard !isHoliday, !sampleDates.isEmpty, !slots.isEmpty, !buildings.isEmpty else { return [] }
        return rooms.filter { room in buildings.contains(room.building) && slots.allSatisfy { room.state(at: $0) == .free } }
            .sorted { ($0.building, $0.room) < ($1.building, $1.room) }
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
