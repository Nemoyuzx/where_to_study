import Foundation

enum TodayCourseWidgetData {
    static let appGroupIdentifier = "group.com.nemoyu.wheretostudy.native"
    static let languageDefaultsKey = "appLanguage"
    static let archiveFileName = "widget-schedule.json"
    static let preferencesFileName = "widget-preferences.json"
    static let emptyMessage = "今日无课"
    static let maximumCourseLimit = 6

    enum Language: String, Equatable, Sendable {
        case simplifiedChinese = "zh-Hans"
        case traditionalChinese = "zh-Hant"
        case english = "en"
        case japanese = "ja"
        case spanish = "es"
        case portuguese = "pt"
        case arabic = "ar"
        case russian = "ru"
        case turkish = "tr"
        case thai = "th"
        case malay = "ms"
        case vietnamese = "vi"
        case indonesian = "id"

        static func resolve(
            rawValue: String?,
            preferredLanguages: [String] = Locale.preferredLanguages
        ) -> Language {
            if let rawValue, let language = Language(rawValue: rawValue) { return language }
            let resolved = AppLanguage.system.resourceName(preferredLanguages: preferredLanguages)
            return Language(rawValue: resolved) ?? .english
        }

        var appLanguage: AppLanguage { AppLanguage(rawValue: rawValue) ?? .english }
        var isRightToLeft: Bool { self == .arabic }
        func text(chinese: String, english: String) -> String {
            AppLocalization.string(chinese, language: appLanguage, englishFallback: english)
        }
        func format(chinese: String, english: String, _ arguments: CVarArg...) -> String {
            AppLocalization.format(chinese, language: appLanguage, englishFallback: english, arguments: arguments)
        }
    }

    @discardableResult
    static func saveLanguage(rawValue: String) -> Bool {
        #if APP_STORE_BUILD
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) != nil else { return false }
        #endif
        guard let defaults = UserDefaults(suiteName: appGroupIdentifier) else { return false }
        defaults.set(rawValue, forKey: languageDefaultsKey)
        return defaults.string(forKey: languageDefaultsKey) == rawValue
    }

    static func loadLanguage(
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> Language {
        Language.resolve(
            rawValue: UserDefaults(suiteName: appGroupIdentifier)?.string(
                forKey: languageDefaultsKey
            ),
            preferredLanguages: preferredLanguages
        )
    }

    static func emptyMessage(language: Language) -> String {
        language.text(chinese: emptyMessage, english: "No classes today")
    }

    struct Preferences: Codable, Equatable, Sendable {
        let showsLocation: Bool
        let showsTeacher: Bool
        let courseLimit: Int

        static let `default` = Preferences(
            showsLocation: true,
            showsTeacher: true,
            courseLimit: 4
        )

        init(showsLocation: Bool, showsTeacher: Bool = true, courseLimit: Int) {
            self.showsLocation = showsLocation
            self.showsTeacher = showsTeacher
            self.courseLimit = courseLimit
        }

        var normalized: Preferences {
            Preferences(
                showsLocation: showsLocation,
                showsTeacher: showsTeacher,
                courseLimit: min(max(courseLimit, 1), maximumCourseLimit)
            )
        }

        private enum CodingKeys: String, CodingKey {
            case showsLocation
            case showsTeacher
            case courseLimit
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            showsLocation = try container.decodeIfPresent(Bool.self, forKey: .showsLocation) ?? true
            showsTeacher = try container.decodeIfPresent(Bool.self, forKey: .showsTeacher) ?? true
            courseLimit = try container.decodeIfPresent(Int.self, forKey: .courseLimit)
                ?? Self.default.courseLimit
        }
    }

    struct Archive: Codable, Equatable, Sendable {
        let termStartDate: String
        let fetchedAt: String
        let courses: [Course]
        var examSchedule: ExamSchedule? = nil
    }

    struct Course: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let teacher: String?
        let room: String
        let timeRange: String
        let sectionText: String?
        let weekday: Int
        let weekNumbers: [Int]
        let startSlot: Int
        let endSlot: Int?
        var eventKind: String? = nil
        var eventDate: String? = nil
        var startTime: String? = nil
        var endTime: String? = nil
        var isExam: Bool { eventKind == "exam" }
        var isLesson: Bool { eventKind == nil || eventKind == "course" || eventKind == "shared-course" }

        init(
            id: String,
            name: String,
            teacher: String? = nil,
            room: String,
            timeRange: String,
            sectionText: String? = nil,
            weekday: Int,
            weekNumbers: [Int],
            startSlot: Int,
            endSlot: Int? = nil,
            eventKind: String? = nil,
            eventDate: String? = nil,
            startTime: String? = nil,
            endTime: String? = nil
        ) {
            self.id = id
            self.name = name
            self.teacher = teacher
            self.room = room
            self.timeRange = timeRange
            self.sectionText = sectionText
            self.weekday = weekday
            self.weekNumbers = weekNumbers
            self.startSlot = startSlot
            self.endSlot = endSlot
            self.eventKind = eventKind
            self.eventDate = eventDate
            self.startTime = startTime
            self.endTime = endTime
        }

        init(_ course: ScheduleCourse) {
            self.init(id: course.id, name: course.name, teacher: course.teacher, room: course.room,
                      timeRange: course.timeRange, sectionText: course.sectionText, weekday: course.weekday,
                      weekNumbers: course.weekNumbers, startSlot: course.startSlot, endSlot: course.endSlot,
                      eventKind: course.eventKind, eventDate: course.eventDate,
                      startTime: course.startTime, endTime: course.endTime)
        }

        fileprivate var scheduleCourse: ScheduleCourse {
            ScheduleCourse(id: id, name: name, teacher: teacher ?? "", room: room,
                           weekText: "", weekNumbers: weekNumbers, examWeekNumbers: [], weekday: weekday,
                           startSlot: startSlot, endSlot: endSlot ?? inferredEndSlot ?? startSlot,
                           sectionText: sectionText ?? "", timeRange: timeRange,
                           eventKind: eventKind, eventDate: eventDate, startTime: startTime, endTime: endTime)
        }

        private var inferredEndSlot: Int? {
            // Older archives omitted endSlot. Infer it only when both saved clocks match the bell schedule.
            let slots = SlotMetadata.defaults
            guard isLesson, slots.indices.contains(startSlot), let range = TodayCourseWidgetData.storedInterval(timeRange),
                  AcademicTime.minute(slots[startSlot].start) == range.lowerBound
            else { return nil }
            return slots[startSlot...].first { AcademicTime.minute($0.end) == range.upperBound }?.index
        }
    }

    enum CoursePhase: Equatable, Sendable {
        case upcoming
        case inProgress
        case intermission
        case finished

        var badgeText: String {
            badgeText(language: .simplifiedChinese)
        }

        func badgeText(language: Language) -> String {
            switch self {
            case .upcoming: language.text(chinese: "下一节", english: "Next")
            case .inProgress: language.text(chinese: "进行中", english: "Now")
            case .intermission: language.text(chinese: "课间", english: "Break")
            case .finished: language.text(chinese: "已结束", english: "Finished")
            }
        }
    }

    private struct CourseStatus {
        let phase: CoursePhase
        let minute: Int?
    }

    static func save(schedule: ScheduleSnapshot) throws {
        let archive = Archive(
            termStartDate: schedule.termStartDate,
            fetchedAt: schedule.fetchedAt,
            courses: schedule.courses.map(Course.init),
            examSchedule: schedule.examSchedule
        )
        let data = try JSONEncoder().encode(archive)
        let targets = writableFileURLs(named: archiveFileName)
        guard !targets.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        var saved = false
        var lastError: Error?
        for fileURL in targets {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: fileURL, options: .atomic)
                saved = true
            } catch {
                lastError = error
            }
        }
        if !saved, let lastError { throw lastError }
    }

    static func load() -> Archive? {
        for fileURL in readableFileURLs(named: archiveFileName) {
            guard
                let data = try? Data(contentsOf: fileURL),
                !data.isEmpty,
                let archive = try? JSONDecoder().decode(Archive.self, from: data)
            else { continue }
            return archive
        }
        return nil
    }

    static func clear() {
        _ = clearTracked()
    }

    static func clearTracked() -> Bool {
        let targets = writableFileURLs(named: archiveFileName)
        guard !targets.isEmpty else { return false }
        var success = true
        for fileURL in targets {
            do { try FileManager.default.removeItem(at: fileURL) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
            catch { success = false }
        }
        return success
    }

    static func save(preferences: Preferences) throws {
        let data = try JSONEncoder().encode(preferences.normalized)
        let targets = writableFileURLs(named: preferencesFileName)
        guard !targets.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        var saved = false
        var lastError: Error?
        for fileURL in targets {
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: fileURL, options: .atomic)
                saved = true
            } catch {
                lastError = error
            }
        }
        if !saved, let lastError { throw lastError }
    }

    static func loadPreferences() -> Preferences {
        for fileURL in readableFileURLs(named: preferencesFileName) {
            guard
                let data = try? Data(contentsOf: fileURL),
                !data.isEmpty,
                let preferences = try? JSONDecoder().decode(Preferences.self, from: data)
            else { continue }
            return preferences.normalized
        }
        return .default
    }

    static func courses(on date: Date, archive: Archive?, calendar: Calendar = .shanghai) -> [Course] {
        guard
            let archive,
            let termStart = StrictContractDateParser.date(from: archive.termStartDate, calendar: calendar)
        else { return [] }
        let week = ScheduleLogic.weekNumber(on: date, termStart: termStart, calendar: calendar)
        let weekday = ((calendar.component(.weekday, from: date) + 5) % 7) + 1
        let matching = archive.courses
            .filter { $0.weekday == weekday && $0.weekNumbers.contains(week) }
            .sorted { lhs, rhs in
                lhs.startSlot == rhs.startSlot ? lhs.name < rhs.name : lhs.startSlot < rhs.startSlot
            }
        let resolved = AcademicTime.effectiveCourses(on: date, courses: matching.map(\.scheduleCourse),
                                                    exams: archive.examSchedule, calendar: calendar)
        let saved = Dictionary(matching.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return resolved.map { $0.isExam ? Course($0) : (saved[$0.id] ?? Course($0)) }
    }

    static func weekNumber(
        on date: Date,
        archive: Archive?,
        calendar: Calendar = .shanghai
    ) -> Int? {
        guard
            let archive,
            let termStart = StrictContractDateParser.date(from: archive.termStartDate, calendar: calendar)
        else { return nil }
        let week = ScheduleLogic.weekNumber(on: date, termStart: termStart, calendar: calendar)
        guard let lastTeachingWeek = archive.courses.flatMap(\.weekNumbers).max(),
              lastTeachingWeek > 0
        else { return nil }
        return (1 ... lastTeachingWeek).contains(week) ? week : nil
    }

    static func tomorrowCourses(
        after date: Date,
        archive: Archive?,
        calendar: Calendar = .shanghai
    ) -> [Course] {
        courses(on: nextMidnight(after: date, calendar: calendar), archive: archive, calendar: calendar)
    }

    // The shared card additionally checks actual rendered height with ViewThatFits.
    // Course limits cover both days, and today's rows always get first choice.
    static func maximumTomorrowCourseCount(
        todayCount: Int,
        tomorrowCount: Int,
        preferences: Preferences,
        familyCourseLimit: Int
    ) -> Int {
        let limit = min(preferences.normalized.courseLimit, max(0, familyCourseLimit))
        return min(max(0, tomorrowCount), max(0, limit - todayCount))
    }

    static func previewTodayCourses() -> [Course] {
        Array(previewCourses().prefix(2))
    }

    static func previewTomorrowCourses() -> [Course] {
        Array(previewCourses().dropFirst(2).prefix(3))
    }

    static func previewDate(on date: Date = .now, calendar: Calendar = .shanghai) -> Date {
        // Use the example lesson's first break, regardless of when the gallery is opened.
        calendar.date(bySettingHour: 8, minute: 46, second: 0, of: date) ?? date
    }

    static func dayContext(
        on date: Date,
        weekNumber: Int?,
        language: Language = .simplifiedChinese,
        calendar: Calendar = .shanghai,
        compact: Bool = false
    ) -> String {
        if !language.appLanguage.usesChineseDateFormatting {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = language.appLanguage.locale
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = language.appLanguage.dateFormat(chinese: "M月d日 EEE", english: "MMM d · EEE")
            var values = [formatter.string(from: date)]
            values.append(compact
                ? language.format(chinese: "公历%d周", english: "Cal W%d", ScheduleLogic.civilWeekNumber(on: date, calendar: calendar))
                : language.format(chinese: "公历第%d周", english: "Calendar Week %d", ScheduleLogic.civilWeekNumber(on: date, calendar: calendar)))
            if let weekNumber, weekNumber > 0 {
                values.append(compact ? language.format(chinese: "教学%d周", english: "Teach W%d", weekNumber)
                              : language.format(chinese: "第%d教学周", english: "Teaching Week %d", weekNumber))
            } else {
                values.append(compact ? language.text(chinese: "非教学周", english: "Outside term")
                              : language.text(chinese: "非教学周", english: "Outside teaching weeks"))
            }
            return values.joined(separator: " · ")
        }
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let weekdayIndex = ((calendar.component(.weekday, from: date) + 5) % 7)
        let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        var values = [
            "\(month)月\(day)日",
            language.text(chinese: weekdays[weekdayIndex], english: weekdays[weekdayIndex]),
            compact
                ? language.format(chinese: "公历%d周", english: "Cal W%d", ScheduleLogic.civilWeekNumber(on: date, calendar: calendar))
                : language.format(chinese: "公历第%d周", english: "Calendar Week %d", ScheduleLogic.civilWeekNumber(on: date, calendar: calendar))
        ]
        if let weekNumber, weekNumber > 0 {
            values.append(compact ? language.format(chinese: "教学%d周", english: "Teach W%d", weekNumber)
                          : language.format(chinese: "第%d教学周", english: "Teaching Week %d", weekNumber))
        } else {
            values.append(language.text(chinese: "非教学周", english: "Outside teaching weeks"))
        }
        return values.joined(separator: " · ")
    }

    static func coursePhase(
        _ course: Course,
        at date: Date,
        calendar: Calendar = .shanghai
    ) -> CoursePhase? {
        courseStatus(course, at: minuteOfDay(date, calendar: calendar))?.phase
    }

    static func highlightedCourseID(
        in courses: [Course],
        at date: Date,
        calendar: Calendar = .shanghai
    ) -> String? {
        highlightedCourse(in: courses, at: minuteOfDay(date, calendar: calendar))?.course.id
    }

    static func visibleTodayCourses(_ courses: [Course], limit: Int, highlightedID: String?) -> [Course] {
        let visible = Array(courses.prefix(max(0, limit)))
        guard !visible.isEmpty, let highlightedID,
              !visible.contains(where: { $0.id == highlightedID }),
              let highlighted = courses.first(where: { $0.id == highlightedID }) else { return visible }
        return Array(visible.dropLast()) + [highlighted]
    }

    static func statusSummary(
        for courses: [Course],
        at date: Date,
        language: Language = .simplifiedChinese,
        calendar: Calendar = .shanghai
    ) -> String {
        guard !courses.isEmpty else { return emptyMessage(language: language) }
        if let highlighted = highlightedCourse(in: courses, at: minuteOfDay(date, calendar: calendar)),
           let minute = highlighted.status.minute {
            switch highlighted.status.phase {
            case .inProgress:
                return language.format(chinese: "进行中 · %@ 下课", english: "Now · ends %@", clock(minute))
            case .intermission:
                return language.format(chinese: "课间 · %@ 继续", english: "Break · resumes %@", clock(minute))
            case .upcoming:
                return language.format(chinese: "下一节 · %@", english: "Next · %@", clock(minute))
            case .finished:
                break
            }
        }
        let untimed = courses.filter { teachingIntervals(for: $0).isEmpty }
        if untimed.count == courses.count, untimed.allSatisfy(\.isExam) {
            return language.text(chinese: "考试 · 无时间", english: "Exam · No time")
        }
        if !untimed.isEmpty {
            return language.text(chinese: "无时间", english: "No time")
        }
        return language.text(chinese: "今日课程已结束", english: "Today's classes are finished")
    }

    static func periodEndTimes(for course: Course) -> [String] {
        standardPeriods(for: course.scheduleCourse).map(\.slot.end)
    }

    static func timeRangeText(for course: Course, language: Language) -> String {
        if course.isExam, teachingIntervals(for: course).isEmpty {
            return language.text(chinese: "无时间", english: "No time")
        }
        if storedInterval(course.timeRange) != nil { return course.timeRange }
        let intervals = teachingIntervals(for: course)
        if let first = intervals.first, let last = intervals.last {
            return "\(clock(first.lowerBound))–\(clock(last.upperBound))"
        }
        return language.text(chinese: "无时间", english: "No time")
    }

    static func timelineDates(
        after date: Date,
        archive: Archive?,
        calendar: Calendar = .shanghai
    ) -> [Date] {
        let midnight = nextMidnight(after: date, calendar: calendar)
        var dates = [date, midnight]
        for course in courses(on: date, archive: archive, calendar: calendar) {
            for minute in teachingIntervals(for: course).flatMap({ [$0.lowerBound, $0.upperBound] }) {
                var components = calendar.dateComponents([.year, .month, .day], from: date)
                components.hour = minute / 60
                components.minute = minute % 60
                components.second = 0
                if let boundary = calendar.date(from: components), boundary > date, boundary < midnight {
                    dates.append(boundary)
                }
            }
        }
        return Array(Set(dates)).sorted()
    }

    static func previewCourses() -> [Course] {
        [
            Course(
                id: "widget-preview-calculus",
                name: "高等数学",
                teacher: "示例教师",
                room: "教2-101",
                timeRange: "08:00-09:35",
                sectionText: "1-2节",
                weekday: 1,
                weekNumbers: [8],
                startSlot: 0,
                endSlot: 1
            ),
            Course(
                id: "widget-preview-data-mining",
                name: "数据挖掘",
                teacher: "示例教师",
                room: "教3-335",
                timeRange: "09:50-12:15",
                sectionText: "3-5节",
                weekday: 1,
                weekNumbers: [8],
                startSlot: 2,
                endSlot: 4
            ),
            Course(
                id: "widget-preview-network",
                name: "计算机网络",
                teacher: "示例教师",
                room: "教4-201",
                timeRange: "13:00-14:35",
                sectionText: "6-7节",
                weekday: 1,
                weekNumbers: [8],
                startSlot: 5,
                endSlot: 6
            ),
            Course(
                id: "widget-preview-neural-network",
                name: "神经网络与深度学习",
                teacher: "示例教师",
                room: "教3-539",
                timeRange: "14:45-16:25",
                sectionText: "8-9节",
                weekday: 1,
                weekNumbers: [8],
                startSlot: 7,
                endSlot: 8
            ),
            Course(
                id: "widget-preview-sports",
                name: "体育",
                teacher: "示例教师",
                room: "体育馆",
                timeRange: "16:35-18:10",
                sectionText: "10-11节",
                weekday: 1,
                weekNumbers: [8],
                startSlot: 9,
                endSlot: 10
            ),
            Course(
                id: "widget-preview-english",
                name: "学术英语",
                teacher: "示例教师",
                room: "主楼-201",
                timeRange: "18:30-20:05",
                sectionText: "12-13节",
                weekday: 1,
                weekNumbers: [8],
                startSlot: 11,
                endSlot: 12
            )
        ]
    }

    static func nextMidnight(after date: Date, calendar: Calendar = .shanghai) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))
            ?? date.addingTimeInterval(24 * 60 * 60)
    }

    private static func highlightedCourse(in courses: [Course], at minute: Int) -> (course: Course, status: CourseStatus)? {
        var intermission: (Course, CourseStatus)?
        var upcoming: (Course, CourseStatus)?
        for course in courses {
            guard let status = courseStatus(course, at: minute) else { continue }
            switch status.phase {
            case .inProgress: return (course, status)
            case .intermission: if intermission == nil { intermission = (course, status) }
            case .upcoming: if upcoming == nil { upcoming = (course, status) }
            case .finished: break
            }
        }
        return intermission ?? upcoming
    }

    private static func courseStatus(_ course: Course, at minute: Int) -> CourseStatus? {
        let intervals = teachingIntervals(for: course)
        guard let first = intervals.first else { return nil }
        if minute < first.lowerBound {
            return CourseStatus(phase: .upcoming, minute: first.lowerBound)
        }
        for interval in intervals {
            if minute < interval.lowerBound {
                return CourseStatus(phase: .intermission, minute: interval.lowerBound)
            }
            if interval.contains(minute) {
                return CourseStatus(phase: .inProgress, minute: interval.upperBound)
            }
        }
        return CourseStatus(phase: .finished, minute: nil)
    }

    private static func teachingIntervals(for course: Course) -> [Range<Int>] {
        let scheduled = course.scheduleCourse
        if course.isExam { return scheduled.minuteInterval.map { [$0] } ?? [] }
        guard course.isLesson else { return [] }
        let periods = standardPeriods(for: scheduled).compactMap { period -> Range<Int>? in
            guard let start = AcademicTime.minute(period.slot.start), start < period.minute else { return nil }
            return start ..< period.minute
        }
        if !periods.isEmpty { return periods }
        if let stored = storedInterval(course.timeRange) { return [stored] }
        guard course.endSlot != nil, let interval = scheduled.minuteInterval else { return [] }
        return [interval]
    }

    private static func standardPeriods(for course: ScheduleCourse) -> [CoursePeriodEnd] {
        guard course.startSlot < course.endSlot else { return [] }
        // If a saved clock range is nonstandard, it does not establish any intermediate bell times.
        if let stored = storedInterval(course.timeRange), stored != course.minuteInterval { return [] }
        return course.periodEnds
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    private static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private static func storedInterval(_ value: String) -> Range<Int>? {
        guard let parts = timeParts(value), let start = minutes(parts.start), let end = minutes(parts.end),
              start < end else { return nil }
        return start ..< end
    }

    private static func timeParts(_ value: String) -> (start: String, end: String)? {
        let normalized = value
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
        let parts = normalized.split(separator: "-", maxSplits: 1)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }

    private static func minutes(_ value: String) -> Int? {
        let parts = value.split(separator: ":", maxSplits: 1).compactMap { Int($0) }
        guard parts.count == 2, (0 ... 23).contains(parts[0]), (0 ... 59).contains(parts[1]) else {
            return nil
        }
        return parts[0] * 60 + parts[1]
    }

    private static func readableFileURLs(named fileName: String) -> [URL] {
        writableFileURLs(named: fileName).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func writableFileURLs(named fileName: String) -> [URL] {
        var fileURLs = [URL]()
        if let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            fileURLs.append(groupURL.appendingPathComponent(fileName, isDirectory: false))
        }

        #if !APP_STORE_BUILD
        // Ad-hoc local packages have no registered App Group container. Keep a
        // compatibility copy inside Application Support for preview builds.
        if let supportDirectory = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            fileURLs.append(supportDirectory
                .appendingPathComponent("WhereToStudyNative", isDirectory: true)
                .appendingPathComponent(fileName, isDirectory: false))
        }
        #endif
        return fileURLs
    }
}
