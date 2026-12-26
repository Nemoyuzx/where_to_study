import XCTest

#if os(macOS)
@testable import WhereToStudyMac
#elseif os(iOS)
@testable import WhereToStudyiOS
#endif

final class TodayCourseWidgetDataTests: XCTestCase {
    func testWidgetEmptyStateAlwaysUsesNoCoursesCopy() {
        XCTAssertEqual(TodayCourseWidgetData.emptyMessage, "今日无课")
        XCTAssertEqual(
            TodayCourseWidgetData.emptyMessage(language: .english),
            "No classes today"
        )
    }

    func testWidgetLanguageUsesChineseOnlyForChineseSystemLanguages() {
        XCTAssertEqual(
            TodayCourseWidgetData.Language.resolve(
                rawValue: "system",
                preferredLanguages: ["zh-Hans-CN"]
            ),
            .simplifiedChinese
        )
        XCTAssertEqual(
            TodayCourseWidgetData.Language.resolve(
                rawValue: "system",
                preferredLanguages: ["ja-JP"]
            ),
            .japanese
        )
        XCTAssertEqual(
            TodayCourseWidgetData.Language.resolve(
                rawValue: "en",
                preferredLanguages: ["zh-Hans"]
            ),
            .english
        )
        XCTAssertEqual(AppLocalization.defaultsKey, TodayCourseWidgetData.languageDefaultsKey)
    }

    func testWidgetArchiveSelectsAndOrdersCoursesForRequestedDate() throws {
        let archive = TodayCourseWidgetData.Archive(
            termStartDate: "2026-03-02",
            fetchedAt: "2026-03-01T12:00:00+08:00",
            courses: [
                course(id: "later", name: "神经网络", weekday: 1, weeks: [1], startSlot: 8),
                course(id: "other-day", name: "羽毛球", weekday: 2, weeks: [1], startSlot: 2),
                course(id: "earlier", name: "数据挖掘", weekday: 1, weeks: [1], startSlot: 2)
            ]
        )

        let date = try XCTUnwrap(StrictContractDateParser.date(from: "2026-03-02"))
        let courses = TodayCourseWidgetData.courses(on: date, archive: archive)

        XCTAssertEqual(courses.map(\.id), ["earlier", "later"])
    }

    func testWidgetArchiveReturnsNoCoursesOutsideCourseWeeks() throws {
        let archive = TodayCourseWidgetData.Archive(
            termStartDate: "2026-03-02",
            fetchedAt: "2026-03-01T12:00:00+08:00",
            courses: [course(id: "course", name: "数据挖掘", weekday: 1, weeks: [1], startSlot: 2)]
        )
        let secondWeek = try XCTUnwrap(StrictContractDateParser.date(from: "2026-03-09"))

        XCTAssertTrue(TodayCourseWidgetData.courses(on: secondWeek, archive: archive).isEmpty)
        XCTAssertNil(TodayCourseWidgetData.weekNumber(on: secondWeek, archive: archive))
    }

    func testWidgetPreferencesNormalizeCourseLimit() {
        XCTAssertEqual(
            TodayCourseWidgetData.Preferences(showsLocation: false, courseLimit: 0).normalized,
            .init(showsLocation: false, courseLimit: 1)
        )
        XCTAssertEqual(
            TodayCourseWidgetData.Preferences(showsLocation: true, courseLimit: 8).normalized,
            .init(showsLocation: true, courseLimit: 6)
        )
    }

    func testTomorrowCoursesUseFollowingDateAcrossMonthYearAndTeachingWeekBoundaries() throws {
        for (today, termStart, tomorrowWeekday, week) in [
            ("2026-03-31", "2026-03-30", 3, 1),
            ("2025-12-31", "2025-12-29", 4, 1),
            ("2026-03-08", "2026-03-02", 1, 2),
            ("2026-03-01", "2026-03-02", 1, 1)
        ] {
            let archive = TodayCourseWidgetData.Archive(termStartDate: termStart, fetchedAt: "", courses: [
                course(id: "tomorrow", name: "明日课程测试", weekday: tomorrowWeekday, weeks: [week], startSlot: 2),
                course(id: "wrong-week", name: "其他周", weekday: tomorrowWeekday, weeks: [week + 1], startSlot: 1)
            ])
            let date = try XCTUnwrap(StrictContractDateParser.date(from: today))
            XCTAssertEqual(TodayCourseWidgetData.tomorrowCourses(after: date, archive: archive).map(\.id), ["tomorrow"], today)
        }
        XCTAssertTrue(TodayCourseWidgetData.tomorrowCourses(after: .now, archive: nil).isEmpty)
    }

    func testTomorrowCapacityPreservesTodayAndSharedConfiguredCourseLimit() {
        let preferences = TodayCourseWidgetData.Preferences(showsLocation: true, courseLimit: 4)
        for familyLimit in [2, 3, 6] {
            let limit = min(familyLimit, 4)
            for todayCount in 0 ... 7 {
                XCTAssertEqual(TodayCourseWidgetData.maximumTomorrowCourseCount(
                    todayCount: todayCount, tomorrowCount: 6, preferences: preferences,
                    familyCourseLimit: familyLimit
                ), max(0, limit - todayCount))
            }
        }
        XCTAssertEqual(TodayCourseWidgetData.maximumTomorrowCourseCount(
            todayCount: 0, tomorrowCount: 0, preferences: preferences, familyCourseLimit: 6
        ), 0)
        XCTAssertEqual(TodayCourseWidgetData.maximumTomorrowCourseCount(
            todayCount: 1, tomorrowCount: 5,
            preferences: .init(showsLocation: false, courseLimit: 1), familyCourseLimit: 6
        ), 0)
        XCTAssertEqual(TodayCourseWidgetData.maximumTomorrowCourseCount(
            todayCount: 1, tomorrowCount: 1, preferences: preferences, familyCourseLimit: 6
        ), 1)
    }

    func testMidnightTimelineChangesTodayAndTomorrowTogether() throws {
        let archive = TodayCourseWidgetData.Archive(termStartDate: "2025-12-29", fetchedAt: "", courses: [
            course(id: "dec31", name: "年末课程", weekday: 3, weeks: [1], startSlot: 2),
            course(id: "jan1", name: "元旦课程", weekday: 4, weeks: [1], startSlot: 2),
            course(id: "jan2", name: "次日课程", weekday: 5, weeks: [1], startSlot: 2)
        ])
        let date = try XCTUnwrap(StrictContractDateParser.date(from: "2025-12-31")).addingTimeInterval(23 * 3600)
        let midnight = TodayCourseWidgetData.nextMidnight(after: date)
        XCTAssertEqual(TodayCourseWidgetData.timelineDates(after: date, archive: archive), [date, midnight])
        XCTAssertEqual(TodayCourseWidgetData.courses(on: date, archive: archive).map(\.id), ["dec31"])
        XCTAssertEqual(TodayCourseWidgetData.tomorrowCourses(after: date, archive: archive).map(\.id), ["jan1"])
        XCTAssertEqual(TodayCourseWidgetData.courses(on: midnight, archive: archive).map(\.id), ["jan1"])
        XCTAssertEqual(TodayCourseWidgetData.tomorrowCourses(after: midnight, archive: archive).map(\.id), ["jan2"])
    }

    func testPreviewHasBothDaysAndLeavesSpaceForTomorrow() {
        XCTAssertEqual(TodayCourseWidgetData.previewTodayCourses().count, 2)
        XCTAssertEqual(TodayCourseWidgetData.previewTomorrowCourses().count, 3)
        XCTAssertTrue(Set(TodayCourseWidgetData.previewTodayCourses().map(\.id))
            .isDisjoint(with: TodayCourseWidgetData.previewTomorrowCourses().map(\.id)))
    }

    func testLegacyWidgetPreferencesDefaultToShowingTeacher() throws {
        let data = try XCTUnwrap(#"{"showsLocation":false,"courseLimit":9}"#.data(using: .utf8))
        let preferences = try JSONDecoder().decode(TodayCourseWidgetData.Preferences.self, from: data)

        XCTAssertTrue(preferences.showsTeacher)
        XCTAssertEqual(preferences.normalized.courseLimit, 6)
    }

    func testWidgetStatusHighlightsCurrentThenUpcomingCourse() throws {
        let courses = TodayCourseWidgetData.previewCourses()
        let duringFirstCourse = try date(hour: 10, minute: 0)
        let betweenCourses = try date(hour: 12, minute: 30)

        XCTAssertEqual(
            TodayCourseWidgetData.highlightedCourseID(in: courses, at: duringFirstCourse),
            "widget-preview-data-mining"
        )
        XCTAssertEqual(
            TodayCourseWidgetData.statusSummary(for: courses, at: duringFirstCourse),
            "进行中 · 10:35 下课"
        )
        XCTAssertEqual(
            TodayCourseWidgetData.highlightedCourseID(in: courses, at: betweenCourses),
            "widget-preview-network"
        )
        XCTAssertEqual(
            TodayCourseWidgetData.statusSummary(for: courses, at: betweenCourses),
            "下一节 · 13:00"
        )
        XCTAssertEqual(
            TodayCourseWidgetData.statusSummary(
                for: courses,
                at: duringFirstCourse,
                language: .english
            ),
            "Now · ends 10:35"
        )
        XCTAssertEqual(
            TodayCourseWidgetData.CoursePhase.upcoming.badgeText(language: .english),
            "Next"
        )
    }

    func testWidgetEnglishDayContextLocalizesOnlyStaticDateLabels() throws {
        let monday = try XCTUnwrap(StrictContractDateParser.date(from: "2026-03-02"))
        XCTAssertEqual(
            TodayCourseWidgetData.dayContext(
                on: monday,
                weekNumber: 1,
                language: .english
            ),
            "Mar 2 · Mon · Calendar Week 10 · Teaching Week 1"
        )
        XCTAssertEqual(TodayCourseWidgetData.previewCourses().first?.name, "高等数学")
    }

    func testWidgetUpdatesAtEachBellAndKeepsTheFullCourseRange() throws {
        let lesson = TodayCourseWidgetData.previewTodayCourses()[0]
        for (hour, minute, phase, summary) in [
            (7, 59, TodayCourseWidgetData.CoursePhase.upcoming, "下一节 · 08:00"),
            (8, 44, .inProgress, "进行中 · 08:45 下课"),
            (8, 45, .intermission, "课间 · 08:50 继续"),
            (8, 49, .intermission, "课间 · 08:50 继续"),
            (8, 50, .inProgress, "进行中 · 09:35 下课"),
            (9, 34, .inProgress, "进行中 · 09:35 下课"),
            (9, 35, .finished, "今日课程已结束")
        ] {
            let now = try date(hour: hour, minute: minute)
            XCTAssertEqual(TodayCourseWidgetData.coursePhase(lesson, at: now), phase)
            XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: [lesson], at: now), summary)
            XCTAssertEqual(TodayCourseWidgetData.highlightedCourseID(in: [lesson], at: now),
                           phase == .finished ? nil : lesson.id)
        }
        XCTAssertEqual(TodayCourseWidgetData.periodEndTimes(for: lesson), ["08:45", "09:35"])
        XCTAssertEqual(TodayCourseWidgetData.timeRangeText(for: lesson, language: .english), "08:00-09:35")
        let archive = TodayCourseWidgetData.Archive(termStartDate: "2026-03-02", fetchedAt: "", courses: [
            widgetCourse("bell", "08:00-09:35", first: 0, last: 1)
        ])
        let before = try date(hour: 7, minute: 59)
        XCTAssertEqual(TodayCourseWidgetData.timelineDates(after: before, archive: archive), [
            before, try date(hour: 8, minute: 0), try date(hour: 8, minute: 45),
            try date(hour: 8, minute: 50), try date(hour: 9, minute: 35),
            TodayCourseWidgetData.nextMidnight(after: before)
        ])
    }

    func testOlderArchiveInfersPeriodsOnlyWhenBothClocksMatch() throws {
        let json = #"{"termStartDate":"2026-03-02","fetchedAt":"","courses":[{"id":"legacy","name":"Calculus","room":"","timeRange":"8:00–9:35","weekday":1,"weekNumbers":[1],"startSlot":0}]}"#
        let archive = try JSONDecoder().decode(TodayCourseWidgetData.Archive.self, from: Data(json.utf8))
        let legacy = try XCTUnwrap(archive.courses.first)
        let duringBreak = try date(hour: 8, minute: 46)
        let projected = try XCTUnwrap(TodayCourseWidgetData.courses(on: duringBreak, archive: archive).first)
        XCTAssertNil(projected.endSlot)
        for lesson in [legacy, projected] {
            XCTAssertEqual(TodayCourseWidgetData.periodEndTimes(for: lesson), ["08:45", "09:35"])
            XCTAssertEqual(TodayCourseWidgetData.coursePhase(lesson, at: duringBreak), .intermission)
            XCTAssertEqual(TodayCourseWidgetData.timeRangeText(for: lesson, language: .english), "8:00–9:35")
        }
    }

    func testNonstandardCoursePreservesReportedClockRangeWithoutGuessingBreaks() throws {
        let lesson = widgetCourse("custom", "10:10-11:45", first: 2, last: 3)
        let canonicalBreak = try date(hour: 10, minute: 38)
        XCTAssertEqual(TodayCourseWidgetData.coursePhase(lesson, at: canonicalBreak), .inProgress)
        XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: [lesson], at: canonicalBreak), "进行中 · 11:45 下课")
        XCTAssertEqual(TodayCourseWidgetData.periodEndTimes(for: lesson), [])
        let before = try date(hour: 10, minute: 0)
        let archive = TodayCourseWidgetData.Archive(termStartDate: "2026-03-02", fetchedAt: "", courses: [lesson])
        XCTAssertEqual(TodayCourseWidgetData.timelineDates(after: before, archive: archive), [
            before, try date(hour: 10, minute: 10), try date(hour: 11, minute: 45),
            TodayCourseWidgetData.nextMidnight(after: before)
        ])
    }

    func testActiveCourseWinsOverlapAndIsVisibleAtTheWidgetLimit() throws {
        let early = widgetCourse("early", "07:00-07:40", first: -1, last: nil)
        let regular = widgetCourse("regular", "08:00-09:35", first: 0, last: 1)
        let overlap = widgetCourse("overlap", "08:40-08:48", first: -1, last: nil)
        let courses = [early, regular, overlap]
        let atOverlap = try date(hour: 8, minute: 46)
        let inBreak = try date(hour: 8, minute: 49)
        let selected = TodayCourseWidgetData.highlightedCourseID(in: courses, at: atOverlap)
        XCTAssertEqual(selected, "overlap")
        XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: courses, at: atOverlap), "进行中 · 08:48 下课")
        XCTAssertEqual(TodayCourseWidgetData.visibleTodayCourses(courses, limit: 2, highlightedID: selected).map(\.id),
                       ["early", "overlap"])
        let breaking = TodayCourseWidgetData.highlightedCourseID(in: courses, at: inBreak)
        XCTAssertEqual(breaking, "regular")
        XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: courses, at: inBreak), "课间 · 08:50 继续")
        XCTAssertEqual(TodayCourseWidgetData.visibleTodayCourses(courses, limit: 1, highlightedID: breaking).map(\.id),
                       ["regular"])
        XCTAssertEqual(TodayCourseWidgetData.visibleTodayCourses(courses, limit: 3, highlightedID: breaking), courses)
    }

    func testLunchGapAndUnsupportedEventsUseBeijingClock() throws {
        let lesson = widgetCourse("lunch", "11:30-13:45", first: 4, last: 5)
        let localNoon = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-02T04:30:00Z"))
        XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: [lesson], at: localNoon, language: .english),
                       "Break · resumes 13:00")
        let single = widgetCourse("single", "11:30-12:15", first: 4, last: 4)
        XCTAssertEqual(TodayCourseWidgetData.coursePhase(single, at: localNoon), .finished)
        XCTAssertEqual(TodayCourseWidgetData.periodEndTimes(for: single), [])
        let exam = TodayCourseWidgetData.Course(id: "exam", name: "Exam", room: "", timeRange: "11:50-13:30",
                                               weekday: 1, weekNumbers: [1], startSlot: -1, eventKind: "exam",
                                               startTime: "11:50", endTime: "13:30")
        XCTAssertEqual(TodayCourseWidgetData.coursePhase(exam, at: localNoon), .inProgress)
        XCTAssertEqual(TodayCourseWidgetData.periodEndTimes(for: exam), [])
        let pending = TodayCourseWidgetData.Course(id: "pending", name: "Exam", room: "", timeRange: "待公布",
                                                  weekday: 1, weekNumbers: [1], startSlot: -1, eventKind: "exam")
        XCTAssertNil(TodayCourseWidgetData.coursePhase(pending, at: localNoon))
        XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: [pending], at: localNoon), "考试 · 无时间")
        let unknown = widgetCourse("unknown", "待公布", first: -1, last: nil)
        XCTAssertEqual(TodayCourseWidgetData.statusSummary(for: [single, unknown], at: localNoon), "无时间")
        XCTAssertEqual(TodayCourseWidgetData.timeRangeText(for: unknown, language: .english), "No time")
    }

    private func widgetCourse(_ id: String, _ time: String, first: Int, last: Int?) -> TodayCourseWidgetData.Course {
        .init(id: id, name: id, room: "", timeRange: time, weekday: 1,
              weekNumbers: [1], startSlot: first, endSlot: last)
    }

    private func course(
        id: String,
        name: String,
        weekday: Int,
        weeks: [Int],
        startSlot: Int
    ) -> TodayCourseWidgetData.Course {
        .init(
            id: id,
            name: name,
            room: "教二楼-335",
            timeRange: "09:50-10:35",
            weekday: weekday,
            weekNumbers: weeks,
            startSlot: startSlot
        )
    }

    private func date(hour: Int, minute: Int) throws -> Date {
        try XCTUnwrap(Calendar.shanghai.date(from: DateComponents(
            timeZone: Calendar.shanghai.timeZone,
            year: 2026,
            month: 3,
            day: 2,
            hour: hour,
            minute: minute
        )))
    }
}
