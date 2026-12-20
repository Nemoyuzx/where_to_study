import XCTest
import UIKit

@MainActor
final class ScheduleSharingUITests: XCTestCase {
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

        openSharing(in: app)
        app.buttons["schedule-sharing.mode.friends"].tap()
        let disableOverlay = app.switches["schedule-sharing.show-overlay"].firstMatch
        reveal(disableOverlay, in: app)
        XCTAssertEqual(disableOverlay.value as? String, "1")
        disableOverlay.tap()
        app.buttons["schedule-sharing.done"].firstMatch.tap()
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
