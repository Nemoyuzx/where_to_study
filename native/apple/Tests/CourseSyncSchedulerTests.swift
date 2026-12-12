import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

@MainActor
final class CourseSyncSchedulerTests: XCTestCase {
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

    func testSingleFlightPreventsConcurrentDuplicateSyncs() async {
        let defaults = makeIsolatedDefaults()
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var cloudCalls = 0
        var qmplusCalls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                try? await Task.sleep(for: .milliseconds(80))
                return .synced(fetchedAt: .now)
            },
            syncQMplus: { _ in
                qmplusCalls += 1
                return .synced(fetchedAt: .now)
            },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        async let first = scheduler.triggerSync(.manual)
        async let second = scheduler.triggerSync(.backgroundTimer)
        let (r1, r2) = await (first, second)

        XCTAssertTrue(r1)
        XCTAssertTrue(r2)
        XCTAssertEqual(cloudCalls, 1)
        XCTAssertEqual(qmplusCalls, 1)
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
        var shouldFail = true
        var cloudCalls = 0

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                return shouldFail ? .networkError("offline") : .synced(fetchedAt: clock.now)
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
        shouldFail = false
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
        var cloudShouldExpire = true

        scheduler.configureHandlers(
            syncTeachingCloud: { _ in
                cloudCalls += 1
                return cloudShouldExpire ? .authExpired("expired") : .synced(fetchedAt: .now)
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
        cloudShouldExpire = false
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
        // and displaySnapshot exposes the live assignment status ("not_submitted").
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
                "status": "not_submitted",
                "detail_status": "available",
                "raw_time_text": NSNull()
            ]]
        ])
        store.receive(livePayload, request: liveRequest)

        XCTAssertNotNil(store.snapshot)
        XCTAssertFalse(store.isRetainingPreviousSnapshot)
        XCTAssertEqual(store.displaySnapshot?.activities.first?.status, "not_submitted")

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
}
