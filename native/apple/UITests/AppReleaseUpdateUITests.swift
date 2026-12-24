import XCTest

@MainActor
final class AppReleaseUpdateUITests: XCTestCase {
    func testConsentGatesBannerAndManualCheckRemainsAvailableAfterDisablingAutomaticUpdates() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-live", "--ui-testing-privacy-consent", "--ui-test-release-update"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "en"
        app.launch()
        defer { app.terminate() }

        let consent = app.buttons["privacy-consent.accept"]
        let dismiss = app.buttons["action.dismiss-release-update"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        XCTAssertFalse(dismiss.exists)
        consent.tap()
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["action.release-update-store"].firstMatch.isHittable)
        dismiss.tap()
        XCTAssertTrue(dismiss.waitForNonExistence(timeout: 5))

        let settingsTab = app.tabBars.buttons["Settings"].firstMatch
        if settingsTab.exists {
            settingsTab.tap()
        } else {
            app.descendants(matching: .any)["navigation.settings"].firstMatch.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["screen.settings"].firstMatch.waitForExistence(timeout: 5))
        let check = app.buttons["action.check-release-update"]
        let toggle = app.switches["settings.release-update-automatic"]
        reveal(check, in: app)
        reveal(toggle, in: app)
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        reveal(check, in: app)
        check.tap()

        let version = app.staticTexts["settings.release-update-version"]
        reveal(version, in: app)
        XCTAssertTrue(version.label.contains("v99.0.0"))
        let summary = app.staticTexts["settings.release-update-summary"]
        reveal(summary, in: app)
        XCTAssertEqual(summary.label, "Sample release summary.")
        XCTAssertFalse(dismiss.exists)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<15 {
            if element.exists, element.isHittable,
               element.frame.minY >= app.frame.minY, element.frame.maxY <= app.frame.maxY { return }
            let scroll = app.scrollViews.allElementsBoundByIndex.max(by: { $0.frame.height < $1.frame.height })
            guard let scroll else { break }
            let x = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.65))
            let y = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.35))
            if element.exists, element.frame.midY < scroll.frame.midY {
                y.press(forDuration: 0.05, thenDragTo: x)
            } else {
                x.press(forDuration: 0.05, thenDragTo: y)
            }
        }
        XCTAssertTrue(element.isHittable, element.identifier)
    }
}
