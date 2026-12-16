import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

final class CourseSyncVerificationTests: XCTestCase {
    func testVerificationWinsOverFormExecutionAndLoginDenialButNotAnOutage() throws {
        let url = try XCTUnwrap(URL(string: "https://auth.bupt.edu.cn/authserver/login"))
        let form = Data(#"<input name="execution" value="form"><input name="otp">"#.utf8)
        for (status, redirect, submission) in [(200, "", false), (302, "/authserver/mfa/start", false),
                                                (401, "", true), (403, "", true), (503, "", false)] {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                                        headerFields: ["Location": redirect]))
            XCTAssertThrowsError(try UCloudAssignmentClient.checkedLoginResponse(
                response, data: redirect.isEmpty ? form : Data(), isSubmission: submission
            )) { error in
                if status == 503 {
                    guard case .networkError = CourseSyncPolicy.classifyTeachingCloudError(error) else {
                        return XCTFail("A service outage must not create a verification pause")
                    }
                } else {
                    XCTAssertEqual(error as? CalendarDeadlineError, .verificationRequired)
                }
            }
        }
        XCTAssertEqual(UCloudAssignmentClient.loginFailure(
            redirect: "https://example.invalid/mfa", data: Data()), .authenticationRejected)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        XCTAssertNoThrow(try UCloudAssignmentClient.checkedLoginResponse(
            response, data: Data(#"<input type="hidden" name="otp">"#.utf8), isSubmission: false))
    }

    @MainActor
    func testVerificationPauseSurvivesFailedManualRecoveryAndSkipsCompetingSyncs() async throws {
        let suite = "test.course-sync.verification." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scheduler = CourseSyncScheduler(defaults: defaults)
        var requests = 0
        scheduler.configureHandlers(syncTeachingCloud: { _ in requests += 1; return .skipped },
                                    syncQMplus: { _ in .skipped }, collectDeadlines: { [] }, onMFARequired: { _, _ in })
        await scheduler.runManualTeachingCloudSync {
            await scheduler.runManualTeachingCloudSync { requests += 1; return .skipped }
            await scheduler.triggerSync(.foregroundTimer)
            return .requiresMFA("verify")
        }
        for outcome in [CourseSyncSourceOutcome.networkError("network"), .authExpired("expired")] {
            await scheduler.runManualTeachingCloudSync { outcome }
            XCTAssertTrue(scheduler.teachingCloudState.requiresMFA)
            XCTAssertTrue(CourseSyncScheduler(defaults: defaults).teachingCloudState.requiresMFA)
            await scheduler.triggerSync(.foregroundTimer)
        }
        XCTAssertEqual(requests, 0)
        await scheduler.runManualTeachingCloudSync { .synced(fetchedAt: Date()) }
        XCTAssertEqual(scheduler.teachingCloudState, .ready)
    }
}
