import XCTest
import UIKit

@MainActor
final class ScheduleSharingUITests: XCTestCase {
    func testLongPressSelectsIndividualOccurrencesAcrossDayAndMonthAndPreviewsMixedEvents() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone occurrence selection")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-test-schedule-sharing"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "en"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "日"
        app.launch()
        defer { app.terminate() }
        let calendarTab = app.tabBars.buttons["Academic Calendar"]
        XCTAssertTrue(calendarTab.waitForExistence(timeout: 8))
        calendarTab.tap()
        let course = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "09:50-12:15，数据挖掘，")).firstMatch
        reveal(course, in: app)
        XCTAssertTrue(course.isHittable)
        course.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).press(forDuration: 0.8)
        let count = app.staticTexts["calendar.share-selection.count"].firstMatch
        attach("apple-ios-calendar-selection-after-long-press", app: app)
        XCTAssertTrue(count.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(count.label, "1 selected")

        app.segmentedControls.firstMatch.buttons["Month"].tap()
        let nextWeek = app.buttons["calendar.mobile.month-day-number.\(shanghaiDateKey(daysFromNow: 7))"].firstMatch
        XCTAssertTrue(nextWeek.waitForExistence(timeout: 8))
        nextWeek.tap()
        let summary = app.descendants(matching: .any)["calendar.mobile.month-day-summary-card"].firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", shanghaiDateKey(daysFromNow: 7)), object: summary)], timeout: 8), .completed)
        let monthCourse = app.buttons["calendar.share-selection.item.sample-data-mining.\(shanghaiDateKey(daysFromNow: 7))"].firstMatch
        reveal(monthCourse, in: app)
        attach("apple-ios-calendar-selection-month-detail", app: app)
        XCTAssertTrue(monthCourse.isHittable, app.debugDescription)
        monthCourse.tap()
        XCTAssertEqual(count.label, "2 selected")
        attach("apple-ios-calendar-selection-two-occurrences", app: app)

        app.segmentedControls.firstMatch.buttons["Year"].tap()
        let yearDay = app.buttons["calendar.mobile.year-day.\(shanghaiDateKey(daysFromNow: 7))"].firstMatch
        reveal(yearDay, in: app)
        XCTAssertTrue(yearDay.isHittable)
        yearDay.tap()
        let detail = app.buttons["calendar.share-selection.detail.sample-data-mining.\(shanghaiDateKey(daysFromNow: 7))"].firstMatch
        let detailViewport = app.scrollViews["calendar.mobile.detail-scroll"].firstMatch
        XCTAssertTrue(detailViewport.waitForExistence(timeout: 5))
        for _ in 0..<5 where !detail.isHittable { detailViewport.swipeUp() }
        attach("apple-ios-calendar-selection-year-detail", app: app)
        XCTAssertTrue(detail.isHittable)
        XCTAssertTrue(detail.isSelected)
        detail.tap()
        XCTAssertFalse(detail.isSelected)
        detail.tap()
        XCTAssertTrue(detail.isSelected)
        let detailShare = app.buttons["calendar.share-selection.share"].firstMatch
        reveal(detailShare, in: app)
        detailShare.tap()
        let previewCount = app.staticTexts["schedule-sharing.selection-count"].firstMatch
        XCTAssertTrue(previewCount.waitForExistence(timeout: 5))
        XCTAssertEqual(previewCount.label, "2 selected")
        XCTAssertTrue(app.buttons["schedule-sharing.generate-qr"].exists)
        let viewText = app.buttons["View sharing text"].firstMatch
        reveal(viewText, in: app)
        viewText.tap()
        let wire = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "WTS1:")).firstMatch
        XCTAssertTrue(wire.waitForExistence(timeout: 5))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(wire.label.dropFirst(5).utf8)) as? [String: Any])
        let rows = try XCTUnwrap(object["courses"] as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["n"] as? String }, ["数据挖掘", "数据挖掘"])
        XCTAssertEqual(rows.compactMap { $0["w"] as? [Int] }, [[1], [2]])
        app.buttons["schedule-sharing.done"].tap()

        app.segmentedControls.firstMatch.buttons["Day"].tap()
        app.buttons["Today"].firstMatch.tap()
        let assignment = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " · 示例课程作业")).firstMatch
        reveal(assignment, in: app)
        XCTAssertTrue(assignment.isHittable)
        assignment.tap()
        XCTAssertEqual(count.label, "3 selected")
        app.buttons["calendar.share-selection.share"].tap()
        XCTAssertTrue(previewCount.waitForExistence(timeout: 5))
        XCTAssertEqual(previewCount.label, "3 selected")
        XCTAssertFalse(app.buttons["schedule-sharing.generate-qr"].exists)
        XCTAssertTrue(app.buttons["schedule-sharing.send-text"].exists)
        attach("apple-ios-mixed-calendar-share", app: app)
        app.buttons["schedule-sharing.done"].tap()
        app.buttons["calendar.share-selection.cancel"].tap()
        XCTAssertFalse(count.exists)
    }

    func testPreviewThenShowSharedCourseAlongsideAnOverlappingPersonalCourse() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone schedule sharing")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-test-schedule-sharing"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "en"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "日"
        app.launch()
        defer { app.terminate() }

        let calendarTab = app.tabBars.buttons["Academic Calendar"]
        XCTAssertTrue(calendarTab.waitForExistence(timeout: 8))
        calendarTab.tap()
        openSharing(in: app)
        let shareText = app.buttons["schedule-sharing.send-text"].firstMatch
        XCTAssertTrue(shareText.waitForExistence(timeout: 5))
        for id in ["schedule-sharing.mode.share", "schedule-sharing.scope.entire-term",
                   "schedule-sharing.send-text", "schedule-sharing.copy-text", "schedule-sharing.done"] {
            let control = app.buttons[id].firstMatch
            XCTAssertTrue(control.exists, id)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, id)
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, id)
        }
        attach("apple-ios-share-entire-term", app: app)

        app.buttons["schedule-sharing.scope.select-courses"].tap()
        XCTAssertFalse(shareText.exists)
        let firstCourse = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "schedule-sharing.course.")).firstMatch
        reveal(firstCourse, in: app)
        XCTAssertTrue(firstCourse.isHittable)
        firstCourse.tap()
        XCTAssertTrue(shareText.waitForExistence(timeout: 5))
        XCTAssertTrue(firstCourse.isSelected)
        attach("apple-ios-share-selected-courses", app: app)
        let qr = app.buttons["schedule-sharing.generate-qr"]
        XCTAssertTrue(qr.isHittable)
        qr.tap()
        let qrImage = app.images["schedule-sharing.qr-image"].firstMatch
        XCTAssertTrue(qrImage.waitForExistence(timeout: 5))
        reveal(qrImage, in: app)
        attach("apple-ios-share-qr", app: app)
        app.buttons["schedule-sharing.mode.import"].tap()
        attach("apple-ios-import-form", app: app)

        let editor = app.textViews["schedule-sharing.import-text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText(try overlappingScheduleText())
        let previewText = app.buttons["schedule-sharing.preview-text"].firstMatch
        reveal(previewText, in: app)
        XCTAssertTrue(previewText.isHittable)
        previewText.tap()

        let preview = app.staticTexts["schedule-sharing.import-preview"].firstMatch
        reveal(preview, in: app)
        XCTAssertTrue(preview.exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Overlap exercise")).firstMatch.exists)
        attach("apple-ios-shared-schedule-preview", app: app)
        app.buttons["schedule-sharing.mode.friends"].tap()
        XCTAssertTrue(app.staticTexts["No shared schedules yet"].exists, "Preview must not save a timetable")
        app.buttons["schedule-sharing.mode.import"].tap()

        let save = app.buttons["schedule-sharing.save-import"].firstMatch
        reveal(save, in: app)
        XCTAssertTrue(save.isHittable)
        save.tap()
        let overlay = app.switches["schedule-sharing.show-overlay"].firstMatch
        XCTAssertTrue(overlay.waitForExistence(timeout: 5), app.debugDescription)
        reveal(overlay, in: app)
        XCTAssertTrue(overlay.isHittable)
        XCTAssertEqual(overlay.value as? String, "0")
        overlay.tap()
        XCTAssertEqual(overlay.value as? String, "1")
        attach("apple-ios-friend-schedules", app: app)
        app.buttons["schedule-sharing.done"].firstMatch.tap()

        let personal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "09:50-12:15，数据挖掘，")).firstMatch
        let received = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "09:50–12:15，Friend · Overlap exercise，")).firstMatch
        reveal(personal, in: app)
        XCTAssertTrue(personal.isHittable)
        XCTAssertTrue(received.isHittable)
        let first = personal.frame
        let second = received.frame
        XCTAssertGreaterThan(min(first.maxY, second.maxY) - max(first.minY, second.minY), 15,
                             "The personal and shared classes must overlap in time for this test")
        XCTAssertLessThanOrEqual(min(first.maxX, second.maxX) - max(first.minX, second.minX), 1,
                                 "An overlapping shared class needs its own lane")
        attach("apple-ios-shared-schedule-overlap", app: app)

        let modes = app.segmentedControls.firstMatch
        let dateKey = shanghaiDateKey()
        modes.buttons["Week"].tap()
        XCTAssertTrue(received.waitForExistence(timeout: 5), "Week mode must keep the friend course")
        modes.buttons["Month"].tap()
        let monthDay = app.descendants(matching: .any)["calendar.mobile.month-day-cell.\(dateKey)"].firstMatch
        XCTAssertTrue(monthDay.waitForExistence(timeout: 8))
        XCTAssertTrue(monthDay.label.contains("Overlap exercise"), monthDay.label)
        modes.buttons["Year"].tap()
        let yearDay = app.buttons["calendar.mobile.year-day.\(dateKey)"].firstMatch
        reveal(yearDay, in: app)
        XCTAssertTrue(yearDay.waitForExistence(timeout: 8))
        XCTAssertTrue(yearDay.label.contains("Overlap exercise"), yearDay.label)
        attach("apple-ios-friend-year-projection", app: app)

        openSharing(in: app)
        app.buttons["schedule-sharing.mode.friends"].tap()
        let disableOverlay = app.switches["schedule-sharing.show-overlay"].firstMatch
        reveal(disableOverlay, in: app)
        XCTAssertEqual(disableOverlay.value as? String, "1")
        disableOverlay.tap()
        app.buttons["schedule-sharing.done"].firstMatch.tap()
        reveal(yearDay, in: app)
        let hiddenInYear = NSPredicate { object, _ in
            guard let day = object as? XCUIElement, day.exists else { return false }
            return !day.label.contains("Overlap exercise")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hiddenInYear, object: yearDay)], timeout: 8), .completed)
        modes.buttons["Day"].tap()
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        XCTAssertFalse(received.exists)

        openSharing(in: app)
        app.buttons["schedule-sharing.mode.friends"].tap()
        app.buttons["schedule-sharing.saved-detail"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Overlap exercise")).firstMatch.exists)
        app.buttons["schedule-sharing.back"].tap()
        app.buttons["schedule-sharing.request-delete"].tap()
        XCTAssertTrue(app.buttons["schedule-sharing.saved-detail"].exists)
        attach("apple-ios-delete-confirmation", app: app)
        app.buttons["schedule-sharing.cancel-delete"].tap()
        XCTAssertTrue(app.buttons["schedule-sharing.saved-detail"].exists)
        app.buttons["schedule-sharing.request-delete"].tap()
        app.buttons["schedule-sharing.confirm-delete"].tap()
        XCTAssertTrue(app.staticTexts["No shared schedules yet"].exists)
    }

    func testTabletSharePanelKeepsAllTabsAndControlsReachable() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad schedule sharing")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-test-schedule-sharing"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "zh-Hans"
        app.launch()
        defer { app.terminate() }

        let calendar = app.buttons["navigation.calendar"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        calendar.tap()
        let entry = app.buttons["calendar.share-schedule"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let share = app.buttons["schedule-sharing.mode.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertTrue(share.isSelected)
        XCTAssertTrue(app.buttons["schedule-sharing.send-text"].isHittable)
        attach("apple-ipad-share", app: app)
        app.buttons["schedule-sharing.mode.import"].tap()
        XCTAssertTrue(app.textViews["schedule-sharing.import-text"].isHittable)
        attach("apple-ipad-import", app: app)
        app.buttons["schedule-sharing.mode.friends"].tap()
        XCTAssertTrue(app.staticTexts["暂无好友课表"].exists)
        app.buttons["schedule-sharing.done"].tap()
        XCTAssertTrue(entry.isHittable)
    }

    func testTabletCalendarLongPressOpensOccurrencePreview() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad occurrence selection")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-test-schedule-sharing"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "en"
        app.launchEnvironment["WHERE_TO_STUDY_UI_CALENDAR_MODE"] = "日"
        app.launch()
        defer { app.terminate() }
        let calendar = app.buttons["navigation.calendar"].firstMatch
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))
        calendar.tap()
        let course = app.descendants(matching: .any)["calendar.share-selection.item.sample-data-mining.\(shanghaiDateKey())"].firstMatch
        reveal(course, in: app)
        XCTAssertTrue(course.isHittable)
        course.tap()
        let detail = app.buttons["calendar.share-selection.detail.sample-data-mining.\(shanghaiDateKey())"].firstMatch
        attach("apple-ipad-calendar-course-ordinary-tap", app: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5), "Ordinary taps still open course details: \(app.debugDescription)")
        app.buttons["Done"].firstMatch.tap()
        reveal(course, in: app)
        course.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).press(forDuration: 0.8)
        let count = app.staticTexts["calendar.share-selection.count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(count.label, "1 selected")
        app.buttons["calendar.share-selection.share"].tap()
        XCTAssertTrue(app.staticTexts["schedule-sharing.selection-count"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["schedule-sharing.selection-count"].label, "1 selected")
        attach("apple-ipad-calendar-occurrence-share", app: app)
        app.buttons["schedule-sharing.done"].tap()
        app.buttons["calendar.share-selection.cancel"].tap()
        XCTAssertFalse(count.exists)
    }

    private func openSharing(in app: XCUIApplication) {
        let menu = app.buttons["Schedule actions"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let entry = app.buttons["Schedule sharing"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(app.descendants(matching: .any)["screen.schedule-sharing"].firstMatch.waitForExistence(timeout: 5))
    }

    private func overlappingScheduleText() throws -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let now = Date.now
        let weekday = ((calendar.component(.weekday, from: now) + 5) % 7) + 1
        let previousMonday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1 - weekday - 7, to: now))
        let date = calendar.dateComponents([.year, .month, .day], from: previousMonday)
        let start = String(format: "%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)
        return #"WTS1:{"v":1,"start":"\#(start)","courses":[{"n":"Overlap exercise","t":"QA teacher","r":"Room 1","d":\#(weekday),"s":2,"e":4,"w":[2]}]}"#
    }

    private func shanghaiDateKey(daysFromNow: Int = 0) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatter.timeZone
        return formatter.string(from: calendar.date(byAdding: .day, value: daysFromNow, to: .now) ?? .now)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            let sharingContent = app.scrollViews["schedule-sharing.content"].firstMatch
            let viewport = sharingContent.exists ? sharingContent : app.scrollViews.allElementsBoundByIndex.max(by: { $0.frame.height < $1.frame.height })
            guard let viewport else { return }
            let frame = viewport.frame.intersection(app.frame)
            let keyboard = app.keyboards.firstMatch
            let endY = keyboard.exists ? min(frame.maxY, keyboard.frame.minY) : frame.maxY
            guard endY - frame.minY > 45 else { return }
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: endY - app.frame.minY - 12))
            let end = origin.withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.minY - app.frame.minY + 20))
            start.press(forDuration: 0.02, thenDragTo: end)
        }
    }

    private func attach(_ name: String, app: XCUIApplication) {
        let screenshot = UIDevice.current.userInterfaceIdiom == .pad ? XCUIScreen.main.screenshot() : app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
