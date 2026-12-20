import Foundation

protocol ClassroomStoring: Sendable {
    func load() throws -> ClassroomsCache?
    func save(_ cache: ClassroomsCache) throws
    func clear() throws
}

struct FileClassroomStore: ClassroomStoring {
    let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL
    }

    func load() throws -> ClassroomsCache? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        guard !data.isEmpty else { return nil }
        let cache = try JSONDecoder().decode(ClassroomsCache.self, from: data)
        return cache.cacheVersion >= ClassroomDefaults.cacheVersion ? cache : nil
    }

    func save(_ cache: ClassroomsCache) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(cache).write(to: fileURL, options: .atomic)
    }

    func clear() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }

    private static var defaultFileURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("WhereToStudyNative", isDirectory: true)
            .appendingPathComponent("classrooms.json", isDirectory: false)
    }
}


extension ClassroomsCache {
    func campus(_ campusID: String, on date: String) -> CampusClassrooms? {
        guard targetDate == date else { return nil }
        return campuses.first { $0.campusID == campusID && $0.targetDate == date }
    }

    static func merging(_ existing: ClassroomsCache?, with fetched: ClassroomsCache) -> ClassroomsCache {
        guard let existing, existing.targetDate >= fetched.targetDate else { return fetched }
        guard existing.targetDate == fetched.targetDate else { return existing }
        // A live response must not inherit rooms from a demonstration snapshot.
        guard existing.realtime == fetched.realtime else { return fetched }
        let day = fetched.targetDate
        let campuses = ClassroomDefaults.campuses.compactMap { campus -> CampusClassrooms? in
            let previous = existing.campus(campus.id, on: day)
            let incoming = fetched.campus(campus.id, on: day)
            guard let previous, let incoming else { return incoming ?? previous }
            return isLater(previous.fetchedAt, than: incoming.fetchedAt) ? previous : incoming
        }
        let latest = isLater(existing.fetchedAt, than: fetched.fetchedAt) ? existing : fetched
        return ClassroomsCache(cacheVersion: latest.cacheVersion, targetDate: day, fetchedAt: latest.fetchedAt,
                               realtime: latest.realtime, provider: latest.provider, campuses: campuses)
    }

    private static func isLater(_ left: String, than right: String) -> Bool {
        if left == right { return false }
        if left.count == 25, right.count == 25, left.hasSuffix("+08:00"), right.hasSuffix("+08:00") {
            return left > right
        }
        let formatter = ISO8601DateFormatter()
        func date(_ value: String) -> Date? {
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: value)
        }
        return (date(left) ?? .distantPast) > (date(right) ?? .distantPast)
    }
}
