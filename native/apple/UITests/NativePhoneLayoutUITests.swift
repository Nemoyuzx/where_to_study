import XCTest
import UIKit

@MainActor
final class NativePhoneLayoutUITests: XCTestCase {
    func testLargeTextPortraitKeepsAllFiveTabsReachable() throws {
        try requirePhone()
        let app = start(language: "en", orientation: .portrait, textSize: "UICTContentSizeCategoryAccessibilityXL")
        defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }
        let pages = [
            ("Empty Rooms", "screen.planner", "planner"),
            ("Academic Calendar", "screen.calendar", "calendar"),
            ("Courses", "screen.courses", "courses"),
            ("Search", "screen.information-queries", "queries"),
            ("Settings", "screen.settings", "settings")
        ]
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10))
        for (tabName, screenID, attachment) in pages {
            tab(tabName, in: app).tap()
            XCTAssertTrue(app.descendants(matching: .any)[screenID].firstMatch.waitForExistence(timeout: 5))
            attach(app, "portrait-accessible-\(attachment)")
        }
        XCTAssertTrue(app.staticTexts["Settings"].exists)
        XCTAssertTrue(tab("Empty Rooms", in: app).isHittable)
        tab("Empty Rooms", in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.planner"].firstMatch.waitForExistence(timeout: 5))
    }

    func testChineseWeekdayStripCanReachTheLastDayAndShowForecastCards() throws {
        try requirePhone()
        let app = start(language: "zh-Hans", orientation: .portrait)
        defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }
        let strip = app.descendants(matching: .any)["planner.query-date"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 7))
        let labels = ["今天", "周二", "周三", "周四", "周五", "周六", "周日", "周一"]
        assertWeekdaysFit(labels, in: strip, app: app, singleRow: true)
        attach(app, "weekday-strip-initial-zh")
        let monday = strip.buttons["周一"]
        monday.tap()
        XCTAssertTrue(monday.isSelected)
        assertWeekdaysFit(labels, in: strip, app: app, singleRow: true)
        attach(app, "portrait-forecast-weekdays-zh")

        let building = app.buttons["教1"].firstMatch
        reveal(building, in: app.scrollViews.firstMatch, app: app)
        XCTAssertTrue(building.isHittable)
        building.tap()
        let result = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Atlas 501")).firstMatch
        reveal(result, in: app.scrollViews.firstMatch, app: app)
        XCTAssertTrue(result.isHittable)
        XCTAssertTrue(app.staticTexts["推测"].exists)
        XCTAssertFalse(app.buttons["planner.skip-past-periods"].exists)
        attach(app, "portrait-forecast-result-zh")
    }

    func testWeekdayStripWrapsLongLabelsWithoutHorizontalScrolling() throws {
        try requirePhone()
        let app = start(language: "en", orientation: .portrait, textSize: "UICTContentSizeCategoryXXXL")
        defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }
        let strip = app.descendants(matching: .any)["planner.query-date"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 7))
        let labels = ["Today", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "Mon"]
        assertWeekdaysFit(labels, in: strip, app: app, singleRow: false)
        strip.buttons["Mon"].tap()
        XCTAssertTrue(strip.buttons["Mon"].isSelected)
        attach(app, "weekday-strip-en-large")
    }

    func testDateSwitchKeepsCurrentCampusWeatherExpanded() throws {
        try requirePhone()
        let app = start(language: "zh-Hans", orientation: .portrait)
        defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }
        let weather = app.buttons["weather.toggle"].firstMatch
        XCTAssertTrue(weather.waitForExistence(timeout: 7))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "27°"), object: weather)], timeout: 5), .completed)
        let weatherLabel = weather.label
        weather.tap()
        XCTAssertEqual(weather.value as? String, "已展开")
        let details = app.descendants(matching: .any)["weather.details"].firstMatch
        XCTAssertTrue(details.exists)
        attach(app, "weather-expanded-before-date-switch")

        let strip = app.descendants(matching: .any)["planner.query-date"].firstMatch
        let viewport = app.scrollViews.firstMatch
        for date in ["周二", "周四", "周二", "今天"] {
            let day = strip.buttons[date]
            reveal(day, in: viewport, app: app)
            XCTAssertTrue(day.isHittable, date)
            day.tap()
            XCTAssertTrue(day.isSelected, date)
            XCTAssertTrue(weather.exists)
            XCTAssertEqual(weather.value as? String, "已展开")
            XCTAssertEqual(weather.label, weatherLabel)
            XCTAssertTrue(details.exists)
        }
        reveal(weather, in: viewport, app: app, downward: true)
        attach(app, "weather-expanded-after-date-switch")
    }

    func testTabletWeekdayStripKeepsFullChineseLabelsWhenSpacious() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Wide tablet weekday strip")
        continueAfterFailure = false
        let app = start(language: "zh-Hans", orientation: .landscapeLeft)
        defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }
        let strip = app.descendants(matching: .any)["planner.query-date"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 7))
        XCTAssertFalse(app.scrollViews["planner.query-days-scroll"].exists)
        let today = strip.buttons["今天"]
        for label in ["今天", "周二", "周三", "周四", "周五", "周六", "周日", "周一"] {
            let day = strip.buttons[label]
            XCTAssertTrue(day.isHittable)
            XCTAssertGreaterThanOrEqual(day.frame.width, 44)
            XCTAssertEqual(day.frame.midY, today.frame.midY, accuracy: 1)
        }
        attach(app, "tablet-full-chinese-weekdays")
        strip.buttons["周一"].tap()
        XCTAssertTrue(strip.buttons["周一"].isSelected)
    }

    private func assertWeekdaysFit(_ labels: [String], in strip: XCUIElement, app: XCUIApplication,
                                   singleRow: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let bounds = strip.frame
        XCTAssertFalse(app.scrollViews["planner.query-days-scroll"].exists, file: file, line: line)
        XCTAssertEqual(bounds.midX, app.frame.midX, accuracy: 1, file: file, line: line)
        guard let firstLabel = labels.first, let lastLabel = labels.last else {
            return XCTFail("Missing date options", file: file, line: line)
        }
        let first = strip.buttons[firstLabel].frame
        let last = strip.buttons[lastLabel].frame
        for label in labels {
            let button = strip.buttons[label]
            XCTAssertTrue(button.isHittable, label, file: file, line: line)
            XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(button.frame), label, file: file, line: line)
            if singleRow {
                XCTAssertEqual(button.frame.midY, first.midY, accuracy: 1, file: file, line: line)
            }
        }
        if singleRow {
            XCTAssertEqual(first.minX - bounds.minX, bounds.maxX - last.maxX, accuracy: 1, file: file, line: line)
        } else {
            XCTAssertGreaterThan(last.minY, first.minY, file: file, line: line)
        }
    }

    func testLandscapeServiceSearchKeepsFiltersAndTabNavigationReachable() throws {
        try requirePhone()
        let app = start(language: "en", orientation: .landscapeLeft, textSize: "UICTContentSizeCategoryAccessibilityXL")
        defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }
        tab("Search", in: app).tap()
        let services = app.segmentedControls["queries.mode"].buttons["Service Hours"]
        XCTAssertTrue(services.waitForExistence(timeout: 8))
        services.tap()
        let viewport = app.scrollViews["screen.information-queries"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Information Search"].exists)
        let search = app.textFields["services.search"]
        reveal(search, in: viewport, app: app)
        XCTAssertTrue(search.isHittable)
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        search.typeText("Cypress")
        attach(app, "landscape-service-keyboard-accessible")
        search.typeText("\n")
        let keyboardDismissal = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardDismissal], timeout: 5), .completed)
        let coffee = app.staticTexts["Cypress Coffee"]
        reveal(coffee, in: viewport, app: app)
        XCTAssertTrue(coffee.exists)
        XCTAssertFalse(app.staticTexts["Arbor Hall"].exists)
        attach(app, "landscape-service-result-accessible")
        tab("Settings", in: app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.settings"].firstMatch.waitForExistence(timeout: 5))
        attach(app, "landscape-settings-accessible")
    }

    private func requirePhone() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone layout matrix")
        continueAfterFailure = false
    }

    private func start(language: String, orientation: UIDeviceOrientation, textSize: String = "UICTContentSizeCategoryL") -> XCUIApplication {
        XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-test-campus-queries", "-UIPreferredContentSizeCategoryName", textSize]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = language
        app.launch()
        let size = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            orientation.isLandscape ? app.frame.width > app.frame.height : app.frame.height > app.frame.width
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [size], timeout: 8), .completed)
        return app
    }

    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let button = app.tabBars.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), name)
        XCTAssertTrue(button.isHittable, name)
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(button.frame), "\(name): \(button.frame)")
        return button
    }

    private func reveal(_ target: XCUIElement, in viewport: XCUIElement, app: XCUIApplication, downward: Bool = false) {
        for _ in 0..<8 {
            if target.exists && target.isHittable { return }
            let bar = app.tabBars.firstMatch
            let keyboard = app.keyboards.firstMatch
            let visible = viewport.frame.intersection(app.frame)
            var bottom = bar.exists ? min(visible.maxY, bar.frame.minY) : visible.maxY
            if keyboard.exists && keyboard.frame.minY > visible.minY { bottom = min(bottom, keyboard.frame.minY) }
            guard bottom - visible.minY > 50 else { return }
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.midX - app.frame.minX,
                dy: bottom - app.frame.minY - 18))
            let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.midX - app.frame.minX,
                dy: visible.minY - app.frame.minY + 25))
            if downward { end.press(forDuration: 0.02, thenDragTo: start) }
            else { start.press(forDuration: 0.02, thenDragTo: end) }
        }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
