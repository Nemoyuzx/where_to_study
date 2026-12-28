import SwiftUI

struct PlannerView: View {
    @Environment(\.appTheme) private var theme
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var dailyInfo: DailyInfoStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isWeatherExpanded = false
    @State private var referenceDate: Date
    @StateObject private var dateSelection: CampusQueryDateSelection
    @StateObject private var forecastStore: RoomForecastStore
    @State private var forecastRevision = 0
    @State private var forcedForecastKey: ForecastLoadKey?
    @State private var forecastSlotSelection: Set<Int>?
    @State private var forecastBuildingSelection: Set<String>?
    @State private var forecastUsesPersonalSchedule: Bool?
    @State private var skipsPastPeriods = false

    private let clock: @Sendable () -> Date
    private let allowsSampleForecast: Bool

    init(client: CampusPublicDataClient = .init(), dateSelection: CampusQueryDateSelection = .init(),
         clock: @escaping @Sendable () -> Date = Date.init, allowsSampleForecast: Bool = false) {
        self.clock = clock
        self.allowsSampleForecast = allowsSampleForecast
        _dateSelection = StateObject(wrappedValue: dateSelection)
        _forecastStore = StateObject(wrappedValue: RoomForecastStore(client: client, clock: clock))
        _referenceDate = State(initialValue: clock())
    }

    private var additionalForecastHolidays: Set<String> {
        let official = model.holidaysByYear.values.filter(HolidayDisplayLogic.isUsable)
        return forecastStore.holidayDates.union(official.flatMap(\.items).filter { $0.type == "holiday" }.map(\.date))
    }
    private var queryDay: CampusQueryDay {
        let day = dateSelection.day(around: referenceDate, through: 7)
        guard day.offset > 0 else { return day }
        return forecastQuery(on: day.id) == nil
            ? CampusQueryDay(date: Calendar.shanghai.startOfDay(for: referenceDate), offset: 0) : day
    }
    private var isForecast: Bool { queryDay.offset > 0 }
    private var queryDate: Date { queryDay.date }
    private var queryDateKey: String { queryDay.id }

    private var weatherQuery: CampusWeatherQuery {
        CampusWeatherQuery(campusID: model.queryCampusID, now: referenceDate, sampleMode: model.isSampleMode)
    }

    private var weatherLoadQuery: CampusWeatherQuery? {
        model.weatherEnabled ? weatherQuery : nil
    }

    private struct TodayRefreshKey: Equatable {
        let date: String
        let campusID: String
    }

    private var todayRefreshKey: TodayRefreshKey? {
        let day = queryDay
        let campusID = model.queryCampusID
        guard scenePhase == .active, day.offset == 0,
              model.shouldRefreshClassroomsAutomatically(on: day.id, campusID: campusID) else { return nil }
        return TodayRefreshKey(date: day.id, campusID: campusID)
    }
    private var forecastLoadKey: ForecastLoadKey {
        let query = forecastQuery(on: queryDateKey)
        return ForecastLoadKey(query: query, revision: forecastRevision)
    }
    private func forecastQuery(on date: String) -> RoomForecastQuery? {
        guard !model.isSampleMode || allowsSampleForecast else { return nil }
        return RoomForecastQuery(campusID: model.queryCampusID, date: date, now: referenceDate,
                                 additionalHolidays: additionalForecastHolidays)
    }
    private var dateOptions: [CampusQueryDay] {
        CampusQueryDay.options(around: referenceDate, through: 7)
            .filter { $0.offset == 0 || forecastQuery(on: $0.id) != nil }
    }
    private var forecast: RoomForecastSnapshot? {
        forecastLoadKey.query.flatMap { forecastStore.snapshot(for: $0) }
    }
    private var forecastLoading: Bool {
        guard let query = forecastLoadKey.query else { return false }
        return forecastStore.isLoading(query) || !forecastStore.hasResponse(for: query)
    }
    private var usesPersonalSchedule: Bool {
        isForecast ? forecastUsesPersonalSchedule ?? model.usePersonalSchedule : model.usePersonalSchedule
    }
    private var busySlots: Set<Int> { isForecast ? model.personalBusySlots(on: queryDate) : model.personalBusySlots }
    private var elapsedSlots: Set<Int> {
        guard !isForecast, skipsPastPeriods else { return [] }
        return PlannerPastPeriods.elapsed(in: model.slots, at: referenceDate)
    }
    private var selectedSlots: Set<Int> {
        guard isForecast else { return model.selectedSlots.subtracting(elapsedSlots) }
        let slots = forecastSlotSelection ?? model.selectedSlots
        return usesPersonalSchedule ? slots.subtracting(busySlots) : slots
    }
    private var campusBuildings: [String] {
        let buildings = model.campusBuildings
        guard isForecast, let forecast else { return buildings }
        return buildings + forecast.buildings.filter { !buildings.contains($0) }
    }
    private var selectedBuildings: Set<String> {
        guard isForecast else { return model.selectedBuildings }
        return (forecastBuildingSelection ?? model.selectedBuildings).intersection(campusBuildings)
    }
    private var matchingForecastRooms: [RoomForecastSnapshot.Room] {
        forecast?.matchingRooms(buildings: selectedBuildings, slots: selectedSlots) ?? []
    }
    private var matchingRooms: [PlannerRoom] {
        if isForecast {
            return matchingForecastRooms.map { PlannerRoom(id: $0.id, name: $0.name, size: $0.size) }
        }
        guard let todayClassrooms else { return [] }
        return model.matchingRooms(during: selectedSlots, among: todayClassrooms.rooms)
            .map { PlannerRoom(id: $0.id, name: $0.name, size: $0.size) }
    }
    private var todayClassrooms: CampusClassrooms? {
        guard let cache = model.classroomsCache else { return nil }
        if model.isSampleMode { return cache.campuses.first { $0.campusID == model.queryCampusID } }
        return cache.campus(model.queryCampusID, on: queryDateKey)
    }
    private var resultSourceKey: String? {
        if isForecast {
            guard let forecast, !forecast.isHoliday, !forecast.rooms.isEmpty, !forecast.sampleDates.isEmpty else { return nil }
            return "推测"
        }
        guard !model.isSampleMode, let todayClassrooms else { return nil }
        return todayClassrooms.realtime ? "真实数据" : nil
    }
    private var queryCourses: [Course] { isForecast ? model.courses(on: queryDate) : model.todayCourses }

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

    private struct ClockUpdateKey: Equatable {
        let phase: ScenePhase
        let followsPeriodEnds: Bool
    }

    private var clockUpdateKey: ClockUpdateKey {
        ClockUpdateKey(phase: scenePhase, followsPeriodEnds: !isForecast && skipsPastPeriods)
    }

    var body: some View {
        GeometryReader { proxy in
            let columnCount = AdaptiveLayoutPolicy.contentColumnCount(width: proxy.size.width)
            let rooms = matchingRooms
            let matchCount = isForecast || todayClassrooms != nil ? rooms.count : nil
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
                            resultsSurface(rooms: rooms, columnCount: columnCount)
                            summarySurface(matchCount: matchCount)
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
                            resultsSurface(rooms: rooms, columnCount: columnCount)
                            summarySurface(matchCount: matchCount)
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
                        resultsSurface(rooms: rooms, columnCount: columnCount)
                        summarySurface(matchCount: matchCount)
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
        .task(id: clockUpdateKey) { [key = clockUpdateKey] in
            guard key.phase == .active else { return }
            repeat {
                referenceDate = clock()
                let midnight = Calendar.shanghai.startOfDay(for: referenceDate)
                guard let tomorrow = Calendar.shanghai.date(byAdding: .day, value: 1, to: midnight) else { return }
                let nextEnd = key.followsPeriodEnds ? PlannerPastPeriods.nextEnd(in: model.slots, after: referenceDate) : nil
                let nextUpdate = nextEnd ?? tomorrow
                do { try await Task.sleep(for: .seconds(nextUpdate.timeIntervalSince(referenceDate))) } catch { return }
            } while !Task.isCancelled
        }
        .onChange(of: model.queryCampusID) { _ in forecastBuildingSelection = nil }
        .onChange(of: forecastStore.holidayDates) { holidays in
            if let date = dateSelection.date, holidays.contains(date) { dateSelection.date = nil }
        }
        .task(id: todayRefreshKey) { [key = todayRefreshKey] in
            guard let key else { return }
            await model.awaitInitialLocalData()
            guard !Task.isCancelled, key == todayRefreshKey else { return }
            model.refreshClassroomsIfNeeded(campusID: key.campusID)
        }
        .task(id: forecastLoadKey) { [key = forecastLoadKey] in
            await loadForecast(for: key)
        }
        .task(id: forecastHolidayYears) {
            for year in forecastHolidayYears { model.ensureHolidays(for: year) }
        }
        .task(id: weatherLoadQuery) { [query = weatherLoadQuery] in
            guard let query, !Task.isCancelled, query == weatherLoadQuery else { return }
            await dailyInfo.loadWeather(query)
        }
    }

    private func plannerTitle(compact: Bool) -> some View {
        PageTitle(eyebrow: "Where To Study", title: model.localized("联动查询"), compact: compact)
    }

    private var todayLabel: some View {
        Label(queryDateKey, systemImage: "clock")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(theme.secondaryText)
            .fixedSize()
    }

    private var weatherSurface: some View {
        let query = weatherQuery
        let weather = dailyInfo.weather(for: query)
        let error = dailyInfo.weatherError(for: query)
        let isLoading = dailyInfo.isWeatherLoading(query)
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
                    weatherHeader(weather)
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
                                    guard query == weatherLoadQuery else { return }
                                    await dailyInfo.loadWeather(query, force: true)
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
                            if !model.isSampleMode {
                                HStack {
                                    Text(weather.reportTime)
                                    Spacer()
                                    Link("数据：UAPI", destination: URL(string: "https://uapis.cn/docs/api-reference/get-misc-weather")!)
                                }
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryText)
                            }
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

    private func weatherHeader(_ weather: CampusWeather?) -> some View {
        let title = Label(model.localized("校区天气"), systemImage: "cloud.sun").font(.headline)
        let chevron = Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold)).foregroundStyle(theme.secondaryText)
            .rotationEffect(.degrees(isWeatherExpanded ? 90 : 0))
        let details = weather.map {
            Text("\(model.localized($0.campusName)) · \($0.district) · \($0.currentWeather) \($0.currentTemperature)°")
                .font(.caption).foregroundStyle(theme.secondaryText)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                title.fixedSize()
                Spacer(minLength: 8)
                details?.fixedSize()
                chevron
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    title.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    chevron
                }
                details?.fixedSize(horizontal: false, vertical: true)
            }
        }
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

                weekdaySelector
                classroomRefreshControls
            }
        }
    }

    private var forecastHolidayYears: Set<Int> {
        Set(dateOptions.filter { $0.offset > 0 }.map { Calendar.shanghai.component(.year, from: $0.date) })
    }

    @ViewBuilder
    private var weekdaySelector: some View {
        let options = dateOptions
        if options.count > 1 {
            if model.appLanguage.usesChineseDateFormatting {
                ViewThatFits(in: .horizontal) {
                    weekdayStrip(options, compactChinese: false, requiresWideCells: true)
                    weekdayStrip(options, compactChinese: true)
                }
            } else {
                #if os(macOS)
                ViewThatFits(in: .horizontal) {
                    nativeWeekdayPicker(options)
                    weekdayStrip(options, compactChinese: false)
                }
                #else
                weekdayStrip(options, compactChinese: false)
                #endif
            }
        }
    }

    private func weekdayStrip(_ options: [CampusQueryDay], compactChinese: Bool, requiresWideCells: Bool = false) -> some View {
        let currentDate = queryDateKey
        return WeekdayStripLayout(requiresWideCells: requiresWideCells) {
            ForEach(options) { option in
                let selected = option.id == currentDate
                Button {
                    dateSelection.date = option.id
                } label: {
                    Text(weekdayLabel(option, compactChinese: compactChinese))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(selected ? theme.primary : theme.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, requiresWideCells ? 6 : 2)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? theme.primary.opacity(0.12) : .clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(weekdayLabel(option))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("planner.query-day.\(option.id)")
            }
        }
        .padding(2)
        .background(theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.localized("查询日期"))
        .accessibilityIdentifier("planner.query-date")
    }

    private var weekdaySelection: Binding<String> {
        Binding(get: { queryDateKey }, set: { dateSelection.date = $0 })
    }

    private func weekdayLabel(_ day: CampusQueryDay, compactChinese: Bool = false) -> String {
        PlannerWeekdayLabel.text(for: day, language: model.appLanguage, compactChinese: compactChinese)
    }

    private func nativeWeekdayPicker(_ options: [CampusQueryDay]) -> some View {
        Picker(model.localized("查询日期"), selection: weekdaySelection) {
            ForEach(options) { option in Text(weekdayLabel(option)).tag(option.id) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.mini)
        .fixedSize(horizontal: true, vertical: false)
        .background(ThemeSegmentedSurface())
        .accessibilityIdentifier("planner.query-date")
    }

    private var classroomRefreshControls: some View {
        let loading = isForecast ? forecastLoading : model.isRefreshingClassrooms(campusID: model.queryCampusID)
        return Group {
            Button {
                AppHaptics.impact()
                if isForecast {
                    forecastRevision &+= 1
                    forcedForecastKey = forecastLoadKey
                }
                else { model.refreshClassrooms() }
            } label: {
                HStack(spacing: 8) {
                    if loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(model.localized(isForecast ? "刷新" : (loading ? "正在获取当天空教室…" : "获取空教室信息")))
                }
                .foregroundStyle(theme.onPrimary)
                .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .tint(theme.primaryFill)
            .disabled(loading)

            if !isForecast, !model.classroomStatusMessage.isEmpty {
                Text(model.localized(model.classroomStatusMessage))
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            if !isForecast, !model.isSampleMode, let campus = todayClassrooms {
                let raw = campus.fetchedAt
                let observed = raw.hasPrefix(campus.targetDate + "T") && raw.hasSuffix("+08:00")
                    ? String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ") : raw
                Text("\(model.localized("更新时间")) \(observed)")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }

    private struct ForecastLoadKey: Equatable {
        let query: RoomForecastQuery?
        let revision: Int
    }

    private func loadForecast(for key: ForecastLoadKey) async {
        guard key == forecastLoadKey, !Task.isCancelled else { return }
        guard let query = key.query else { return }
        let force = forcedForecastKey == key
        if force { forcedForecastKey = nil }
        await forecastStore.load(query, force: force)
    }

    private var slotSurface: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("节次筛选", systemImage: "clock")
                    .font(.headline)
                Toggle(
                    "使用个人课表排除已有课程",
                    isOn: Binding(
                        get: { usesPersonalSchedule },
                        set: { enabled in
                            AppHaptics.selection()
                            if isForecast { forecastUsesPersonalSchedule = enabled }
                            else { model.setUsePersonalSchedule(enabled) }
                        }
                    )
                )
                .toggleStyle(.switch)
                .tint(theme.primary)

                slotSelectionControls

                LazyVGrid(columns: slotColumns, spacing: PlannerLayoutMetrics.slotSpacing) {
                    ForEach(model.slots) { slot in
                        slotButton(slot)
                    }
                }
            }
        }
    }

    private var slotSelectionControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                basicSlotButtons
                if !isForecast { skipPastPeriodsButton }
            }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6) {
                basicSlotButtons
                if !isForecast { skipPastPeriodsButton }
            }
        }
    }

    private var basicSlotButtons: some View {
        HStack(spacing: 6) {
            Button("选中空闲") {
                AppHaptics.impact()
                if isForecast { forecastSlotSelection = Set(model.slots.indices) }
                else { model.selectFreeSlots(excluding: elapsedSlots) }
            }
            Button("清空") {
                AppHaptics.impact()
                if isForecast { forecastSlotSelection = [] }
                else { model.clearSelectedSlots() }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private var skipPastPeriodsButton: some View {
        Toggle(model.localized("排除已过节次"), isOn: Binding(get: { skipsPastPeriods }, set: { enabled in
            if enabled { referenceDate = clock() }
            skipsPastPeriods = enabled
        }))
            .toggleStyle(.button)
            .controlSize(.small)
            .accessibilityIdentifier("planner.skip-past-periods")
    }

    private func slotButton(_ slot: SlotMetadata) -> some View {
        let busy = usesPersonalSchedule && busySlots.contains(slot.index)
        let elapsed = elapsedSlots.contains(slot.index)
        let selected = selectedSlots.contains(slot.index)
        return Button {
            AppHaptics.selection()
            if isForecast {
                var slots = forecastSlotSelection ?? model.selectedSlots
                if !slots.insert(slot.index).inserted { slots.remove(slot.index) }
                forecastSlotSelection = slots
            } else { model.toggleSlot(slot.index) }
        } label: {
            VStack(spacing: 3) {
                Text("第 \(slot.label) 节")
                    .font(.subheadline.bold())
                Text("\(slot.start)-\(slot.end)")
                    .font(.caption.monospacedDigit())
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(selected ? theme.onPrimary : (elapsed ? theme.secondaryText : theme.text))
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
        .disabled(busy || elapsed)
        .accessibilityHint(elapsed ? model.localized("排除已过节次")
                           : model.localized(busy ? "与当天个人课程冲突" : "切换此节次"))
    }

    private var todayCoursesSurface: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label(model.localized(isForecast ? "课程" : "当天课程"), systemImage: "calendar")
                    .font(.headline)
                if queryCourses.isEmpty {
                    emptyMessage("暂无本地课程，请在设置中获取/刷新个人课表")
                } else {
                    ForEach(Array(queryCourses.enumerated()), id: \.element.id) { index, course in
                        courseRow(course)
                        if index < queryCourses.count - 1 { Divider() }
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
        .modifier(CourseManagementModifier(course: course, date: queryDate))
    }

    @ViewBuilder
    private var buildingsSurface: some View {
        if !isForecast || !campusBuildings.isEmpty { buildingFilters }
    }

    private var buildingFilters: some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("教学楼", systemImage: "building.2")
                    .font(.headline)
                if campusBuildings.isEmpty {
                    emptyMessage("暂无教学楼，请先获取当天空教室")
                } else {
                    LazyVGrid(columns: buildingColumns, spacing: 8) {
                        ForEach(campusBuildings, id: \.self) { building in
                            let selected = selectedBuildings.contains(building)
                            Button {
                                AppHaptics.selection()
                                if isForecast {
                                    var selection = selectedBuildings
                                    if !selection.insert(building).inserted { selection.remove(building) }
                                    forecastBuildingSelection = selection
                                } else { model.toggleBuilding(building) }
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

    private func resultsSurface(rooms: [PlannerRoom], columnCount: Int) -> some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Label(model.localized("空教室结果"), systemImage: "checkmark.circle").font(.headline)
                    Spacer(minLength: 8)
                    if let source = resultSourceKey {
                        Text(model.localized(source))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(source == "真实数据" ? theme.primary : theme.secondaryText)
                    }
                }
                if isForecast, forecastLoading, forecast == nil {
                    ProgressView(model.localized("正在加载…")).controlSize(.small)
                } else if isForecast, forecast == nil {
                    emptyMessage("空教室预测暂不可用")
                } else if isForecast, let forecast, forecast.rooms.isEmpty || forecast.sampleDates.isEmpty {
                    emptyMessage("暂无预测数据")
                } else if !isForecast, todayClassrooms == nil {
                    emptyMessage(model.isRefreshingClassrooms(campusID: model.queryCampusID)
                                 ? "正在获取当天空教室…" : "暂无本地空教室数据")
                } else if selectedBuildings.isEmpty {
                    emptyMessage("请选择教学楼")
                } else if selectedSlots.isEmpty {
                    emptyMessage("请选择节次")
                } else {
                    if rooms.isEmpty {
                        emptyMessage("暂无匹配空教室")
                    } else if columnCount == 2 {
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

    private struct PlannerRoom: Identifiable {
        let id: String
        let name: String
        let size: Int?
    }

    private func classroomRow(_ room: PlannerRoom) -> some View {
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

    private func summarySurface(matchCount: Int?) -> some View {
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Label("查询概览", systemImage: "chart.bar")
                    .font(.headline)
                summaryItems(matchCount: matchCount)
            }
        }
    }

    @ViewBuilder
    private func summaryItems(matchCount: Int?) -> some View {
        let freeSlots = usesPersonalSchedule ? model.slots.count - busySlots.count : model.slots.count
        let values = [
            (isForecast ? "课程" : "当天课程", queryCourses.count),
            ("个人空闲节次", freeSlots),
            ("匹配教室", matchCount)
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

    private var selectedRanges: String { slotRanges(selectedSlots) }

    private func slotRanges(_ selection: Set<Int>) -> String {
        let slots = selection.sorted()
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
            let number = range.lowerBound == range.upperBound ? firstSlot.label : "\(firstSlot.label)-\(lastSlot.label)"
            let label = model.localizedFormat("第 %@ 节", number)
            return "\(label) \(firstSlot.start)-\(lastSlot.end)"
        }.joined(separator: " / ")
    }

}

/// Share the actual card width. Long translations and Dynamic Type can use
/// extra rows without pushing the last weekday out of the visible area.
private struct WeekdayStripLayout: Layout {
    var requiresWideCells = false
    private let gap: CGFloat = 2

    private func metrics(_ proposal: ProposedViewSize, _ subviews: Subviews)
        -> (size: CGSize, columns: Int, cell: CGSize) {
        let count = max(1, subviews.count)
        let ideal = subviews.reduce(requiresWideCells ? CGFloat(44) : 0) { max($0, $1.sizeThatFits(.unspecified).width) }
        let natural = (ideal + gap) * CGFloat(count) - gap
        let proposedWidth = proposal.width ?? natural
        let availableWidth = proposedWidth.isFinite ? max(0, proposedWidth) : natural
        let width = requiresWideCells ? max(availableWidth, natural) : availableWidth
        let capacity = requiresWideCells ? count : max(1, Int(min(CGFloat(count), (width + gap) / (ideal + gap))))
        let rows = (count + capacity - 1) / capacity
        let columns = (count + rows - 1) / rows
        let cellWidth = (width + gap) / CGFloat(columns) - gap
        let cellHeight = subviews.reduce(CGFloat.zero) {
            max($0, $1.sizeThatFits(.init(width: cellWidth, height: nil)).height)
        }
        return (CGSize(width: width, height: (cellHeight + gap) * CGFloat(rows) - gap),
                columns, CGSize(width: cellWidth, height: cellHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        metrics(proposal, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (_, columns, cell) = metrics(.init(bounds.size), subviews)
        for (index, view) in subviews.enumerated() {
            let row = index / columns
            let rowCount = min(columns, subviews.count - row * columns)
            let inset = CGFloat(columns - rowCount) * (cell.width + gap) / 2
            view.place(at: CGPoint(x: bounds.minX + inset + CGFloat(index % columns) * (cell.width + gap),
                                   y: bounds.minY + CGFloat(row) * (cell.height + gap)),
                       anchor: .topLeading, proposal: ProposedViewSize(cell))
        }
    }
}

enum PlannerWeekdayLabel {
    static func text(for day: CampusQueryDay, language: AppLanguage, compactChinese: Bool = false) -> String {
        guard day.offset > 0 else { return AppLocalization.string("今天", language: language) }
        let weekday = Calendar.shanghai.component(.weekday, from: day.date) - 1
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        if compactChinese && language.usesChineseDateFormatting { return names[weekday] }
        return AppLocalization.string("周" + names[weekday], language: language)
    }
}

enum PlannerPastPeriods {
    static func elapsed(in slots: [SlotMetadata], at date: Date) -> Set<Int> {
        let components = Calendar.shanghai.dateComponents([.hour, .minute], from: date)
        let currentMinute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        return Set(slots.compactMap { slot in
            guard let end = CalendarTimelineLogic.minute(of: slot.end), end <= currentMinute else { return nil }
            return slot.index
        })
    }

    static func nextEnd(in slots: [SlotMetadata], after date: Date) -> Date? {
        let start = Calendar.shanghai.startOfDay(for: date)
        return slots.compactMap { CalendarTimelineLogic.minute(of: $0.end) }
            .map { start.addingTimeInterval(Double($0 * 60)) }
            .filter { $0 > date }.min()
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
