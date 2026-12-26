import Foundation
import CoreFoundation
import zlib

struct SharedSchedulePayload: Codable, Equatable, Sendable {
    let v: Int
    let start: String
    let courses: [SharedScheduleCourse]

    var firstMonday: Date? { StrictContractDateParser.date(from: start) }
}

struct SharedScheduleCourse: Codable, Hashable, Sendable {
    let n: String
    let t: String
    let r: String
    let d: Int
    let s: Int
    let e: Int
    let w: [Int]

    var period: String { "\(SlotMetadata.defaults[s].start)–\(SlotMetadata.defaults[e].end)" }
}

struct CalendarShareOccurrence: Identifiable, Equatable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case course, exam, assignment, custom, personalActivity

        var labelKey: String {
            switch self {
            case .course: "课程"
            case .exam: "考试"
            case .assignment: "课程作业 DDL"
            case .custom: "自定义日程"
            case .personalActivity: "个人活动"
            }
        }
    }

    struct ID: Hashable, Sendable {
        let kind: Kind
        let sourceID: String
        let date: String
    }

    let id: ID
    let ownerRevision: Int
    let title: String
    let time: String
    let course: SharedScheduleCourse?

    func textLine(language: AppLanguage) -> String {
        if id.kind == .personalActivity {
            return [id.date, time, Self.readableText(title)].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let category = AppLocalization.string(id.kind.labelKey, language: language)
        return [id.date, time.isEmpty ? AppLocalization.string("无时间", language: language) : time,
                category, Self.readableText(title)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func readableText(_ value: String) -> String {
        value.replacingOccurrences(of: #"(?i)(?:[a-z][a-z0-9+.-]*://|www\.|mailto:|tel:)[^\s]+"#, with: "", options: .regularExpression)
            .components(separatedBy: .controlCharacters.union(.newlines))
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct CalendarShareSelection: Equatable, Sendable {
    var isActive = false
    var occurrences: [CalendarShareOccurrence] = []

    var isCourseOnly: Bool { !occurrences.isEmpty && occurrences.allSatisfy { $0.course != nil } }

    var orderedForSharing: [CalendarShareOccurrence] {
        if isCourseOnly { return occurrences }
        return occurrences.enumerated().sorted { lhs, rhs in
            if lhs.element.id.date != rhs.element.id.date { return lhs.element.id.date < rhs.element.id.date }
            let first = AcademicTime.minute(String(lhs.element.time.prefix(5))) ?? Int.min
            let second = AcademicTime.minute(String(rhs.element.time.prefix(5))) ?? Int.min
            if first != second { return first < second }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    func contains(_ id: CalendarShareOccurrence.ID) -> Bool {
        occurrences.contains { $0.id == id }
    }
}

struct ReceivedSchedule: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let payload: SharedSchedulePayload
    var overlayEnabled: Bool

    func courses(on date: Date, language: AppLanguage) -> [Course] {
        guard let start = payload.firstMonday else { return [] }
        let calendar = Calendar.shanghai
        let day = calendar.startOfDay(for: date)
        guard let offset = calendar.dateComponents([.day], from: start, to: day).day,
              (0..<(53 * 7)).contains(offset) else { return [] }
        let weekday = offset % 7 + 1
        let week = offset / 7 + 1
        let friend = ScheduleSharingCopy.text(language, "好友", "Friend")
        return payload.courses.enumerated().compactMap { index, row in
            guard row.d == weekday, row.w.contains(week) else { return nil }
            return Course(id: "shared-\(id.uuidString)-\(index)", name: "\(friend) · \(row.n)", teacher: row.t, room: row.r,
                          weekText: row.w.map(String.init).joined(separator: ", "), weekNumbers: row.w, examWeekNumbers: [],
                          weekday: row.d, startSlot: row.s, endSlot: row.e, sectionText: "", timeRange: row.period,
                          eventKind: "shared-course", eventDate: StrictContractDateParser.string(from: date), sharedScheduleName: name)
        }
    }
}

enum ScheduleSharingError: Error, Equatable {
    case invalidFormat, tooLarge, duplicate, invalidName, unavailable, qrTooLarge, qrNotFound, unreadableFile

    func title(_ language: AppLanguage) -> String {
        switch self {
        case .invalidFormat: ScheduleSharingCopy.text(language, "无法识别此课表分享文本。", "This text is not a valid shared schedule.")
        case .tooLarge: ScheduleSharingCopy.text(language, "课表过大，可尝试分批分享。", "The schedule is too large. Try sharing fewer courses at once.")
        case .duplicate: ScheduleSharingCopy.text(language, "这份课表已导入。", "This schedule has already been imported.")
        case .invalidName: ScheduleSharingCopy.text(language, "请输入有效的课表名称。", "Enter a valid schedule name.")
        case .unavailable: ScheduleSharingCopy.text(language, "当前没有可分享的普通课程。", "No regular courses are available to share.")
        case .qrTooLarge: ScheduleSharingCopy.text(language, "课表放不进二维码。请减少课程数量或改用文本分享。", "The schedule does not fit in a QR code. Select fewer courses or share the text.")
        case .qrNotFound: ScheduleSharingCopy.text(language, "图片中没有可识别的课表二维码。", "No shared schedule QR code was found in the image.")
        case .unreadableFile: ScheduleSharingCopy.text(language, "无法读取此文件。", "This file could not be read.")
        }
    }
}

enum ScheduleSharingCopy {
    static func text(_ language: AppLanguage, _ chinese: String, _ english: String) -> String {
        if language.resolvedResourceName == "en" { return english }
        return AppLocalization.translation(chinese, language: language) ?? dynamicText(language, chinese, english)
    }

    static func dynamicText(_ language: AppLanguage, _ chinese: String, _ english: String) -> String {
        language.usesChineseDateFormatting ? chinese : english
    }

    static func sourceLabel(_ source: String, language: AppLanguage) -> String {
        text(language, "好友课表", "Shared schedule") + (language.usesChineseDateFormatting ? "：" : ": ") + source
    }

    static func courseSummary(_ courses: [Course], language: AppLanguage, emptyKey: String, compact: Bool) -> String {
        let shared = courses.filter(\.isSharedSchedule).count
        let personal = courses.count - shared
        let personalLabel: String
        if personal > 0 || (shared > 0 && compact) {
            personalLabel = AppLocalization.format("%d 门课", language: language,
                                                   englishFallback: personal == 1 ? "%d course" : "%d courses", arguments: [personal])
        } else if shared > 0 {
            personalLabel = text(language, "暂无个人课程", "No personal classes")
        } else {
            personalLabel = AppLocalization.string(emptyKey, language: language)
        }
        guard shared > 0 else { return personalLabel }
        let sharedLabel = compact ? text(language, "友", "F") + String(shared)
            : text(language, "好友课程 {count} 门", "Friend classes: {count}").replacingOccurrences(of: "{count}", with: String(shared))
        return personalLabel + " · " + sharedLabel
    }
}

enum ScheduleSharingCodec {
    static let prefix = "WTS1:"
    static let compressedPrefix = "WTSZ1:"
    static let compactPrefix = "WTSZ2:"
    static let maximumBytes = 128 * 1024
    static let maximumQRBytes = 2950
    static let maximumCourses = 512
    private static let invalidTextCharacters = CharacterSet.controlCharacters.union(.newlines)

    static func export(schedule: ScheduleSnapshot?, selectedIDs: Set<String>? = nil) throws -> String {
        guard let schedule else { throw ScheduleSharingError.unavailable }
        let rows = schedule.courses.filter { course in
            !course.isExam && !course.isSharedSchedule && (selectedIDs?.contains(course.id) ?? true)
        }.map { course in
            SharedScheduleCourse(n: course.name, t: course.teacher, r: course.room, d: course.weekday,
                                 s: course.startSlot, e: course.endSlot, w: course.weekNumbers)
        }
        guard !rows.isEmpty else { throw ScheduleSharingError.unavailable }
        return try encode(.init(v: 1, start: schedule.termStartDate, courses: rows))
    }

    static func encode(_ payload: SharedSchedulePayload) throws -> String {
        let canonical = try validated(payload)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(canonical)
        guard data.count + prefix.utf8.count <= maximumBytes else { throw ScheduleSharingError.tooLarge }
        return prefix + String(decoding: data, as: UTF8.self)
    }

    static func decode(_ text: String) throws -> SharedSchedulePayload {
        guard text.utf8.count <= maximumBytes else { throw ScheduleSharingError.tooLarge }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(compressedPrefix) {
            return try decodePlain(decompressQRText(trimmed))
        }
        if trimmed.hasPrefix(compactPrefix) {
            return try ScheduleSharingCompact.decode(decompressQR(trimmed, prefix: compactPrefix))
        }
        return try decodePlain(trimmed)
    }

    static func qrText(for text: String) throws -> String {
        let bytes = Data(text.utf8)
        guard bytes.count <= maximumBytes else { throw ScheduleSharingError.tooLarge }
        let payload = try decodePlain(text)
        guard bytes.count > 512 else { return text }

        var choice = text
        if let compressed = try? compressQR(bytes, prefix: compressedPrefix), compressed.utf8.count < choice.utf8.count {
            choice = compressed
        }
        if let binary = try? ScheduleSharingCompact.encode(payload),
           let compact = try? compressQR(binary, prefix: compactPrefix), compact.utf8.count < choice.utf8.count {
            choice = compact
        }
        guard choice.utf8.count <= maximumQRBytes else { throw ScheduleSharingError.qrTooLarge }
        return choice
    }

    private static func compressQR(_ bytes: Data, prefix: String) throws -> String {
        var compressed = Data(count: Int(compressBound(uLong(bytes.count))))
        var compressedSize = uLongf(compressed.count)
        let result = compressed.withUnsafeMutableBytes { output in
            bytes.withUnsafeBytes { input in
                compress2(output.bindMemory(to: Bytef.self).baseAddress, &compressedSize,
                          input.bindMemory(to: Bytef.self).baseAddress, uLong(bytes.count), Z_BEST_COMPRESSION)
            }
        }
        guard result == Z_OK else { throw ScheduleSharingError.qrTooLarge }
        compressed.count = Int(compressedSize)
        return prefix + base64URL(compressed)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func decompressQRText(_ text: String) throws -> String {
        let expanded = try decompressQR(text, prefix: compressedPrefix)
        guard expanded.starts(with: prefix.utf8), let plain = String(data: expanded, encoding: .utf8),
              plain == plain.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw ScheduleSharingError.invalidFormat
        }
        return plain
    }

    private static func decompressQR(_ text: String, prefix: String) throws -> Data {
        guard text.utf8.count <= maximumQRBytes else { throw ScheduleSharingError.tooLarge }
        let encoded = String(text.dropFirst(prefix.count))
        let count = encoded.utf8.count
        guard count > 0, count % 4 != 1, encoded.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { throw ScheduleSharingError.invalidFormat }
        let padded = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - count % 4) % 4)
        guard let compressed = Data(base64Encoded: padded), base64URL(compressed) == encoded else {
            throw ScheduleSharingError.invalidFormat
        }

        // One extra byte distinguishes an oversized result from an exact-size
        // valid result. uncompress2 also reports any unconsumed trailing input.
        var expanded = Data(count: maximumBytes + 1)
        var expandedSize = uLongf(expanded.count)
        var consumedSize = uLong(compressed.count)
        let result = expanded.withUnsafeMutableBytes { output in
            compressed.withUnsafeBytes { input in
                uncompress2(output.bindMemory(to: Bytef.self).baseAddress, &expandedSize,
                            input.bindMemory(to: Bytef.self).baseAddress, &consumedSize)
            }
        }
        guard expandedSize <= maximumBytes else { throw ScheduleSharingError.tooLarge }
        guard result == Z_OK, consumedSize == compressed.count else { throw ScheduleSharingError.invalidFormat }
        expanded.count = Int(expandedSize)
        return expanded
    }

    private static func decodePlain(_ trimmed: String) throws -> SharedSchedulePayload {
        guard trimmed.hasPrefix(prefix), trimmed.rangeOfCharacter(from: .newlines) == nil else {
            throw ScheduleSharingError.invalidFormat
        }
        let json = trimmed.dropFirst(prefix.count)
        let data = Data(json.utf8)
        guard json.first == "{", json.last == "}",
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              uniqueObjectKeys(in: data),
              Set(object.keys) == ["v", "start", "courses"], integer(object["v"]) == 1,
              let start = object["start"] as? String, let rawRows = object["courses"] as? [[String: Any]] else {
            throw ScheduleSharingError.invalidFormat
        }
        guard rawRows.count <= maximumCourses else { throw ScheduleSharingError.tooLarge }
        let rows = try rawRows.map { row in
            guard Set(row.keys) == ["n", "t", "r", "d", "s", "e", "w"],
                  let name = row["n"] as? String, let teacher = row["t"] as? String, let room = row["r"] as? String,
                  let weekday = integer(row["d"]), let first = integer(row["s"]), let last = integer(row["e"]),
                  let rawWeeks = row["w"] as? [Any], (1...53).contains(rawWeeks.count) else {
                throw ScheduleSharingError.invalidFormat
            }
            let weeks = rawWeeks.compactMap(integer)
            guard weeks.count == rawWeeks.count else { throw ScheduleSharingError.invalidFormat }
            return SharedScheduleCourse(n: name, t: teacher, r: room, d: weekday, s: first, e: last, w: weeks)
        }
        return try validated(.init(v: 1, start: start, courses: rows))
    }

    static func validated(_ payload: SharedSchedulePayload) throws -> SharedSchedulePayload {
        guard payload.v == 1, let start = payload.firstMonday, ("2000"..."2099").contains(String(payload.start.prefix(4))),
              Calendar.shanghai.component(.weekday, from: start) == 2, !payload.courses.isEmpty else {
            throw ScheduleSharingError.invalidFormat
        }
        guard payload.courses.count <= maximumCourses else { throw ScheduleSharingError.tooLarge }
        let slotIndices = SlotMetadata.defaults.indices
        let courses = try payload.courses.map { row in
            guard validText(row.n, allowEmpty: false), validText(row.t, allowEmpty: true), validText(row.r, allowEmpty: true),
                  (1...7).contains(row.d), slotIndices.contains(row.s), slotIndices.contains(row.e), row.s <= row.e,
                  (1...53).contains(row.w.count), row.w.allSatisfy({ (1...53).contains($0) }) else { throw ScheduleSharingError.invalidFormat }
            return SharedScheduleCourse(n: row.n, t: row.t, r: row.r, d: row.d, s: row.s, e: row.e, w: Set(row.w).sorted())
        }
        return .init(v: 1, start: payload.start, courses: courses)
    }

    static func name(_ text: String) throws -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validText(name, allowEmpty: false) else { throw ScheduleSharingError.invalidName }
        return name
    }

    private static func validText(_ text: String, allowEmpty: Bool) -> Bool {
        text.utf16.count <= 128 && text.rangeOfCharacter(from: invalidTextCharacters) == nil &&
            (allowEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let integer = Int(exactly: number.doubleValue) else { return nil }
        return integer
    }

    // Foundation accepts repeated members by assigning one of their values.
    // Check the member names of the already parsed JSON before using it.
    private static func uniqueObjectKeys(in data: Data) -> Bool {
        let bytes = Array(data)
        var keysByObject = [Set<String>]()
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 123: keysByObject.append([])
            case 125: keysByObject.removeLast()
            case 34:
                let start = index
                index += 1
                while index < bytes.count, bytes[index] != 34 {
                    index += bytes[index] == 92 ? 2 : 1
                }
                var next = index + 1
                while next < bytes.count, bytes[next] == 32 || bytes[next] == 9 { next += 1 }
                if next < bytes.count, bytes[next] == 58 {
                    let token = Data(bytes[start...index])
                    guard let key = try? JSONDecoder().decode(String.self, from: token),
                          let object = keysByObject.indices.last,
                          keysByObject[object].insert(key).inserted else { return false }
                }
            default: break
            }
            index += 1
        }
        return true
    }
}
