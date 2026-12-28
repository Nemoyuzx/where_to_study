import Foundation

struct CampusServiceSnapshot: Decodable, Sendable {
    let checkedAt: String
    let serverTime: String
    let status: String
    let published: String
    let source: String
    let notices: String
    let noticeReview: NoticeReview?
    let campuses: [Campus]

    var serverDate: Date? { QMplusSnapshotPolicy.utcDate(serverTime) }

    var isValid: Bool {
        Set(campuses.map(\.campus)) == ["西土城", "沙河"] && campuses.count == 2 && serverDate != nil
            && QMplusSnapshotPolicy.utcDate(checkedAt) != nil && StrictContractDateParser.date(from: published) != nil
            && campuses.allSatisfy { campus in
                campus.rows.count <= 100 && (campus.services?.count ?? 0) <= 100
                    && campus.rows.allSatisfy { !$0.hall.isEmpty && !$0.room.isEmpty && $0.periods.allSatisfy(\.isValid) }
                    && (campus.services ?? []).allSatisfy { !$0.place.isEmpty && !$0.category.isEmpty && $0.hours.allSatisfy(\.isValid) }
            }
    }

    struct Campus: Decodable, Sendable {
        let campus: String
        let rows: [DiningRoom]
        let services: [Service]?

        var entries: [Entry] {
            rows.enumerated().map { index, row in
                Entry(id: "meal-\(index)", category: "食堂", title: row.room, subtitle: row.hall, aliases: "",
                      periods: row.periods, weekdaysOnly: row.weekdaysOnly, selfService: false,
                      reference: false, note: nil, source: nil)
            } + (services ?? []).enumerated().map { index, service in
                Entry(id: "service-\(index)", category: service.category, title: service.name ?? service.place,
                      subtitle: service.location, aliases: service.place + " " + service.aliases, periods: service.hours,
                      weekdaysOnly: false, selfService: service.selfService == true, reference: service.reference == true,
                      note: service.note, source: service.source)
            }
        }
    }

    struct DiningRoom: Decodable, Sendable {
        let hall: String
        let room: String
        let weekdaysOnly: Bool
        let periods: [Period]
    }

    struct Service: Decodable, Sendable {
        let category: String
        let place: String
        let name: String?
        let aliases: String
        let location: String
        let hours: [Period]
        let note: String?
        let selfService: Bool?
        let reference: Bool?
        let source: Source
    }

    struct Source: Decodable, Sendable {
        let label: String
        let url: String?
    }

    struct NoticeReview: Decodable, Sendable { let candidates: [Notice] }

    struct Notice: Decodable, Sendable {
        let title: String
        let url: String
        let published: String
        let start: String?
        let end: String?
        let campus: String?

        func applies(on date: String, campus: String) -> Bool {
            (self.campus == nil || self.campus == campus) && date >= (start ?? published)
                && end.map { date <= $0 } != false
        }
    }

    struct Period: Decodable, Equatable, Sendable {
        let start: String
        let end: String
        let meal: String?
        let label: String?
        let days: [Int]?

        var isValid: Bool {
            guard let start = CampusServiceHours.minute(start), let end = CampusServiceHours.minute(end) else { return false }
            return start < end && (days ?? []).allSatisfy { (0...6).contains($0) }
        }
    }

    struct Entry: Identifiable, Sendable {
        let id: String
        let category: String
        let title: String
        let subtitle: String
        let aliases: String
        let periods: [Period]
        let weekdaysOnly: Bool
        let selfService: Bool
        let reference: Bool
        let note: String?
        let source: Source?

        func periods(on date: Date) -> [Period] {
            let weekday = Calendar.shanghai.component(.weekday, from: date) - 1
            return periods.filter { $0.days?.contains(weekday) ?? true }.sorted { $0.start < $1.start }
        }

        func serves(on date: Date) -> Bool {
            !weekdaysOnly || !Calendar.shanghai.isDateInWeekend(date)
        }
    }
}

enum CampusServiceHours {
    enum State: Equatable {
        case open, closed, pending

        var titleKey: String {
            switch self {
            case .open: "开放中"
            case .closed: "未开放"
            case .pending: "待确认"
            }
        }
    }

    struct Change: Equatable {
        let date: String
        let time: String
        let opens: Bool
    }

    struct Estimate: Equatable {
        let state: State
        let next: Change?
        var selfService = false
    }

    struct TimelineScale: Equatable {
        static let end = 1440
        let start: Int

        init(campus: CampusServiceSnapshot.Campus, matches: [CampusServiceSnapshot.Entry]) {
            let earliest = campus.entries.flatMap(\.periods).compactMap { CampusServiceHours.minute($0.start) }.min() ?? 360
            start = matches.contains(where: \.selfService) ? 0 : min(360, earliest / 60 * 60)
        }

        var ticks: [Int] { start == 0 ? [0, 360, 720, 1080, Self.end] : [start, 600, 840, 1080, Self.end] }

        func position(_ minute: Int) -> Double {
            Double(minute - start) / Double(Self.end - start)
        }

        func contains(_ minute: Int) -> Bool { (start...Self.end).contains(minute) }

        func tickLabelIndices(trackWidth: Double, labelWidths: [Double], minimumGap: Double = 6) -> [Int] {
            let last = ticks.count - 1
            guard labelWidths.count == ticks.count, trackWidth > 0 else { return [] }
            let positions = ticks.map { trackWidth * position($0) }
            let intervals = labelWidths.indices.map { index -> ClosedRange<Double> in
                let width = labelWidths[index]
                let left = index == 0 ? 0 : index == last ? trackWidth - width : positions[index] - width / 2
                return left...(left + width)
            }
            var selected = [last]
            let center = last / 2
            let candidates = [0, center] + (1..<last).filter { $0 != center }
            for candidate in candidates {
                let bounds = intervals[candidate]
                guard bounds.lowerBound >= 0, bounds.upperBound <= trackWidth else { continue }
                if selected.allSatisfy({ index in
                    bounds.upperBound + minimumGap <= intervals[index].lowerBound ||
                    intervals[index].upperBound + minimumGap <= bounds.lowerBound
                }) {
                    selected.append(candidate)
                }
            }
            return selected.sorted()
        }
    }

    private static let pending = Estimate(state: .pending, next: nil)
    // The public service-hours page uses these conservative BUPT term windows.
    private static let terms = ["2026-09-14"..."2027-01-15", "2027-03-01"..."2027-07-16"]
    private static let localClockAnchor = Date()
    private static let monotonicAnchor = ContinuousClock.now

    // The service timestamp is advanced with elapsed time, so a device wall-clock
    // adjustment cannot move the estimate to a different hour or query date.
    static func monotonicDate() -> Date {
        let elapsed = monotonicAnchor.duration(to: .now).components
        return localClockAnchor.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }

    static func nextMinuteDelay(from date: Date) -> TimeInterval {
        let seconds = date.timeIntervalSince1970
        let nextMinute = (floor(seconds / 60) + 1) * 60
        return nextMinute - seconds + 0.08
    }

    static func minute(_ value: String) -> Int? {
        let bytes = Array(value.utf8)
        guard bytes.count == 5, bytes[2] == 58, [0, 1, 3, 4].allSatisfy({ (48...57).contains(bytes[$0]) }) else { return nil }
        let hour = Int(bytes[0] - 48) * 10 + Int(bytes[1] - 48)
        let minute = Int(bytes[3] - 48) * 10 + Int(bytes[4] - 48)
        guard (hour < 24 && minute < 60) || (hour == 24 && minute == 0) else { return nil }
        return hour * 60 + minute
    }

    static func clockText(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    static func isActive(_ period: CampusServiceSnapshot.Period, minute: Int) -> Bool {
        (Self.minute(period.start) ?? 1440) <= minute && minute < (Self.minute(period.end) ?? 0)
    }

    static func estimate(
        _ entry: CampusServiceSnapshot.Entry, campus: String, snapshot: CampusServiceSnapshot,
        date: Date, minute: Int, now: Date, holidays: Set<String> = [],
        confirmedHolidayYears: Set<Int> = [], allowEstimates: Bool = true
    ) -> Estimate {
        let key = StrictContractDateParser.string(from: date)
        let isDining = entry.category == "食堂"
        func dayIsConfirmed(_ key: String) -> Bool {
            guard let year = Int(key.prefix(4)),
                  HolidayOfflineFallback.years.contains(year) || confirmedHolidayYears.contains(year),
                  terms.contains(where: { $0.contains(key) }), !HolidayOfflineFallback.restDates.contains(key),
                  !holidays.contains(key) else { return false }
            guard isDining else { return true }
            guard snapshot.status == "healthy", let checkedAt = QMplusSnapshotPolicy.utcDate(snapshot.checkedAt),
                  (-300...10_800).contains(now.timeIntervalSince(checkedAt)), key >= snapshot.published,
                  let notices = snapshot.noticeReview?.candidates else { return false }
            return !notices.contains { $0.applies(on: key, campus: campus) }
        }
        guard allowEstimates, (0..<1440).contains(minute), dayIsConfirmed(key), !entry.periods.isEmpty else { return pending }
        let periods = entry.periods(on: date)
        guard isDining || !periods.isEmpty else { return pending }
        if entry.serves(on: date), let active = periods.first(where: { isActive($0, minute: minute) }) {
            return .init(state: .open, next: .init(date: key, time: active.end, opens: false))
        }
        let state: State = entry.selfService ? .open : .closed
        // A reported closure or unconfirmed date breaks the chain of evidence.
        for offset in 0...(isDining ? 7 : 1) {
            guard let day = Calendar.shanghai.date(byAdding: .day, value: offset, to: date) else { break }
            guard entry.serves(on: day) else { continue }
            let dayKey = StrictContractDateParser.string(from: day)
            guard dayIsConfirmed(dayKey) else { break }
            if let next = entry.periods(on: day).first(where: { offset > 0 || (Self.minute($0.start) ?? 0) > minute }) {
                return .init(state: state, next: .init(date: dayKey, time: next.start, opens: true),
                             selfService: entry.selfService)
            }
        }
        return .init(state: state, next: nil, selfService: entry.selfService)
    }

    static func matches(_ entry: CampusServiceSnapshot.Entry, campus: String, category: String, query: String) -> Bool {
        guard category.isEmpty || entry.category == category else { return false }
        let campusTerms = campus == "西土城" ? "西土城 海淀 本部" : campus
        let text = searchKey([campusTerms, entry.title, entry.subtitle, entry.category, entry.aliases].joined(separator: " "))
        return searchKey(query).split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
    }

    private static func searchKey(_ text: String) -> String {
        var key = text.precomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of: "浴室", with: "澡堂")
        for (number, digit) in zip("一二三四五六七八九", "123456789") {
            for floor in ["层", "楼", "f"] {
                key = key.replacingOccurrences(of: "\(number)\(floor)", with: "\(digit)层")
                key = key.replacingOccurrences(of: "\(digit)\(floor)", with: "\(digit)层")
            }
        }
        return key
    }
}
