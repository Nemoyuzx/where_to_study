import XCTest
import UIKit

@MainActor
final class CalendarAgendaOverlayUITests: XCTestCase {
    func testAllDayAgendaDismissesOverPrimaryNavigation() {
        XCUIDevice.shared.orientation = .portrait
        checkAllDayAgendaDismissesOverPrimaryNavigation()
    }

    func testIPadExpandedAllDayAgendaDismissesOverSidebar() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        checkAllDayAgendaDismissesOverPrimaryNavigation()
    }

    private func checkAllDayAgendaDismissesOverPrimaryNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--review-demo"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "zh-Hans"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "周"
        app.launch()
        defer { app.terminate() }

        let onPad = UIDevice.current.userInterfaceIdiom == .pad
        let calendar = onPad
            ? app.descendants(matching: .any)["navigation.calendar"].firstMatch
            : app.tabBars.buttons["教学日历"].firstMatch
        let settings = onPad
            ? app.descendants(matching: .any)["navigation.settings"].firstMatch
            : app.tabBars.buttons["设置"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        calendar.tap()

        let overflow = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH '+' OR (label CONTAINS '全天' AND label CONTAINS '+')"
        )).firstMatch
        XCTAssertTrue(overflow.waitForExistence(timeout: 8))
        attach("agenda-closed")
        overflow.tap()

        let close = app.buttons["关闭全天日程"].firstMatch
        let favorite = app.buttons["calendar.favorite.contest_ddl.sample-competition"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(favorite.exists)
        attach("agenda-open")

        favorite.tap()
        XCTAssertEqual(favorite.label, "取消收藏")
        favorite.tap()
        XCTAssertEqual(favorite.label, "收藏日程")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        let settingsPosition = settings.frame
        overflow.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: settingsPosition.midX - window.frame.minX, dy: settingsPosition.midY - window.frame.minY)
        ).tap()
        attach("agenda-restored")
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(overflow.isHittable)
        settings.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.settings"].firstMatch.waitForExistence(timeout: 5))
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
