import XCTest
#if os(macOS)
import AppKit
import SwiftUI
@testable import WhereToStudyMac
#else
@testable import WhereToStudyiOS
#endif

final class ScheduleSharingTests: XCTestCase {
    private let example = #"WTS1:{"v":1,"start":"2026-09-07","courses":[{"n":"数学","t":"张老师","r":"教1","d":1,"s":0,"e":1,"w":[1,3,1]}]}"#

    func testRoundTripNormalizesWeeksAndExcludesExamsSharedCoursesAndIdentifiers() throws {
        let original = try ScheduleSharingCodec.decode(example)
        XCTAssertEqual(original.courses.first?.w, [1, 3])
        let own = makeCourse(id: "FACULTY-DO-NOT-SHARE", name: "Regular", weeks: [3, 1, 1])
        let exam = makeCourse(id: "SECRET-EXAM-ID", name: "Exam", weeks: [1], kind: "exam")
        let shared = makeCourse(id: "SECRET-FRIEND-ID", name: "Friend", weeks: [1], kind: "shared-course")
        let other = makeCourse(id: "SECOND-PRIVATE-ID", name: "Other", weeks: [1])
        let schedule = ScheduleSnapshot(termID: "PRIVATE-TERM", termStartDate: "2026-09-07", fetchedAt: "PRIVATE-TIMESTAMP",
                                        courses: [own, exam, shared, other], accountKey: "PRIVATE-ACCOUNT")
        let text = try ScheduleSharingCodec.export(schedule: schedule)
        XCTAssertTrue(text.hasPrefix("WTS1:{"))
        XCTAssertFalse(text.contains("\n"))
        XCTAssertFalse(text.contains("PRIVATE"))
        XCTAssertFalse(text.contains("SECRET"))
        XCTAssertEqual(try ScheduleSharingCodec.decode(text).courses.map(\.n), ["Regular", "Other"])
        let selection = try ScheduleSharingCodec.export(schedule: schedule, selectedIDs: [own.id, exam.id, shared.id])
        XCTAssertEqual(try ScheduleSharingCodec.decode(selection).courses.map(\.n), ["Regular"])
        XCTAssertEqual(try ScheduleSharingCodec.decode(selection).courses.first?.w, [1, 3])
        XCTAssertThrowsError(try ScheduleSharingCodec.export(schedule: schedule, selectedIDs: []))
    }

    func testRejectsMalformedProtocolsControlsUnknownFieldsAndOversizeTransfers() throws {
        for (old, new) in [
            ("WTS1:", "OTHER:"), ("\"v\":1", "\"v\":true"), ("\"v\":1", "\"v\":2"),
            ("2026-09-07", "2026-09-08"), ("2026-09-07", "1900-01-01"), ("2026-09-07", "2026-02-30"),
            ("\"d\":1", "\"d\":false"), ("\"d\":1", "\"d\":8"), ("\"s\":0", "\"s\":2"),
            ("\"e\":1", "\"e\":14"), ("[1,3,1]", "[0]"), ("[1,3,1]", "[54]"), ("[1,3,1]", "[true]"), ("[1,3,1]", "[]"),
            ("数学", " "), ("数学", #"数学\u0009"#), ("数学", String(repeating: "😀", count: 65)),
            ("\"t\":\"张老师\"", "\"t\":null"), ("\"r\":\"教1\"", "\"r\":\"教1\",\"account\":\"secret\""),
            ("\"v\":1", #""v":1,"\u0076":1"#), ("\"d\":1", "\"d\":1,\"d\":1"),
            ("\"start\":", "\n\"start\":")
        ] {
            XCTAssertThrowsError(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: old, with: new)), new)
        }
        let one = try XCTUnwrap(ScheduleSharingCodec.decode(example).courses.first)
        XCTAssertThrowsError(try ScheduleSharingCodec.encode(.init(v: 1, start: "2026-09-07", courses: Array(repeating: one, count: 513)))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(example + String(repeating: " ", count: 128 * 1024))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .tooLarge)
        }
    }

    func testUnicodeQRCodeRoundTrip() throws {
        let png = try ScheduleSharingQR.generatePNG(for: example)
        XCTAssertEqual(try ScheduleSharingQR.readPayload(from: png), try ScheduleSharingCodec.decode(example))
        XCTAssertThrowsError(try ScheduleSharingQR.generatePNG(for: String(repeating: "数", count: 900))) {
            XCTAssertEqual($0 as? ScheduleSharingError, .qrTooLarge)
        }
    }

    func testRawWeekCountIsCappedBeforeDeduplication() throws {
        let limit = Array(repeating: "1", count: 53).joined(separator: ",")
        let overLimit = limit + ",1"
        XCTAssertEqual(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: "1,3,1", with: limit)).courses.first?.w, [1])
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: "1,3,1", with: overLimit)))
        let repeated = makeCourse(id: "fixture", name: "Strict", weeks: Array(repeating: 1, count: 54))
        let schedule = ScheduleSnapshot(termID: "fixture", termStartDate: "2026-09-07", fetchedAt: "fixture", courses: [repeated])
        XCTAssertThrowsError(try ScheduleSharingCodec.export(schedule: schedule))
        XCTAssertThrowsError(try ScheduleSharingCodec.decode(example.replacingOccurrences(of: "\"v\":1", with: "\"v\":1,\"account\":\"extra\"")))
    }

    @MainActor
    func testReceivedSchedulePersistsAndProjectsByItsOwnTermOnly() async throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        let own = makeCourse(id: "private", name: "Private class", weeks: [2])
        model.schedule = .init(termID: "2026-2027-1", termStartDate: "2026-09-14", fetchedAt: "synthetic", courses: [own])
        let day = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-21"))
        let payload = try ScheduleSharingCodec.decode(example)
        try model.addReceivedSchedule(payload, name: "Friend A")
        let added = try XCTUnwrap(model.receivedSchedules.first)
        XCTAssertFalse(added.overlayEnabled)
        XCTAssertTrue(model.receivedScheduleCourses(on: day).isEmpty)
        XCTAssertThrowsError(try model.addReceivedSchedule(payload, name: "Different name")) {
            XCTAssertEqual($0 as? ScheduleSharingError, .duplicate)
        }
        try model.setReceivedScheduleOverlay(added.id, enabled: true)
        let overlay = try XCTUnwrap(model.receivedScheduleCourses(on: day).first)
        XCTAssertTrue(overlay.isSharedSchedule)
        XCTAssertEqual(overlay.sharedScheduleName, "Friend A")
        XCTAssertEqual(overlay.eventDate, "2026-09-21")
        let interveningWeek = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-14"))
        XCTAssertTrue(model.receivedScheduleCourses(on: interveningWeek).isEmpty)
        XCTAssertEqual(model.courses(on: day), [own], "The planner, widget, export, and notifications use the private schedule")
        XCTAssertEqual(model.personalBusySlots(on: day), [4, 5])
        XCTAssertEqual(try ScheduleSharingCodec.decode(ScheduleSharingCodec.export(schedule: model.schedule)).courses.map(\.n), ["Private class"])
        XCTAssertFalse(model.deleteCourse(overlay, on: day, scope: .course))
        let month = try await MobileMonthProjectionWorker().build(input: .init(days: [day], schedule: nil, holidays: [],
            favorites: [], publicByDate: [:], customByDate: [:], assignmentsByDate: [:], visibility: .init(competitionEnabled: false,
                schoolNoticeEnabled: false, conferenceEnabled: false, summerCampEnabled: false, hackathonEnabled: false,
                customEnabled: false), language: .english, today: day, receivedSchedules: model.visibleReceivedScheduleOverlays))
        XCTAssertEqual(month.first?.courses.first?.sharedScheduleName, "Friend A")

        let reopened = fixture.makeModel()
        XCTAssertEqual(reopened.receivedSchedules, model.receivedSchedules)
        try reopened.deleteReceivedSchedule(added.id)
        XCTAssertTrue(reopened.receivedSchedules.isEmpty)
        try reopened.addReceivedSchedule(payload, name: "Before clearing")
        reopened.clearLocalData()
        XCTAssertTrue(reopened.receivedSchedules.isEmpty)
        XCTAssertTrue(fixture.makeModel().receivedSchedules.isEmpty)
    }

    #if os(macOS)
    @MainActor
    func testNativeSharingSheetDisplaysScopeAndAnIndependentlySavedSchedule() async throws {
        let fixture = try SharingModelFixture()
        defer { fixture.cleanup() }
        let model = fixture.makeModel()
        model.schedule = .init(termID: "2026-2027-1", termStartDate: "2026-09-07", fetchedAt: "synthetic",
                              courses: [makeCourse(id: "private", name: "Private class", weeks: [1, 3])])
        try model.addReceivedSchedule(ScheduleSharingCodec.decode(example), name: "Forest timetable")
        let host = NSHostingView(rootView: ScheduleSharingView()
            .environmentObject(model).environment(\.locale, AppLanguage.english.locale))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 730),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        window.orderFront(nil)
        let first = try await capturedText(in: host, name: "apple-share-scope")
        for label in ["Schedule sharing", "Entire term", "Select courses", "Share text", "Copy text", "Create QR", "Private class"] {
            XCTAssertTrue(first.localizedCaseInsensitiveContains(label), "Missing \(label): \(first)")
        }
        try HostedMacInteraction.clickLabel("Select courses", in: host, window: window)
        let selection = try await capturedText(in: host, name: "apple-select-courses")
        // Vision sometimes reads a standalone zero as a capital O. Verify both
        // the count and the empty-selection action before selecting the course.
        XCTAssertNotNil(selection.range(of: #"\b[0O] of 1 selected\b"#, options: .regularExpression), selection)
        XCTAssertTrue(selection.contains("Select courses to share"), selection)
        XCTAssertFalse(selection.contains("Copy text"), selection)
        try HostedMacInteraction.clickLabel("Select all", in: host, window: window)
        let selected = try await capturedText(in: host, name: "apple-selected-courses")
        XCTAssertTrue(selected.localizedCaseInsensitiveContains("1 of 1 selected"), selected)

        try HostedMacInteraction.clickLabel("Friends", in: host, window: window)
        let friends = try await capturedText(in: host, name: "apple-friend-schedules")
        for label in ["Forest timetable", "Show on personal calendar", "Delete schedule"] {
            XCTAssertTrue(friends.localizedCaseInsensitiveContains(label), "Missing \(label): \(friends)")
        }
        try HostedMacInteraction.clickLabel("Delete schedule", in: host, window: window)
        let confirmation = try await capturedText(in: host, name: "apple-delete-confirmation")
        XCTAssertTrue(confirmation.localizedCaseInsensitiveContains("Delete this shared schedule?"), confirmation)
        try HostedMacInteraction.clickLabel("Cancel", in: host, window: window)

        try HostedMacInteraction.clickLabel("Import", in: host, window: window)
        let received = try await capturedText(in: host, name: "apple-import-form")
        for label in ["Import a schedule", "Paste text", "QR image"] {
            XCTAssertTrue(received.localizedCaseInsensitiveContains(label), "Missing \(label): \(received)")
        }

        let editor = try XCTUnwrap(control(NSTextView.self, in: host) { $0.isEditable })
        editor.insertText(example, replacementRange: NSRange(location: NSNotFound, length: 0))
        _ = try await capturedText(in: host, name: "apple-import-text-entry")
        try HostedMacInteraction.clickLabel("Preview text", in: host, window: window)
        let preview = try await capturedText(in: host, name: "apple-import-preview")
        XCTAssertTrue(preview.localizedCaseInsensitiveContains("Import preview"), preview)
        XCTAssertTrue(preview.localizedCaseInsensitiveContains("Save shared schedule"), preview)
        XCTAssertEqual(model.receivedSchedules.map(\.name), ["Forest timetable"], "Preview must not save anything")
    }

    @MainActor
    private func control<Control: NSView>(_ kind: Control.Type, in view: NSView, matching: @escaping (Control) -> Bool) -> Control? {
        if let control = view as? Control, matching(control) { return control }
        return view.subviews.lazy.compactMap { self.control(kind, in: $0, matching: matching) }.first
    }

    @MainActor
    private func capturedText(in view: NSView, name: String) async throws -> String {
        try await Task.sleep(for: .milliseconds(160))
        let (bitmap, lines) = try HostedMacInteraction.recognize(view)
        let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    #endif

    private func makeCourse(id: String, name: String, weeks: [Int], kind: String? = nil) -> Course {
        Course(id: id, name: name, teacher: "Teacher", room: "Room", weekText: "", weekNumbers: weeks, examWeekNumbers: [],
               weekday: 1, startSlot: 4, endSlot: 5, sectionText: "", timeRange: "11:30–13:45", eventKind: kind)
    }
}

@MainActor
private struct SharingModelFixture {
    let suite = "ScheduleSharingTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let directory: URL

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("en", forKey: AppLocalization.defaultsKey)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    }

    func makeModel() -> AppModel {
        AppModel(credentialStore: EmptySharingCredentials(),
                 scheduleStore: FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json")),
                 courseDeletionStore: FileCourseDeletionStore(fileURL: directory.appendingPathComponent("course-deletions.json")),
                 classroomStore: FileClassroomStore(fileURL: directory.appendingPathComponent("classrooms.json")),
                 holidayStore: FileHolidayStore(directoryURL: directory.appendingPathComponent("holidays")),
                 holidayClient: OfflineSharingHolidays(), dailyCourseNotificationScheduler: NoopNotificationScheduler(),
                 defaults: defaults, themeWidgetDefaults: nil, reloadWidgetTheme: {})
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

private struct EmptySharingCredentials: CredentialStoring {
    func load() throws -> Credentials? { nil }
    func save(_: Credentials) throws {}
    func clear() throws {}
}

private struct OfflineSharingHolidays: HolidayFetching {
    func fetch(year: Int) async throws -> HolidaysSnapshot { throw URLError(.notConnectedToInternet) }
}
