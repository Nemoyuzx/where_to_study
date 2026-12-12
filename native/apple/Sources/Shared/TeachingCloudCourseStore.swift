import Foundation
import Combine

struct TeachingCloudCourse: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String?
    let teacherNames: [String]

    init(id: String, name: String?, teacherNames: [String] = []) {
        self.id = id
        self.name = name
        self.teacherNames = teacherNames
    }
}

// Display-only grouping. Source course records, API identifiers and persisted
// snapshots remain unchanged, including every separately taught class.
struct TeachingCloudCourseGroup: Identifiable, Equatable, Sendable {
    let id: String
    let name: String?
    let courses: [TeachingCloudCourse]
    let teacherNames: [String]
    var courseIDs: Set<String> { Set(courses.map(\.id)) }
}

enum TeachingCloudCourseGrouping {
    static func normalizedName(_ name: String?) -> String? {
        guard let value = name?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    static func groups(_ courses: [TeachingCloudCourse]) -> [TeachingCloudCourseGroup] {
        var members = [[TeachingCloudCourse]]()
        var namedIndices = [String: Int]()
        for course in courses {
            if let name = normalizedName(course.name) {
                if let index = namedIndices[name] { members[index].append(course) }
                else { namedIndices[name] = members.count; members.append([course]) }
            } else {
                // Missing names never identify unrelated classes as one course.
                members.append([course])
            }
        }
        return members.compactMap { courses in
            let ordered = courses.sorted { $0.id < $1.id }
            guard let representative = ordered.first else { return nil }
            let teachers = Set(ordered.flatMap(\.teacherNames).compactMap { normalizedName($0) }).sorted()
            return TeachingCloudCourseGroup(id: representative.id, name: normalizedName(representative.name),
                                            courses: ordered, teacherNames: teachers)
        }
    }

    static func group(containing courseID: String, in courses: [TeachingCloudCourse]) -> TeachingCloudCourseGroup? {
        groups(courses).first { $0.courseIDs.contains(courseID) }
    }
}

protocol TeachingCloudCourseFetching: Sendable {
    func fetchCurrentCourses(force: Bool) async throws -> [TeachingCloudCourse]
    func reset() async
    func cachedCourseResult() async throws -> TeachingCloudCourseResult?
    func fetchCourseResult(force: Bool) async throws -> TeachingCloudCourseResult
    func isCourseScopeCurrent(_ scope: CourseBusinessCacheScope) -> Bool
}

struct TeachingCloudCourseResult: Sendable {
    let courses: [TeachingCloudCourse]
    let fetchedAt: Date
    var scope: CourseBusinessCacheScope? = nil
    var retainingPrevious = false
    var cachePersistenceFailed = false
    var ownerAccount: String? = nil // Ephemeral binding, never Codable/disk data.
}

extension TeachingCloudCourseFetching {
    func cachedCourseResult() async throws -> TeachingCloudCourseResult? { nil }
    func isCourseScopeCurrent(_: CourseBusinessCacheScope) -> Bool { true }
    func fetchCourseResult(force: Bool) async throws -> TeachingCloudCourseResult {
        let courses = try await fetchCurrentCourses(force: force)
        return .init(courses: courses, fetchedAt: .now)
    }
}

@MainActor
final class TeachingCloudCourseStore: ObservableObject {
    @Published private(set) var courses: [TeachingCloudCourse]?
    var courseGroups: [TeachingCloudCourseGroup]? { courses.map(TeachingCloudCourseGrouping.groups) }
    @Published private(set) var isLoading = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var errorMessage = ""
    @Published private(set) var showsAccountAction = false
    @Published private(set) var fetchedAt: Date?
    @Published private(set) var isRetainingPreviousSnapshot = false
    private let client: any TeachingCloudCourseFetching
    private var owner: String?
    private var generation: UInt64 = 0
    private struct Flight {
        let id: UInt64
        let task: Task<TeachingCloudCourseResult, Error>
    }
    private var flight: Flight?
    private var nextFlightID: UInt64 = 0
    private var attempted = false

    init(client: any TeachingCloudCourseFetching) { self.client = client }

    func restoreCachedCourses(owner nextOwner: String, sampleMode: Bool) async {
        guard !sampleMode else { return }
        if owner != nextOwner { invalidate(); owner = nextOwner }
        let revision = generation
        guard let cached = try? await client.cachedCourseResult(), revision == generation,
              owner == nextOwner, !Task.isCancelled, accepts(cached, owner: nextOwner) else { return }
        // A startup warm completed elsewhere may have newer data even when this
        // surface already holds a nonnil old snapshot.
        if fetchedAt == nil || cached.fetchedAt >= fetchedAt! {
            courses = cached.courses; fetchedAt = cached.fetchedAt
            isRetainingPreviousSnapshot = cached.retainingPrevious
            if cached.cachePersistenceFailed {
                errorMessage = "本次课程数据已读取，但本地缓存未更新。重启后可能显示此前缓存。"
                showsAccountAction = false
            } else if !cached.retainingPrevious { errorMessage = "" }
        }
    }

    @discardableResult
    func load(owner nextOwner: String, sampleMode: Bool, force: Bool = false) async -> Bool {
        if owner != nextOwner { invalidate(); owner = nextOwner }
        if sampleMode {
            courses = [TeachingCloudCourse(id: "sample-course", name: "示例课程（非真实课程）", teacherNames: ["示例教师"])]
            return false
        }
        if attempted, !force, flight == nil {
            await restoreCachedCourses(owner: nextOwner, sampleMode: sampleMode)
            return false
        }
        attempted = true
        let revision = generation
        if courses == nil {
            if let cached = try? await client.cachedCourseResult(), revision == generation, owner == nextOwner,
               !Task.isCancelled, accepts(cached, owner: nextOwner) {
                courses = cached.courses; fetchedAt = cached.fetchedAt
            }
        }
        guard revision == generation, owner == nextOwner, !Task.isCancelled else {
            if revision == generation, owner == nextOwner { attempted = false }
            return false
        }
        let selected: Flight
        if let flight { selected = flight } else {
            let client = client
            nextFlightID &+= 1
            selected = Flight(id: nextFlightID, task: Task { try await client.fetchCourseResult(force: force) })
            flight = selected
            isRefreshing = true
            isLoading = courses == nil
            errorMessage = ""
            showsAccountAction = false
        }
        defer {
            // Every exit releases only the same flight. A late waiter must not
            // clear a new refresh that started for the unchanged account.
            if revision == generation, owner == nextOwner, flight?.id == selected.id {
                flight = nil; isLoading = false; isRefreshing = false
                if Task.isCancelled { attempted = false }
            }
        }
        do {
            let result = try await selected.task.value
            guard revision == generation, owner == nextOwner, !Task.isCancelled,
                  flight?.id == selected.id,
                  accepts(result, owner: nextOwner) else {
                if revision == generation, owner == nextOwner, flight?.id == selected.id { attempted = false }
                return false
            }
            courses = result.courses
            fetchedAt = result.fetchedAt
            isRetainingPreviousSnapshot = result.retainingPrevious
            errorMessage = result.cachePersistenceFailed
                ? "本次课程数据已读取，但本地缓存未更新。重启后可能显示此前缓存。" : ""
            showsAccountAction = false
            return !result.retainingPrevious
        } catch is CancellationError {
            // A cleared/switched owner must never publish a late result.
            if revision == generation, owner == nextOwner, flight?.id == selected.id { attempted = false }
            return false
        } catch {
            guard revision == generation, owner == nextOwner, !Task.isCancelled,
                  flight?.id == selected.id else { return false }
            if case CredentialStoreError.authorizationRequired = error {
                errorMessage = CredentialStoreError.pausedMessage
                showsAccountAction = true
            } else if let serviceError = error as? CalendarDeadlineError {
                errorMessage = serviceError.localizedDescription
                showsAccountAction = true
            } else {
                errorMessage = (error as? URLError)?.localizedDescription ?? "课程获取失败。"
                showsAccountAction = false
            }
            isRetainingPreviousSnapshot = courses != nil
            return false
        }
    }

    private func accepts(_ result: TeachingCloudCourseResult, owner: String) -> Bool {
        guard let scope = result.scope else { return true }
        let account = String(owner.split(separator: "|", omittingEmptySubsequences: false).first ?? "")
        let parts = owner.split(separator: "|", omittingEmptySubsequences: false)
        return client.isCourseScopeCurrent(scope) && (parts.count != 3 || result.ownerAccount == nil ||
            CredentialSettingsLogic.normalizedAccount(account) == CredentialSettingsLogic.normalizedAccount(result.ownerAccount ?? ""))
    }

    func invalidate() {
        generation &+= 1
        flight?.task.cancel()
        flight = nil
        courses = nil
        fetchedAt = nil
        isRetainingPreviousSnapshot = false
        errorMessage = ""
        showsAccountAction = false
        isLoading = false
        isRefreshing = false
        attempted = false
    }
}
