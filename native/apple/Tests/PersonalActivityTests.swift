import XCTest
#if os(macOS)
@testable import WhereToStudyMac
#elseif os(iOS)
@testable import WhereToStudyiOS
#endif

final class PersonalActivityTests: XCTestCase {
    func testValidationUsesDateBoundsBeijingClockAndUnicodeScalars() throws {
        let family = "👨‍👩‍👧‍👦"
        XCTAssertEqual(family.unicodeScalars.count, 7)
        let emojiTitle = String(repeating: family, count: 11) + "abc"
        let input = activity(date: "2000-02-29", title: "  \(emojiTitle) ", start: "00:00", end: "00:01")
        let valid = try input.validated()
        XCTAssertEqual(valid.title, emojiTitle)
        XCTAssertEqual(valid.location, "private location")
        XCTAssertEqual(valid.notes, "private notes")
        XCTAssertEqual(valid.minuteInterval, 0..<1)
        XCTAssertEqual(try activity(date: "2099-12-31", start: "23:58", end: "23:59").validated().minuteInterval, 1438..<1439)
        XCTAssertTrue(try activity().validated().isAllDay)

        let invalid: [(PersonalActivity, PersonalActivity.ValidationError)] = [
            (activity(title: " \n "), .missingTitle),
            (activity(title: emojiTitle + "d"), .tooLong),
            (activity(location: String(repeating: "火", count: 121)), .tooLong),
            (activity(notes: String(repeating: "火", count: 501)), .tooLong),
            (activity(date: "1999-12-31"), .invalidDate),
            (activity(date: "2100-01-01"), .invalidDate),
            (activity(date: "2026-02-29"), .invalidDate),
            (activity(date: "2026-9-7"), .invalidDate),
            (activity(start: "9:00", end: "10:00"), .invalidTime),
            (activity(start: "23:00", end: "24:00"), .invalidTime),
            (activity(start: "09:00"), .invalidTime),
            (activity(start: "09:00", end: "09:00"), .invalidOrder),
            (activity(start: "23:00", end: "01:00"), .invalidOrder)
        ]
        for (value, expected) in invalid {
            XCTAssertThrowsError(try value.validated()) { XCTAssertEqual($0 as? PersonalActivity.ValidationError, expected) }
        }
    }

    @MainActor
    func testLocalCRUDReloadSampleIsolationAndDataClear() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersonalActivityStore(fileURL: directory.appendingPathComponent("personal/activities.json"))
        let model = makeModel(store: store, directory: directory)
        XCTAssertTrue(model.allowsPersonalActivities)
        XCTAssertTrue(model.account.isEmpty)
        XCTAssertNil(model.schedule)
        let original = activity(start: "09:00", end: "10:00")
        let revision = model.calendarDataOwnerRevision
        try model.savePersonalActivity(original, editing: false)
        XCTAssertGreaterThan(model.calendarDataOwnerRevision, revision)
        XCTAssertEqual(try store.load().first?.id, original.id)
        XCTAssertEqual(try store.fileURL.deletingLastPathComponent()
            .resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let reopened = makeModel(store: store, directory: directory)
        let edit = activity(id: original.id, date: "2026-09-08", title: "Moved activity")
        try reopened.savePersonalActivity(edit, editing: true)
        XCTAssertNil(reopened.personalActivitiesByDate[original.date])
        XCTAssertEqual(reopened.personalActivitiesByDate[edit.date]?.first?.title, edit.title)
        let another = activity(title: "Another window")
        try model.savePersonalActivity(another, editing: false)
        reopened.reloadPersonalActivities()
        XCTAssertEqual(reopened.personalActivitiesByDate[another.date]?.first?.id, another.id)
        XCTAssertEqual(reopened.personalActivitiesByDate[edit.date]?.first?.id, edit.id)
        try model.deletePersonalActivity(id: another.id)
        XCTAssertThrowsError(try reopened.savePersonalActivity(edit, editing: false))
        reopened.enterReviewDemo()
        XCTAssertFalse(reopened.allowsPersonalActivities)
        XCTAssertTrue(reopened.personalActivitiesByDate.isEmpty)
        XCTAssertThrowsError(try reopened.savePersonalActivity(edit, editing: true))
        reopened.exitReviewDemo()
        XCTAssertEqual(reopened.personalActivitiesByDate[edit.date]?.first?.id, edit.id)
        try reopened.deletePersonalActivity(id: edit.id)
        XCTAssertTrue(try store.load().isEmpty)
        XCTAssertThrowsError(try reopened.savePersonalActivity(edit, editing: true))
        try reopened.savePersonalActivity(edit, editing: false)
        reopened.clearLocalData()
        XCTAssertTrue(reopened.personalActivitiesByDate.isEmpty)
        XCTAssertTrue(try store.load().isEmpty)
    }

    @MainActor
    func testCorruptActivityStorageStaysIntactUntilExplicitClear() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = PersonalActivityStore(fileURL: directory.appendingPathComponent("activities.json"))
        let corrupt = Data("unexpected format".utf8)
        try corrupt.write(to: store.fileURL)
        let model = makeModel(store: store, directory: directory)
        XCTAssertTrue(model.personalActivityLoadFailed)
        XCTAssertThrowsError(try model.savePersonalActivity(activity(), editing: false))
        XCTAssertEqual(try Data(contentsOf: store.fileURL), corrupt)
        model.clearLocalData()
        XCTAssertFalse(model.personalActivityLoadFailed)
        XCTAssertTrue(try store.load().isEmpty)
    }

    @MainActor
    func testMixedSharingOnlyPublishesActivityTitleDateAndTime() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersonalActivityStore(fileURL: directory.appendingPathComponent("personal/activities.json"))
        let model = makeModel(store: store, directory: directory)
        let entry = activity(start: "09:00", end: "10:00")
        try model.savePersonalActivity(entry, editing: false)
        let occurrence = try XCTUnwrap(model.calendarShareOccurrence(try entry.validated()))
        XCTAssertTrue(model.beginCalendarShareSelection(occurrence))
        XCTAssertFalse(model.calendarShareSelection.isCourseOnly)
        XCTAssertEqual(try model.calendarShareText(), "2026-09-07 · 09:00–10:00 · Practice")

        model.schedule = .init(termID: "fixture", termStartDate: "2026-09-07", fetchedAt: "fixture", courses: [course])
        let date = try XCTUnwrap(StrictContractDateParser.date(from: entry.date))
        XCTAssertTrue(model.beginCalendarShareSelection(course, on: date))
        XCTAssertTrue(model.toggleCalendarShareOccurrence(occurrence))
        let text = try model.calendarShareText()
        XCTAssertTrue(text.contains("Fixture course"))
        XCTAssertTrue(text.contains("2026-09-07 · 09:00–10:00 · Practice"))
        for privateValue in ["private location", "private notes", entry.id.uuidString, "private teacher", "private room"] {
            XCTAssertFalse(text.contains(privateValue), text)
        }
        try model.deletePersonalActivity(id: entry.id)
        XCTAssertFalse(model.calendarShareSelection.isActive)
        XCTAssertFalse(model.beginCalendarShareSelection(occurrence))
    }

    func testTimelineKeepsCoursesAndSeparatesOverlappingActivities() throws {
        let day = try XCTUnwrap(StrictContractDateParser.date(from: "2026-09-07"))
        let allDay = activity(title: "All day")
        let timed = activity(start: "08:15", end: "08:30")
        let late = activity(start: "23:40", end: "23:59")
        let timeline = CalendarTimelineDay(date: day, courses: [course], holidays: [], activities: [allDay, timed, late])
        XCTAssertEqual(timeline.courses, [course])
        XCTAssertEqual(timeline.coursePlacements.first?.track, 0)
        XCTAssertEqual(timeline.courseTrackCount, 2)
        XCTAssertEqual(timeline.activityPlacements.map(\.track), [1, 0])
        XCTAssertEqual(timeline.allDayEvents.map(\.personalActivity), [allDay])
        XCTAssertTrue(timeline.deadlineMoments.isEmpty)
        XCTAssertEqual(CalendarTimelineLogic.bounds(for: [course], activityIntervals: timeline.activityPlacements.map(\.interval)), 480...1440)
        XCTAssertEqual(CalendarTimelineDay(copying: timeline, allDayEvents: timeline.allDayEvents).activityPlacements, timeline.activityPlacements)
    }

    func testShortAdjacentActivitiesReserveVisibleTracksAtNormalAndBottomHours() {
        let adjacent = [
            activity(start: "09:00", end: "09:01"),
            activity(start: "09:01", end: "09:02")
        ]
        let bottom = [
            activity(start: "23:35", end: "23:45"),
            activity(start: "23:58", end: "23:59")
        ]
        for values in [adjacent, bottom] {
            XCTAssertEqual(CalendarTimelineLogic.placePersonalActivities(values, alongside: []).map(\.track), [0, 1])
        }
    }

    private func activity(
        id: UUID = UUID(), date: String = "2026-09-07", title: String = "Practice",
        start: String? = nil, end: String? = nil, location: String = " private location ", notes: String = "private notes "
    ) -> PersonalActivity {
        .init(id: id, title: title, date: date, startTime: start, endTime: end, location: location, notes: notes)
    }

    private var course: Course {
        .init(id: "fixture", name: "Fixture course", teacher: "private teacher", room: "private room",
              weekText: "1", weekNumbers: [1], examWeekNumbers: [], weekday: 1,
              startSlot: 0, endSlot: 0, sectionText: "", timeRange: "08:00-08:45")
    }

    private struct EmptyCredentials: CredentialStoring {
        func load() throws -> Credentials? { nil }
        func save(_: Credentials) throws { throw CocoaError(.fileWriteUnknown) }
        func clear() throws {}
    }

    private struct OfflineHolidays: HolidayFetching {
        func fetch(year: Int) async throws -> HolidaysSnapshot { throw URLError(.notConnectedToInternet) }
    }

    @MainActor
    private func makeModel(store: PersonalActivityStore, directory: URL) -> AppModel {
        let defaults = UserDefaults(suiteName: directory.lastPathComponent)!
        defaults.set(false, forKey: "automaticTermDetectionEnabled")
        defaults.set("en", forKey: AppLocalization.defaultsKey)
        return AppModel(credentialStore: EmptyCredentials(),
            scheduleStore: FileScheduleStore(fileURL: directory.appendingPathComponent("schedule.json")),
            courseDeletionStore: FileCourseDeletionStore(fileURL: directory.appendingPathComponent("deletions.json")),
            personalActivityStore: store,
            classroomStore: FileClassroomStore(fileURL: directory.appendingPathComponent("classrooms.json")),
            holidayStore: FileHolidayStore(directoryURL: directory.appendingPathComponent("holidays")),
            holidayClient: OfflineHolidays(),
            dailyCourseNotificationScheduler: NoopNotificationScheduler(),
            defaults: defaults)
    }
}
