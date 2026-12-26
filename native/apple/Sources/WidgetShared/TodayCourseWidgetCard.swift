import SwiftUI
import WidgetKit

struct TodayCourseWidgetCard: View {
    @Environment(\.colorScheme) private var colorScheme

    let date: Date
    let courses: [TodayCourseWidgetData.Course]
    var tomorrowCourses: [TodayCourseWidgetData.Course] = []
    let preferences: TodayCourseWidgetData.Preferences
    let weekNumber: Int?
    let family: WidgetFamily
    let usesWidgetContainer: Bool
    var hasSchedule = true
    var language: TodayCourseWidgetData.Language = .simplifiedChinese
    var colorTheme: ColorThemeConfiguration = .default

    var body: some View {
        Group {
            if hasSchedule {
                scheduleContent
            } else {
                missingScheduleContent
            }
        }
        // The system controls when privacy redaction applies (for example, on
        // a locked device). Course counts and status also reveal the schedule.
        .privacySensitive()
        .padding(contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetCardSurface(
            background: widgetBackground,
            usesWidgetContainer: usesWidgetContainer
        )
        .environment(\.locale, language.appLanguage.locale)
        .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    private var scheduleContent: some View {
        ViewThatFits(in: .vertical) {
            // Each candidate includes the same full set of today's rows. SwiftUI
            // measures real text and spacing, including the tomorrow heading.
            if maximumTomorrowCount >= 6 { fittingContent(tomorrowCount: 6) }
            if maximumTomorrowCount >= 5 { fittingContent(tomorrowCount: 5) }
            if maximumTomorrowCount >= 4 { fittingContent(tomorrowCount: 4) }
            if maximumTomorrowCount >= 3 { fittingContent(tomorrowCount: 3) }
            if maximumTomorrowCount >= 2 { fittingContent(tomorrowCount: 2) }
            if maximumTomorrowCount >= 1 { fittingContent(tomorrowCount: 1) }
            fittingContent(tomorrowCount: 0)
            // Shorter system allocations can also reduce today's visible rows.
            // These fallback candidates never spend that space on tomorrow.
            if courseLimit > 5 { fittingContent(todayCount: 5, tomorrowCount: 0) }
            if courseLimit > 4 { fittingContent(todayCount: 4, tomorrowCount: 0) }
            if courseLimit > 3 { fittingContent(todayCount: 3, tomorrowCount: 0) }
            if courseLimit > 2 { fittingContent(todayCount: 2, tomorrowCount: 0) }
            fittingContent(todayCount: 1, tomorrowCount: 0)
            compactContent
        }
    }

    private var missingScheduleContent: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 7) {
                header
                Text(language.text(chinese: "打开应用获取个人课表", english: "Open the app to fetch your schedule"))
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(language.text(chinese: "尚未获取个人课表", english: "Personal schedule has not been fetched"))
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.65)
        }
        .foregroundStyle(widgetText)
    }

    private var contentPadding: CGFloat {
        // Modern WidgetKit hosts already inset content. Previews and older
        // systems still need the card's own padding.
        if usesWidgetContainer {
            if #available(iOS 17.0, macOS 14.0, *) { return 0 }
        }
        return family == .systemSmall ? 12 : 14
    }

    private var compactContent: some View {
        // At accessibility sizes, a fixed-size widget cannot always hold its
        // normal header and context. Prioritize the highlighted course and its complete range.
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(language.text(chinese: "今日课程", english: "Today"))
                Spacer(minLength: 4)
                if !courses.isEmpty { Text(courseCountLabel) }
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(widgetSecondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            if let course = visibleTodayCourses(limit: 1).first {
                if course.isExam { Text(language.text(chinese: "考试", english: "Exam")).font(.caption2.bold()) }
                Text(course.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(course.id == highlightedCourseID ? highlightedTitleColor : widgetText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(TodayCourseWidgetData.timeRangeText(for: course, language: language))
                    .font(.caption2)
                    .foregroundStyle(widgetSecondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if showsLiveStatus { statusLine.font(.caption2).foregroundStyle(widgetSecondaryText) }
            } else {
                Text(TodayCourseWidgetData.emptyMessage(language: language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(widgetText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func fittingContent(todayCount: Int? = nil, tomorrowCount: Int) -> some View {
        let today = visibleTodayCourses(limit: todayCount ?? courseLimit)
        if family != .systemSmall && today.contains(where: { !TodayCourseWidgetData.periodEndTimes(for: $0).isEmpty }) {
            content(today: today, tomorrowCount: tomorrowCount, showsPeriodEnds: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        content(today: today, tomorrowCount: tomorrowCount, showsPeriodEnds: false)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func content(today: [TodayCourseWidgetData.Course], tomorrowCount: Int, showsPeriodEnds: Bool) -> some View {
        return VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 7) {
            header
            contextLine

            if courses.isEmpty {
                emptyState
            } else {
                VStack(alignment: .leading, spacing: rowSpacing) {
                    ForEach(today) { course in
                        courseRow(course, isToday: true, showsPeriodEnds: showsPeriodEnds)
                    }
                    if courses.count > today.count {
                        Text(language.format(chinese: "另有 %d 门课程", english: "%d more courses", courses.count - today.count))
                            .font(.caption2)
                            .foregroundStyle(widgetSecondaryText)
                            .lineLimit(1)
                    }
                }
            }
            if tomorrowCount > 0 {
                VStack(alignment: .leading, spacing: rowSpacing) {
                    Text(language.text(chinese: "明日课程", english: "Tomorrow's Courses"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(widgetSecondaryText)
                        .lineLimit(1)
                        .accessibilityIdentifier("widget.tomorrow-heading")
                    ForEach(Array(tomorrowCourses.prefix(tomorrowCount))) { course in
                        courseRow(course, isToday: false)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar.badge.clock")
                .foregroundStyle(primary)
            Text(language.text(chinese: "今日课程", english: family == .systemSmall ? "Today" : "Today's Courses"))
                .font(family == .systemSmall ? .subheadline.weight(.bold) : .headline)
                .foregroundStyle(widgetText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(courses.isEmpty ? "" : courseCountLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(widgetSecondaryText)
                .lineLimit(1)
        }
    }

    private var courseCountLabel: String {
        language.format(chinese: "%d 门", english: family == .systemSmall ? "%d" : "%d courses", courses.count)
    }

    private var dateContext: some View {
        Text(TodayCourseWidgetData.dayContext(on: date, weekNumber: weekNumber, language: language,
                                              compact: family == .systemSmall))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .allowsTightening(true)
    }

    private var statusLine: some View {
        Text(TodayCourseWidgetData.statusSummary(for: courses, at: date, language: language))
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }

    private var contextLine: some View {
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 2) {
                    dateContext
                    if showsLiveStatus { statusLine }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        dateContext
                        Text("·")
                        statusLine.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        dateContext
                        statusLine
                    }
                }
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(widgetSecondaryText)
    }

    private var emptyState: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(TodayCourseWidgetData.emptyMessage(language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(widgetText)
                if family != .systemSmall {
                    Text(language.text(
                        chinese: "今天可以自由安排",
                        english: "Your day is free"
                    ))
                        .font(.caption)
                        .foregroundStyle(widgetSecondaryText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, family == .systemSmall ? 8 : 12)
    }

    private func courseRow(_ course: TodayCourseWidgetData.Course, isToday: Bool, showsPeriodEnds: Bool = false) -> some View {
        let phase = isToday ? TodayCourseWidgetData.coursePhase(course, at: date) : nil
        let highlighted = isToday && course.id == highlightedCourseID
        let ends = showsPeriodEnds ? TodayCourseWidgetData.periodEndTimes(for: course) : []

        return HStack(alignment: .center, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(highlighted ? primary : theme.accent.color)
                .frame(width: 3, height: family == .systemSmall ? 28 : 31)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if course.isExam { Text(language.text(chinese: "考试", english: "Exam")).font(.caption2.bold()) }
                    Text(course.name)
                        .font(courseNameFont)
                        .foregroundStyle(highlighted ? highlightedTitleColor : widgetText)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if highlighted, let phase, phase != .finished, family != .systemSmall || phase == .upcoming {
                        phaseBadge(phase)
                    }
                }
                courseTimeLine(course)
                    .font(family == .systemSmall ? .caption2 : .caption)
                    .foregroundStyle(widgetSecondaryText)
                if !ends.isEmpty {
                    let label = language.text(chinese: "每节下课时间", english: "Period end times")
                    Text("\(label) · \(ends.joined(separator: " · "))")
                        .font(.caption2)
                        .foregroundStyle(widgetSecondaryText)
                }
            }
        }
    }

    private func phaseBadge(_ phase: TodayCourseWidgetData.CoursePhase) -> some View {
        Text(phase.badgeText(language: language))
            .font(.caption2.weight(.bold))
            .foregroundStyle(badgeTextColor(phase))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(phase == .inProgress ? primary.opacity(0.14) : theme.accent.color.opacity(0.24))
            )
    }

    private func courseTimeLine(_ course: TodayCourseWidgetData.Course) -> some View {
        let time = TodayCourseWidgetData.timeRangeText(for: course, language: language)
        let details = courseDetails(course)
        return ViewThatFits(in: .horizontal) {
            if details.count > 1 {
                Text(([time] + details).joined(separator: " · "))
                    .fixedSize(horizontal: true, vertical: false)
            }
            if details.count > 2 {
                Text(([time] + details.prefix(2)).joined(separator: " · "))
                    .fixedSize(horizontal: true, vertical: false)
            }
            if let first = details.first {
                Text("\(time) · \(first)").fixedSize(horizontal: true, vertical: false)
            }
            Text(time).minimumScaleFactor(0.55)
        }
        .lineLimit(1)
    }

    private var familyCourseLimit: Int {
        switch family {
        case .systemSmall: 2
        case .systemMedium: 3
        default: TodayCourseWidgetData.maximumCourseLimit
        }
    }

    private var courseLimit: Int {
        min(familyCourseLimit, preferences.normalized.courseLimit)
    }

    private var maximumTomorrowCount: Int {
        TodayCourseWidgetData.maximumTomorrowCourseCount(
            todayCount: courses.count,
            tomorrowCount: tomorrowCourses.count,
            preferences: preferences,
            familyCourseLimit: familyCourseLimit
        )
    }

    private var rowSpacing: CGFloat {
        switch family {
        case .systemSmall: 5
        case .systemMedium: 6
        default: 8
        }
    }

    private var courseNameFont: Font {
        family == .systemSmall ? .caption.weight(.semibold) : .subheadline.weight(.semibold)
    }

    private var highlightedCourseID: String? {
        TodayCourseWidgetData.highlightedCourseID(in: courses, at: date)
    }

    private func visibleTodayCourses(limit: Int) -> [TodayCourseWidgetData.Course] {
        TodayCourseWidgetData.visibleTodayCourses(courses, limit: limit, highlightedID: highlightedCourseID)
    }

    private var showsLiveStatus: Bool {
        guard let course = courses.first(where: { $0.id == highlightedCourseID }) else { return false }
        let phase = TodayCourseWidgetData.coursePhase(course, at: date)
        return phase == .inProgress || phase == .intermission
    }

    private var theme: WidgetThemePalette {
        .resolved(colorTheme, dark: colorScheme == .dark)
    }

    private var primary: Color { theme.primary.color }
    private var widgetBackground: Color { theme.background.color }
    private var surfaces: ThemeSurfacePalette {
        .resolved(primary: colorTheme.seeds.primary, dark: colorScheme == .dark)
    }
    private var widgetText: Color {
        colorTheme.preset == .default ? .primary : WidgetThemeColor(surfaces.text).color
    }
    private var widgetSecondaryText: Color {
        colorTheme.preset == .default ? .secondary : WidgetThemeColor(surfaces.secondaryText).color
    }
    private var highlightedTitleColor: Color {
        colorTheme.preset == .default ? primary
            : WidgetThemeColor(surfaces.readable(colorTheme.seeds.primary.readableText(dark: colorScheme == .dark))).color
    }
    private func badgeTextColor(_ phase: TodayCourseWidgetData.CoursePhase) -> Color {
        guard colorTheme.preset != .default else { return phase == .inProgress ? primary : .primary }
        let primaryRGB = surfaces.readable(colorTheme.seeds.primary.readableText(dark: colorScheme == .dark))
        let background = surfaces.surface.blended(toward: phase == .inProgress ? primaryRGB : colorTheme.seeds.accent,
                                                  amount: phase == .inProgress ? 0.14 : 0.24)
        let ink = (phase == .inProgress ? primaryRGB : surfaces.text)
            .adjusted(against: background, toward: colorScheme == .dark ? .white : .black)
        return WidgetThemeColor(ink).color
    }

    private func courseDetails(_ course: TodayCourseWidgetData.Course) -> [String] {
        var values: [String] = []
        if family != .systemSmall, let sectionText = nonempty(course.sectionText) {
            values.append(sectionText)
        }
        if preferences.showsLocation, !course.room.isEmpty {
            values.append(family == .systemSmall ? course.room
                : language.format(chinese: "地点：%@", english: "Room: %@", course.room))
        }
        if preferences.showsTeacher, let teacher = nonempty(course.teacher) {
            values.append(family == .systemSmall ? teacher
                : language.format(chinese: "教师：%@", english: "Teacher: %@", teacher))
        }
        return values
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }
}

extension WidgetThemeColor {
    var color: Color { Color(red: red, green: green, blue: blue) }
}

private extension View {
    @ViewBuilder
    func widgetCardSurface(background surface: Color, usesWidgetContainer: Bool) -> some View {
        if usesWidgetContainer {
            #if os(macOS)
            if #available(macOS 14.0, *) {
                containerBackground(surface, for: .widget)
            } else {
                background(surface)
            }
            #else
            if #available(iOS 17.0, *) {
                containerBackground(surface, for: .widget)
            } else {
                background(surface)
            }
            #endif
        } else {
            background(surface)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}
