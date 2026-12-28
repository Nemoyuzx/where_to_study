import XCTest

@MainActor
final class MacCoursePeriodEndsUITests: XCTestCase {
    func testDayAndWeekAxisAndCourseDetails() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "en"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "日"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_DATE"] = formatter.string(from: .now.addingTimeInterval(7 * 86400))
        app.launch()
        defer { app.terminate() }

        let calendar = app.descendants(matching: .any)["navigation.calendar"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        calendar.click()

        let course = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "09:50-12:15，数据挖掘，")).firstMatch
        XCTAssertTrue(course.waitForExistence(timeout: 5))
        checkAxis(in: app, course: course)
        attach("macos-course-period-ends-day", app: app)

        course.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.15)).click()
        let heading = app.descendants(matching: .any)["calendar.course.period-ends"].firstMatch
        let didOpenDetails = heading.waitForExistence(timeout: 5)
        if !didOpenDetails { attach("macos-course-period-ends-detail-missing", app: app) }
        XCTAssertTrue(didOpenDetails)
        XCTAssertEqual(text(of: heading), "Period end times")
        for (period, time) in [(3, "10:35"), (4, "11:25"), (5, "12:15")] {
            let row = app.descendants(matching: .any)["calendar.course.period-end.\(period)"].firstMatch
            XCTAssertTrue(row.exists)
            let rowText = text(of: row)
            XCTAssertTrue(rowText.contains(time), rowText)
            XCTAssertEqual(rowText.contains("Break 5 min"), period != 5, rowText)
        }
        attach("macos-course-period-ends-detail", app: app)
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Done", "完成"])).firstMatch.click()

        app.radioButtons["Week"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["calendar.regular.teaching-week"].firstMatch.waitForExistence(timeout: 5))
        checkAxis(in: app, course: course)
        attach("macos-course-period-ends-week", app: app)
    }

    private func checkAxis(in app: XCUIApplication, course: XCUIElement) {
        let hour = app.staticTexts["calendar.regular.hour.11"].firstMatch
        let first = app.staticTexts.matching(identifier: "calendar.timeline.break-time.635")
        let second = app.staticTexts.matching(identifier: "calendar.timeline.break-time.685")
        XCTAssertTrue(first.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(text(of: first.firstMatch), "10:35")
        XCTAssertEqual(text(of: second.firstMatch), "11:25")
        XCTAssertLessThan(first.firstMatch.frame.maxX, course.frame.minX)
        XCTAssertLessThan(first.firstMatch.frame.maxY, hour.frame.minY)
        XCTAssertLessThan(hour.frame.maxY, second.firstMatch.frame.minY)
    }

    private func text(of element: XCUIElement) -> String {
        let label = element.label
        return label.isEmpty ? (element.value as? String ?? "") : label
    }

    private func attach(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
