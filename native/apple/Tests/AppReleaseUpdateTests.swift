import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

final class AppReleaseUpdateTests: XCTestCase {
    func testVersionComparisonUsesThreeCanonicalNumericParts() throws {
        let earlier = try XCTUnwrap(AppReleaseVersion("0.9.9"))
        let later = try XCTUnwrap(AppReleaseVersion("0.10.0"))
        XCTAssertLessThan(earlier, later)
        XCTAssertEqual(later.tag, "v0.10.0")
        XCTAssertNotNil(AppReleaseVersion("999999999.0.0"))
        for invalid in ["v0.4.4", "0.04.4", "0.4", "0.4.4.1", "0.4.4+1", "０.4.4", "0.4.-1", "0.4.4 ", "1000000000.0.0"] {
            XCTAssertNil(AppReleaseVersion(invalid), invalid)
        }
    }

    func testFixedAnonymousRequest() {
        let request = AppReleaseUpdateClient.request()
        XCTAssertEqual(request.url?.absoluteString, "https://where-to-study.cn/api/releases/latest")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.allHTTPHeaderFields, ["Accept": "application/json", "User-Agent": "WhereToStudy-ReleaseCheck"])
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertLessThanOrEqual(request.timeoutInterval, 10)
        let configuration = AppReleaseUpdateClient.configuration()
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertNil(configuration.urlCache)
        XCTAssertLessThanOrEqual(configuration.timeoutIntervalForResource, 10)
    }

    func testUnhealthyMalformedAndWrongRepositoryReleasesAreRejected() throws {
        let client = AppReleaseUpdateClient()
        XCTAssertEqual(try client.parse(payload()).version.tag, "v0.4.10")
        let invalid = [
            payload(status: "unavailable"),
            payload(repository: "other/where_to_study"),
            payload(releaseOverrides: ["draft": true]),
            payload(releaseOverrides: ["prerelease": true]),
            payload(releaseOverrides: ["prerelease": "false"]),
            payload(releaseOverrides: ["tag_name": "v0.4.10-rc1"]),
            payload(releaseOverrides: ["tag_name": "v0.4.010"]),
            payload(releaseOverrides: ["html_url": "https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.10?tracking=1"]),
            payload(releaseOverrides: ["html_url": "https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.11"]),
            payload(releaseOverrides: ["html_url": "https://github.com.example/Nemoyuzx/where_to_study/releases/tag/v0.4.10"]),
            payload(releaseOverrides: ["html_url": "https://evil.example/"]),
            Data(repeating: 32, count: AppReleaseUpdateClient.maximumBytes + 1),
        ]
        for data in invalid {
            XCTAssertThrowsError(try client.parse(data))
        }
    }

    func testPlainNotesPreferTheCurrentPlatformThenSummaryThenBody() throws {
        let body = """
        Common notes.

        More introductory text.

        ## iOS / iPadOS
        - **The tablet layout** is improved.
        - [Download an IPA](https://github.com/example/releases/download/app.ipa)

        ## macOS
        - The Mac handles [calendar links](https://example.com/notes).

        ## Android
        - Unrelated notes.
        """
        let data = payload(releaseOverrides: ["body": body, "update_summary": "Generic overview."])
        XCTAssertEqual(try AppReleaseUpdateClient(platform: .iOS).parse(data).summary, "The tablet layout is improved.")
        XCTAssertEqual(try AppReleaseUpdateClient(platform: .macOS).parse(data).summary, "The Mac handles calendar links.")
        let client = AppReleaseUpdateClient(platform: .iOS)
        let withoutAppleSections = "# What's new\r\nFirst paragraph.\r\nWraps here.\r\n\r\nSecond paragraph.\r\n\r\n## Android\r\nNotes"
        let withSummary = payload(releaseOverrides: ["update_summary": "New **common** update.", "body": withoutAppleSections])
        XCTAssertEqual(try client.parse(withSummary).summary, "New common update.")
        XCTAssertEqual(try client.parse(payload(releaseOverrides: ["body": withoutAppleSections])).summary, "First paragraph. Wraps here.")
        XCTAssertNil(try client.parse(payload()).summary)
        let oversized = try client.parse(payload(releaseOverrides: ["update_summary": String(repeating: "文", count: 500)]))
        XCTAssertEqual(oversized.summary?.count, 421)
    }

    @MainActor
    func testAutomaticChecksRespectForegroundRateLimitFailureAndPersistentNotice() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = AppReleaseTestFeed()
        var now = Date(timeIntervalSince1970: 1_000_000)
        func makeStore() -> AppReleaseUpdateStore {
            AppReleaseUpdateStore(defaults: defaults, installedVersionText: "0.4.4", now: { now }, fetch: feed.fetch)
        }
        let store = makeStore()
        let window = UUID()
        XCTAssertTrue(store.automaticEnabled)
        store.updateScene(window, active: false, canPresentNotice: false)
        store.checkManually()
        XCTAssertEqual(store.status, .idle)

        store.updateScene(window, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 1 }
        await feed.reply(to: 1, version: nil)
        store.updateScene(window, active: false, canPresentNotice: false)
        now += AppReleaseUpdateStore.interval - 1
        store.updateScene(window, active: true, canPresentNotice: true)
        XCTAssertNil(store.latest)
        XCTAssertNil(store.notice)
        XCTAssertEqual(store.status, .idle)
        let callsBeforeDue = await feed.count
        XCTAssertEqual(callsBeforeDue, 1)

        now += 1
        store.updateScene(window, active: false, canPresentNotice: false)
        store.updateScene(window, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 2 }
        await feed.reply(to: 2, version: "0.4.10")
        try await waitUntil { store.latest?.version.tag == "v0.4.10" }
        XCTAssertNil(store.notice)
        store.updateScene(window, active: true, canPresentNotice: true)
        XCTAssertEqual(store.notice?.scene, window)
        store.dismissNotice(for: window)
        store.updateScene(window, active: true, canPresentNotice: true)
        XCTAssertNil(store.notice)
        store.updateScene(window, active: false, canPresentNotice: false)

        let restarted = makeStore()
        now += AppReleaseUpdateStore.interval
        restarted.updateScene(window, active: true, canPresentNotice: true)
        try await waitUntil { await feed.count == 3 }
        await feed.reply(to: 3, version: "0.4.10")
        try await waitUntil { restarted.latest?.version.tag == "v0.4.10" }
        XCTAssertNil(restarted.notice)
    }

    @MainActor
    func testToggleAndLocalClearCancelOldCallbacksAndManualWorksWithAutomaticDisabled() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = AppReleaseTestFeed()
        let store = AppReleaseUpdateStore(defaults: defaults, installedVersionText: "0.4.4", fetch: feed.fetch)
        let window = UUID()
        store.updateScene(window, active: true, canPresentNotice: true)
        try await waitUntil { await feed.count == 1 }
        store.setAutomaticEnabled(false)
        XCTAssertFalse(AppReleaseUpdateStore(defaults: defaults).automaticEnabled)
        await feed.reply(to: 1, version: "0.4.20")
        store.checkManually()
        try await waitUntil { await feed.count == 2 }
        XCTAssertEqual(store.status, .checking)
        XCTAssertNil(store.latest)
        await feed.reply(to: 2, version: "0.4.3")
        try await waitUntil { store.status == .current }
        XCTAssertNil(store.notice)

        store.checkManually()
        try await waitUntil { await feed.count == 3 }
        store.clearLocalData()
        XCTAssertTrue(store.automaticEnabled)
        XCTAssertNil(defaults.object(forKey: "releaseUpdateLastAttempt"))
        await feed.reply(to: 3, version: "0.4.21")

        store.checkManually()
        try await waitUntil { await feed.count == 4 }
        await feed.reply(to: 4, version: nil)
        try await waitUntil { store.status == .failed }
        XCTAssertNil(store.notice)
        XCTAssertNil(store.latest)

        store.checkManually()
        try await waitUntil { await feed.count == 5 }
        await feed.reply(to: 5, version: "0.4.11")
        try await waitUntil { store.latest?.version.tag == "v0.4.11" }
        XCTAssertEqual(store.latest?.version.tag, "v0.4.11")
        XCTAssertNil(store.notice)
    }

    @MainActor
    func testOneNoticeAcrossWindowsAndManualJoinsInFlightCheck() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = AppReleaseTestFeed()
        let store = AppReleaseUpdateStore(defaults: defaults, installedVersionText: "0.4.4", fetch: feed.fetch)
        let first = UUID()
        let second = UUID()
        store.updateScene(first, active: true, canPresentNotice: true)
        store.updateScene(second, active: true, canPresentNotice: true)
        try await waitUntil { await feed.count == 1 }
        await feed.reply(to: 1, version: "0.4.5")
        try await waitUntil { store.notice?.scene == second }
        let shownVersion = try XCTUnwrap(store.notice?.release.version)
        store.confirmNotice(for: second, version: shownVersion)
        store.updateScene(second, active: false, canPresentNotice: false)
        XCTAssertNil(store.notice)

        store.clearLocalData()
        store.updateScene(second, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 2 }
        store.checkManually()
        XCTAssertEqual(store.status, .checking)
        await feed.reply(to: 2, version: "0.4.6")
        try await waitUntil { store.latest?.version.tag == "v0.4.6" }
        XCTAssertNil(store.notice)
        let calls = await feed.count
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testAutomaticResultsReplaceManualCurrentAndFailureMessages() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = AppReleaseTestFeed()
        var now = Date(timeIntervalSince1970: 1_000_000)
        let store = AppReleaseUpdateStore(defaults: defaults, installedVersionText: "0.4.4", now: { now }, fetch: feed.fetch)
        let scene = UUID()
        store.updateScene(scene, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 1 }
        store.checkManually()
        await feed.reply(to: 1, version: "0.4.4")
        try await waitUntil { store.status == .current }

        store.updateScene(scene, active: false, canPresentNotice: false)
        now += AppReleaseUpdateStore.interval
        store.updateScene(scene, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 2 }
        XCTAssertEqual(store.status, .idle)
        await feed.reply(to: 2, version: "0.4.5")
        try await waitUntil { store.latest?.version.tag == "v0.4.5" }

        store.checkManually()
        try await waitUntil { await feed.count == 3 }
        await feed.reply(to: 3, version: nil)
        try await waitUntil { store.status == .failed }
        XCTAssertNil(store.latest)
        store.updateScene(scene, active: false, canPresentNotice: false)
        now += AppReleaseUpdateStore.interval
        store.updateScene(scene, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 4 }
        XCTAssertEqual(store.status, .idle)
        now += 1
        await feed.reply(to: 4, version: "0.4.6")
        try await waitUntil { store.latest?.version.tag == "v0.4.6" }

        store.updateScene(scene, active: false, canPresentNotice: false)
        now += AppReleaseUpdateStore.interval - 1
        store.updateScene(scene, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 5 }
        XCTAssertEqual(store.latest?.version.tag, "v0.4.6")
        await feed.reply(to: 5, version: "0.4.4")
        try await waitUntil { store.status == .idle }
        XCTAssertNil(store.latest)
        XCTAssertNil(defaults.data(forKey: "releaseUpdateCachedRelease"))
    }

    @MainActor
    func testRestartRestoresFreshSummaryWithoutRepeatingNoticeAndClearRemovesIt() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = AppReleaseTestFeed()
        var now = Date(timeIntervalSince1970: 1_000_000)
        func makeStore(installed: String = "0.4.4") -> AppReleaseUpdateStore {
            AppReleaseUpdateStore(defaults: defaults, installedVersionText: installed, now: { now }, fetch: feed.fetch)
        }
        let scene = UUID()
        let store = makeStore()
        store.updateScene(scene, active: true, canPresentNotice: true)
        try await waitUntil { await feed.count == 1 }
        await feed.reply(to: 1, version: "0.4.5")
        try await waitUntil { store.notice != nil }
        store.dismissNotice(for: scene)
        let cached = try XCTUnwrap(defaults.data(forKey: "releaseUpdateCachedRelease"))
        XCTAssertLessThan(cached.count, 8 * 1024)

        now += AppReleaseUpdateStore.interval - 1
        let restarted = makeStore()
        restarted.updateScene(scene, active: true, canPresentNotice: true)
        XCTAssertEqual(restarted.latest?.version.tag, "v0.4.5")
        XCTAssertEqual(restarted.latest?.summary, "Release notes.")
        XCTAssertNil(restarted.notice)
        let checks = await feed.count
        XCTAssertEqual(checks, 1)
        restarted.setAutomaticEnabled(false)
        XCTAssertEqual(makeStore().latest?.version.tag, "v0.4.5")

        let afterUpgrade = makeStore(installed: "0.4.5")
        XCTAssertEqual(afterUpgrade.status, .idle)
        XCTAssertNil(defaults.data(forKey: "releaseUpdateCachedRelease"))
        defaults.set(cached, forKey: "releaseUpdateCachedRelease")
        now += 1
        restarted.discardExpiredResults()
        XCTAssertEqual(restarted.status, .idle)
        XCTAssertNil(makeStore().latest)

        now -= 1
        defaults.set(cached, forKey: "releaseUpdateCachedRelease")
        let afterExpiryTest = makeStore()
        XCTAssertNotNil(afterExpiryTest.latest)
        afterExpiryTest.clearLocalData()
        XCTAssertEqual(afterExpiryTest.status, .idle)
        XCTAssertNil(defaults.data(forKey: "releaseUpdateCachedRelease"))
        XCTAssertNil(makeStore().latest)
    }

    @MainActor
    func testClockRollbackInvalidatesFutureCacheAndToggleKeepsExplicitManualCheckRunning() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let feed = AppReleaseTestFeed()
        var now = Date(timeIntervalSince1970: 1_000_000)
        func makeStore() -> AppReleaseUpdateStore {
            AppReleaseUpdateStore(defaults: defaults, installedVersionText: "0.4.4", now: { now }, fetch: feed.fetch)
        }
        let scene = UUID()
        let store = makeStore()
        store.updateScene(scene, active: true, canPresentNotice: false)
        try await waitUntil { await feed.count == 1 }
        store.checkManually()
        await feed.reply(to: 1, version: "0.4.5")
        try await waitUntil { store.latest?.version.tag == "v0.4.5" }
        store.updateScene(scene, active: false, canPresentNotice: false)

        now -= 3600
        let restarted = makeStore()
        XCTAssertEqual(restarted.status, .idle)
        XCTAssertNil(defaults.data(forKey: "releaseUpdateCachedRelease"))
        restarted.updateScene(scene, active: true, canPresentNotice: true)
        try await waitUntil { await feed.count == 2 }
        restarted.checkManually()
        restarted.setAutomaticEnabled(false)
        XCTAssertEqual(restarted.status, .checking)
        await feed.reply(to: 2, version: "0.4.6")
        try await waitUntil { restarted.latest?.version.tag == "v0.4.6" }
        XCTAssertNil(restarted.notice)
        XCTAssertEqual(defaults.object(forKey: "releaseUpdateLastAttempt") as? Date, now)
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "AppReleaseUpdateTests.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    private func payload(
        status: String = "healthy",
        repository: String = "Nemoyuzx/where_to_study",
        releaseOverrides: [String: Any] = [:]
    ) -> Data {
        var release: [String: Any] = [
            "tag_name": "v0.4.10",
            "html_url": "https://github.com/Nemoyuzx/where_to_study/releases/tag/v0.4.10",
            "assets": [["browser_download_url": "https://untrusted.example/app.ipa"]],
        ]
        release.merge(releaseOverrides) { _, override in override }
        return try! JSONSerialization.data(withJSONObject: [
            "status": status, "repository": repository, "release": release,
        ])
    }

    @MainActor
    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        for _ in 0..<100 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Update state did not settle")
    }
}

private actor AppReleaseTestFeed {
    private(set) var count = 0
    private var requests: [Int: CheckedContinuation<AppReleaseUpdate, Error>] = [:]

    func fetch() async throws -> AppReleaseUpdate {
        count += 1
        return try await withCheckedThrowingContinuation { requests[count] = $0 }
    }

    func reply(to id: Int, version: String?) {
        guard let request = requests.removeValue(forKey: id) else {
            XCTFail("Unexpected release request \(id)")
            return
        }
        if let version = version.flatMap(AppReleaseVersion.init) {
            request.resume(returning: AppReleaseUpdate(version: version, summary: "Release notes."))
        } else {
            request.resume(throwing: URLError(.notConnectedToInternet))
        }
    }
}
