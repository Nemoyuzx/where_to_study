import Foundation
import Combine

struct AppReleaseVersion: Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 3 else { return nil }
        let values = pieces.compactMap { part -> Int? in
            guard (1 ... 9).contains(part.utf8.count),
                  part.utf8.allSatisfy({ (48 ... 57).contains($0) }),
                  part.count == 1 || part.first != "0"
            else { return nil }
            return Int(part)
        }
        guard values.count == 3 else { return nil }
        (major, minor, patch) = (values[0], values[1], values[2])
    }

    var number: String { "\(major).\(minor).\(patch)" }
    var tag: String { "v" + number }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

enum AppReleasePlatform: Sendable {
    case iOS, macOS

    static var current: Self {
        #if os(macOS)
        .macOS
        #else
        .iOS
        #endif
    }

    func matches(_ heading: String) -> Bool {
        let pattern = self == .iOS ? #"(?i)(?<![a-z])(?:ios|ipados)(?![a-z])"# : #"(?i)(?<![a-z])macos(?![a-z])"#
        return heading.range(of: pattern, options: .regularExpression) != nil
    }
}

struct AppReleaseUpdate: Equatable, Sendable {
    let version: AppReleaseVersion
    let summary: String?
}

struct AppReleaseUpdateClient: Sendable {
    static let repository = "Nemoyuzx/where_to_study"
    static let endpoint = URL(string: "https://where-to-study.cn/api/releases/latest")!
    static let website = URL(string: "https://where-to-study.cn/download")!
    static let appStore = URL(string: "https://apps.apple.com/cn/app/where-to-study/id6801054949")!
    static let maximumBytes = 128 * 1024

    let platform: AppReleasePlatform

    init(platform: AppReleasePlatform = .current) {
        self.platform = platform
    }

    func fetch() async throws -> AppReleaseUpdate {
        let request = Self.request()
        let data = try await BoundedPublicDeadlineReceiver(
            maximumBytes: Self.maximumBytes, allowedScheme: "https", allowedHost: "where-to-study.cn"
        ).load(request: request, configuration: Self.configuration())
        return try parse(data)
    }

    static func request() -> URLRequest {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("WhereToStudy-ReleaseCheck", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 10
        return configuration
    }

    func parse(_ data: Data) throws -> AppReleaseUpdate {
        guard data.count <= Self.maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.status == "healthy",
              payload.repository == Self.repository,
              let release = payload.release,
              release.draft != true, release.prerelease != true,
              release.tagName.first == "v",
              let version = AppReleaseVersion(String(release.tagName.dropFirst())),
              release.htmlURL == "https://github.com/\(Self.repository)/releases/tag/\(version.tag)"
        else { throw URLError(.cannotParseResponse) }
        let summary = AppReleaseSummary.extract(body: release.body, summary: release.updateSummary, platform: platform)
        return AppReleaseUpdate(version: version, summary: summary)
    }

    private struct Payload: Decodable {
        let status: String
        let repository: String
        let release: Release?

        struct Release: Decodable {
            let tagName: String
            let htmlURL: String
            let draft: Bool?
            let prerelease: Bool?
            let body: String?
            let updateSummary: String?

            enum CodingKeys: String, CodingKey {
                case tagName = "tag_name"
                case htmlURL = "html_url"
                case updateSummary = "update_summary"
                case draft, prerelease, body
            }
        }
    }
}

private enum AppReleaseSummary {
    static func extract(body: String?, summary: String?, platform: AppReleasePlatform) -> String? {
        var intro: [String] = []
        var platformLines: [String] = []
        var introEnded = false
        var sectionLevel: Int?
        for rawLine in lines(in: body) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let headingLevel = line.prefix(while: { $0 == "#" }).count
            if (1 ... 6).contains(headingLevel), line.dropFirst(headingLevel).first == " " {
                if !intro.isEmpty { introEnded = true }
                if let level = sectionLevel, headingLevel <= level {
                    break
                }
                if sectionLevel == nil, platform.matches(line) { sectionLevel = headingLevel }
                continue
            }
            if sectionLevel != nil {
                platformLines.append(line)
            } else if !introEnded, !line.isEmpty || !intro.isEmpty {
                intro.append(line)
            }
        }
        if let text = plainText(platformLines, firstParagraphOnly: false) { return text }
        return plainText(Self.lines(in: summary), firstParagraphOnly: true)
            ?? plainText(intro, firstParagraphOnly: true)
    }

    private static func lines(in text: String?) -> [String] {
        (text ?? "").replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
    }

    private static func plainText(_ lines: [String], firstParagraphOnly: Bool) -> String? {
        var paragraphs: [String] = []
        var isCodeBlock = false
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                isCodeBlock.toggle()
                continue
            }
            if isCodeBlock { continue }
            if line.isEmpty {
                if firstParagraphOnly, !paragraphs.isEmpty { break }
                continue
            }
            let text = line
                .replacingOccurrences(of: #"!?\[[^\]]*\]\([^)]*(?:/releases/download/|/downloads/)[^)]*\)"#,
                                      with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]*>|https?://[^\s)]+|^[*>+\-]\s+|^\d+[.)]\s+|[\x{00AD}\x{061C}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}\p{Cc}]"#,
                                      with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { paragraphs.append(text) }
        }
        let text = paragraphs.joined(separator: " ")
        guard !text.isEmpty else { return nil }
        return text.count > 420 ? String(text.prefix(420)) + "…" : text
    }
}

@MainActor
final class AppReleaseUpdateStore: ObservableObject {
    enum Status: Equatable {
        case idle, checking, current, failed
        case available(AppReleaseUpdate)
    }

    struct Notice: Equatable {
        let scene: UUID
        let release: AppReleaseUpdate
    }

    private enum Key {
        static let automatic = "releaseUpdateAutomaticEnabled"
        static let lastAttempt = "releaseUpdateLastAttempt"
        static let shownVersions = "releaseUpdateShownVersions"
        static let cachedRelease = "releaseUpdateCachedRelease"
    }

    private struct CachedRelease: Codable {
        static let maximumBytes = 8 * 1024
        static let maximumSummaryBytes = 4 * 1024

        let number: String
        let summary: String?
        let checkedAt: Date

        init(release: AppReleaseUpdate, checkedAt: Date) {
            number = release.version.number
            summary = release.summary.flatMap { $0.utf8.count <= Self.maximumSummaryBytes ? $0 : nil }
            self.checkedAt = checkedAt
        }

        var release: AppReleaseUpdate? {
            guard let version = AppReleaseVersion(number), (summary?.utf8.count ?? 0) <= Self.maximumSummaryBytes
            else { return nil }
            return AppReleaseUpdate(version: version, summary: summary)
        }
    }

    static let shared = AppReleaseUpdateStore()
    static let interval: TimeInterval = 24 * 60 * 60

    let installedVersionText: String
    @Published private(set) var automaticEnabled: Bool
    // Only an explicit check owns the progress and failure messages in Settings.
    @Published private(set) var status: Status = .idle
    @Published private(set) var notice: Notice?

    var latest: AppReleaseUpdate? {
        guard case .available(let release) = status else { return nil }
        return release
    }

    private let defaults: UserDefaults
    private let installedVersion: AppReleaseVersion?
    private let now: @MainActor () -> Date
    private let fetch: @Sendable () async throws -> AppReleaseUpdate
    private var activeScenes = Set<UUID>()
    private var noticeScenes: [UUID] = []
    private var pendingNotice: AppReleaseUpdate?
    private var request: Task<Void, Never>?
    private var generation = 0
    private var cachedRelease: CachedRelease?
    private var statusDate: Date?

    init(
        defaults: UserDefaults = .standard,
        installedVersionText: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        now: @escaping @MainActor () -> Date = Date.init,
        fetch: @escaping @Sendable () async throws -> AppReleaseUpdate = { try await AppReleaseUpdateClient().fetch() }
    ) {
        self.defaults = defaults
        self.installedVersionText = installedVersionText
        installedVersion = AppReleaseVersion(installedVersionText)
        self.now = now
        self.fetch = fetch
        automaticEnabled = defaults.object(forKey: Key.automatic) as? Bool ?? true
        if let data = defaults.data(forKey: Key.cachedRelease) {
            if data.count <= CachedRelease.maximumBytes,
               let cached = try? PropertyListDecoder().decode(CachedRelease.self, from: data),
               let release = cached.release, let installedVersion, release.version > installedVersion,
               isFresh(cached.checkedAt) {
                cachedRelease = cached
                setStatus(.available(release), at: cached.checkedAt)
            } else {
                defaults.removeObject(forKey: Key.cachedRelease)
            }
        }
    }

    func updateScene(_ id: UUID, active: Bool, canPresentNotice: Bool) {
        if active { discardExpiredResults() }
        noticeScenes.removeAll { $0 == id }
        if active, canPresentNotice {
            noticeScenes.append(id)
        } else if let notice, notice.scene == id {
            if pendingNotice == nil, !hasShown(notice.release.version) { pendingNotice = notice.release }
            self.notice = nil
        }
        if active {
            if activeScenes.insert(id).inserted { checkAutomaticallyIfNeeded() }
        } else {
            activeScenes.remove(id)
            if activeScenes.isEmpty { cancelRequest() }
        }
        presentPendingNotice()
    }

    func setAutomaticEnabled(_ enabled: Bool) {
        guard enabled != automaticEnabled else { return }
        discardExpiredResults()
        defaults.set(enabled, forKey: Key.automatic)
        automaticEnabled = enabled
        if enabled {
            checkAutomaticallyIfNeeded()
        } else {
            if status != .checking { cancelRequest() }
            pendingNotice = nil
            notice = nil
        }
    }

    func checkManually() {
        guard !activeScenes.isEmpty, status != .checking else { return }
        discardExpiredResults()
        pendingNotice = nil
        notice = nil
        setStatus(.checking)
        if request == nil { startRequest() }
    }

    func discardExpiredResults() {
        if let cachedRelease, !isFresh(cachedRelease.checkedAt) {
            clearCachedRelease()
            pendingNotice = nil
            notice = nil
        }
        if let statusDate, !isFresh(statusDate) { setStatus(.idle) }
    }

    func dismissNotice(for scene: UUID) {
        guard let notice, notice.scene == scene else { return }
        confirmNotice(for: scene, version: notice.release.version)
        self.notice = nil
    }

    func confirmNotice(for scene: UUID, version: AppReleaseVersion) {
        guard notice?.scene == scene, notice?.release.version == version, !hasShown(version) else { return }
        var shown = defaults.stringArray(forKey: Key.shownVersions) ?? []
        shown.append(version.tag)
        defaults.set(shown, forKey: Key.shownVersions)
    }

    private func hasShown(_ version: AppReleaseVersion) -> Bool {
        defaults.stringArray(forKey: Key.shownVersions)?.contains(version.tag) ?? false
    }

    func clearLocalData() {
        cancelRequest()
        setStatus(.idle)
        clearCachedRelease()
        pendingNotice = nil
        notice = nil
        defaults.removeObject(forKey: Key.automatic)
        defaults.removeObject(forKey: Key.lastAttempt)
        defaults.removeObject(forKey: Key.shownVersions)
        automaticEnabled = true
    }

    private func checkAutomaticallyIfNeeded() {
        guard automaticEnabled, installedVersion != nil, request == nil, !activeScenes.isEmpty else { return }
        if let lastAttempt = defaults.object(forKey: Key.lastAttempt) as? Date,
           isFresh(lastAttempt) {
            return
        }
        if status == .current || status == .failed { setStatus(.idle) }
        startRequest()
    }

    private func startRequest() {
        guard !activeScenes.isEmpty else { return }
        defaults.set(now(), forKey: Key.lastAttempt)
        generation &+= 1
        let operation = generation
        request = Task { [weak self, fetch] in
            let result: Result<AppReleaseUpdate, Error>
            do {
                try Task.checkCancellation()
                result = .success(try await fetch())
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled, let self, operation == generation else { return }
            finish(result)
        }
    }

    private func finish(_ result: Result<AppReleaseUpdate, Error>) {
        request = nil
        let isManual = status == .checking
        let checkedAt = now()
        guard case .success(let release) = result, let installedVersion else {
            discardExpiredResults()
            if isManual { setStatus(.failed, at: checkedAt) }
            return
        }
        guard release.version > installedVersion else {
            clearCachedRelease()
            pendingNotice = nil
            notice = nil
            setStatus(isManual ? .current : .idle, at: isManual ? checkedAt : nil)
            return
        }
        let cached = CachedRelease(release: release, checkedAt: checkedAt)
        cachedRelease = cached
        if let data = try? PropertyListEncoder().encode(cached), data.count <= CachedRelease.maximumBytes {
            defaults.set(data, forKey: Key.cachedRelease)
        } else {
            defaults.removeObject(forKey: Key.cachedRelease)
        }
        setStatus(.available(release), at: checkedAt)
        if !isManual {
            pendingNotice = release
            presentPendingNotice()
        }
    }

    private func presentPendingNotice() {
        guard automaticEnabled, let pendingNotice, let scene = noticeScenes.last else { return }
        self.pendingNotice = nil
        guard !hasShown(pendingNotice.version) else { return }
        notice = Notice(scene: scene, release: pendingNotice)
    }

    private func cancelRequest() {
        generation &+= 1
        request?.cancel()
        request = nil
        if status == .checking {
            if let cachedRelease, let release = cachedRelease.release, isFresh(cachedRelease.checkedAt) {
                setStatus(.available(release), at: cachedRelease.checkedAt)
            } else {
                setStatus(.idle)
            }
        }
    }

    private func isFresh(_ checkedAt: Date) -> Bool {
        (0..<Self.interval).contains(now().timeIntervalSince(checkedAt))
    }

    private func setStatus(_ next: Status, at date: Date? = nil) {
        statusDate = date
        status = next
    }

    private func clearCachedRelease() {
        cachedRelease = nil
        defaults.removeObject(forKey: Key.cachedRelease)
    }
}
