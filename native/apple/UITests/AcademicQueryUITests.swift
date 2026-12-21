import XCTest
import UIKit

@MainActor
final class AcademicQueryUITests: XCTestCase {
    func testTeachingCloudPlatformActionFitsBothLanguages() {
        continueAfterFailure = false
        for language in ["zh-Hans", "en"] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-testing", "--ui-testing-academic"]
            app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = language
            app.launch()
            defer { app.terminate() }
            navigate("courses", title: language == "en" ? "Courses" : "课程", in: app)
            let assignments = app.segmentedControls["courses.mode"].buttons[
                language == "en" ? "Assignment Deadlines" : "课程作业 DDL"
            ]
            XCTAssertTrue(assignments.waitForExistence(timeout: 5))
            assignments.tap()
            let action = app.descendants(matching: .any)["assignments.open-teaching-cloud"].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 5))
            XCTAssertEqual(action.label, language == "en" ? "Open Teaching Cloud Platform" : "打开教学云平台")
            for _ in 0..<3 where !action.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(action.isHittable)
            XCTAssertGreaterThanOrEqual(action.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(action.frame.maxX, app.frame.maxX)
            capture("teaching-cloud-platform-action-\(language)")
            app.terminate()
        }
    }

    func testServiceHoursTimelineAndReadableTimes() {
        continueAfterFailure = false
        let originalAppearance = XCUIDevice.shared.appearance
        let originalOrientation = XCUIDevice.shared.orientation
        defer {
            XCUIDevice.shared.appearance = originalAppearance
            XCUIDevice.shared.orientation = originalOrientation
        }
        for language in ["en", "zh-Hans"] {
            XCUIDevice.shared.appearance = language == "en" ? .dark : .light
            let app = XCUIApplication()
            app.launchArguments = ["--ui-testing", "--ui-test-campus-queries"]
            app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = language
            app.launch()
            XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
            navigate("queries", title: language == "en" ? "Search" : "查询", in: app)
            let serviceHours = app.segmentedControls["queries.mode"].buttons[language == "en" ? "Service Hours" : "服务时间"]
            XCTAssertTrue(serviceHours.waitForExistence(timeout: 10))
            serviceHours.tap()
            let breakfast = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "07:00–09:00")).firstMatch
            XCTAssertTrue(breakfast.waitForExistence(timeout: 10))
            let queryTime = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "07:30")).firstMatch
            XCTAssertTrue(queryTime.exists)
            let mealLegend = app.staticTexts[language == "en" ? "Meal periods" : "分餐供应"]
            let continuousLegend = app.staticTexts[language == "en" ? "Continuous service" : "连续开放"]
            XCTAssertTrue(mealLegend.exists)
            XCTAssertTrue(continuousLegend.exists)
            let filterTitles = language == "en" ? ["Xitucheng", "Shahe", "All", "Sports facilities", "Shops", "Campus facilities", "Dining halls"]
                : ["西土城", "沙河", "全部", "体育场馆", "商铺", "生活场馆", "食堂"]
            for title in filterTitles {
                let filter = app.buttons[title].firstMatch
                XCTAssertTrue(filter.exists, title)
                XCTAssertTrue(filter.isHittable, title)
                XCTAssertGreaterThanOrEqual(filter.frame.minX, app.frame.minX, title)
                XCTAssertLessThanOrEqual(filter.frame.maxX, app.frame.maxX, title)
            }
            for element in [breakfast, queryTime] {
                XCTAssertGreaterThanOrEqual(element.frame.minX, app.frame.minX)
                XCTAssertLessThanOrEqual(element.frame.maxX, app.frame.maxX)
            }
            XCUIDevice.shared.appearance = language == "en" ? .dark : .light
            RunLoop.current.run(until: Date().addingTimeInterval(1.4))
            capture("service-hours-timeline-\(language)-\(language == "en" ? "dark" : "light")")
            let website = app.descendants(matching: .any)["services.website"].firstMatch
            let results = app.scrollViews["screen.information-queries"]
            for _ in 0..<6 where !website.isHittable { results.swipeUp() }
            XCTAssertTrue(website.isHittable)
            XCTAssertGreaterThanOrEqual(website.frame.height, 44)
            XCTAssertEqual(website.label, language == "en" ? "Visit website" : "查看官网")
            capture("service-hours-website-\(language)")
            app.terminate()
        }
    }

    func testPhoneQueryIconsKeepAccessibleNamesAndSelectionAtAllTextSizes() {
        continueAfterFailure = false
        let originalAppearance = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = originalAppearance }
        for language in ["zh-Hans", "en"] {
            for category in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXL"] {
                let app = XCUIApplication()
                app.launchArguments = ["--ui-testing", "--ui-testing-academic",
                                       "-UIPreferredContentSizeCategoryName", category]
                app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = language
                app.launch()
                navigate("queries", title: language == "en" ? "Search" : "查询", in: app)
                let picker = app.segmentedControls["queries.mode"]
                XCTAssertTrue(picker.waitForExistence(timeout: 10))
                let names = language == "en"
                    ? ["Shuttle Search", "Important Events", "Service Hours"]
                    : ["班车查询", "重要事件", "服务时间"]
                for name in names {
                    let segment = picker.buttons[name]
                    XCTAssertTrue(segment.exists, "Missing full accessible title: \(name)")
                    XCTAssertTrue(segment.isHittable)
                    XCTAssertGreaterThanOrEqual(segment.frame.minX, picker.frame.minX - 1)
                    XCTAssertLessThanOrEqual(segment.frame.maxX, picker.frame.maxX + 1)
                    segment.tap()
                    XCTAssertTrue(segment.isSelected)
                }
                XCTAssertGreaterThanOrEqual(picker.frame.minX, app.frame.minX)
                XCTAssertLessThanOrEqual(picker.frame.maxX, app.frame.maxX)
                for appearance in [XCUIDevice.Appearance.light, .dark] {
                    XCUIDevice.shared.appearance = appearance
                    // The system appearance transition can outlive XCTest's
                    // idle check; capture the settled palette, not its first frame.
                    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
                    XCTAssertTrue(picker.buttons[names[names.count - 1]].isSelected)
                    capture("query-icons-\(language)-\(category)-\(appearance == .dark ? "dark" : "light")")
                }
                app.terminate()
            }
        }
    }

    func testSyntheticGradeQueryEnglish() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-academic"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "en"
        app.launch()
        defer { app.terminate() }
        navigate("courses", title: "Courses", in: app)
        let assignments = app.segmentedControls.buttons["Assignment Deadlines"]
        XCTAssertTrue(assignments.waitForExistence(timeout: 10))
        assignments.tap()
        XCTAssertTrue(app.staticTexts["Sample assignments; no Teaching Cloud connection"].waitForExistence(timeout: 10))
        let cloudAction = app.descendants(matching: .any)["assignments.open-teaching-cloud"].firstMatch
        XCTAssertTrue(cloudAction.waitForExistence(timeout: 5))
        XCTAssertEqual(cloudAction.label, "Open Teaching Cloud Platform")
        capture("synthetic-assignment-query-english")
        app.segmentedControls.buttons["Exams"].tap()
        XCTAssertTrue(app.staticTexts["Sample exams; no school connection"].waitForExistence(timeout: 10))
        let grades = app.segmentedControls.buttons["Grades"]
        XCTAssertTrue(grades.waitForExistence(timeout: 10))
        grades.tap()
        XCTAssertTrue(app.staticTexts["Courses"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sample grades; no school connection"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls.buttons["All records"].exists)
        capture("synthetic-grades-query-english")
    }

    func testSyntheticGradeQueryAndExamCalendar() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-academic"]
        app.launchEnvironment["WHERE_TO_STUDY_UI_LANGUAGE"] = "zh-Hans"
        app.launch()
        defer { app.terminate() }
        navigate("courses", title: "课程", in: app)
        let assignments = app.segmentedControls.buttons["课程作业 DDL"]
        XCTAssertTrue(assignments.waitForExistence(timeout: 10))
        assignments.tap()
        XCTAssertTrue(app.staticTexts["示例课程作业"].waitForExistence(timeout: 10))
        app.buttons["assignments.refresh"].tap()
        XCTAssertTrue(app.staticTexts["示例课程作业"].waitForExistence(timeout: 5))
        let examStatus = app.descendants(matching: .any)["schedule.exam-status"].firstMatch
        XCTAssertFalse(examStatus.exists)
        capture("synthetic-assignment-query")
        app.segmentedControls.buttons["考试安排"].tap()
        XCTAssertTrue(app.staticTexts["示例考试（非真实安排）"].waitForExistence(timeout: 10))
        XCTAssertFalse(examStatus.exists)
        XCTAssertFalse(app.staticTexts["部分考试时间待定"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "· 无时间"))
            .firstMatch.waitForExistence(timeout: 5))
        capture("synthetic-exam-query")
        let grades = app.segmentedControls.buttons["成绩查询"]
        XCTAssertTrue(grades.waitForExistence(timeout: 10))
        grades.tap()
        XCTAssertTrue(app.staticTexts["示例课程（非真实成绩）"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["优秀"].exists)
        app.buttons["grades.refresh"].tap()
        XCTAssertTrue(app.staticTexts["示例课程（非真实成绩）"].waitForExistence(timeout: 5))
        XCTAssertFalse(examStatus.exists)
        capture("synthetic-grades-query")
        navigate("calendar", title: "教学日历", in: app)
        let day = app.segmentedControls.buttons["日"].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10))
        day.tap()
        XCTAssertTrue(app.staticTexts["示例考试（非真实安排）"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["数据挖掘"].exists)
        XCTAssertFalse(examStatus.exists)
        capture("synthetic-exam-calendar")
    }

    private func navigate(_ id: String, title: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[title]
        if tab.waitForExistence(timeout: 2) { tab.tap(); return }
        let destination = app.descendants(matching: .any)["navigation.\(id)"].firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        destination.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
