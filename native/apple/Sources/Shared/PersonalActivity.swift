import Foundation

struct PersonalActivity: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let date: String
    let startTime: String?
    let endTime: String?
    let location: String
    let notes: String

    var minuteInterval: Range<Int>? {
        guard let startTime, let endTime, let start = AcademicTime.minute(startTime),
              let end = AcademicTime.minute(endTime), start < end else { return nil }
        return start..<end
    }

    var timeRange: String? {
        guard let startTime, let endTime else { return nil }
        return "\(startTime)–\(endTime)"
    }

    var isAllDay: Bool { startTime == nil && endTime == nil }

    static let validDates = StrictContractDateParser.date(from: "2000-01-01")!
        ... StrictContractDateParser.date(from: "2099-12-31")!

    enum ValidationError: String, Error {
        case missingTitle = "请输入活动名称"
        case invalidDate = "请选择有效日期"
        case invalidTime = "请检查活动时间"
        case invalidOrder = "结束时间须晚于开始时间"
        case tooLong = "活动内容过长"
    }

    func validated() throws -> Self {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let location = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ValidationError.missingTitle }
        guard title.unicodeScalars.count <= 80, location.unicodeScalars.count <= 120,
              notes.unicodeScalars.count <= 500 else { throw ValidationError.tooLong }
        guard let day = StrictContractDateParser.date(from: date), Self.validDates.contains(day) else {
            throw ValidationError.invalidDate
        }
        if !isAllDay {
            guard let startTime, let endTime, let start = AcademicTime.minute(startTime),
                  let end = AcademicTime.minute(endTime) else { throw ValidationError.invalidTime }
            guard start < end else { throw ValidationError.invalidOrder }
        }
        return Self(id: id, title: title, date: date, startTime: startTime, endTime: endTime,
                    location: location, notes: notes)
    }
}

struct PersonalActivityStore {
    let fileURL: URL

    static var device: Self {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return Self(fileURL: root.appendingPathComponent("WhereToStudyNative/PersonalActivities/activities.json"))
    }

    func load() throws -> [PersonalActivity] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        let activities = try JSONDecoder().decode([PersonalActivity].self, from: data).map { try $0.validated() }
        guard Set(activities.map(\.id)).count == activities.count else { throw CocoaError(.fileReadCorruptFile) }
        return activities
    }

    func save(_ activities: [PersonalActivity]) throws {
        guard !activities.isEmpty else {
            try clear()
            return
        }
        var directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try JSONEncoder().encode(activities).write(to: fileURL, options: .atomic)
    }

    func clear() throws {
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}
