import Combine
import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

@MainActor
final class SyncFlightRegressionTests: XCTestCase {
    func testLastCancelledWaiterDiscardsQueuedManualRefresh() async throws {
        try await verifyCancelledManualRefreshDoesNotRun(cancelBackground: true)
    }

    func testCancelledManualRefreshDoesNotRunAfterSharedBackgroundSync() async throws {
        try await verifyCancelledManualRefreshDoesNotRun(cancelBackground: false)
    }

    private func verifyCancelledManualRefreshDoesNotRun(cancelBackground: Bool) async throws {
        let scheduler = try makeScheduler()
        let backgroundStarted = expectation(description: "Background sync entered its handler")
        let manualJoined = expectation(description: "Manual refresh entered the scheduler")
        let unexpectedManualRefresh = expectation(description: "Abandoned flight ran a manual refresh")
        unexpectedManualRefresh.isInverted = true
        var resumeBackground: CheckedContinuation<Void, Never>?

        scheduler.configureHandlers(
            syncTeachingCloud: { trigger in
                if trigger == .manual {
                    unexpectedManualRefresh.fulfill()
                } else {
                    await withCheckedContinuation { continuation in
                        resumeBackground = continuation
                        backgroundStarted.fulfill()
                    }
                }
                return .skipped
            },
            syncQMplus: { _ in .skipped },
            collectDeadlines: { [] },
            onMFARequired: { _, _ in }
        )

        let background = Task { await scheduler.triggerSync(.iosBackgroundAppRefresh) }
        await fulfillment(of: [backgroundStarted], timeout: 2)
        let release = try XCTUnwrap(resumeBackground)
        let manual = Task {
            manualJoined.fulfill()
            return await scheduler.triggerSync(.manual)
        }
        await fulfillment(of: [manualJoined], timeout: 2)

        manual.cancel()
        let manualSucceeded = await manual.value
        XCTAssertFalse(manualSucceeded)
        if cancelBackground {
            background.cancel()
            let backgroundSucceeded = await background.value
            XCTAssertFalse(backgroundSucceeded)
            XCTAssertFalse(scheduler.isSyncing)
            release.resume()
        } else {
            XCTAssertTrue(scheduler.isSyncing)
            release.resume()
            _ = await background.value
        }

        await fulfillment(of: [unexpectedManualRefresh], timeout: 0.2)
    }

    func testScheduledCollectionDiscardsDeadlinesFromPreviousAccount() async throws {
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let scheduler = try makeScheduler(now: now)
        let collectionStarted = expectation(description: "Started collecting the previous account's deadlines")
        var resumeCollection: CheckedContinuation<[Date], Never>?
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in .skipped },
            syncQMplus: { _ in .skipped },
            collectDeadlines: {
                await withCheckedContinuation { continuation in
                    resumeCollection = continuation
                    collectionStarted.fulfill()
                }
            },
            onMFARequired: { _, _ in }
        )
        let oldDeadline = now.addingTimeInterval(60 * 60)
        scheduler.updateCachedDeadlines([oldDeadline])
        XCTAssertTrue(scheduler.hasNearDeadlineAcceleration)

        let sync = Task { await scheduler.triggerSync(.foregroundTimer) }
        await fulfillment(of: [collectionStarted], timeout: 2)
        let release = try XCTUnwrap(resumeCollection)
        scheduler.markAuthenticated(.teachingCloud)
        XCTAssertFalse(scheduler.hasNearDeadlineAcceleration)
        release.resume(returning: [oldDeadline])
        _ = await sync.value

        XCTAssertFalse(scheduler.hasNearDeadlineAcceleration)
        XCTAssertEqual(scheduler.nextScheduledSyncAt, now.addingTimeInterval(CourseSyncPolicy.foregroundInterval))
    }

    func testExternalQMplusSuccessDiscardsDeadlinesAfterTeachingCloudAccountChanges() async throws {
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let scheduler = try makeScheduler(now: now)
        let collectionStarted = expectation(description: "Started collecting both sources' deadlines")
        let unexpectedAcceleration = expectation(description: "Previous account's deadlines accelerated refresh")
        unexpectedAcceleration.isInverted = true
        let observation = scheduler.$hasNearDeadlineAcceleration.filter { $0 }.sink { _ in
            unexpectedAcceleration.fulfill()
        }
        defer { observation.cancel() }
        var resumeCollection: CheckedContinuation<[Date], Never>?
        scheduler.configureHandlers(
            syncTeachingCloud: { _ in .skipped },
            syncQMplus: { _ in .skipped },
            collectDeadlines: {
                await withCheckedContinuation { continuation in
                    resumeCollection = continuation
                    collectionStarted.fulfill()
                }
            },
            onMFARequired: { _, _ in }
        )

        scheduler.recordExternalSyncSuccess(for: .qmplus, fetchedAt: now)
        await fulfillment(of: [collectionStarted], timeout: 2)
        let release = try XCTUnwrap(resumeCollection)
        scheduler.markAuthenticated(.teachingCloud)
        release.resume(returning: [now.addingTimeInterval(60 * 60)])

        await fulfillment(of: [unexpectedAcceleration], timeout: 0.2)
        XCTAssertEqual(scheduler.qmplusLastSuccessfulSyncAt, now)
    }

    private func makeScheduler(now: Date = .now) throws -> CourseSyncScheduler {
        let name = "SyncFlightRegressionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock {
            UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        }
        return CourseSyncScheduler(defaults: defaults, nowProvider: { now })
    }
}
