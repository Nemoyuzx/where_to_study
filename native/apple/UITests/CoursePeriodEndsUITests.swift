import XCTest
import UIKit

@MainActor
final class CoursePeriodEndsUITests: XCTestCase {
    func testCourseBreaksInDayAndWeekAndEveryEndingInDetails() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = launchCalendar(language: "en", tabTitle: "Academic Calendar")
        defer { app.terminate() }
        let course = courseEntry(in: app)
        reveal(course, in: app)
        checkTimelineBreaks(in: app, course: course, axis: "mobile")
        XCTAssertEqual(app.windows.firstMatch.frame.maxX - course.frame.maxX, 3, accuracy: 2)
        attach("iphone-course-period-ends-day")
        course.coordinate(withNormalizedOffset: CGVector(dx: 0.004, dy: 0.25)).tap()

        XCTAssertTrue(app.navigationBars["Course Details"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3–5"].exists)
        let instructor = app.staticTexts["Instructor"]
        XCTAssertTrue(instructor.exists)
        XCTAssertLessThanOrEqual(instructor.frame.height, app.staticTexts["Location"].frame.height + 2)
        checkPeriodEndTimes(in: app, heading: "Period end times", breakText: "Break 5 min", periodLabel: { "Period \($0)" })
        attach("iphone-course-period-ends-detail-en")
        app.buttons["Done"].firstMatch.tap()

        app.segmentedControls.firstMatch.buttons["Week"].tap()
        reveal(course, in: app)
        checkTimelineBreaks(in: app, course: course, axis: "mobile")
        let dateStrip = app.descendants(matching: .any)["calendar.mobile.date-strip"].firstMatch
        let weekDays = dateStrip.buttons.allElementsBoundByIndex
        let selectedDay = try XCTUnwrap(weekDays.first(where: \.isSelected))
        let lastDay = try XCTUnwrap(weekDays.last)
        XCTAssertEqual(selectedDay.frame.midX, course.frame.midX, accuracy: 2)
        XCTAssertEqual(lastDay.frame.maxX, app.windows.firstMatch.frame.maxX, accuracy: 2)
        attach("iphone-course-period-ends-week")
        course.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.25)).tap()
        XCTAssertTrue(app.navigationBars["Course Details"].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()

        app.segmentedControls.firstMatch.buttons["Month"].tap()
        let monthDay = app.buttons["calendar.mobile.month-day-number.\(sampleDateKey)"].firstMatch
        XCTAssertTrue(monthDay.waitForExistence(timeout: 8))
        monthDay.tap()
        let monthCourse = app.buttons["calendar.share-selection.item.sample-data-mining.\(sampleDateKey)"].firstMatch
        reveal(monthCourse, in: app)
        attach("iphone-course-period-ends-month-row")
        monthCourse.tap()
        XCTAssertTrue(app.navigationBars["Course Details"].waitForExistence(timeout: 5))
    }

    func testChineseCourseDetailsShowTheSamePeriodEndTimes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        continueAfterFailure = false
        let app = launchCalendar(language: "zh-Hans", tabTitle: "教学日历")
        defer { app.terminate() }
        let course = courseEntry(in: app)
        reveal(course, in: app)
        course.tap()

        XCTAssertTrue(app.navigationBars["课程详情"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3–5"].exists)
        checkPeriodEndTimes(in: app, heading: "每节下课时间", breakText: "课间 5 分钟", periodLabel: { "第 \($0) 节" })
        attach("iphone-course-period-ends-detail-zh")
    }

    func testIPadHasCourseBreaksInTheExpandedDayAndWeekAxis() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = launchCalendar(language: "en", tabTitle: "Academic Calendar")
        defer { app.terminate() }
        let course = courseEntry(in: app)
        reveal(course, in: app)
        checkTimelineBreaks(in: app, course: course, axis: "regular")
        attach("ipad-course-period-ends-day")

        course.tap()
        checkPeriodEndTimes(in: app, heading: "Period end times", breakText: "Break 5 min", periodLabel: { "Period \($0)" })
        attach("ipad-course-period-ends-detail-en")
        app.buttons["Done"].firstMatch.tap()

        app.segmentedControls.firstMatch.buttons["Week"].tap()
        reveal(course, in: app)
        checkTimelineBreaks(in: app, course: course, axis: "regular")
        attach("ipad-course-period-ends-week")
    }

    private func launchCalendar(language: String, tabTitle: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-test-schedule-sharing"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = language
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "日"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_DATE"] = sampleDateKey
        app.launch()
        let destination = UIDevice.current.userInterfaceIdiom == .pad
            ? app.descendants(matching: .any)["navigation.calendar"].firstMatch
            : app.tabBars.buttons[tabTitle]
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        destination.tap()
        return app
    }

    private var sampleDateKey: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date().addingTimeInterval(7 * 24 * 60 * 60))
    }

    private func courseEntry(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "09:50-12:15，数据挖掘，")).firstMatch
    }

    private func checkTimelineBreaks(in app: XCUIApplication, course: XCUIElement, axis: String) {
        let hour = app.staticTexts["calendar.\(axis).hour.11"].firstMatch
        let first = app.staticTexts.matching(identifier: "calendar.timeline.break-time.635")
        let second = app.staticTexts.matching(identifier: "calendar.timeline.break-time.685")
        XCTAssertTrue(first.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(first.firstMatch.label, "10:35")
        XCTAssertEqual(second.firstMatch.label, "11:25")
        XCTAssertEqual(app.staticTexts.matching(identifier: "calendar.timeline.break-time.735").count, 0)
        XCTAssertLessThanOrEqual(first.firstMatch.frame.maxX, course.frame.minX)
        XCTAssertLessThanOrEqual(second.firstMatch.frame.maxX, course.frame.minX)
        XCTAssertTrue(hour.exists)
        XCTAssertLessThan(first.firstMatch.frame.maxY, hour.frame.minY)
        XCTAssertLessThan(hour.frame.maxY, second.firstMatch.frame.minY)
    }

    private func checkPeriodEndTimes(in app: XCUIApplication, heading: String, breakText: String, periodLabel: (Int) -> String) {
        let section = app.staticTexts["calendar.course.period-ends"]
        XCTAssertTrue(section.waitForExistence(timeout: 5))
        XCTAssertEqual(section.label, heading)
        for (period, time) in [(3, "10:35"), (4, "11:25"), (5, "12:15")] {
            let row = app.descendants(matching: .any)["calendar.course.period-end.\(period)"].firstMatch
            XCTAssertTrue(row.exists)
            XCTAssertTrue(row.label.contains(periodLabel(period)), row.label)
            XCTAssertTrue(row.label.contains(time), row.label)
            XCTAssertEqual(row.label.contains(breakText), period != 5, row.label)
        }
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, element.debugDescription)
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
