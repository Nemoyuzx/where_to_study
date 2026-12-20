import SwiftUI

struct PlannerView: View {
    @Environment(\.appTheme) private var theme
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dailyInfo: DailyInfoStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isWeatherExpanded = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var classroomDay = StrictContractDateParser.string(from: .now)

    private struct TodayRefreshKey: Equatable {
        let date: String
        let campusID: String
    }

    private var todayRefreshKey: TodayRefreshKey? {
        let campusID = model.queryCampusID
        guard scenePhase == .active, model.shouldRefreshClassroomsAutomatically(on: classroomDay, campusID: campusID) else {
            return nil
        }
        return TodayRefreshKey(date: classroomDay, campusID: campusID)
    }

    private var todayClassrooms: CampusClassrooms? {
        guard let cache = model.classroomsCache else { return nil }
        if model.isSampleMode { return cache.campuses.first { $0.campusID == model.queryCampusID } }
        return cache.campus(model.queryCampusID, on: classroomDay)
    }

    private var slotColumns: [GridItem] {
        [GridItem(
            .adaptive(
                minimum: PlannerLayoutMetrics.slotMinimumWidth,
                maximum: PlannerLayoutMetrics.slotMaximumWidth
            ),
            spacing: PlannerLayoutMetrics.slotSpacing
        )]
    }

    private var buildingColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 128, maximum: 220), spacing: 8)]
    }

    var body: some View {
        GeometryReader { proxy in
            let columnCount = AdaptiveLayoutPolicy.contentColumnCount(width: proxy.size.width)
            #if os(iOS)
            let pageMetrics = MobilePageLayoutPolicy.metrics(availableHeight: proxy.size.height)
            #else
            let pageMetrics = MobilePageLayoutPolicy.metrics(availableHeight: .infinity)
            #endif
            let page = VStack(alignment: .leading, spacing: pageMetrics.sectionSpacing) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 12) {
                        plannerTitle(compact: pageMetrics.usesCompactTitle)
                        Spacer(minLength: 0)
                        todayLabel
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        plannerTitle(compact: pageMetrics.usesCompactTitle)
                        todayLabel
                    }
                }

                if model.weatherEnabled {
                    weatherSurface
                }

                if columnCount == 2 {
                    #if os(macOS)
                    let widths = DesktopColumnLayoutPolicy.widths(containerWidth: proxy.size.width)
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            querySurface
                            slotSurface
                            buildingsSurface
                        }
                        .frame(width: widths.leading, alignment: .top)

                        VStack(spacing: 16) {
                            todayCoursesSurface
                            resultsSurface(columnCount: columnCount)
                            summarySurface
                        }
                        .frame(width: widths.trailing, alignment: .top)
                    }
                    #else
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            querySurface
                            slotSurface
                            buildingsSurface
                        }
                        .frame(maxWidth: .infinity, alignment: .top)

                        VStack(spacing: 16) {
                            todayCoursesSurface
                            resultsSurface(columnCount: columnCount)
                            summarySurface
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                    #endif
                } else {
                    VStack(spacing: 16) {
                        querySurface
                        slotSurface
                        todayCoursesSurface
                        buildingsSurface
                        resultsSurface(columnCount: columnCount)
                        summarySurface
                    }
                }
            }
            ScrollView {
                #if os(macOS)
                page
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                #else
                page
                .padding(.horizontal, pageMetrics.horizontalPadding)
                .padding(.top, pageMetrics.topPadding)
                .padding(.bottom, pageMetrics.bottomPadding)
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
                #endif
            }
        }
        .background(theme.background)
        .accessibilityIdentifier("screen.planner")
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            repeat {
                let now = Date()
                classroomDay = StrictContractDateParser.string(from: now)
                let midnight = Calendar.shanghai.startOfDay(for: now)
                guard let tomorrow = Calendar.shanghai.date(byAdding: .day, value: 1, to: midnight) else { return }
                do { try await Task.sleep(for: .seconds(tomorrow.timeIntervalSince(now))) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: todayRefreshKey) { [key = todayRefreshKey] in
            guard let key else { return }
            await model.awaitInitialLocalData()
            guard !Task.isCancelled, key == todayRefreshKey else { return }
            model.refreshClassroomsIfNeeded(campusID: key.campusID)
        }
        .task(id: "\(model.queryCampusID)-\(model.weatherEnabled)") {
            guard model.weatherEnabled else { return }
            await dailyInfo.loadWeather(
                campusID: model.queryCampusID,
                sampleMode: model.isSampleMode
            )
        }
    }

    private func plannerTitle(compact: Bool) -> some View {
        PageTitle(eyebrow: "Where To Study", title: "联动查询", compact: compact)
    }

    private var todayLabel: some View {
        Label(Self.todayLabel, systemImage: "clock")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(theme.secondaryText)
            .fixedSize()
    }

    private var weatherSurface: some View {
        let campusID = model.queryCampusID
        let weather = dailyInfo.weatherByCampus[campusID]
        let error = dailyInfo.weatherErrors[campusID]
        let isLoading = dailyInfo.loadingWeatherCampuses.contains(campusID)
        return Surface {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    if reduceMotion || AppLaunchConfiguration.forcesReducedMotionForUITests {
                        isWeatherExpanded.toggle()
                    } else {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isWeatherExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Label("校区天气", systemImage: "cloud.sun")
                            .font(.headline)
                        Spacer(minLength: 8)
                        if let weather {
                            Text("\(weather.campusName) · \(weather.district) · \(weather.currentWeather) \(weather.currentTemperature)°")
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                                .lineLimit(1)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                            .rotationEffect(.degrees(isWeatherExpanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("weather.toggle")
                .accessibilityValue(model.localized(isWeatherExpanded ? "已展开" : "已折叠"))

                if isWeatherExpanded {
                    Divider()
                    Group {
                        if isLoading, weather == nil {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在更新今日与明日天气…")
                            }
                            .font(.callout)
                            .foregroundStyle(theme.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 54)
                        } else if let error, weather == nil {
                            Button {
                                Task {
                                    await dailyInfo.loadWeather(
                                        campusID: campusID,
                                        sampleMode: model.isSampleMode,
                                        force: true
                                    )
                                }
                            } label: {
                                Label("\(error)，点击重试", systemImage: "exclamationmark.triangle")
                                    .font(.callout)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                        } else if let weather {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 10) {
                                    ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                                        weatherDayCard(day, label: index == 0 ? "今日" : "明日")
                                    }
                                }
                                VStack(spacing: 8) {
                                    ForEach(Array(weather.days.enumerated()), id: \.element.id) { index, day in
                                        weatherDayCard(day, label: index == 0 ? "今日" : "明日")
                                    }
                                }
                            }
                            HStack {
                                Text(weather.reportTime)
                                Spacer()
                                Link("数据：UAPI", destination: URL(string: "https://uapis.cn/docs/api-reference/get-misc-weather")!)
                            }
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityIdentifier("weather.details")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("weather.summary")
    }

    private func weatherDayCard(_ day: CampusWeatherDay, label: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: weatherSymbol(day.weatherDay))
                .font(.title3)
                .foregroundStyle(theme.primary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(model.localized(label)) · \(shortDate(day.date))")
                    .font(.subheadline.weight(.semibold))
                Text(day.weatherDay == day.weatherNight ? day.weatherDay : "\(day.weatherDay)转\(day.weatherNight)")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(day.temperatureMinimum)° / \(day.temperatureMaximum)°")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                if let probability = day.precipitationProbability {
                    Text("降水 \(probability)%")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(theme.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.border, lineWidth: 1))
    }

    private func weatherSymbol(_ text: String) -> String {
        if text.contains("雷") { return "cloud.bolt.rain" }
        if text.contains("雪") || text.contains("冰") { return "cloud.snow" }
        if text.contains("雨") { return "cloud.rain" }
        if text.contains("雾") || text.contains("霾") || text.contains("沙") { return "cloud.fog" }
        if text.contains("多云") || text.contains("阴") { return "cloud" }
        return "sun.max"
    }

    private func shortDate(_ value: String) -> String {
        guard let date = StrictContractDateParser.date(from: value) else { return value }
        let components = Calendar.shanghai.dateComponents([.month, .day], from: date)
        return "\(components.month ?? 0)/\(components.day ?? 0)"
    }

    private var querySurface: some View {
        Surface {
            VStack(alignment: .leading, spacing: 14) {
                Label("查询条件", systemImage: "calendar.badge.clock")
                    .font(.headline)
                Picker(
                    "校区",
                    selection: Binding(
                        get: { model.queryCampusID },
                        set: { campusID in
                            guard campusID != model.queryCampusID else { return }
                            AppHaptics.selection()
                            model.selectQueryCampus(campusID)
                        }
                    )
                ) {
                    Text("西土城").tag("01")
                    Text("沙河").tag("04")
                }
                .pickerStyle(.segmented)
                .background(ThemeSegmentedSurface())
                .frame(maxWidth: .infinity)

                Button {
                    AppHaptics.impact()
                    model.refreshClassrooms()
                } label: {
                    HStack(spacing: 8) {
                        if model.isRefreshingClassrooms(campusID: model.queryCampusID) {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(model.isRefreshingClassrooms(campusID: model.queryCampusID) ? "正在获取当天空教室…" : "获取空教室信息")
                    }
                    .foregroundStyle(theme.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.primaryFill)
                .disabled(model.isRefreshingClassrooms(campusID: model.queryCampusID))

                if !model.classroomStatusMessage.isEmpty {
                    Text(model.localized(model.classroomStatusMessage))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                if let campus = todayClassrooms, model.isSampleMode {
                    Text("数据源：内置示例数据 · \(campus.targetDate)")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                } else if let campus = todayClassrooms {
                    let raw = campus.fetchedAt
                    let observed = raw.hasPrefix(campus.targetDate + "T") && raw.hasSuffix("+08:00")
                        ? String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ") : raw
                    Text("\(model.localized("更新时间")) \(observed)")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
            }
        }
    }

    private var slotSurface: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("节次筛选", systemImage: "clock")
                    .font(.headline)
                Toggle(
                    "使用个人课表排除已有课程",
                    isOn: Binding(
                        get: { model.usePersonalSchedule },
                        set: { enabled in
                            AppHaptics.selection()
                            model.setUsePersonalSchedule(enabled)
                        }
                    )
                )
                .toggleStyle(.switch)
                .tint(theme.primary)

                HStack(spacing: 8) {
                    Button("选中空闲") {
                        AppHaptics.impact()
                        model.selectFreeSlots()
                    }
                        .buttonStyle(.bordered)
                    Button("清空") {
                        AppHaptics.impact()
                        model.clearSelectedSlots()
                    }
                        .buttonStyle(.bordered)
                }

                LazyVGrid(columns: slotColumns, spacing: PlannerLayoutMetrics.slotSpacing) {
                    ForEach(model.slots) { slot in
                        slotButton(slot)
                    }
                }
            }
        }
    }

    private func slotButton(_ slot: SlotMetadata) -> some View {
        let busy = model.usePersonalSchedule && model.personalBusySlots.contains(slot.index)
        let selected = model.selectedSlots.contains(slot.index)
        return Button {
            AppHaptics.selection()
            model.toggleSlot(slot.index)
        } label: {
            VStack(spacing: 3) {
                Text("第 \(slot.label) 节")
                    .font(.subheadline.bold())
                Text("\(slot.start)-\(slot.end)")
                    .font(.caption.monospacedDigit())
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(selected ? theme.onPrimary : theme.text)
            .background(
                selected ? theme.primaryFill : (busy ? theme.accent.opacity(0.45) : theme.background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(selected ? theme.primaryFill : theme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityHint(busy ? "与当天个人课程冲突" : "切换此节次")
    }

    private var todayCoursesSurface: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("当天课程", systemImage: "calendar")
                    .font(.headline)
                if model.todayCourses.isEmpty {
                    emptyMessage("暂无本地课程，请在设置中获取/刷新个人课表")
                } else {
                    ForEach(Array(model.todayCourses.enumerated()), id: \.element.id) { index, course in
                        courseRow(course)
                        if index < model.todayCourses.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    private func courseRow(_ course: Course) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if course.isExam { Text(model.localized("考试")).font(.caption.bold()).foregroundStyle(AppTheme.danger) }
                Text(course.name).font(.headline)
                Text(course.room.isEmpty ? model.localized("地点未标注") : course.room)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer(minLength: 8)
            Text(course.timeRange)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(theme.secondaryText)
                .fixedSize()
        }
        .padding(.vertical, 2)
        .modifier(CourseManagementModifier(course: course, date: .now))
    }

    private var buildingsSurface: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("教学楼", systemImage: "building.2")
                    .font(.headline)
                if model.campusBuildings.isEmpty {
                    emptyMessage("暂无教学楼，请先获取当天空教室")
                } else {
                    LazyVGrid(columns: buildingColumns, spacing: 8) {
                        ForEach(model.campusBuildings, id: \.self) { building in
                            let selected = model.selectedBuildings.contains(building)
                            Button {
                                AppHaptics.selection()
                                model.toggleBuilding(building)
                            } label: {
                                Label(building, systemImage: "mappin.and.ellipse")
                                    .font(.subheadline.bold())
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .foregroundStyle(selected ? theme.onPrimary : theme.text)
                                    .background(selected ? theme.primaryFill : theme.background)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(selected ? theme.primaryFill : theme.border, lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func resultsSurface(columnCount: Int) -> some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("空教室结果", systemImage: "checkmark.circle")
                    .font(.headline)
                if todayClassrooms == nil {
                    emptyMessage(model.isRefreshingClassrooms(campusID: model.queryCampusID)
                                 ? "正在获取当天空教室…" : "暂无本地空教室数据")
                } else if model.selectedBuildings.isEmpty {
                    emptyMessage("请选择教学楼")
                } else if model.selectedSlots.isEmpty {
                    emptyMessage("请选择节次")
                } else if model.matchingRooms.isEmpty {
                    emptyMessage("暂无匹配空教室")
                } else {
                    let rooms = model.matchingRooms
                    if columnCount == 2 {
                        LazyVGrid(
                            columns: Array(
                                repeating: GridItem(.flexible(minimum: 0), spacing: 8),
                                count: 2
                            ),
                            alignment: .leading,
                            spacing: 8
                        ) {
                            ForEach(rooms) { room in
                                classroomRow(room)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        theme.background,
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(theme.border, lineWidth: 1)
                                    }
                            }
                        }
                        .accessibilityIdentifier("planner.results.two-columns")
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rooms.indices, id: \.self) { index in
                                classroomRow(rooms[index])
                                if index < rooms.count - 1 { Divider() }
                            }
                        }
                    }
                }
            }
        }
    }

    private func classroomRow(_ room: Classroom) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(room.name).font(.headline)
                Text(selectedRanges)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.primary)
            }
            Spacer(minLength: 8)
            Text(room.size.map { "\($0) \(model.localized("座"))" } ?? model.localized("座位未知"))
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .fixedSize()
        }
        .padding(.vertical, 2)
    }

    private var summarySurface: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("查询概览", systemImage: "chart.bar")
                    .font(.headline)
                summaryItems
            }
        }
    }

    @ViewBuilder
    private var summaryItems: some View {
        let freeSlots = model.usePersonalSchedule ? model.slots.count - model.personalBusySlots.count : model.slots.count
        let values = [
            ("当天课程", model.todayCourses.count),
            ("个人空闲节次", freeSlots),
            ("匹配教室", todayClassrooms != nil ? model.matchingRooms.count : nil)
        ]

        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(model.localized(item.0))
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryText)
                            .accessibilityIdentifier("planner.summary.label.\(index)")
                        Spacer(minLength: 12)
                        Text(item.1.map(String.init) ?? "—")
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(theme.text)
                    }
                    .padding(.vertical, 10)
                    if index < values.count - 1 { Divider() }
                }
            }
        } else {
            HStack(alignment: .center, spacing: 0) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, item in
                    VStack(spacing: 4) {
                        Text(model.localized(item.0))
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .top)
                            .accessibilityIdentifier("planner.summary.label.\(index)")
                        Text(item.1.map(String.init) ?? "—")
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(theme.text)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)

                    if index < values.count - 1 {
                        Divider()
                            .frame(height: 64)
                    }
                }
            }
        }
    }

    private func emptyMessage(_ message: String) -> some View {
        Text(model.localized(message))
            .font(.subheadline)
            .foregroundStyle(theme.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 72)
    }

    private var selectedRanges: String {
        let slots = model.selectedSlots.sorted()
        guard let first = slots.first else { return "未选择" }
        var ranges: [ClosedRange<Int>] = []
        var start = first
        var end = first
        for slot in slots.dropFirst() {
            if slot == end + 1 {
                end = slot
            } else {
                ranges.append(start ... end)
                start = slot
                end = slot
            }
        }
        ranges.append(start ... end)
        return ranges.map { range in
            let firstSlot = model.slots[range.lowerBound]
            let lastSlot = model.slots[range.upperBound]
            let label = range.lowerBound == range.upperBound
                ? "第 \(firstSlot.label) 节"
                : "第 \(firstSlot.label)-\(lastSlot.label) 节"
            return "\(label) \(firstSlot.start)-\(lastSlot.end)"
        }.joined(separator: " / ")
    }

    private static var todayLabel: String {
        let formatter = DateFormatter()
        formatter.calendar = .shanghai
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: .now)
    }
}

enum PlannerLayoutMetrics {
    static let slotMinimumWidth: CGFloat = 104
    static let slotMaximumWidth: CGFloat = 156
    static let slotSpacing: CGFloat = 6
}

struct DesktopColumnWidths: Equatable {
    let leading: CGFloat
    let trailing: CGFloat
}

enum DesktopColumnLayoutPolicy {
    static let horizontalPadding: CGFloat = 16
    static let spacing: CGFloat = 16

    static func widths(containerWidth: CGFloat) -> DesktopColumnWidths {
        let usableWidth = max(0, containerWidth - horizontalPadding * 2 - spacing)
        let leadingWidth = usableWidth / 3
        return DesktopColumnWidths(
            leading: leadingWidth,
            trailing: usableWidth - leadingWidth
        )
    }
}
