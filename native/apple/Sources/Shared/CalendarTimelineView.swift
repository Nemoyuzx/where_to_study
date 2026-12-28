import SwiftUI

enum CalendarAllDayEventKind: String, Equatable, Sendable {
    case exam
    case holiday
    case workday
    case assignment
    case schoolNotice
    case competition
    case conference
    case summerCamp
    case hackathon
    case customDeadline
    case personalActivity
}

struct CalendarAllDayEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let time: String?
    let kind: CalendarAllDayEventKind
    let destinationURL: URL?
    let deadlineItem: PublicDeadlineItem?
    let courseSelection: CourseCatalogSelection?
    let assignmentItem: AssignmentDeadlineItem?
    let pendingSubmission: Bool
    let personalActivity: PersonalActivity?

    var hasPendingSubmission: Bool {
        kind == .assignment && (pendingSubmission || assignmentItem.map {
            CourseListEvidence.submissionCounts(statuses: [$0.status]).pending > 0
        } == true)
    }

    init(
        id: String,
        title: String,
        time: String? = nil,
        kind: CalendarAllDayEventKind,
        destinationURL: URL? = nil,
        deadlineItem: PublicDeadlineItem? = nil,
        courseSelection: CourseCatalogSelection? = nil,
        assignmentItem: AssignmentDeadlineItem? = nil,
        pendingSubmission: Bool = false,
        personalActivity: PersonalActivity? = nil
    ) {
        self.id = id
        self.title = title
        self.time = time
        self.kind = kind
        self.destinationURL = destinationURL
        self.deadlineItem = deadlineItem
        self.courseSelection = courseSelection
        self.assignmentItem = assignmentItem
        self.pendingSubmission = pendingSubmission
        self.personalActivity = personalActivity
    }
}

enum CalendarDeadlinePresentation {
    private static let deadlinePriority: [CalendarAllDayEventKind] = [
        .assignment,
        .schoolNotice,
        .competition,
        .conference,
        .summerCamp,
        .hackathon,
        .customDeadline,
    ]

    static func isVisible(
        _ item: PublicDeadlineItem,
        competitionEnabled: Bool,
        schoolNoticeEnabled: Bool,
        conferenceEnabled: Bool = true,
        summerCampEnabled: Bool,
        hackathonEnabled: Bool,
        customEnabled: Bool = false
    ) -> Bool {
        if item.source == .schoolNotice { return schoolNoticeEnabled }
        if item.source == .custom { return customEnabled }
        switch item.kind {
        case .competition: return competitionEnabled
        case .conference, .journalSpecialIssue: return conferenceEnabled
        case .summerCamp: return summerCampEnabled
        case .hackathon: return hackathonEnabled
        case .preAdmission: return summerCampEnabled
        case .custom: return customEnabled
        }
    }

    static func preferredDeadlineKind(
        in events: [CalendarAllDayEvent]
    ) -> CalendarAllDayEventKind? {
        topTwoDeadlineKinds(in: events).first
    }

    static func topTwoDeadlineKinds(
        in events: [CalendarAllDayEvent]
    ) -> [CalendarAllDayEventKind] {
        topTwoDeadlineKinds(in: events.map(\.kind))
    }

    /// Compact calendars need only the border kinds, without allocating the
    /// full all-day event presentations that the agenda uses.
    static func topTwoDeadlineKinds(
        in kinds: [CalendarAllDayEventKind]
    ) -> [CalendarAllDayEventKind] {
        Array(
            deadlinePriority
                .filter { kinds.contains($0) }
                .prefix(2)
        )
    }

    static func showsSecondaryTodayIndicator(
        isToday: Bool,
        deadlineKind: CalendarAllDayEventKind?
    ) -> Bool {
        isToday && deadlineKind != nil
    }

    static func eventKind(for item: PublicDeadlineItem) -> CalendarAllDayEventKind {
        if item.source == .schoolNotice { return .schoolNotice }
        if item.source == .custom { return .customDeadline }
        switch item.kind {
        case .competition: return .competition
        case .conference, .journalSpecialIssue: return .conference
        case .summerCamp, .preAdmission: return .summerCamp
        case .hackathon: return .hackathon
        case .custom: return .customDeadline
        }
    }

    static func tint(for item: PublicDeadlineItem) -> Color {
        tint(for: eventKind(for: item))
    }

    static func tint(for kind: CalendarAllDayEventKind) -> Color {
        switch kind {
        case .exam: AppTheme.danger
        case .holiday: AppTheme.danger
        case .workday: AppTheme.primary
        case .assignment: AppTheme.assignment
        case .schoolNotice: AppTheme.schoolNotice
        case .competition: AppTheme.competitionDeadline
        case .conference: AppTheme.conferenceDeadline
        case .summerCamp: AppTheme.summerCampDeadline
        case .hackathon: AppTheme.hackathonDeadline
        case .customDeadline, .personalActivity: AppTheme.customDeadline
        }
    }

    static func categoryKey(for kind: CalendarAllDayEventKind) -> String {
        switch kind {
        case .exam: "考试"
        case .holiday: "法定节假日"
        case .workday: "调休工作日"
        case .assignment: "课程作业 DDL"
        case .schoolNotice: "校内竞赛通知"
        case .competition: "学科竞赛 DDL"
        case .conference: "学术会议/期刊专题 DDL"
        case .summerCamp: "夏令营/预推免 DDL"
        case .hackathon: "黑客松 DDL"
        case .customDeadline: "自定义日程"
        case .personalActivity: "个人活动"
        }
    }
}

struct CalendarTimelineDay: Identifiable {
    let date: Date
    let courses: [Course]
    let holidays: [HolidayItem]
    let allDayEvents: [CalendarAllDayEvent]
    let deadlineMoments: [CalendarDeadlineMoment]
    let coursePlacements: [CalendarCoursePlacement]
    let courseTrackCount: Int
    let activityPlacements: [CalendarActivityPlacement]

    init(
        date: Date,
        courses: [Course],
        holidays: [HolidayItem],
        allDayEvents: [CalendarAllDayEvent]? = nil,
        activities: [PersonalActivity] = []
    ) {
        self.date = date
        self.courses = courses
        self.holidays = holidays
        let placements = CalendarTimelineLogic.placeCourses(courses)
        coursePlacements = placements
        activityPlacements = CalendarTimelineLogic.placePersonalActivities(activities, alongside: placements)
        let usedTracks = placements.map(\.track) + activityPlacements.map(\.track)
        courseTrackCount = (usedTracks.max() ?? 0) + 1
        let personalEvents = activities.filter(\.isAllDay).map { activity in
            CalendarAllDayEvent(id: activity.id.uuidString, title: activity.title,
                                kind: .personalActivity, personalActivity: activity)
        }
        let existingEvents = allDayEvents ?? holidays.map { holiday in
            CalendarAllDayEvent(
                id: "holiday-\(holiday.id)",
                title: "\(holiday.type == "holiday" ? "休" : "班") \(holiday.name)",
                kind: holiday.type == "holiday" ? .holiday : .workday
            )
        }
        self.allDayEvents = personalEvents + existingEvents + courses.filter { $0.isExam && $0.minuteInterval == nil }.map {
            CalendarAllDayEvent(id: $0.id, title: $0.name, time: "考试 · 无时间", kind: .exam)
        }
        deadlineMoments = CalendarDeadlineMomentLogic.moments(on: date, events: self.allDayEvents)
    }

    var id: Date { date }

    init(copying day: CalendarTimelineDay, allDayEvents: [CalendarAllDayEvent], deadlineMoments: [CalendarDeadlineMoment]? = nil) {
        date = day.date; courses = day.courses; holidays = day.holidays
        coursePlacements = day.coursePlacements; courseTrackCount = day.courseTrackCount
        activityPlacements = day.activityPlacements
        self.allDayEvents = allDayEvents
        self.deadlineMoments = deadlineMoments ?? CalendarDeadlineMomentLogic.moments(on: day.date, events: allDayEvents)
    }
}

struct CalendarCoursePlacement: Identifiable, Equatable, Sendable {
    let course: Course
    let track: Int

    var id: String { "\(course.id)|\(track)" }
}

struct CalendarActivityPlacement: Identifiable, Equatable, Sendable {
    let activity: PersonalActivity
    let interval: Range<Int>
    let track: Int

    var id: UUID { activity.id }
}

enum CalendarTimelineLogic {
    struct AllDayHeaderLayout: Equatable {
        let visibleEventCount: Int
        let hiddenEventCount: Int
        let rowCount: Int
    }

    static let startMinute = 8 * 60
    static let endMinute = 22 * 60
    static let regularHourHeight: CGFloat = 64
    static let activityMinimumHeight: CGFloat = 16
    static let compactCourseMinimumHeight: CGFloat = 38

    static func allDayHeaderLayout(
        eventCount: Int,
        maximumRows: Int = 3
    ) -> AllDayHeaderLayout {
        let count = max(eventCount, 0)
        let rows = max(maximumRows, 0)
        guard count > rows, rows > 0 else {
            return AllDayHeaderLayout(
                visibleEventCount: min(count, rows),
                hiddenEventCount: 0,
                rowCount: min(count, rows)
            )
        }
        return AllDayHeaderLayout(
            visibleEventCount: rows - 1,
            hiddenEventCount: count - rows + 1,
            rowCount: rows
        )
    }

    static func minute(of value: String) -> Int? {
        let parts = value.split(separator: ":")
        guard
            parts.count == 2,
            let hour = Int(parts[0]),
            let minute = Int(parts[1]),
            (0 ... 23).contains(hour),
            (0 ... 59).contains(minute)
        else { return nil }
        return hour * 60 + minute
    }

    static func position(minute: Int) -> CGFloat {
        let raw = CGFloat(minute - startMinute) / CGFloat(endMinute - startMinute)
        return min(max(raw, 0), 1)
    }

    static func courseBreakMinutes(_ course: Course) -> [Int] {
        course.periodEnds.compactMap { period in
            period.breakMinutes == nil ? nil : period.minute
        }
    }

    static func axisBreakMinutes(_ days: [CalendarTimelineDay]) -> [Int] {
        Set(days.flatMap { $0.courses.flatMap(courseBreakMinutes) }).sorted()
    }

    static func mobileViewportHeight(
        compactWidth: Bool,
        compactHeight: Bool
    ) -> CGFloat {
        if compactHeight { return 300 }
        return compactWidth ? 420 : 700
    }

    static func minimumDayAreaWidth(
        dayCount: Int,
        minimumDayWidth: CGFloat
    ) -> CGFloat {
        guard dayCount > 1 else { return 160 }
        return CGFloat(dayCount) * minimumDayWidth
    }

    static let wholeHourMinutes = Array(stride(from: startMinute, through: endMinute, by: 60))

    static let courseBoundaryMinutes: [Int] = {
        Array(Set(SlotMetadata.defaults.flatMap { slot in
            [minute(of: slot.start), minute(of: slot.end)].compactMap { $0 }
        })).sorted()
    }()

    static let nonHourlyCourseBoundaryMinutes: [Int] =
        courseBoundaryMinutes.filter { $0 % 60 != 0 }

    static func placeCourses(_ courses: [Course]) -> [CalendarCoursePlacement] {
        var trackEnds = [Int]()
        return courses.filter { $0.minuteInterval != nil }.sorted {
            ($0.minuteInterval!.lowerBound, $0.minuteInterval!.upperBound, $0.name)
                < ($1.minuteInterval!.lowerBound, $1.minuteInterval!.upperBound, $1.name)
        }.map { course in
            let interval = course.minuteInterval!
            let track = trackEnds.firstIndex(where: { $0 <= interval.lowerBound }) ?? trackEnds.count
            if track == trackEnds.count {
                trackEnds.append(interval.upperBound)
            } else {
                trackEnds[track] = interval.upperBound
            }
            return CalendarCoursePlacement(course: course, track: track)
        }
    }

    static func placePersonalActivities(
        _ activities: [PersonalActivity], alongside courses: [CalendarCoursePlacement]
    ) -> [CalendarActivityPlacement] {
        var occupied: [[Range<Int>]] = []
        for placement in courses {
            guard let interval = placement.course.minuteInterval else { continue }
            while occupied.count <= placement.track { occupied.append([]) }
            let minimumCourseSpan = Int(ceil((compactCourseMinimumHeight + 4) * 60 / regularHourHeight))
            occupied[placement.track].append(interval.lowerBound..<max(interval.upperBound, interval.lowerBound + minimumCourseSpan))
        }
        let minimumActivitySpan = Int(ceil((activityMinimumHeight + 4) * 60 / regularHourHeight))
        return activities.compactMap { activity in
            guard let interval = activity.minuteInterval else { return nil }
            // Short blocks have a minimum tappable height. Reserve space for
            // the bottom-edge shift and for the normal position in a wider week.
            let earliestAxisEnd = max(endMinute, (interval.upperBound + 59) / 60 * 60)
            let start = min(interval.lowerBound, earliestAxisEnd - minimumActivitySpan)
            let end = max(interval.upperBound, interval.lowerBound + minimumActivitySpan)
            let displayInterval = start..<end
            let track = occupied.firstIndex { intervals in
                !intervals.contains { $0.overlaps(displayInterval) }
            } ?? occupied.count
            if track == occupied.count { occupied.append([]) }
            occupied[track].append(displayInterval)
            return CalendarActivityPlacement(activity: activity, interval: interval, track: track)
        }
    }

    static func courseMetadata(_ course: Course) -> String {
        [course.room, course.teacher.isEmpty ? "" : "教师：\(course.teacher)"]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    static func bounds(
        for courses: [Course], deadlineMinutes: [Int] = [], activityIntervals: [Range<Int>] = []
    ) -> ClosedRange<Int> {
        let intervals = courses.compactMap(\.minuteInterval) + activityIntervals
        let points = deadlineMinutes.filter { (0 ..< 1440).contains($0) }
        let start = min(startMinute, min(intervals.map(\.lowerBound).min() ?? startMinute,
                                       points.min() ?? startMinute) / 60 * 60)
        let end = max(endMinute, (max(intervals.map(\.upperBound).max() ?? endMinute,
                                     points.max().map { $0 + 1 } ?? endMinute) + 59) / 60 * 60)
        return start ... end
    }
}

struct CalendarTimelineAxisLayout {
    struct Label: Identifiable, Equatable {
        let minute: Int
        let y: CGFloat

        var id: Int { minute }
    }

    static let labelHeight: CGFloat = 14
    static let clockHeight: CGFloat = 18

    let hours: [Label]
    let breaks: [Label]
    let clock: Label?

    init(
        bounds: ClosedRange<Int>, breakMinutes: [Int], currentMinute: Int?,
        hourHeight: CGFloat, isCompact: Bool
    ) {
        let height = Self.position(bounds.upperBound, from: bounds.lowerBound, hourHeight: hourHeight)
        func position(_ minute: Int) -> CGFloat {
            Self.position(minute, from: bounds.lowerBound, hourHeight: hourHeight)
        }
        func clamped(_ y: CGFloat, halfHeight: CGFloat) -> CGFloat {
            min(max(y, halfHeight), height - halfHeight)
        }

        let labelHalfHeight = Self.labelHeight / 2
        let clockHalfHeight = Self.clockHeight / 2
        let clockClearance = labelHalfHeight + clockHalfHeight + 1
        let visibleClock = currentMinute.map {
            Label(minute: $0, y: clamped(position($0), halfHeight: clockHalfHeight))
        }
        let breakLabels = breakMinutes.compactMap { minute -> Label? in
            let y = position(minute)
            guard let visibleClock else { return Label(minute: minute, y: y) }
            // Keep the tick on the bell time and make room for the live clock.
            guard minute != visibleClock.minute else { return nil }
            let labelY = minute < visibleClock.minute
                ? min(y, visibleClock.y - clockClearance)
                : max(y, visibleClock.y + clockClearance)
            return Label(minute: minute, y: labelY)
        }
        hours = stride(from: bounds.lowerBound, through: bounds.upperBound, by: 60).compactMap { minute in
            let y = clamped(position(minute) - (isCompact ? 0 : 5), halfHeight: labelHalfHeight)
            if let visibleClock, abs(visibleClock.y - y) < clockClearance { return nil }
            if breakLabels.contains(where: { abs($0.y - y) < Self.labelHeight + 1 }) { return nil }
            return Label(minute: minute, y: y)
        }
        breaks = breakLabels
        clock = visibleClock
    }

    static func position(_ minute: Int, from start: Int, hourHeight: CGFloat) -> CGFloat {
        CGFloat(minute - start) * hourHeight / 60
    }
}

struct CalendarTimelineTimeAxis: View {
    @Environment(\.appTheme) private var theme
    let bounds: ClosedRange<Int>
    let breakMinutes: [Int]
    let currentMinute: Int?
    let width: CGFloat
    let hourHeight: CGFloat
    let isCompact: Bool

    var body: some View {
        let layout = CalendarTimelineAxisLayout(bounds: bounds, breakMinutes: breakMinutes,
            currentMinute: currentMinute, hourHeight: hourHeight, isCompact: isCompact)
        let ticks = breakTicks(layout.breaks)
        let labelWidth = width - (isCompact ? 8 : 4)
        let alignment: Alignment = isCompact ? .trailing : .center
        ZStack(alignment: .topLeading) {
            ticks
                .stroke(theme.primary, lineWidth: 1)
                .accessibilityHidden(true)
            ForEach(layout.hours) { label in
                Text(clockText(label.minute))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
                    .accessibilityIdentifier(String(format: "calendar.%@.hour.%02d", isCompact ? "mobile" : "regular", label.minute / 60))
                    .frame(width: labelWidth, height: CalendarTimelineAxisLayout.labelHeight, alignment: alignment)
                    .position(x: isCompact ? labelWidth / 2 : width / 2, y: label.y)
            }
            ForEach(layout.breaks) { label in
                Text(clockText(label.minute))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.primary)
                    .accessibilityIdentifier("calendar.timeline.break-time.\(label.minute)")
                    .frame(width: labelWidth, height: CalendarTimelineAxisLayout.labelHeight, alignment: alignment)
                    .position(x: isCompact ? labelWidth / 2 : width / 2, y: label.y)
            }
            if let label = layout.clock {
                Text(clockText(label.minute))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.onPrimary)
                    .padding(.horizontal, 5)
                    .frame(height: CalendarTimelineAxisLayout.clockHeight)
                    .background(AppTheme.danger, in: Capsule())
                    .accessibilityIdentifier("calendar.timeline.current-time")
                    .position(x: width / 2, y: label.y)
            }
        }
        .frame(width: width, height: yPosition(bounds.upperBound), alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func breakTicks(_ labels: [CalendarTimelineAxisLayout.Label]) -> Path {
        Path { path in
            for minute in breakMinutes {
                let y = yPosition(minute)
                path.move(to: CGPoint(x: width, y: y))
                path.addLine(to: CGPoint(x: width - 3, y: y))
                if let label = labels.first(where: { $0.minute == minute }), label.y != y {
                    path.addLine(to: CGPoint(x: width - 3, y: label.y))
                }
            }
        }
    }

    private func yPosition(_ minute: Int) -> CGFloat {
        CalendarTimelineAxisLayout.position(minute, from: bounds.lowerBound, hourHeight: hourHeight)
    }

    private func clockText(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

struct CalendarCourseBlockLabels: View {
    let title: String
    let timeRange: String
    let examLabel: String?
    let titleSize: CGFloat
    let timeSize: CGFloat
    let spacing: CGFloat

    var body: some View {
        // Give a short card fewer title lines before shrinking its full time range.
        ViewThatFits(in: .vertical) {
            labels(titleLines: 3)
            labels(titleLines: 2)
            labels(titleLines: 1)
            labels(titleLines: 1, wrapsTime: false)
            if examLabel != nil {
                labels(titleLines: 1, wrapsTime: false, putsExamInTitle: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func labels(
        titleLines: Int, wrapsTime: Bool = true, putsExamInTitle: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            if putsExamInTitle, let examLabel {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    examText(examLabel).layoutPriority(1)
                    titleText(lines: 1).minimumScaleFactor(0.75)
                }
            } else {
                if let examLabel { examText(examLabel) }
                titleText(lines: titleLines)
            }
            timeLabel(timeRange, wraps: wrapsTime)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func examText(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 8, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    private func titleText(lines: Int) -> some View {
        Text(title)
            .font(.system(size: titleSize, weight: .semibold))
            .lineLimit(lines)
    }

    private func timeLabel(_ range: String, wraps: Bool) -> some View {
        Group {
            if wraps, let separator = range.firstIndex(of: "-") {
                ViewThatFits(in: .horizontal) {
                    Text(range).fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(range[...separator])
                        Text(range[range.index(after: separator)...])
                    }
                }
            } else {
                Text(range)
            }
        }
        .font(.system(size: timeSize, design: .monospaced))
        .lineLimit(1)
        .minimumScaleFactor(0.1)
    }
}

struct CalendarCoursePeriodContent<Labels: View, Metadata: View>: View {
    @Environment(\.appTheme) private var theme
    let course: Course
    let spacing: CGFloat
    let periodEndY: (Int) -> CGFloat
    @ViewBuilder let labels: () -> Labels
    @ViewBuilder let metadata: () -> Metadata

    var body: some View {
        let breaks = CalendarTimelineLogic.courseBreakMinutes(course)
        if breaks.isEmpty {
            VStack(alignment: .leading, spacing: spacing) {
                labels().layoutPriority(1)
                metadata()
            }
        } else {
            CalendarCoursePeriodLayout(breakPositions: breaks.map(periodEndY), spacing: spacing) {
                labels()
                VStack(alignment: .leading, spacing: spacing, content: metadata)
                ForEach(breaks, id: \.self) { _ in
                    Canvas { context, size in
                        let rule = Path { path in
                            path.move(to: CGPoint(x: 0, y: size.height / 2))
                            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                        }
                        context.stroke(rule, with: .color(theme.onPrimary.opacity(0.58)),
                                       style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    }
                    .frame(height: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }
}

private struct CalendarCoursePeriodLayout: Layout {
    let breakPositions: [CGFloat]
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cardSize = ProposedViewSize(width: bounds.width, height: bounds.height)
        let labels = subviews[0]
        labels.place(at: bounds.origin, anchor: .topLeading, proposal: cardSize)

        // Preserve the title and range, then fit the metadata between the breaks that remain visible.
        var start = labels.sizeThatFits(cardSize).height + spacing
        var metadataBands: [Range<CGFloat>] = []
        let offscreen = bounds.height + 1
        for (position, rule) in zip(breakPositions, subviews.dropFirst(2)) {
            let ruleTop = position - 0.5
            let ruleBottom = position + 0.5
            let showsRule = ruleTop >= start && ruleBottom <= bounds.height
            rule.place(at: CGPoint(x: bounds.minX, y: bounds.minY + (showsRule ? ruleTop : offscreen)),
                       anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: 1))
            if showsRule {
                metadataBands.append(start ..< ruleTop)
                start = ruleBottom + spacing
            }
        }
        if start < bounds.height { metadataBands.append(start ..< bounds.height) }
        let metadata = subviews[1]
        let idealHeight = metadata.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
        let available = metadataBands.first { $0.upperBound - $0.lowerBound >= idealHeight }
            ?? metadataBands.max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }
        let metadataOffset = available?.lowerBound ?? offscreen
        let metadataHeight = (available?.upperBound ?? metadataOffset) - metadataOffset
        metadata.place(at: CGPoint(x: bounds.minX, y: bounds.minY + metadataOffset), anchor: .topLeading,
                       proposal: ProposedViewSize(width: bounds.width, height: metadataHeight))
    }
}

struct CalendarTimelineView: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var model: AppModel
    @StateObject private var dateFormatterCache = CalendarDateFormatterCache()
    let days: [CalendarTimelineDay]
    let selectedDate: Date
    var onSelectDay: ((Date) -> Void)?
    var onSelectAllDayEvent: ((Date, CalendarAllDayEvent) -> Void)?
    var onSelectAllDayOverflow: ((Date) -> Void)?
    var onSelectDeadline: ((Date, CalendarAllDayEvent) -> Void)?
    var onSelectDeadlineOverflow: ((Date, [CalendarAllDayEvent]) -> Void)?
    var onSelectActivity: ((PersonalActivity) -> Void)?

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private let calendar = Calendar.shanghai
    private let hourAxisWidth: CGFloat = 52
    private let slotAxisWidth: CGFloat = 104
    private let baseHeaderHeight: CGFloat = 72
    private let allDayRowHeight: CGFloat = 22
    private let maximumVisibleAllDayRows = 3
    private let hourHeight = CalendarTimelineLogic.regularHourHeight

    private var bounds: ClosedRange<Int> {
        CalendarTimelineLogic.bounds(for: days.flatMap(\.courses),
            deadlineMinutes: days.flatMap { $0.deadlineMoments.map(\.minute) },
            activityIntervals: days.flatMap { $0.activityPlacements.map(\.interval) })
    }
    private var hourMinutes: [Int] { Array(stride(from: bounds.lowerBound, through: bounds.upperBound, by: 60)) }
    private var timelineHeight: CGFloat { hourHeight * CGFloat(bounds.upperBound - bounds.lowerBound) / 60 }
    private var visibleAllDayRowCount: Int {
        days.map {
            CalendarTimelineLogic.allDayHeaderLayout(
                eventCount: $0.allDayEvents.count,
                maximumRows: maximumVisibleAllDayRows
            ).rowCount
        }.max() ?? 0
    }
    private var headerHeight: CGFloat {
        baseHeaderHeight + CGFloat(visibleAllDayRowCount) * allDayRowHeight
    }
    private var totalHeight: CGFloat { headerHeight + timelineHeight + 2 }
    private var contentLeft: CGFloat { hourAxisWidth + slotAxisWidth }
    private var minimumDayAreaWidth: CGFloat {
        #if os(iOS)
        CalendarTimelineLogic.minimumDayAreaWidth(dayCount: days.count, minimumDayWidth: 96)
        #else
        CalendarTimelineLogic.minimumDayAreaWidth(dayCount: days.count, minimumDayWidth: 118)
        #endif
    }

    var body: some View {
        #if os(iOS)
        ScrollView(.vertical, showsIndicators: true) {
            timelineContent
        }
        .frame(height: min(totalHeight, mobileViewportHeight))
        .accessibilityElement(children: .contain)
        #else
        ScrollView(.vertical, showsIndicators: true) {
            timelineContent
        }
        .coordinateSpace(name: "calendar.desktop.timeline-viewport")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("calendar.desktop.timeline-scroll")
        .accessibilityElement(children: .contain)
        #endif
    }

    private var timelineContent: some View {
        GeometryReader { proxy in
            #if os(macOS)
            let headerOffset = max(0, -proxy.frame(in: .named("calendar.desktop.timeline-viewport")).minY)
            #else
            let headerOffset: CGFloat = 0
            #endif
            HStack(alignment: .top, spacing: 0) {
                axisContent(headerOffset: headerOffset)
                ScrollView(.horizontal, showsIndicators: days.count > 1) {
                    dayContent(
                        width: max(proxy.size.width - contentLeft, minimumDayAreaWidth),
                        headerOffset: headerOffset
                    )
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("calendar.timeline.horizontal")
            }
        }
        .frame(height: totalHeight)
    }

    #if os(iOS)
    private var mobileViewportHeight: CGFloat {
        CalendarTimelineLogic.mobileViewportHeight(
            compactWidth: horizontalSizeClass == .compact,
            compactHeight: verticalSizeClass == .compact
        )
    }
    #endif

    private func axisContent(headerOffset: CGFloat) -> some View {
        let breakMinutes = CalendarTimelineLogic.axisBreakMinutes(days)
        return ZStack(alignment: .topLeading) {
            theme.surface
            axisGrid
            #if !os(macOS)
            axisHeaders
            #endif
            slotLabels
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                CalendarTimelineTimeAxis(bounds: bounds, breakMinutes: breakMinutes,
                    currentMinute: currentMinuteIfVisible(timeline.date), width: hourAxisWidth,
                    hourHeight: hourHeight, isCompact: false)
                    .offset(y: headerHeight)
                    .frame(width: contentLeft, height: totalHeight, alignment: .topLeading)
            }
            .allowsHitTesting(false)
            #if os(macOS)
            ZStack(alignment: .topLeading) {
                desktopHeaderGrid(columnWidths: [hourAxisWidth, slotAxisWidth])
                axisHeaders
            }
            .frame(width: contentLeft, height: headerHeight)
            .offset(y: headerOffset)
            #endif
        }
        .frame(width: contentLeft, height: totalHeight)
        .clipped()
    }

    private func dayContent(width: CGFloat, headerOffset: CGFloat) -> some View {
        let dayWidth = width / CGFloat(max(days.count, 1))
        return ZStack(alignment: .topLeading) {
            theme.surface
            selectedColumn(dayWidth: dayWidth)
            dayGrid(width: width, dayWidth: dayWidth)
            #if !os(macOS)
            allDayHeaderRows(dayWidth: dayWidth)
            #endif
            courseBlocks(dayWidth: dayWidth)
            activityBlocks(dayWidth: dayWidth)
            deadlineMarkers(dayWidth: dayWidth)
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                ZStack(alignment: .topLeading) {
                    #if !os(macOS)
                    dayHeaders(dayWidth: dayWidth, now: timeline.date)
                    #endif
                    currentTimeLine(width: width, dayWidth: dayWidth, now: timeline.date)
                        .allowsHitTesting(false)
                }
                .frame(width: width, height: totalHeight, alignment: .topLeading)
            }
            #if os(macOS)
            // Keep one horizontal scroll surface for headers and courses. Only
            // compensate for vertical movement, so their columns cannot drift.
            ZStack(alignment: .topLeading) {
                desktopHeaderGrid(columnWidths: Array(repeating: dayWidth, count: max(days.count, 1)))
                allDayHeaderRows(dayWidth: dayWidth)
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    ZStack(alignment: .topLeading) {
                        dayHeaders(dayWidth: dayWidth, now: timeline.date)
                    }
                    .frame(width: width, height: headerHeight, alignment: .topLeading)
                }
            }
            .frame(width: width, height: headerHeight)
            .offset(y: headerOffset)
            #endif
        }
        .frame(width: width, height: totalHeight)
        .clipped()
    }

    #if os(macOS)
    private func desktopHeaderGrid(columnWidths: [CGFloat]) -> some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.background))
            var borders = Path()
            borders.move(to: CGPoint(x: 0, y: size.height))
            borders.addLine(to: CGPoint(x: size.width, y: size.height))
            var x: CGFloat = 0
            for width in columnWidths {
                borders.move(to: CGPoint(x: x, y: 0))
                borders.addLine(to: CGPoint(x: x, y: size.height))
                x += width
            }
            borders.move(to: CGPoint(x: size.width, y: 0))
            borders.addLine(to: CGPoint(x: size.width, y: size.height))
            context.stroke(borders, with: .color(theme.border), lineWidth: 1)
        }
    }
    #endif

    @ViewBuilder
    private func selectedColumn(dayWidth: CGFloat) -> some View {
        if let index = days.firstIndex(where: {
            calendar.isDate($0.date, inSameDayAs: selectedDate)
        }) {
            Rectangle()
                .fill(theme.selectedDate.opacity(0.10))
                .frame(width: dayWidth, height: totalHeight)
                .offset(x: CGFloat(index) * dayWidth)
                .allowsHitTesting(false)
        }
    }

    private var axisGrid: some View {
        Canvas { context, _ in
            context.fill(
                Path(CGRect(x: 0, y: 0, width: contentLeft, height: headerHeight)),
                with: .color(theme.background)
            )
            var structure = Path()
            structure.move(to: CGPoint(x: 0, y: headerHeight))
            structure.addLine(to: CGPoint(x: contentLeft, y: headerHeight))
            structure.move(to: CGPoint(x: hourAxisWidth, y: 0))
            structure.addLine(to: CGPoint(x: hourAxisWidth, y: totalHeight))
            structure.move(to: CGPoint(x: contentLeft, y: 0))
            structure.addLine(to: CGPoint(x: contentLeft, y: totalHeight))
            context.stroke(structure, with: .color(theme.border), lineWidth: 1)

            var hourLines = Path()
            for minute in hourMinutes {
                let y = yPosition(minute: minute)
                hourLines.move(to: CGPoint(x: 0, y: y))
                hourLines.addLine(to: CGPoint(x: contentLeft, y: y))
            }
            context.stroke(hourLines, with: .color(theme.border), lineWidth: 1)

            var slotLines = Path()
            for minute in CalendarTimelineLogic.nonHourlyCourseBoundaryMinutes {
                let y = yPosition(minute: minute)
                slotLines.move(to: CGPoint(x: hourAxisWidth, y: y))
                slotLines.addLine(to: CGPoint(x: contentLeft, y: y))
            }
            context.stroke(
                slotLines,
                with: .color(theme.secondaryText.opacity(0.30)),
                style: StrokeStyle(lineWidth: 0.7, dash: [4, 4])
            )
        }
    }

    private func dayGrid(width: CGFloat, dayWidth: CGFloat) -> some View {
        Canvas { context, _ in
            context.fill(
                Path(CGRect(x: 0, y: 0, width: width, height: headerHeight)),
                with: .color(theme.background)
            )
            var structure = Path()
            structure.move(to: CGPoint(x: 0, y: headerHeight))
            structure.addLine(to: CGPoint(x: width, y: headerHeight))
            for index in 0 ... max(days.count, 1) {
                let x = CGFloat(index) * dayWidth
                structure.move(to: CGPoint(x: x, y: 0))
                structure.addLine(to: CGPoint(x: x, y: totalHeight))
            }
            context.stroke(structure, with: .color(theme.border), lineWidth: 1)

            var hourLines = Path()
            for minute in hourMinutes {
                let y = yPosition(minute: minute)
                hourLines.move(to: CGPoint(x: 0, y: y))
                hourLines.addLine(to: CGPoint(x: width, y: y))
            }
            context.stroke(hourLines, with: .color(theme.border), lineWidth: 1)

            var slotLines = Path()
            for minute in CalendarTimelineLogic.nonHourlyCourseBoundaryMinutes {
                let y = yPosition(minute: minute)
                slotLines.move(to: CGPoint(x: 0, y: y))
                slotLines.addLine(to: CGPoint(x: width, y: y))
            }
            context.stroke(
                slotLines,
                with: .color(theme.secondaryText.opacity(0.30)),
                style: StrokeStyle(lineWidth: 0.7, dash: [4, 4])
            )
        }
    }

    private var axisHeaders: some View {
        Group {
            Text("整点")
                .font(.caption.bold())
                .frame(width: hourAxisWidth, height: baseHeaderHeight)
                .position(x: hourAxisWidth / 2, y: baseHeaderHeight / 2)
            Text("课程节次")
                .font(.caption.bold())
                .frame(width: slotAxisWidth, height: baseHeaderHeight)
                .position(x: hourAxisWidth + slotAxisWidth / 2, y: baseHeaderHeight / 2)
            if visibleAllDayRowCount > 0 {
                Text("全天")
                    .font(.caption2.weight(.semibold))
                    .frame(width: slotAxisWidth, height: CGFloat(visibleAllDayRowCount) * allDayRowHeight)
                    .position(
                        x: hourAxisWidth + slotAxisWidth / 2,
                        y: baseHeaderHeight
                            + CGFloat(visibleAllDayRowCount) * allDayRowHeight / 2
                    )
            }
        }
        .foregroundStyle(theme.text)
    }

    private var slotLabels: some View {
        ForEach(SlotMetadata.defaults) { slot in
            if let start = CalendarTimelineLogic.minute(of: slot.start),
               let end = CalendarTimelineLogic.minute(of: slot.end) {
                VStack(spacing: 1) {
                    Text("第 \(slot.label) 节").font(.caption2.bold())
                    Text("\(slot.start)-\(slot.end)")
                        .font(.system(size: 9, design: .monospaced))
                }
                .foregroundStyle(theme.secondaryText)
                .frame(width: slotAxisWidth - 4)
                .position(
                    x: hourAxisWidth + slotAxisWidth / 2,
                    y: (yPosition(minute: start) + yPosition(minute: end)) / 2
                )
            }
        }
    }

    private func dayHeaders(dayWidth: CGFloat, now: Date) -> some View {
        ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
            let isSelected = calendar.isDate(day.date, inSameDayAs: selectedDate)
            let isToday = calendar.isDate(day.date, inSameDayAs: now)
            Button {
                onSelectDay?(day.date)
            } label: {
                VStack(spacing: 5) {
                    Text(dayHeaderFormatter.string(from: day.date))
                        .font(.caption.bold())
                        .foregroundStyle(isSelected ? theme.onPrimary : theme.text)
                    Text(headerDetail(for: day))
                        .font(.system(size: 10))
                        .foregroundStyle(isSelected ? theme.onPrimary : headerDetailColor(for: day))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 4)
                .frame(width: dayWidth, height: baseHeaderHeight)
                .background(isSelected ? theme.selectedDate : Color.clear)
                .overlay {
                    if isSelected && theme.configuration.preset != .default {
                        Rectangle().strokeBorder(theme.selectedDateOutline, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if isToday {
                        Rectangle().fill(Self.nowRed).frame(height: 3).padding(.horizontal, 6)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(onSelectDay == nil)
            .position(
                x: dayWidth * (CGFloat(index) + 0.5),
                y: baseHeaderHeight / 2
            )
            .accessibilityLabel(dayAccessibilityLabel(day))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier(
                "calendar.timeline.day-header.\(StrictContractDateParser.string(from: day.date))"
            )
        }
    }

    private func allDayHeaderRows(dayWidth: CGFloat) -> some View {
        ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
            VStack(spacing: 0) {
                let layout = CalendarTimelineLogic.allDayHeaderLayout(
                    eventCount: day.allDayEvents.count,
                    maximumRows: maximumVisibleAllDayRows
                )
                ForEach(Array(day.allDayEvents.prefix(layout.visibleEventCount))) { event in
                    allDayHeaderEvent(event, on: day.date)
                }
                if layout.hiddenEventCount > 0,
                   let first = day.allDayEvents.first {
                    Button {
                        if let onSelectAllDayOverflow { onSelectAllDayOverflow(day.date) }
                        else { onSelectAllDayEvent?(day.date, first) }
                    } label: {
                        Text("+\(layout.hiddenEventCount)")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: allDayRowHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.secondaryText)
                }
            }
            .frame(
                width: dayWidth,
                height: CGFloat(visibleAllDayRowCount) * allDayRowHeight,
                alignment: .top
            )
            .position(
                x: dayWidth * (CGFloat(index) + 0.5),
                y: baseHeaderHeight + CGFloat(visibleAllDayRowCount) * allDayRowHeight / 2
            )
        }
    }

    @ViewBuilder
    private func allDayHeaderEvent(_ event: CalendarAllDayEvent, on date: Date) -> some View {
        let occurrence = model.calendarShareOccurrence(event, on: date)
        if let occurrence {
            Button {
                if model.toggleCalendarShareOccurrence(occurrence) { return }
                if let activity = event.personalActivity { onSelectActivity?(activity); return }
                if event.kind != .assignment, let destination = event.destinationURL ?? event.deadlineItem?.officialURL { openURL(destination) }
                else { onSelectAllDayEvent?(date, event) }
            } label: { allDayHeaderEventLabel(event) }
            .buttonStyle(.plain)
            .modifier(CalendarShareItemModifier(occurrence: occurrence))
            .accessibilityIdentifier("calendar.timeline.all-day.\(StrictContractDateParser.string(from: date)).\(event.id)")
        } else if event.kind != .assignment,
           let destination = event.destinationURL ?? event.deadlineItem?.officialURL {
            Link(destination: destination) {
                allDayHeaderEventLabel(event)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(
                "calendar.timeline.all-day.\(StrictContractDateParser.string(from: date)).\(event.id)"
            )
        } else {
            Button {
                if !model.toggleCalendarShareEvent(event, on: date) { onSelectAllDayEvent?(date, event) }
            } label: {
                allDayHeaderEventLabel(event)
            }
            .buttonStyle(.plain)
            .disabled(onSelectAllDayEvent == nil)
            .accessibilityIdentifier(
                "calendar.timeline.all-day.\(StrictContractDateParser.string(from: date)).\(event.id)"
            )
        }
    }

    private func allDayHeaderEventLabel(_ event: CalendarAllDayEvent) -> some View {
        HStack(spacing: 3) {
            Text(event.kind == .exam ? model.localized("考试 · 无时间") : event.time ?? model.localized("全天"))
                .monospacedDigit()
            Text(event.title)
                .lineLimit(1)
        }
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(event.kind == .personalActivity ? theme.text : allDayTint(event.kind))
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: allDayRowHeight, alignment: .leading)
        .background(allDayTint(event.kind).opacity(0.10))
        .contentShape(Rectangle())
        .accessibilityLabel("\(event.time ?? model.localized("全天"))，\(event.title)")
    }

    private func allDayTint(_ kind: CalendarAllDayEventKind) -> Color {
        theme.deadlineTint(for: kind)
    }

    private func deadlineMarkers(dayWidth: CGFloat) -> some View {
        ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
            let positions = deadlineBadgePositions(for: day)
            ForEach(CalendarDeadlineMomentLogic.displayMoments(day.deadlineMoments, hourHeight: hourHeight)) { moment in
                let left = CGFloat(index) * dayWidth
                let markerWidth = CalendarDeadlineMomentLogic.markerWidth(dayWidth: dayWidth)
                CalendarDeadlineMomentMarker(moment: moment, width: markerWidth, height: totalHeight,
                    anchorY: yPosition(minute: moment.minute), badgeY: positions[moment.minute] ?? yPosition(minute: moment.minute),
                    anchorYs: moment.anchorMinutes.map { yPosition(minute: $0) },
                    pendingStatusLabel: model.localized("未提交"),
                    shareOccurrence: moment.events.count == 1 ? moment.events.first.flatMap { model.calendarShareOccurrence($0, on: day.date) } : nil,
                    onSelect: {
                        if moment.events.count > 1, let onSelectDeadlineOverflow { onSelectDeadlineOverflow(day.date, moment.events) }
                        else if let event = moment.events.first {
                            if !model.toggleCalendarShareEvent(event, on: day.date) { (onSelectDeadline ?? onSelectAllDayEvent)?(day.date, event) }
                        }
                    })
                    .offset(x: left + 4)
                    .accessibilityIdentifier("calendar.timeline.deadline.\(StrictContractDateParser.string(from: day.date)).\(moment.minute)")
            }
        }
    }

    private func deadlineBadgePositions(for day: CalendarTimelineDay) -> [Int: CGFloat] {
        var positions = [Int: CGFloat](), previous: CGFloat?
        for moment in CalendarDeadlineMomentLogic.displayMoments(day.deadlineMoments, hourHeight: hourHeight) {
            let center = CalendarDeadlineMomentLogic.badgeCenter(anchor: yPosition(minute: moment.minute),
                lower: headerHeight, upper: headerHeight + timelineHeight, courseTitleStarts: [], previous: previous)
            positions[moment.minute] = center
            previous = center
        }
        return positions
    }

    private func activityBlocks(dayWidth: CGFloat) -> some View {
        ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
            ForEach(day.activityPlacements) { placement in
                let trackWidth = dayWidth / CGFloat(day.courseTrackCount)
                let width = max(trackWidth - 6, 1)
                let height = max(CalendarTimelineLogic.activityMinimumHeight, yPosition(minute: placement.interval.upperBound) - yPosition(minute: placement.interval.lowerBound) - 4)
                let top = min(yPosition(minute: placement.interval.lowerBound) + 2, headerHeight + timelineHeight - height)
                PersonalActivityTimelineBlock(activity: placement.activity, width: width, height: height, compact: days.count > 1) {
                    onSelectActivity?(placement.activity)
                }
                .position(x: CGFloat(index) * dayWidth + (CGFloat(placement.track) + 0.5) * trackWidth,
                          y: top + height / 2)
            }
        }
    }

    private func courseBlocks(dayWidth: CGFloat) -> some View {
        ForEach(Array(days.enumerated()), id: \.element.id) { dayIndex, day in
            ForEach(day.coursePlacements) { placement in
                if let interval = placement.course.minuteInterval {
                    let start = interval.lowerBound, end = interval.upperBound
                    let trackWidth = dayWidth / CGFloat(day.courseTrackCount)
                    let x = CGFloat(dayIndex) * dayWidth
                        + CGFloat(placement.track) * trackWidth
                        + 3
                    let top = yPosition(minute: start) + 2
                    let bottom = max(top + 34, yPosition(minute: end) - 2)
                    courseBlock(
                        placement: placement,
                        date: day.date,
                        blockWidth: max(trackWidth - 6, 20),
                        x: x,
                        top: top,
                        bottom: bottom
                    )
                }
            }
        }
    }

    private func courseBlock(
        placement: CalendarCoursePlacement,
        date: Date,
        blockWidth: CGFloat,
        x: CGFloat,
        top: CGFloat,
        bottom: CGFloat
    ) -> some View {
        let blockHeight = bottom - top
        let isSingleDay = days.count == 1
        let metadata = CalendarTimelineLogic.courseMetadata(placement.course)
        let padding: CGFloat = isSingleDay ? 5 : 4
        let background = placement.track == 0
            ? theme.primaryFill
            : theme.primaryFill.opacity(0.86)

        return CalendarCoursePeriodContent(
            course: placement.course, spacing: 1,
            periodEndY: { yPosition(minute: $0) - top - padding }
        ) {
            CalendarCourseBlockLabels(
                title: placement.course.name,
                timeRange: placement.course.timeRange,
                examLabel: placement.course.isExam ? model.localized("考试") : nil,
                titleSize: isSingleDay ? 11 : 9,
                timeSize: isSingleDay ? 9 : 8,
                spacing: 1
            )
        } metadata: {
            if blockHeight >= 42, !metadata.isEmpty {
                Text(metadata)
                    .font(.system(size: isSingleDay ? 9 : 8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
        }
        .foregroundStyle(theme.onPrimary)
        .padding(padding)
        .frame(width: blockWidth, height: blockHeight, alignment: .topLeading)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .modifier(CourseManagementModifier(course: placement.course, date: date, allowsShareSelection: true, showsSelectionCheckmark: blockWidth >= 90))
        .position(x: x + blockWidth / 2, y: (top + bottom) / 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(placement.course.timeRange)，\(placement.course.name)，\(metadata)"
        )
    }

    @ViewBuilder
    private func currentTimeLine(width: CGFloat, dayWidth: CGFloat, now: Date) -> some View {
        let todayIndex = days.firstIndex { calendar.isDate($0.date, inSameDayAs: now) }
        if let todayIndex, let minute = currentMinuteIfVisible(now) {
            let y = yPosition(minute: minute)
            let left = CGFloat(todayIndex) * dayWidth
            Path { path in
                path.move(to: CGPoint(x: left, y: y))
                path.addLine(to: CGPoint(x: min(left + dayWidth, width), y: y))
            }
            .stroke(Self.nowRed, lineWidth: 2)
            Circle()
                .fill(Self.nowRed)
                .frame(width: 8, height: 8)
                .position(x: left, y: y)
        }
    }

    private func currentMinuteIfVisible(_ now: Date) -> Int? {
        guard days.contains(where: { calendar.isDate($0.date, inSameDayAs: now) }) else {
            return nil
        }
        let components = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        guard bounds.contains(minute) else {
            return nil
        }
        return minute
    }

    private func yPosition(minute: Int) -> CGFloat {
        headerHeight + hourHeight * CGFloat(min(max(minute, bounds.lowerBound), bounds.upperBound) - bounds.lowerBound) / 60
    }

    private func headerDetail(for day: CalendarTimelineDay) -> String {
        ScheduleSharingCopy.courseSummary(day.courses, language: model.appLanguage, emptyKey: "无课", compact: days.count > 1)
    }

    private func headerDetailColor(for day: CalendarTimelineDay) -> Color {
        if !day.courses.isEmpty { return theme.primary }
        return theme.secondaryText
    }

    private func dayAccessibilityLabel(_ day: CalendarTimelineDay) -> String {
        let holidays = day.holidays.map(\.name).joined(separator: "，")
        let courses = day.courses.map { "\($0.timeRange)\($0.name)" }.joined(separator: "，")
        return [accessibleDateFormatter.string(from: day.date), holidays, courses.isEmpty ? model.localized("无课") : courses]
            .filter { !$0.isEmpty }
            .joined(separator: "，")
    }

    private static let nowRed = AppTheme.danger
    private var dayHeaderFormatter: DateFormatter {
        formatter("M/d E")
    }

    private var accessibleDateFormatter: DateFormatter {
        formatter(model.appLanguage.dateFormat(chinese: "yyyy年M月d日 EEEE", english: "EEEE, MMMM d, yyyy"))
    }

    private func formatter(_ format: String) -> DateFormatter {
        dateFormatterCache.formatter(format: format, locale: model.appLanguage.locale)
    }
}
