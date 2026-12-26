import XCTest
import UIKit

@MainActor
final class PersonalActivityUITests: XCTestCase {
    func testPersonalActivitiesWithoutCredentialsAcrossCalendarViewsAndRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-live"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "en"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "日"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_DATE"] = "2026-09-07"
        app.launchEnvironment["WHERE_TO_STUDY_UI_ACTIVITIES_RUN"] = UUID().uuidString
        app.launch()
        defer { app.terminate() }
        openCalendar(app)

        let add = app.buttons["Add event"].firstMatch
        let save = app.buttons["Save"].firstMatch
        let name = app.textFields["calendar.activity.title"].firstMatch
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.staticTexts["Enter an event name"].firstMatch.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Reading day")
        XCTAssertTrue(app.staticTexts["Enter an event name"].firstMatch.waitForNonExistence(timeout: 3))
        let allDay = app.switches["calendar.activity.all-day"].firstMatch
        reveal(allDay, in: app)
        allDay.tap()
        attach("iphone-add-all-day-activity", app: app)
        save.tap()

        let allDayEntry = entry("Reading day", in: app)
        XCTAssertTrue(allDayEntry.waitForExistence(timeout: 8), app.debugDescription)
        add.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Gym session")
        let location = app.textFields["calendar.activity.location"].firstMatch
        reveal(location, in: app)
        location.tap()
        location.typeText("Private location")
        save.tap()
        let timedEntry = entry("Gym session", in: app)
        XCTAssertTrue(timedEntry.waitForExistence(timeout: 8), app.debugDescription)
        attach("iphone-personal-activities-day", app: app)

        mode("Week", in: app).tap()
        XCTAssertTrue(allDayEntry.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(timedEntry.waitForExistence(timeout: 8), app.debugDescription)
        attach("iphone-personal-activities-week", app: app)

        mode("Month", in: app).tap()
        let monthDay = app.buttons["calendar.mobile.month-day-number.2026-09-07"].firstMatch
        if monthDay.waitForExistence(timeout: 3) {
            XCTAssertTrue(app.staticTexts["Gym session"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
            attach("iphone-personal-activities-month-grid", app: app)
            monthDay.tap()
        }
        XCTAssertTrue(timedEntry.waitForExistence(timeout: 8), app.debugDescription)
        reveal(timedEntry, in: app)
        attach("iphone-personal-activities-month", app: app)
        timedEntry.tap()
        XCTAssertTrue(app.staticTexts["Private location"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2026-09-07 · 09:00–10:00"].exists)
        let edit = app.buttons["Edit event"].firstMatch
        edit.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Gym session".count) + "Gym session updated")
        save.tap()
        XCTAssertTrue(entry("Gym session updated", in: app).waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        openCalendar(app)
        let updated = entry("Gym session updated", in: app)
        reveal(updated, in: app)
        updated.tap()
        XCTAssertTrue(app.staticTexts["Private location"].waitForExistence(timeout: 5))
        let select = app.buttons["Select multiple events"].firstMatch
        XCTAssertTrue(select.isHittable)
        select.tap()
        let share = app.buttons["Share selected"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        let allDayAfterRelaunch = entry("Reading day", in: app)
        XCTAssertTrue(allDayAfterRelaunch.isHittable)
        allDayAfterRelaunch.tap()
        share.tap()
        let viewText = app.buttons["View sharing text"].firstMatch
        reveal(viewText, in: app)
        viewText.tap()
        let sharedText = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "Gym session updated", "Reading day"
        )).firstMatch
        XCTAssertTrue(sharedText.waitForExistence(timeout: 5))
        XCTAssertTrue(sharedText.label.contains("2026-09-07 · 09:00–10:00 · Gym session updated"))
        XCTAssertTrue(sharedText.label.contains("Reading day"))
        XCTAssertFalse(sharedText.label.contains("Private location"))
        attach("iphone-personal-activities-share", app: app)

        app.terminate()
        app.launch()
        openCalendar(app)
        reveal(updated, in: app)
        updated.tap()
        let delete = app.buttons["Delete event"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirm = app.alerts.buttons["Confirm deletion"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        confirm.tap()
        XCTAssertTrue(updated.waitForNonExistence(timeout: 5))
        XCTAssertTrue(allDayAfterRelaunch.exists)
        allDayAfterRelaunch.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(allDayAfterRelaunch.waitForNonExistence(timeout: 5))
    }

    private func openCalendar(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["Academic Calendar"].firstMatch
        if tab.waitForExistence(timeout: 4) {
            tab.tap()
        } else {
            let sidebar = app.descendants(matching: .any)["navigation.calendar"].firstMatch
            XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
            sidebar.tap()
        }
        XCTAssertTrue(app.buttons["Add event"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
    }

    private func entry(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR label ENDSWITH %@ OR label ENDSWITH %@",
            title, " · \(title)", "，\(title)"
        )).firstMatch
    }

    private func mode(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.segmentedControls.firstMatch.buttons[title].firstMatch
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), element.debugDescription)
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, element.debugDescription)
    }

    private func attach(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
