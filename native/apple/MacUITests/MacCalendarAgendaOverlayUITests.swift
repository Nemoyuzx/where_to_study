import XCTest

@MainActor
final class MacCalendarAgendaOverlayUITests: XCTestCase {
    func testAllDayAgendaDismissesOverSidebarAndWithEscape() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--review-demo"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "zh-Hans"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "周"
        app.launch()
        defer { app.terminate() }

        let calendar = app.descendants(matching: .any)["navigation.calendar"].firstMatch
        let settings = app.descendants(matching: .any)["navigation.settings"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        calendar.click()
        let overflow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '+'")).firstMatch
        XCTAssertTrue(overflow.waitForExistence(timeout: 8))

        let window = app.windows.firstMatch
        attach("agenda-closed", in: window)
        overflow.click()
        let close = app.buttons["关闭全天日程"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        attach("agenda-open", in: window)
        window.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        let settingsPosition = settings.frame
        overflow.click()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: settingsPosition.midX - window.frame.minX, dy: settingsPosition.midY - window.frame.minY)
        ).click()
        attach("agenda-restored", in: window)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(overflow.isHittable)
        settings.click()
        XCTAssertTrue(app.descendants(matching: .any)["screen.settings"].firstMatch.waitForExistence(timeout: 5))
    }

    private func attach(_ name: String, in window: XCUIElement) {
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
