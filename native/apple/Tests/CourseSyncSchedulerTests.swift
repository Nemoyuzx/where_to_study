import XCTest
import Combine
#if os(macOS)
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

@MainActor
final class CourseSyncSchedulerTests: XCTestCase {

    func testExpiredSchedulerWaiterCannotPublishALateAuthenticationFailure() async throws {
        let scheduler = CourseSyncScheduler(defaults: makeIsolatedDefaults())
        var resumeResponse: CheckedContinuation<Void, Never>?
        var responseReturned = false
        var alerts = 0
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                await withCheckedContinuation { resumeResponse = $0 }
                responseReturned = true
                return .requiresMFA("synthetic late authentication failure")
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in alerts += 1 }
        )

        let task = Task { await scheduler.triggerSync(.iosBackgroundAppRefresh) }
        for _ in 0..<20 where resumeResponse == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let release = try XCTUnwrap(resumeResponse)
        task.cancel()
        let succeeded = await task.value
        XCTAssertFalse(succeeded)
        release.resume()
        for _ in 0..<20 where !responseReturned {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertTrue(responseReturned)
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
        XCTAssertNil(scheduler.teachingCloudLastOutcome)
        XCTAssertEqual(alerts, 0)
    }

    func testReviewMFAStillPausesAfterRestart() async {
        let defaults = makeIsolatedDefaults()
        let s = CourseSyncScheduler(defaults: defaults)
        s.configureHandlers(syncTeachingCloud: { _ in .requiresMFA("challenge") }, syncQMplus: { _ in .skipped },
                            collectDeadlines: { [] }, onMFARequired: { _, _ in })
        _ = await s.triggerSync(.manual)
        XCTAssertTrue(s.teachingCloudState.requiresMFA)
        let next = CourseSyncScheduler(defaults: defaults)
        var attempts = 0
        next.configureHandlers(syncTeachingCloud: { _ in attempts += 1; return .skipped }, syncQMplus: { _ in .skipped },
                               collectDeadlines: { [] }, onMFARequired: { _, _ in })
        _ = await next.triggerSync(.appLaunch)
        XCTAssertEqual(attempts, 0, "MFA requires explicit recovery, including after restart")
    }

    func testReviewAuthServerUnavailableShouldBackOff() {
        for error in [
            CalendarDeadlineError.httpStatus(label: "统一认证登录页", status: 503),
            .service("统一认证登录页返回 HTTP 503。"),
            .httpStatus(label: "教学云令牌接口", status: 429),
        ] {
            guard case .networkError = CourseSyncPolicy.classifyTeachingCloudError(error) else {
                return XCTFail("An unavailable or throttled service should back off")
            }
        }
        guard case .authExpired = CourseSyncPolicy.classifyTeachingCloudError(
            CalendarDeadlineError.httpStatus(label: "教学云接口", status: 401)
        ) else {
            return XCTFail("An unauthorized response should pause authentication")
        }
        XCTAssertEqual(UCloudAssignmentClient.loginFailure(redirect: "/authserver/mfa/verify", data: Data()), .verificationRequired)
        XCTAssertEqual(UCloudAssignmentClient.loginFailure(redirect: nil, data: Data(#"<input name="captcha" type="hidden">"#.utf8)), .authenticationRejected)
    }

    func testReviewBackgroundOptOutWhenForegroundTimerQueued() async {
        let s = CourseSyncScheduler(defaults: makeIsolatedDefaults())
        var attempts = 0
        s.configureHandlers(syncTeachingCloud: { _ in attempts += 1; return .skipped }, syncQMplus: { _ in .skipped },
                            collectDeadlines: { [] }, onMFARequired: { _, _ in })
        s.updateConfiguration { $0.backgroundAutoRefreshEnabled = false }
        s.handleForegroundStateChanged(isForeground: false)
        _ = await s.triggerSync(.foregroundTimer)
        XCTAssertEqual(attempts, 0, "A queued foreground timer must respect opt-out when the app has become inactive")
    }

    private func reviewQMFixture() throws -> Data {
        let livePayload = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1,
            "source": "qmplus",
            "fetched_at": "2026-12-12T02:00:00.000Z",
            "ok": true,
            "partial": false,
            "warnings": [],
            "courses": [[
                "id": "101",
                "name": "EBU6304",
                "short_name": "EBU6304",
                "url": "https://qmplus.qmul.ac.uk/course/view.php?id=101",
                "start_at": NSNull(),
                "end_at": NSNull(),
                "current_term_status": "current"
            ]],
            "activities": [[
                "id": "1",
                "course_id": "101",
                "title": "Coursework 1",
                "kind": "assignment",
                "url": "https://qmplus.qmul.ac.uk/mod/assign/view.php?id=1",
                "due_at": "2026-12-15T12:00:00.000Z",
                "opens_at": NSNull(),
                "closes_at": NSNull(),
                "cutoff_at": NSNull(),
                "time_limit_seconds": NSNull(),
                "status": "No submissions have been made yet",
                "detail_status": "available",
                "raw_time_text": NSNull()
            ]]
        ])
        return livePayload
    }

    func testReviewQMplusSourceTimeEndToEnd() async throws {
        let store = QMplusStore(defaults: makeIsolatedDefaults(), allowsCredentialStorage: false,
                                businessCache: CourseBusinessCacheStorage(directory: nil, enabled: false))
        let s = CourseSyncScheduler(defaults: makeIsolatedDefaults())
        let data = try reviewQMFixture()
        store.onSynchronizationSucceeded = { [weak store, weak s] in
            let date = store?.snapshot.flatMap { QMplusSnapshotPolicy.utcDate($0.fetchedAt) }
            s?.recordExternalSyncSuccess(for: .qmplus, fetchedAt: date)
        }
        s.configureHandlers(syncTeachingCloud: { _ in .skipped }, syncQMplus: { trigger in
            guard store.beginConnectionOwner(quiet: true), let id = store.beginSynchronization() else { return .skipped }
            Task { @MainActor in store.receive(data, request: id) }
            return await store.awaitSyncOutcomeForTesting(passiveBackground: trigger.isBackgroundExecution)
        }, collectDeadlines: { [] }, onMFARequired: { _, _ in })
        let original = try XCTUnwrap(QMplusSnapshotPolicy.utcDate("2026-12-12T02:00:00.000Z"))
        #if os(macOS)
        _ = await s.triggerSync(.backgroundTimer)
        XCTAssertEqual(s.qmplusLastSuccessfulSyncAt, original, "Use snapshot timestamp across real completion callback")
        #endif
        _ = await s.triggerSync(.manual)
        XCTAssertEqual(s.qmplusLastOutcome, .synced(fetchedAt: original))
    }

    private func makeIsolatedDefaults(name: String = #function) -> UserDefaults {
        let suite = "com.nemoyu.wheretostudy.tests.coursesync.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testEffectiveIntervalCoversForegroundBackgroundAndNearDeadline() {
        var config = CourseAutoSyncConfiguration()
        XCTAssertEqual(
            CourseSyncPolicy.effectiveInterval(configuration: config, isForeground: true, hasNearDeadline: false),
            15 * 60
        )
        XCTAssertEqual(
            CourseSyncPolicy.effectiveInterval(configuration: config, isForeground: false, hasNearDeadline: false),
            30 * 60
        )
        XCTAssertEqual(
            CourseSyncPolicy.effectiveInterval(configuration: config, isForeground: true, hasNearDeadline: true),
            10 * 60
        )
        XCTAssertEqual(
            CourseSyncPolicy.effectiveInterval(configuration: config, isForeground: false, hasNearDeadline: true),
            10 * 60
        )

        config.accelerateNearDeadline = false
        XCTAssertEqual(
            CourseSyncPolicy.effectiveInterval(configuration: config, isForeground: false, hasNearDeadline: true),
            30 * 60
        )

        config.backgroundAutoRefreshEnabled = false
        XCTAssertNil(
            CourseSyncPolicy.effectiveInterval(configuration: config, isForeground: false, hasNearDeadline: true)
        )
        XCTAssertEqual(
            CourseSyncPolicy.effectiveInterval(configuration: config, isForeground: true, hasNearDeadline: false),
            15 * 60
        )
    }

    func testNearDeadlineWindowMatchesOnlyNext24Hours() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        XCTAssertFalse(CourseSyncPolicy.hasUpcomingDeadlineWithin24Hours([now.addingTimeInterval(-60)], now: now))
        XCTAssertFalse(CourseSyncPolicy.hasUpcomingDeadlineWithin24Hours([now.addingTimeInterval(25 * 3600)], now: now))
        XCTAssertTrue(CourseSyncPolicy.hasUpcomingDeadlineWithin24Hours([now.addingTimeInterval(6 * 3600)], now: now))
        XCTAssertTrue(CourseSyncPolicy.hasUpcomingDeadlineWithin24Hours([now.addingTimeInterval(24 * 3600)], now: now))
    }

    func testSingleFlightPreventsConcurrentDuplicateSyncs() async throws {
        try await checkOverlappingSyncs(first: .manual, joining: .backgroundTimer,
                                        expectedCloud: [.manual], expectedQMplus: [.manual])
    }

    func testManualSyncDuringBackgroundFlightRunsOneForegroundFollowUp() async throws {
        #if os(iOS)
        let qmplus: [CourseSyncTrigger] = [.manual]
        #else
        let qmplus: [CourseSyncTrigger] = [.backgroundTimer, .manual]
        #endif
        try await checkOverlappingSyncs(first: .backgroundTimer, joining: .manual,
                                        expectedCloud: [.backgroundTimer, .manual], expectedQMplus: qmplus)
    }

    private func checkOverlappingSyncs(first: CourseSyncTrigger, joining: CourseSyncTrigger,
                                       expectedCloud: [CourseSyncTrigger], expectedQMplus: [CourseSyncTrigger]) async throws {
        let scheduler = CourseSyncScheduler(defaults: makeIsolatedDefaults())
        var cloudCalls: [CourseSyncTrigger] = []
        var qmplusCalls: [CourseSyncTrigger] = []
        var resumeCloud: CheckedContinuation<Void, Never>?
        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                cloudCalls.append(trigger)
                if cloudCalls.count == 1 {
                    await withCheckedContinuation { resumeCloud = $0 }
                }
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { trigger in
                qmplusCalls.append(trigger)
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        // The order matters: a manual request joining background work asks
        // for a foreground pass. Hold the first call until the second joins.
        let initial = Task { @MainActor in await scheduler.triggerSync(first) }
        for _ in 0..<100 where resumeCloud == nil { await Task.yield() }
        let release = try XCTUnwrap(resumeCloud)
        // Both calls run on the main actor. The queued release cannot run
        // until triggerSync has registered its waiter and suspended.
        Task { @MainActor in release.resume() }
        let joined = await scheduler.triggerSync(joining)
        let started = await initial.value
        for _ in 0..<100 where qmplusCalls.count < expectedQMplus.count || scheduler.isSyncing {
            await Task.yield()
        }
        XCTAssertTrue(started)
        XCTAssertTrue(joined)
        XCTAssertEqual(cloudCalls, expectedCloud)
        XCTAssertEqual(qmplusCalls, expectedQMplus)
        XCTAssertNotNil(scheduler.lastSuccessfulSyncAt)
    }

    func testAuthExpirationAndMFAPauseOnlyAffectedSourceUntilReauthenticated() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var cloudCalls = 0
        var qmplusCalls = 0
        var mfaNotices: [CourseSyncSource] = []

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                qmplusCalls += 1
                return .requiresMFA("MFA required")
            },
            collectDeadlines: { [] },
            onMFARequired: { source, _ in
                mfaNotices.append(source)
            }
        )

        #if os(iOS)
        let timerTrigger: CourseSyncTrigger = .foregroundTimer
        #else
        let timerTrigger: CourseSyncTrigger = .backgroundTimer
        #endif

        _ = await scheduler.triggerSync(timerTrigger)
        XCTAssertEqual(cloudCalls, 1)
        XCTAssertEqual(qmplusCalls, 1)
        XCTAssertEqual(mfaNotices, [.qmplus])
        XCTAssertTrue(scheduler.qmplusState.requiresMFA)
        XCTAssertFalse(scheduler.teachingCloudState.isPausedForAuthentication)

        // Second timer tick skips paused QMplus but still syncs Teaching Cloud.
        _ = await scheduler.triggerSync(timerTrigger)
        XCTAssertEqual(cloudCalls, 2)
        XCTAssertEqual(qmplusCalls, 1)
        XCTAssertEqual(mfaNotices, [.qmplus])

        // Marking QMplus authenticated resumes scheduling for QMplus.
        scheduler.markAuthenticated(.qmplus)
        XCTAssertEqual(scheduler.qmplusState, .ready)
        _ = await scheduler.triggerSync(timerTrigger)
        XCTAssertEqual(qmplusCalls, 2)
        XCTAssertEqual(mfaNotices, [.qmplus, .qmplus])
    }

    func testIOSBackgroundAppRefreshRunsOnlyTeachingCloud() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var cloudCalls = 0
        var qmplusCalls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                qmplusCalls += 1
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        let synced = await scheduler.triggerSync(.iosBackgroundAppRefresh)
        XCTAssertTrue(synced)
        XCTAssertEqual(cloudCalls, 1)
        XCTAssertEqual(qmplusCalls, 0)
    }

    func testSleepPausesSyncAndWakeTriggersCatchUp() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var cloudCalls = 0
        var lastTrigger: CourseSyncTrigger?

        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                cloudCalls += 1
                lastTrigger = trigger
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.handleSystemWillSleep()
        XCTAssertTrue(scheduler.isSystemSleeping)
        XCTAssertNil(scheduler.nextScheduledSyncAt)
        let duringSleep = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertFalse(duringSleep)
        XCTAssertEqual(cloudCalls, 0)

        scheduler.handleSystemDidWake()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(scheduler.isSystemSleeping)
        XCTAssertEqual(cloudCalls, 1)
        XCTAssertEqual(lastTrigger, .systemWake)
    }

    func testNetworkErrorBacksOffAndRecoversOnSuccess() async {
        final class ClockBox: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        let defaults = makeIsolatedDefaults()
        let baseNow = Date(timeIntervalSince1970: 1_770_000_000)
        let clock = ClockBox(baseNow)
        let scheduler = CourseSyncScheduler(defaults: defaults, nowProvider: { clock.now })
        var cloudCalls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                return cloudCalls == 1 ? .networkError("offline") : .synced(fetchedAt: clock.now)
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        _ = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertEqual(cloudCalls, 1)
        if case let .backingOff(retryAfter, failures, _) = scheduler.teachingCloudState {
            XCTAssertEqual(failures, 1)
            XCTAssertEqual(retryAfter.timeIntervalSince(baseNow), CourseSyncPolicy.initialRetryDelay, accuracy: 1)
        } else {
            XCTFail("Expected backingOff state")
        }

        // Immediate background tick before retryAfter is skipped.
        _ = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertEqual(cloudCalls, 1)

        // Advance past retryAfter and succeed -> state resets to .ready.
        clock.now = baseNow.addingTimeInterval(CourseSyncPolicy.initialRetryDelay + 5)
        _ = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertEqual(cloudCalls, 2)
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
    }

    func testSettingsPersistenceAndForegroundNotificationPolicy() {
        let defaults = makeIsolatedDefaults()
        let config = CourseAutoSyncConfiguration(
            refreshOnAppLaunch: false,
            backgroundAutoRefreshEnabled: true,
            backgroundRefreshIntervalMinutes: 60,
            accelerateNearDeadline: false,
            newAssignmentNotificationsEnabled: true
        )
        CourseAutoSyncSettings.saveConfiguration(config, defaults: defaults)
        let loaded = CourseAutoSyncSettings.loadConfiguration(defaults: defaults)
        XCTAssertEqual(loaded, config)

        let allowed = DailyCourseNotificationForegroundPolicy.presentationOptions(
            identifier: "\(CourseSyncNotificationIdentifiers.newAssignmentPrefix)assignments.1",
            isEnabled: false,
            preClassEnabled: false,
            newAssignmentEnabled: true
        )
        XCTAssertFalse(allowed.isEmpty)

        let disabled = DailyCourseNotificationForegroundPolicy.presentationOptions(
            identifier: "\(CourseSyncNotificationIdentifiers.newAssignmentPrefix)assignments.1",
            isEnabled: false,
            preClassEnabled: false,
            newAssignmentEnabled: false
        )
        XCTAssertTrue(disabled.isEmpty)
    }

    func testDisabledLaunchAndBackgroundTogglesBlockAllAutomaticBackgroundTriggers() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var calls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                calls += 1
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                calls += 1
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.updateConfiguration {
            $0.refreshOnAppLaunch = false
            $0.backgroundAutoRefreshEnabled = false
        }

        // Entry triggers disabled -> appLaunch, foregroundReturn, and coursePageEntry all blocked.
        let launchRan = await scheduler.triggerSync(.appLaunch)
        let foregroundReturnRan = await scheduler.triggerSync(.foregroundReturn)
        let coursePageEntryRan = await scheduler.triggerSync(.coursePageEntry)
        XCTAssertFalse(launchRan)
        XCTAssertFalse(foregroundReturnRan)
        XCTAssertFalse(coursePageEntryRan)
        XCTAssertEqual(calls, 0)

        // App in background + backgroundAutoRefreshEnabled == false -> all background triggers blocked.
        scheduler.handleForegroundStateChanged(isForeground: false)
        let bgTimerRan = await scheduler.triggerSync(.backgroundTimer)
        let iosBgRan = await scheduler.triggerSync(.iosBackgroundAppRefresh)
        let wakeRan = await scheduler.triggerSync(.systemWake)
        let networkRan = await scheduler.triggerSync(.networkReconnected)
        XCTAssertFalse(bgTimerRan)
        XCTAssertFalse(iosBgRan)
        XCTAssertFalse(wakeRan)
        XCTAssertFalse(networkRan)
        XCTAssertEqual(calls, 0)
    }

    func testSoleWaiterCancellationCancelsFlightWhileSharedWaiterPreservesIt() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var innerCancelled = false

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                do {
                    try await Task.sleep(for: .seconds(5))
                    return .synced(fetchedAt: .now)
                } catch is CancellationError {
                    innerCancelled = true
                    return .skipped
                } catch {
                    return .networkError(error.localizedDescription)
                }
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        // Sole caller cancels (simulating iOS BGAppRefreshTask expiration) -> cancels inner flight.
        let sole = Task { @MainActor in
            await scheduler.triggerSync(.iosBackgroundAppRefresh)
        }
        try? await Task.sleep(for: .milliseconds(40))
        sole.cancel()
        _ = await sole.value
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(innerCancelled)

        // Two callers share one flight; cancelling only the first must NOT cancel the shared flight.
        innerCancelled = false
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                do {
                    try await Task.sleep(for: .milliseconds(120))
                    return .synced(fetchedAt: .now)
                } catch is CancellationError {
                    innerCancelled = true
                    return .skipped
                } catch {
                    return .networkError(error.localizedDescription)
                }
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        let first = Task { @MainActor in await scheduler.triggerSync(.manual) }
        try? await Task.sleep(for: .milliseconds(20))
        let second = Task { @MainActor in await scheduler.triggerSync(.foregroundReturn) }
        try? await Task.sleep(for: .milliseconds(20))
        first.cancel()
        let secondResult = await second.value
        _ = await first.value
        XCTAssertFalse(innerCancelled)
        XCTAssertTrue(secondResult)
    }

    func testResetAllStatePreventsStaleInFlightTaskFromWritingBack() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                try? await Task.sleep(for: .milliseconds(80))
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        let flight = Task { @MainActor in
            await scheduler.triggerSync(.manual)
        }
        try? await Task.sleep(for: .milliseconds(20))
        scheduler.resetAllState()
        _ = await flight.value

        XCTAssertNil(scheduler.lastSuccessfulSyncAt)
        XCTAssertNil(CourseAutoSyncSettings.loadLastSuccessfulSyncAt(defaults: defaults))
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
        XCTAssertFalse(scheduler.isSyncing)
    }

    func testTeachingCloudStoreLoadReturnsFalseOnFailureAndTrueOnSuccess() async {
        struct StubClient: TeachingCloudCourseFetching {
            let shouldFail: Bool
            func fetchCurrentCourses(force _: Bool) async throws -> [TeachingCloudCourse] {
                if shouldFail { throw URLError(.notConnectedToInternet) }
                return [TeachingCloudCourse(id: "c1", name: "算法设计")]
            }
            func reset() async {}
        }

        let failingStore = TeachingCloudCourseStore(client: StubClient(shouldFail: true))
        let failed = await failingStore.load(owner: "20230001|1|false", sampleMode: false, force: true)
        XCTAssertFalse(failed)

        let succeedingStore = TeachingCloudCourseStore(client: StubClient(shouldFail: false))
        let succeeded = await succeedingStore.load(owner: "20230001|1|false", sampleMode: false, force: true)
        XCTAssertTrue(succeeded)
    }

    func testBackgroundAuthExpiredRecoversOnForegroundReturnWhileMFARemainsPaused() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var cloudCalls = 0
        var qmplusCalls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                return cloudCalls == 1 ? .authExpired("expired") : .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                qmplusCalls += 1
                return .requiresMFA("mfa")
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        // In background: Teaching Cloud hits authExpired.
        // On macOS, QMplus also runs in background and hits requiresMFA;
        // on iOS, QMplus is skipped in background and only runs in foreground.
        scheduler.handleForegroundStateChanged(isForeground: false)
        _ = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertEqual(cloudCalls, 1)
        XCTAssertTrue(scheduler.teachingCloudState.isPausedForAuthentication)
        #if os(iOS)
        XCTAssertEqual(qmplusCalls, 0)
        XCTAssertEqual(scheduler.qmplusState, .ready)
        #else
        XCTAssertEqual(qmplusCalls, 1)
        XCTAssertTrue(scheduler.qmplusState.requiresMFA)
        #endif

        // Subsequent background tick skips paused sources (and skips QMplus on iOS).
        _ = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertEqual(cloudCalls, 1)
        #if os(iOS)
        XCTAssertEqual(qmplusCalls, 0)
        #else
        XCTAssertEqual(qmplusCalls, 1)
        #endif

        // Returning to foreground allows controlled recovery for authExpired (Teaching Cloud),
        // while keeping MFA-paused source (QMplus) undisturbed until manual / markAuthenticated.
        scheduler.handleForegroundStateChanged(isForeground: true)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(cloudCalls, 2)
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
        XCTAssertEqual(qmplusCalls, 1)
        XCTAssertTrue(scheduler.qmplusState.requiresMFA)
    }

    func testQMplusPassiveBackgroundFailureMarksSnapshotRetainedAndStripsStaleStatus() async throws {
        let defaults = makeIsolatedDefaults()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qmplus-bg-retain-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = CourseBusinessCacheStorage(directory: tempDir, enabled: true)
        let store = QMplusStore(
            defaults: defaults,
            allowsCredentialStorage: false,
            businessCache: cache
        )

        // First perform a live successful sync so isRetainingPreviousSnapshot is false
        // and displaySnapshot exposes the live assignment status ("No submissions have been made yet").
        XCTAssertTrue(store.beginConnectionOwner(quiet: true))
        let liveRequest = try XCTUnwrap(store.beginSynchronization())
        let livePayload = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1,
            "source": "qmplus",
            "fetched_at": "2026-12-12T02:00:00.000Z",
            "ok": true,
            "partial": false,
            "warnings": [],
            "courses": [[
                "id": "101",
                "name": "EBU6304",
                "short_name": "EBU6304",
                "url": "https://qmplus.qmul.ac.uk/course/view.php?id=101",
                "start_at": NSNull(),
                "end_at": NSNull(),
                "current_term_status": "current"
            ]],
            "activities": [[
                "id": "1",
                "course_id": "101",
                "title": "Coursework 1",
                "kind": "assignment",
                "url": "https://qmplus.qmul.ac.uk/mod/assign/view.php?id=1",
                "due_at": "2026-12-15T12:00:00.000Z",
                "opens_at": NSNull(),
                "closes_at": NSNull(),
                "cutoff_at": NSNull(),
                "time_limit_seconds": NSNull(),
                "status": "No submissions have been made yet",
                "detail_status": "available",
                "raw_time_text": NSNull()
            ]]
        ])
        store.receive(livePayload, request: liveRequest)

        XCTAssertNotNil(store.snapshot)
        XCTAssertFalse(store.isRetainingPreviousSnapshot)
        XCTAssertEqual(store.displaySnapshot?.activities.first?.status, "No submissions have been made yet")
        XCTAssertEqual(CourseListEvidence.qmplusCounts(activities: store.displaySnapshot?.activities ?? []).pending, 1)

        // Now simulate a real active passive background sync (with continuation + owner)
        // that ends with session expiration.
        XCTAssertTrue(store.beginConnectionOwner(quiet: true))
        let bgFlight = Task { @MainActor in
            await store.awaitSyncOutcomeForTesting(passiveBackground: true)
        }
        try? await Task.sleep(for: .milliseconds(20))
        store.finishPassiveBackgroundSync(.authExpired("expired"))
        let bgOutcome = await bgFlight.value

        XCTAssertEqual(bgOutcome, .authExpired("expired"))
        XCTAssertFalse(store.hasActiveConnection)
        XCTAssertTrue(store.isRetainingPreviousSnapshot)
        XCTAssertNil(store.displaySnapshot?.activities.first?.status)
        XCTAssertEqual(CourseListEvidence.qmplusCounts(activities: store.displaySnapshot?.activities ?? []).pending, 0)
    }

    func testForegroundReturnDuringIOSBackgroundRefreshRunsFollowUpForQMplus() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var events: [String] = []

        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                events.append("cloud-\(trigger.rawValue)")
                if trigger == .iosBackgroundAppRefresh {
                    try? await Task.sleep(for: .milliseconds(80))
                }
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { trigger in
                events.append("qm-\(trigger.rawValue)")
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.handleForegroundStateChanged(isForeground: false)
        let bgTask = Task { @MainActor in
            await scheduler.triggerSync(.iosBackgroundAppRefresh)
        }
        try? await Task.sleep(for: .milliseconds(20))
        scheduler.handleForegroundStateChanged(isForeground: true)
        _ = await bgTask.value
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertTrue(events.contains("cloud-iosBackgroundAppRefresh"))
        XCTAssertTrue(events.contains("qm-foregroundReturn"))
    }

    func testForegroundReturnDuringBackgroundTimerRecoversAuthExpired() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var qmplusTriggers: [CourseSyncTrigger] = []

        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                #if os(iOS)
                if trigger == .backgroundTimer {
                    try? await Task.sleep(for: .milliseconds(80))
                }
                #else
                _ = trigger
                #endif
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { trigger in
                qmplusTriggers.append(trigger)
                if trigger == .backgroundTimer {
                    try? await Task.sleep(for: .milliseconds(80))
                    return .authExpired("expired")
                }
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.handleForegroundStateChanged(isForeground: false)
        let bgTask = Task { @MainActor in
            await scheduler.triggerSync(.backgroundTimer)
        }
        try? await Task.sleep(for: .milliseconds(20))
        scheduler.handleForegroundStateChanged(isForeground: true)
        _ = await bgTask.value
        try? await Task.sleep(for: .milliseconds(80))

        #if os(iOS)
        XCTAssertEqual(qmplusTriggers, [.foregroundReturn])
        #else
        XCTAssertEqual(qmplusTriggers, [.backgroundTimer, .foregroundReturn])
        #endif
        XCTAssertEqual(scheduler.qmplusState, .ready)
    }

    func testStopAutomaticLoginForInactiveSceneReleasesWaiterWhilePreservingConnection() async {
        let defaults = makeIsolatedDefaults()
        let store = QMplusStore(defaults: defaults, allowsCredentialStorage: false)
        XCTAssertTrue(store.beginConnectionOwner(quiet: true))

        let foregroundWait = Task { @MainActor in
            await store.awaitSyncOutcomeForTesting(passiveBackground: false)
        }
        try? await Task.sleep(for: .milliseconds(20))
        store.stopAutomaticLoginForInactiveScene()

        let outcome = await foregroundWait.value
        XCTAssertEqual(outcome, .skipped)
        XCTAssertTrue(store.hasActiveConnection)
        store.endPresentation()
    }

    func testExpiringBackgroundTaskDoesNotCancelDetachedForegroundFollowUp() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var qmplusCancelled = false
        var qmplusCompleted = false

        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                if trigger == .iosBackgroundAppRefresh {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    qmplusCompleted = true
                    return .synced(fetchedAt: .now)
                } catch is CancellationError {
                    qmplusCancelled = true
                    return .skipped
                } catch {
                    return .networkError(error.localizedDescription)
                }
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.handleForegroundStateChanged(isForeground: false)
        let bgTask = Task { @MainActor in
            await scheduler.triggerSync(.iosBackgroundAppRefresh)
        }
        try? await Task.sleep(for: .milliseconds(20))
        scheduler.handleForegroundStateChanged(isForeground: true)
        _ = await bgTask.value
        // Even if the system expires/cancels the background task right after it finishes,
        // the detached foreground QMplus follow-up must not be cancelled.
        bgTask.cancel()
        try? await Task.sleep(for: .milliseconds(160))

        XCTAssertFalse(qmplusCancelled)
        XCTAssertTrue(qmplusCompleted)
    }

    func testReturningToBackgroundDropsPendingForegroundFollowUp() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var qmplusCalls = 0
        var triggers: [CourseSyncTrigger] = []

        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                triggers.append(trigger)
                if trigger == .iosBackgroundAppRefresh {
                    try? await Task.sleep(for: .milliseconds(80))
                }
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                qmplusCalls += 1
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.handleForegroundStateChanged(isForeground: false)
        let bgTask = Task { @MainActor in
            await scheduler.triggerSync(.iosBackgroundAppRefresh)
        }
        try? await Task.sleep(for: .milliseconds(20))
        scheduler.handleForegroundStateChanged(isForeground: true)
        try? await Task.sleep(for: .milliseconds(10))
        scheduler.handleForegroundStateChanged(isForeground: false)
        _ = await bgTask.value
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(triggers, [.iosBackgroundAppRefresh])
        XCTAssertEqual(qmplusCalls, 0)
    }

    func testBackgroundNetworkReconnectDuringIOSRefreshDoesNotQueueForegroundFollowUp() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var qmplusCalls = 0
        var triggers: [CourseSyncTrigger] = []

        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                triggers.append(trigger)
                if trigger == .iosBackgroundAppRefresh {
                    try? await Task.sleep(for: .milliseconds(80))
                }
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                qmplusCalls += 1
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.handleForegroundStateChanged(isForeground: false)
        let bgTask = Task { @MainActor in
            await scheduler.triggerSync(.iosBackgroundAppRefresh)
        }
        try? await Task.sleep(for: .milliseconds(20))
        _ = await scheduler.triggerSync(.networkReconnected)
        _ = await bgTask.value
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(triggers, [.iosBackgroundAppRefresh])
        XCTAssertEqual(qmplusCalls, 0)
    }

    func testRapidForegroundBackgroundToggleDoesNotRunEntrySyncInBackground() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var calls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                calls += 1
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                calls += 1
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.updateConfiguration { $0.backgroundAutoRefreshEnabled = false }
        scheduler.handleForegroundStateChanged(isForeground: false)
        scheduler.handleForegroundStateChanged(isForeground: true)
        scheduler.handleForegroundStateChanged(isForeground: false)
        try? await Task.sleep(for: .milliseconds(60))

        XCTAssertEqual(calls, 0)
    }

    func testMidFlightBackgroundTransitionSkipsQMplusWhenBackgroundRefreshDisabled() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var cloudCalls = 0
        var qmplusCalls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                try? await Task.sleep(for: .milliseconds(60))
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                qmplusCalls += 1
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.updateConfiguration { $0.backgroundAutoRefreshEnabled = false }
        let task = Task { @MainActor in
            await scheduler.triggerSync(.foregroundReturn)
        }
        try? await Task.sleep(for: .milliseconds(20))
        scheduler.handleForegroundStateChanged(isForeground: false)
        _ = await task.value

        XCTAssertEqual(cloudCalls, 1)
        XCTAssertEqual(qmplusCalls, 0)
    }

    // MARK: - PR #94 Regression Tests

    func testTeachingCloudStaleCacheHidesUnconfirmedStatusAcrossListDetailAndCalendar() async throws {
        final class FakeAssignmentClient: AssignmentDeadlineFetching, @unchecked Sendable {
            private let lock = NSLock()
            private var _cached: AssignmentDeadlineResult?
            private var _fetchOutcome: Result<AssignmentDeadlineResult, Error>

            init(cached: AssignmentDeadlineResult?, fetchOutcome: Result<AssignmentDeadlineResult, Error>) {
                _cached = cached
                _fetchOutcome = fetchOutcome
            }

            func setFetchOutcome(_ outcome: Result<AssignmentDeadlineResult, Error>) {
                lock.withLock { _fetchOutcome = outcome }
            }

            func fetchAll(force: Bool) async throws -> [AssignmentDeadlineItem] {
                try await fetchAssignmentResult(force: force).items
            }
            func fetch(date: String) async throws -> [AssignmentDeadlineItem] {
                try await fetchAssignmentResult(force: false).items.filter { String($0.deadline.prefix(10)) == date }
            }
            func reset() async {}
            func cachedAssignmentResult() async throws -> AssignmentDeadlineResult? {
                lock.withLock { _cached }
            }
            func fetchAssignmentResult(force: Bool) async throws -> AssignmentDeadlineResult {
                let outcome = lock.withLock { _fetchOutcome }
                switch outcome {
                case let .success(result):
                    lock.withLock { _cached = result }
                    return result
                case let .failure(error):
                    throw error
                }
            }
            func fetchAssignmentResult(dates: [String], force: Bool) async throws -> AssignmentDeadlineResult {
                try await fetchAssignmentResult(force: force)
            }
            func isAssignmentScopeCurrent(_: CourseBusinessCacheScope) -> Bool { true }
        }

        let dueDate = "2026-12-20"
        let item = AssignmentDeadlineItem(
            id: "hw-1",
            title: "Lab 1",
            courseName: "Operating Systems",
            deadline: "\(dueDate) 23:59",
            status: "未提交",
            courseID: "c-1"
        )
        let originalFetchedAt = "2026-12-12T02:00:00.000Z"
        let cachedDiskResult = AssignmentDeadlineResult(
            items: [item],
            fetchedAt: originalFetchedAt,
            partial: false,
            retainingPrevious: true
        )
        let client = FakeAssignmentClient(
            cached: cachedDiskResult,
            fetchOutcome: .failure(URLError(.notConnectedToInternet))
        )
        let store = CalendarDeadlineStore(assignmentClient: client)

        // 1. Disk cache restore only: deadline and fetchedAt are preserved,
        //    but pending submission count and calendar red dot are suppressed.
        await store.restoreCachedAssignments(sampleMode: false)
        XCTAssertTrue(store.hidesUnconfirmedSubmissionStatus)
        XCTAssertEqual(store.assignmentQueryFetchedAt, originalFetchedAt)

        let course = TeachingCloudCourse(id: "c-1", name: "Operating Systems", teacherNames: ["Teacher"])
        let staleCached = CourseListEvidence.cachedAssignments(
            query: store.displayAssignmentQueryItems,
            byDate: store.displayAssignmentsByDate
        )
        let staleCourseItems = CourseListEvidence.teachingCloudAssignments(course: course, roster: [course], cached: staleCached)
        XCTAssertEqual(staleCourseItems.count, 1)
        XCTAssertEqual(staleCourseItems[0].deadline, "\(dueDate) 23:59")
        XCTAssertNil(staleCourseItems[0].status)
        XCTAssertEqual(CourseListEvidence.submissionCounts(statuses: staleCourseItems.map(\.status)).pending, 0)

        let dayDate = try XCTUnwrap(StrictContractDateParser.date(from: dueDate))
        let baseTimeline = [CalendarTimelineDay(date: dayDate, courses: [], holidays: [], allDayEvents: [])]
        // Case A: QMplus also failed / nil snapshot -> no pending dot.
        let timelineWithoutQMplus = CourseDeadlineCalendarProjection.applying(
            to: baseTimeline, snapshot: nil, enabled: true, showsOtherTerms: false, assignments: staleCached
        )
        XCTAssertEqual(timelineWithoutQMplus[0].deadlineMoments.count, 1)
        XCTAssertFalse(timelineWithoutQMplus[0].deadlineMoments.contains { $0.hasPendingSubmission })

        // Case B: QMplus succeeded with a submitted activity -> Teaching Cloud stale item still has no pending dot.
        let qmplusSucceeded = QMplusSnapshot(
            schemaVersion: 1,
            source: "qmplus",
            fetchedAt: "2026-12-12T03:00:00.000Z",
            courses: [QMplusCourse(
                id: "qm-1", name: "EBU6304", shortName: "EBU6304",
                url: URL(string: "https://qmplus.qmul.ac.uk/course/view.php?id=1")!,
                startAt: nil, endAt: nil, currentTermStatus: .current
            )],
            activities: [QMplusActivity(
                id: "qa-1", courseID: "qm-1", title: "CW1", kind: .assignment,
                url: URL(string: "https://qmplus.qmul.ac.uk/mod/assign/view.php?id=1")!,
                dueAt: "2026-12-20T12:00:00.000Z", opensAt: nil, closesAt: nil, cutoffAt: nil,
                timeLimitSeconds: nil, status: "submitted", detailStatus: "ok", rawTimeText: nil
            )],
            warnings: []
        )
        let timelineWithQMplusSuccess = CourseDeadlineCalendarProjection.applying(
            to: baseTimeline, snapshot: qmplusSucceeded, enabled: true, showsOtherTerms: false, assignments: staleCached
        )
        XCTAssertFalse(timelineWithQMplusSuccess[0].deadlineMoments.contains { $0.hasPendingSubmission })
        XCTAssertFalse(timelineWithQMplusSuccess[0].allDayEvents.contains { $0.hasPendingSubmission })

        // 2. Live offline failure keeps retained status hidden.
        await store.loadAssignmentQuery(sampleMode: false, force: true)
        XCTAssertTrue(store.hidesUnconfirmedSubmissionStatus)
        XCTAssertNil(store.displayAssignmentQueryItems?.first?.status)

        // 3. Partial sync also hides unconfirmed submission status.
        client.setFetchOutcome(.success(AssignmentDeadlineResult(
            items: [item], fetchedAt: "2026-12-12T03:05:00.000Z", partial: true, retainingPrevious: false
        )))
        await store.loadAssignmentQuery(sampleMode: false, force: true)
        XCTAssertTrue(store.hidesUnconfirmedSubmissionStatus)
        XCTAssertNil(store.displayAssignmentQueryItems?.first?.status)

        // 4. Full successful sync restores pending count and calendar red dot.
        client.setFetchOutcome(.success(AssignmentDeadlineResult(
            items: [item], fetchedAt: "2026-12-12T03:10:00.000Z", partial: false, retainingPrevious: false
        )))
        await store.loadAssignmentQuery(sampleMode: false, force: true)
        XCTAssertFalse(store.hidesUnconfirmedSubmissionStatus)
        let freshCached = CourseListEvidence.cachedAssignments(
            query: store.displayAssignmentQueryItems,
            byDate: store.displayAssignmentsByDate
        )
        XCTAssertEqual(CourseListEvidence.submissionCounts(statuses: freshCached.map(\.status)).pending, 1)
        let freshTimeline = CourseDeadlineCalendarProjection.applying(
            to: baseTimeline,
            snapshot: nil, enabled: false, showsOtherTerms: false, assignments: freshCached
        )
        XCTAssertTrue(freshTimeline[0].deadlineMoments.contains { $0.hasPendingSubmission })
    }

    func testCacheHitDoesNotUpdateSyncTimestampAndSourcesRecordIndependently() async {
        final class ClockBox: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }
        let defaults = makeIsolatedDefaults()
        let baseNow = Date(timeIntervalSince1970: 1_770_000_000)
        let clock = ClockBox(baseNow)
        let scheduler = CourseSyncScheduler(defaults: defaults, nowProvider: { clock.now })
        let sixMinutesAgo = baseNow.addingTimeInterval(-360)
        let twoMinutesAgo = baseNow.addingTimeInterval(-120)

        var cloudCall = 0
        var qmplusCall = 0
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCall += 1
                if cloudCall == 1 {
                    return .cacheHit(fetchedAt: sixMinutesAgo)
                }
                if cloudCall == 2 {
                    return .synced(fetchedAt: sixMinutesAgo)
                }
                return .networkError("offline")
            },
            syncQMplus: { _ in
                qmplusCall += 1
                if qmplusCall == 1 {
                    return .skipped
                }
                if qmplusCall == 2 {
                    return .networkError("qmplus failed")
                }
                return .synced(fetchedAt: twoMinutesAgo)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        // Round 1: cacheHit must NOT update lastSuccessfulSyncAt or per-source timestamps.
        let r1 = await scheduler.triggerSync(.appLaunch)
        XCTAssertFalse(r1)
        XCTAssertNil(scheduler.lastSuccessfulSyncAt)
        XCTAssertNil(scheduler.teachingCloudLastSuccessfulSyncAt)
        XCTAssertNil(scheduler.qmplusLastSuccessfulSyncAt)

        // Round 2: Teaching Cloud syncs with fetchedAt = 6 min ago; QMplus fails.
        // Timestamp must equal sixMinutesAgo (not baseNow), and QMplus remains failed/nil.
        let r2 = await scheduler.triggerSync(.manual)
        XCTAssertTrue(r2)
        XCTAssertEqual(scheduler.teachingCloudLastSuccessfulSyncAt, sixMinutesAgo)
        XCTAssertEqual(scheduler.lastSuccessfulSyncAt, sixMinutesAgo)
        XCTAssertNil(scheduler.qmplusLastSuccessfulSyncAt)
        if case .backingOff = scheduler.qmplusState {
            // Expected independent failure tracking.
        } else {
            XCTFail("Expected QMplus backingOff state")
        }

        // Round 3: Teaching Cloud fails while QMplus succeeds with fetchedAt = 2 min ago.
        // QMplus timestamp updates independently; Teaching Cloud keeps its earlier timestamp and enters backingOff.
        let r3 = await scheduler.triggerSync(.manual)
        XCTAssertTrue(r3)
        XCTAssertEqual(scheduler.teachingCloudLastSuccessfulSyncAt, sixMinutesAgo)
        XCTAssertEqual(scheduler.qmplusLastSuccessfulSyncAt, twoMinutesAgo)
        XCTAssertEqual(scheduler.lastSuccessfulSyncAt, twoMinutesAgo)
        if case .backingOff = scheduler.teachingCloudState {
            // Expected independent failure tracking.
        } else {
            XCTFail("Expected Teaching Cloud backingOff state")
        }
        XCTAssertEqual(scheduler.qmplusState, .ready)
    }

    func testTeachingCloudRecoveryPublishesReadyStateBeforeDisplayRefresh() async {
        final class MutableAssignmentCache: AssignmentDeadlineFetching, @unchecked Sendable {
            private let lock = NSLock()
            private var cached: AssignmentDeadlineResult
            private var outcome: Result<AssignmentDeadlineResult, Error>

            init(cached: AssignmentDeadlineResult, outcome: Result<AssignmentDeadlineResult, Error>) {
                self.cached = cached
                self.outcome = outcome
            }

            func setOutcome(_ outcome: Result<AssignmentDeadlineResult, Error>) {
                lock.withLock { self.outcome = outcome }
            }

            func fetchAll(force: Bool) async throws -> [AssignmentDeadlineItem] {
                try await fetchAssignmentResult(force: force).items
            }
            func fetch(date: String) async throws -> [AssignmentDeadlineItem] {
                try await fetchAssignmentResult(force: false).items.filter { String($0.deadline.prefix(10)) == date }
            }
            func fetch(dates: [String]) async throws -> [String: [AssignmentDeadlineItem]] { [:] }
            func reset() async {}
            func cachedAssignmentResult() async throws -> AssignmentDeadlineResult? {
                lock.withLock { cached }
            }
            func fetchAssignmentResult(force: Bool) async throws -> AssignmentDeadlineResult {
                let outcome = lock.withLock { self.outcome }
                switch outcome {
                case let .success(result):
                    lock.withLock { cached = result }
                    return result
                case let .failure(error):
                    throw error
                }
            }
            func fetchAssignmentResult(dates: [String], force: Bool) async throws -> AssignmentDeadlineResult {
                try await fetchAssignmentResult(force: force)
            }
            func isAssignmentScopeCurrent(_: CourseBusinessCacheScope) -> Bool { true }
        }

        final class EmptyCourseClient: TeachingCloudCourseFetching, @unchecked Sendable {
            func fetchCurrentCourses(force: Bool) async throws -> [TeachingCloudCourse] { [] }
            func reset() async {}
        }

        let dueDate = "2026-12-20"
        let item = AssignmentDeadlineItem(
            id: "hw-1",
            title: "Lab 1",
            courseName: "Operating Systems",
            deadline: "\(dueDate) 23:59",
            status: "未提交",
            courseID: "c-1"
        )
        let staleButComplete = AssignmentDeadlineResult(
            items: [item],
            fetchedAt: "2026-12-12T02:00:00.000Z",
            partial: false,
            retainingPrevious: false
        )
        let fresh = AssignmentDeadlineResult(
            items: [item],
            fetchedAt: "2026-12-12T04:00:00.000Z",
            partial: false,
            retainingPrevious: false
        )
        let client = MutableAssignmentCache(
            cached: staleButComplete,
            outcome: .failure(URLError(.notConnectedToInternet))
        )
        let deadlines = CalendarDeadlineStore(assignmentClient: client)
        let courses = TeachingCloudCourseStore(client: EmptyCourseClient())
        let owner = "account|1|false"
        let scheduler = CourseSyncScheduler(defaults: makeIsolatedDefaults())
        let fetchedAt = Date(timeIntervalSince1970: 1_770_000_000)
        var phase = 0
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                phase += 1
                if phase == 1 {
                    return .networkError("offline")
                }
                _ = try? await client.fetchAssignmentResult(force: true)
                return .synced(fetchedAt: fetchedAt)
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        final class ObservationBox {
            var failedSnapshots: [Bool] = []
            var tasks: [Task<Void, Never>] = []
        }
        let observations = ObservationBox()
        let subscription = scheduler.$teachingCloudSyncRevision.dropFirst().sink { _ in
            let teachingCloudFailed = TeachingCloudSyncDisplayRefresh.hidesUnconfirmedSubmissionStatus(
                scheduler.teachingCloudState
            )
            observations.failedSnapshots.append(teachingCloudFailed)
            observations.tasks.append(Task {
                await TeachingCloudSyncDisplayRefresh.restore(
                    teachingCloudFailed: teachingCloudFailed,
                    owner: owner,
                    courses: courses,
                    deadlines: deadlines
                )
            })
        }
        defer { subscription.cancel() }

        _ = await scheduler.triggerSync(.manual)
        await observations.tasks.last?.value
        if case .backingOff = scheduler.teachingCloudState {
        } else {
            XCTFail("Expected Teaching Cloud to back off after the offline sync")
        }
        XCTAssertEqual(observations.failedSnapshots, [true])
        XCTAssertTrue(deadlines.hidesUnconfirmedSubmissionStatus)
        XCTAssertNil(deadlines.displayAssignmentQueryItems?.first?.status)
        XCTAssertEqual(deadlines.assignmentQueryFetchedAt, staleButComplete.fetchedAt)

        client.setOutcome(.success(fresh))
        _ = await scheduler.triggerSync(.manual)
        await observations.tasks.last?.value
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
        XCTAssertEqual(observations.failedSnapshots, [true, false])
        XCTAssertFalse(deadlines.hidesUnconfirmedSubmissionStatus)
        XCTAssertEqual(deadlines.displayAssignmentQueryItems?.first?.status, "未提交")
        XCTAssertEqual(deadlines.assignmentQueryFetchedAt, fresh.fetchedAt)
        XCTAssertEqual(
            CourseListEvidence.submissionCounts(
                statuses: (deadlines.displayAssignmentQueryItems ?? []).map(\.status)
            ).pending,
            1
        )
    }

    func testTeachingCloudSilentReloginSuccessExpiryPauseMFAAndNetworkBackoff() async throws {
        // 1. AuthenticationSessionCache performs one silent re-login on expiry and succeeds.
        let sessionCache = AuthenticationSessionCache<String>()
        final class CounterBox: @unchecked Sendable {
            private let lock = NSLock()
            var logins = 0
            var operations = 0
            func nextLogin() -> Int { lock.withLock { logins += 1; return logins } }
            func nextOperation() -> Int { lock.withLock { operations += 1; return operations } }
        }
        let counters = CounterBox()
        let okValue: String = try await sessionCache.perform(
            key: "ucloud-account",
            login: {
                let n = counters.nextLogin()
                return AuthenticationSession(value: "token-\(n)", expiresAt: Date().addingTimeInterval(3600))
            },
            operation: { token in
                let op = counters.nextOperation()
                if op == 1 { throw AuthenticationSessionError.expired }
                return token
            }
        )
        XCTAssertEqual(okValue, "token-2")
        XCTAssertEqual(counters.logins, 2)

        // 2. If still expired after silent re-login, AuthenticationSessionError.expired is classified as authExpired
        //    and pauses Teaching Cloud (including persisting pause state for unattached iOS background coordinator).
        let classifiedExpired = CourseSyncPolicy.classifyTeachingCloudError(AuthenticationSessionError.expired)
        if case .authExpired = classifiedExpired {
            // Expected
        } else {
            XCTFail("Expected AuthenticationSessionError.expired to classify as authExpired, got \(classifiedExpired)")
        }

        let classifiedKeychain = CourseSyncPolicy.classifyTeachingCloudError(CredentialStoreError.authorizationRequired)
        if case .authExpired = classifiedKeychain {
            // Expected
        } else {
            XCTFail("Expected CredentialStoreError.authorizationRequired to classify as authExpired, got \(classifiedKeychain)")
        }

        let classifiedMFA = CourseSyncPolicy.classifyTeachingCloudError(CalendarDeadlineError.verificationRequired)
        if case .requiresMFA = classifiedMFA {
            // Expected
        } else {
            XCTFail("Expected captcha/MFA error to classify as requiresMFA")
        }

        let classifiedNetwork = CourseSyncPolicy.classifyTeachingCloudError(URLError(.timedOut))
        if case .networkError = classifiedNetwork {
            // Expected
        } else {
            XCTFail("Expected URLError to classify as networkError")
        }

        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var cloudCalls = 0
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                return CourseSyncPolicy.classifyTeachingCloudError(AuthenticationSessionError.expired)
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        scheduler.handleForegroundStateChanged(isForeground: false)
        _ = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertEqual(cloudCalls, 1)
        XCTAssertTrue(scheduler.teachingCloudState.isPausedForAuthentication)
        XCTAssertTrue(CourseAutoSyncSettings.isTeachingCloudAuthPaused(defaults: defaults))

        // Subsequent background tick must NOT retry while paused.
        _ = await scheduler.triggerSync(.backgroundTimer)
        XCTAssertEqual(cloudCalls, 1)

        // A newly initialized scheduler (or unattached iOS coordinator) honors persisted auth pause.
        let restarted = CourseSyncScheduler(defaults: defaults)
        XCTAssertTrue(restarted.teachingCloudState.isPausedForAuthentication)
        restarted.markAuthenticated(.teachingCloud)
        XCTAssertFalse(CourseAutoSyncSettings.isTeachingCloudAuthPaused(defaults: defaults))
    }

    #if os(macOS)
    func testQMplusPassiveCheckMidFlightForegroundReturnSchedulesCatchUpWithoutDisturbingMFA() async {
        // Scenario A: foregroundTimer starts -> background during Teaching Cloud ->
        // QMplus runs passively -> returns to foreground before QMplus finishes ->
        // QMplus returns authExpired -> scheduler triggers one foreground catch-up.
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var qmplusTriggers: [CourseSyncTrigger] = []

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                try? await Task.sleep(for: .milliseconds(30))
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { trigger in
                qmplusTriggers.append(trigger)
                if qmplusTriggers.count == 1 {
                    try? await Task.sleep(for: .milliseconds(60))
                    return .authExpired("passive session expired")
                }
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        let flight = Task { @MainActor in
            await scheduler.triggerSync(.foregroundTimer)
        }
        // Move to background while Teaching Cloud is running.
        try? await Task.sleep(for: .milliseconds(10))
        scheduler.handleForegroundStateChanged(isForeground: false)
        // Return to foreground while QMplus passive check is running.
        try? await Task.sleep(for: .milliseconds(45))
        scheduler.handleForegroundStateChanged(isForeground: true)
        _ = await flight.value
        try? await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(qmplusTriggers, [.foregroundTimer, .foregroundReturn])
        XCTAssertEqual(scheduler.qmplusState, .ready)

        // Scenario B: if passive check ended with requiresMFA, returning to foreground must NOT disturb MFA.
        let mfaDefaults = makeIsolatedDefaults()
        let mfaScheduler = CourseSyncScheduler(defaults: mfaDefaults)
        var mfaTriggers: [CourseSyncTrigger] = []
        mfaScheduler.configureHandlers(
            syncTeachingCloud: { _ in
                try? await Task.sleep(for: .milliseconds(30))
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { trigger in
                mfaTriggers.append(trigger)
                try? await Task.sleep(for: .milliseconds(60))
                return .requiresMFA("mfa required")
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        let mfaFlight = Task { @MainActor in
            await mfaScheduler.triggerSync(.foregroundTimer)
        }
        try? await Task.sleep(for: .milliseconds(10))
        mfaScheduler.handleForegroundStateChanged(isForeground: false)
        try? await Task.sleep(for: .milliseconds(45))
        mfaScheduler.handleForegroundStateChanged(isForeground: true)
        _ = await mfaFlight.value
        try? await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(mfaTriggers, [.foregroundTimer])
        XCTAssertTrue(mfaScheduler.qmplusState.requiresMFA)
    }
    #endif

    func testNewAssignmentNotificationAuthorizationDeniedAndToggleOff() async {
        final class MockAuthorizer: CourseSyncNotificationAuthorizing, @unchecked Sendable {
            private let lock = NSLock()
            var current: CourseSyncNotificationAuthorizationState
            var requestResult: CourseSyncNotificationAuthorizationState
            var requestCount = 0

            init(current: CourseSyncNotificationAuthorizationState, requestResult: CourseSyncNotificationAuthorizationState) {
                self.current = current
                self.requestResult = requestResult
            }

            func authorizationState() async -> CourseSyncNotificationAuthorizationState {
                lock.withLock { current }
            }

            func requestAuthorization() async -> CourseSyncNotificationAuthorizationState {
                lock.withLock {
                    requestCount += 1
                    current = requestResult
                    return requestResult
                }
            }
        }

        // Fresh install defaults to off; denying permission keeps toggle off and sets clear status.
        let deniedDefaults = makeIsolatedDefaults()
        let deniedAuth = MockAuthorizer(current: .notDetermined, requestResult: .denied)
        let deniedScheduler = CourseSyncScheduler(defaults: deniedDefaults, notificationAuthorizer: deniedAuth)
        XCTAssertFalse(deniedScheduler.configuration.newAssignmentNotificationsEnabled)

        await deniedScheduler.setNewAssignmentNotificationsEnabled(true)
        XCTAssertEqual(deniedAuth.requestCount, 1)
        XCTAssertFalse(deniedScheduler.configuration.newAssignmentNotificationsEnabled)
        XCTAssertEqual(deniedScheduler.notificationAuthorizationState, .denied)
        XCTAssertFalse(deniedScheduler.notificationStatusMessage.isEmpty)

        // Granting permission enables toggle; turning off updates status and disables system notifications.
        let grantedDefaults = makeIsolatedDefaults()
        let grantedAuth = MockAuthorizer(current: .notDetermined, requestResult: .authorized)
        let grantedScheduler = CourseSyncScheduler(defaults: grantedDefaults, notificationAuthorizer: grantedAuth)
        await grantedScheduler.setNewAssignmentNotificationsEnabled(true)
        XCTAssertTrue(grantedScheduler.configuration.newAssignmentNotificationsEnabled)
        XCTAssertEqual(grantedScheduler.notificationAuthorizationState, .authorized)

        await grantedScheduler.setNewAssignmentNotificationsEnabled(false)
        XCTAssertFalse(grantedScheduler.configuration.newAssignmentNotificationsEnabled)
        XCTAssertTrue(grantedScheduler.notificationStatusMessage.contains("应用内"))

        // If permission is later revoked in System Settings, refresh turns toggle off.
        await grantedScheduler.setNewAssignmentNotificationsEnabled(true)
        XCTAssertTrue(grantedScheduler.configuration.newAssignmentNotificationsEnabled)
        grantedAuth.current = .denied
        await grantedScheduler.refreshNotificationAuthorization()
        XCTAssertFalse(grantedScheduler.configuration.newAssignmentNotificationsEnabled)
        XCTAssertEqual(grantedScheduler.notificationAuthorizationState, .denied)
    }

    func testQMplusPausedQuietLoginMarksPriorPendingStatusUnconfirmedUntilFullSync() throws {
        let defaults = makeIsolatedDefaults()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qmplus-paused-login-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = CourseBusinessCacheStorage(directory: tempDir, enabled: true)
        let store = QMplusStore(
            defaults: defaults,
            allowsCredentialStorage: false,
            businessCache: cache
        )

        func makePayload(fetchedAt: String, status: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "schema_version": 1,
                "source": "qmplus",
                "fetched_at": fetchedAt,
                "ok": true,
                "partial": false,
                "warnings": [],
                "courses": [[
                    "id": "101",
                    "name": "EBU6304",
                    "short_name": "EBU6304",
                    "url": "https://qmplus.qmul.ac.uk/course/view.php?id=101",
                    "start_at": NSNull(),
                    "end_at": NSNull(),
                    "current_term_status": "current"
                ]],
                "activities": [[
                    "id": "1",
                    "course_id": "101",
                    "title": "Coursework 1",
                    "kind": "assignment",
                    "url": "https://qmplus.qmul.ac.uk/mod/assign/view.php?id=1",
                    "due_at": "2026-12-15T12:00:00.000Z",
                    "opens_at": NSNull(),
                    "closes_at": NSNull(),
                    "cutoff_at": NSNull(),
                    "time_limit_seconds": NSNull(),
                    "status": status,
                    "detail_status": "available",
                    "raw_time_text": NSNull()
                ]]
            ])
        }

        // 1. Complete an initial sync with a pending assignment.
        XCTAssertTrue(store.beginConnectionOwner(quiet: true))
        let firstReq = try XCTUnwrap(store.beginSynchronization())
        store.receive(try makePayload(fetchedAt: "2026-12-12T02:00:00.000Z", status: "No submissions have been made yet"), request: firstReq)
        let initial = try XCTUnwrap(store.displaySnapshot)
        let due = try XCTUnwrap(QMplusSnapshotPolicy.utcDate("2026-12-15T12:00:00.000Z"))
        XCTAssertFalse(store.isRetainingPreviousSnapshot)
        XCTAssertEqual(CourseListEvidence.qmplusCounts(activities: initial.activities).pending, 1)
        XCTAssertEqual(CourseDeadlineCalendarProjection.qmplusEvents(on: due, snapshot: initial, enabled: true).map(\.pendingSubmission), [true])

        // 2. Start quiet login and leave the app BEFORE synchronization begins.
        XCTAssertTrue(store.beginConnectionOwner(quiet: true))
        XCTAssertFalse(store.isSyncing)
        store.stopAutomaticLoginForInactiveScene()

        // Login context, due date, and URL remain preserved, while pending status is marked unconfirmed.
        XCTAssertTrue(store.hasActiveConnection)
        XCTAssertTrue(store.isRetainingPreviousSnapshot)
        let retained = try XCTUnwrap(store.displaySnapshot)
        XCTAssertNil(retained.activities.first?.status)
        XCTAssertEqual(retained.activities.first?.dueAt, "2026-12-15T12:00:00.000Z")
        XCTAssertEqual(retained.activities.first?.url.absoluteString, "https://qmplus.qmul.ac.uk/mod/assign/view.php?id=1")
        XCTAssertEqual(CourseListEvidence.qmplusCounts(activities: retained.activities).pending, 0)
        XCTAssertFalse(CourseListEvidence.qmplusCounts(activities: retained.activities).hasEvidence)
        XCTAssertEqual(CourseDeadlineCalendarProjection.qmplusEvents(on: due, snapshot: retained, enabled: true).map(\.pendingSubmission), [false])

        // 3. Returning and completing a full sync restores pending count and calendar red dot.
        store.resumeAuthenticationRecognitionForActiveScene()
        XCTAssertTrue(store.hasActiveConnection)
        let resumedReq = try XCTUnwrap(store.beginSynchronization())
        store.receive(try makePayload(fetchedAt: "2026-12-12T03:00:00.000Z", status: "No submissions have been made yet"), request: resumedReq)
        XCTAssertFalse(store.isRetainingPreviousSnapshot)
        let refreshed = try XCTUnwrap(store.displaySnapshot)
        XCTAssertEqual(CourseListEvidence.qmplusCounts(activities: refreshed.activities).pending, 1)
        XCTAssertEqual(CourseDeadlineCalendarProjection.qmplusEvents(on: due, snapshot: refreshed, enabled: true).map(\.pendingSubmission), [true])
    }

    func testCancelledBackgroundRefreshStopsSharedClientWriteWhenSoleWaiterAndPreservesForForeground() async throws {
        final class InMemoryCredentials: CredentialStoring, @unchecked Sendable {
            private let lock = NSLock()
            private var value: Credentials?
            init(_ value: Credentials) { self.value = value }
            func load() throws -> Credentials? { lock.withLock { value } }
            func save(_ credentials: Credentials) throws { lock.withLock { value = credentials } }
            func clear() throws { lock.withLock { value = nil } }
        }

        actor DelayedFetchGate {
            private var startedContinuation: CheckedContinuation<Void, Never>?
            private var releaseContinuation: CheckedContinuation<[AssignmentDeadlineItem], Never>?
            private(set) var started = false
            private(set) var observedCancellation = false

            func waitForStart() async {
                if started { return }
                await withCheckedContinuation { startedContinuation = $0 }
            }

            func fetch() async -> [AssignmentDeadlineItem] {
                started = true
                startedContinuation?.resume()
                startedContinuation = nil
                return await withTaskCancellationHandler {
                    await withCheckedContinuation { releaseContinuation = $0 }
                } onCancel: {
                    Task { await self.markCancelled() }
                }
            }

            private func markCancelled() {
                observedCancellation = true
            }

            func release(_ items: [AssignmentDeadlineItem]) {
                releaseContinuation?.resume(returning: items)
                releaseContinuation = nil
            }
        }

        let creds = Credentials(account: "2023000001", password: "secret")
        let newAssignment = AssignmentDeadlineItem(
            id: "bg-hw-1",
            title: "Delayed Homework",
            courseName: "Algorithms",
            deadline: "2026-12-20 23:59",
            status: "未提交",
            courseID: "course-1"
        )

        // Subcase A: Sole background waiter cancels before delayed fake source returns.
        do {
            let defaults = makeIsolatedDefaults()
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("bg-cancel-sole-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let businessCache = CourseBusinessCacheStorage(directory: tempDir, enabled: true)
            let gate = DelayedFetchGate()
            let client = UCloudAssignmentClient(
                credentialStore: InMemoryCredentials(creds),
                fetchAll: { _ in await gate.fetch() },
                businessCache: businessCache
            )
            let scheduler = CourseSyncScheduler(defaults: defaults)
            scheduler.configureHandlers(
                syncTeachingCloud: { _ in
                    do {
                        let result = try await client.fetchAssignmentResult(force: true)
                        let fetchedAt = QMplusSnapshotPolicy.utcDate(result.fetchedAt) ?? .now
                        return .synced(fetchedAt: fetchedAt)
                    } catch is CancellationError {
                        return .skipped
                    } catch {
                        return CourseSyncPolicy.classifyTeachingCloudError(error)
                    }
                },
                syncQMplus: { _ in .skipped },
                collectDeadlines: { [] },
                onMFARequired: { _, _ in }
            )

            scheduler.handleForegroundStateChanged(isForeground: false)
            let bgTask = Task { @MainActor in
                await scheduler.triggerSync(.iosBackgroundAppRefresh)
            }
            await gate.waitForStart()
            bgTask.cancel()

            // Expiring background call finishes promptly without waiting for the delayed response.
            let bgResult = await bgTask.value
            XCTAssertFalse(bgResult)
            try? await Task.sleep(for: .milliseconds(30))
            let wasCancelled = await gate.observedCancellation
            XCTAssertTrue(wasCancelled)

            // Even if the delayed fake data source still resolves afterwards, nothing is written.
            await gate.release([newAssignment])
            try? await Task.sleep(for: .milliseconds(40))
            let cached = try await client.cachedAssignmentResult()
            XCTAssertNil(cached)
        }

        // Subcase B: Background waiter cancels while a foreground caller shares the same request.
        do {
            let defaults = makeIsolatedDefaults()
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("bg-cancel-shared-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let businessCache = CourseBusinessCacheStorage(directory: tempDir, enabled: true)
            let gate = DelayedFetchGate()
            let client = UCloudAssignmentClient(
                credentialStore: InMemoryCredentials(creds),
                fetchAll: { _ in await gate.fetch() },
                businessCache: businessCache
            )
            let scheduler = CourseSyncScheduler(defaults: defaults)
            scheduler.configureHandlers(
                syncTeachingCloud: { _ in
                    do {
                        let result = try await client.fetchAssignmentResult(force: true)
                        let fetchedAt = QMplusSnapshotPolicy.utcDate(result.fetchedAt) ?? .now
                        return .synced(fetchedAt: fetchedAt)
                    } catch is CancellationError {
                        return .skipped
                    } catch {
                        return CourseSyncPolicy.classifyTeachingCloudError(error)
                    }
                },
                syncQMplus: { _ in .skipped },
                collectDeadlines: { [] },
                onMFARequired: { _, _ in }
            )

            scheduler.handleForegroundStateChanged(isForeground: false)
            let bgTask = Task { @MainActor in
                await scheduler.triggerSync(.iosBackgroundAppRefresh)
            }
            await gate.waitForStart()

            // Foreground caller joins the shared client flight before background expires.
            let fgClientTask = Task {
                try await client.fetchAssignmentResult(force: true)
            }
            try? await Task.sleep(for: .milliseconds(25))

            bgTask.cancel()
            let bgResult = await bgTask.value
            XCTAssertFalse(bgResult)
            try? await Task.sleep(for: .milliseconds(25))
            let wasCancelled = await gate.observedCancellation
            XCTAssertFalse(wasCancelled)

            await gate.release([newAssignment])
            let fgResult = try await fgClientTask.value
            XCTAssertEqual(fgResult.items.map(\.id), ["bg-hw-1"])
            let cached = try await client.cachedAssignmentResult()
            XCTAssertEqual(cached?.items.map(\.id), ["bg-hw-1"])
        }
    }

    func testLateFailureFromPreviousAccountDoesNotPauseNewAccountAfterMarkAuthenticated() async {
        let defaults = makeIsolatedDefaults()
        let oldSyncTime = Date(timeIntervalSince1970: 1_765_000_000)
        let scheduler = CourseSyncScheduler(defaults: defaults, nowProvider: { oldSyncTime })

        var mfaNotifications: [(CourseSyncSource, String)] = []
        var syncAttempt = 0
        var resumeOldSync: CheckedContinuation<CourseSyncSourceOutcome, Never>?

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                syncAttempt += 1
                if syncAttempt == 1 {
                    return .synced(fetchedAt: oldSyncTime)
                }
                return await withCheckedContinuation { continuation in
                    resumeOldSync = continuation
                }
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { source, message in
                mfaNotifications.append((source, message))
            }
        )

        // Seed Account A's successful sync timestamp and outcome.
        let seeded = await scheduler.triggerSync(.manual)
        XCTAssertTrue(seeded)
        XCTAssertEqual(scheduler.teachingCloudLastSuccessfulSyncAt, oldSyncTime)
        XCTAssertEqual(scheduler.lastSuccessfulSyncAt, oldSyncTime)
        XCTAssertEqual(scheduler.teachingCloudLastOutcome, .synced(fetchedAt: oldSyncTime))

        // Start a second sync for Account A that remains in flight.
        let oldAccountSync = Task { @MainActor in
            await scheduler.triggerSync(.manual)
        }
        try? await Task.sleep(for: .milliseconds(25))
        XCTAssertNotNil(resumeOldSync)

        // Switch to Account B via markAuthenticated(.teachingCloud) while Account A's sync is in flight.
        scheduler.markAuthenticated(.teachingCloud)
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
        XCTAssertNil(scheduler.teachingCloudLastSuccessfulSyncAt)
        XCTAssertNil(scheduler.lastSuccessfulSyncAt)
        XCTAssertNil(scheduler.teachingCloudLastOutcome)
        XCTAssertFalse(CourseAutoSyncSettings.isTeachingCloudAuthPaused(defaults: defaults))

        // Account A's stale sync now returns requiresMFA; Account B must NOT be paused or notified.
        resumeOldSync?.resume(returning: .requiresMFA("old account requires MFA"))
        resumeOldSync = nil
        let oldResult = await oldAccountSync.value
        XCTAssertFalse(oldResult)
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
        XCTAssertFalse(CourseAutoSyncSettings.isTeachingCloudAuthPaused(defaults: defaults))
        XCTAssertTrue(mfaNotifications.isEmpty)
        XCTAssertNil(scheduler.teachingCloudLastOutcome)
        XCTAssertNil(scheduler.teachingCloudLastSuccessfulSyncAt)
    }
}
