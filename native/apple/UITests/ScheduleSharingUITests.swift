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
        XCTAssertTrue(app.descendants(matching: .any)["schedule-sharing.send-text"].firstMatch.waitForExistence(timeout: 5))
        let receive = app.segmentedControls["schedule-sharing.mode"].buttons["Receive"]
        XCTAssertTrue(receive.exists)
        receive.tap()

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
        XCTAssertTrue(app.staticTexts["Overlap exercise"].firstMatch.exists)
        XCTAssertFalse(app.buttons["schedule-sharing.saved-detail"].exists, "Preview must not save a timetable")
        attach("apple-ios-shared-schedule-preview", app: app)

        let save = app.buttons["schedule-sharing.save-import"].firstMatch
        reveal(save, in: app)
        XCTAssertTrue(save.isHittable)
        save.tap()
        let overlay = app.switches["schedule-sharing.show-overlay"].firstMatch
        reveal(overlay, in: app)
        XCTAssertTrue(overlay.isHittable)
        XCTAssertEqual(overlay.value as? String, "0")
        overlay.tap()
        XCTAssertEqual(overlay.value as? String, "1")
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
        app.segmentedControls["schedule-sharing.mode"].buttons["Receive"].tap()
        let disableOverlay = app.switches["schedule-sharing.show-overlay"].firstMatch
        reveal(disableOverlay, in: app)
        XCTAssertEqual(disableOverlay.value as? String, "1")
        disableOverlay.tap()
        app.buttons["schedule-sharing.done"].firstMatch.tap()
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        XCTAssertFalse(received.exists)
    }

    private func openSharing(in app: XCUIApplication) {
        let menu = app.buttons["Schedule actions"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let entry = app.buttons["Share Schedule"].firstMatch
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
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
