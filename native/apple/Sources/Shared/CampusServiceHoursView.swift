import SwiftUI

struct CampusQueryDay: Identifiable {
    let date: Date
    let offset: Int
    var id: String { StrictContractDateParser.string(from: date) }

    static func options(around now: Date, through maxOffset: Int) -> [Self] {
        let calendar = Calendar.shanghai
        let today = calendar.startOfDay(for: now)
        return (0...maxOffset).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { Self(date: $0, offset: offset) }
        }
    }

    func label(language: AppLanguage) -> String {
        switch offset {
        case 0: return "\(AppLocalization.string("今天", language: language)) · \(id)"
        case 1: return "\(AppLocalization.string("明天", language: language)) · \(id)"
        default: return id
        }
    }
}

@MainActor
final class CampusQueryDateSelection: ObservableObject {
    @Published var date: String?

    init(date: String? = nil) { self.date = date }

    func day(around now: Date, through maxOffset: Int) -> CampusQueryDay {
        let calendar = Calendar.shanghai
        let today = calendar.startOfDay(for: now)
        guard let date, let selected = StrictContractDateParser.date(from: date),
              let offset = calendar.dateComponents([.day], from: today, to: selected).day,
              (0...maxOffset).contains(offset) else { return .init(date: today, offset: 0) }
        return .init(date: selected, offset: offset)
    }
}

struct CampusServiceHoursView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @State private var snapshot: CampusServiceSnapshot?
    @State private var receivedAt: Date?
    @State private var error = false
    @State private var loading = false
    @State private var revision = 0
    @State private var minuteRevision = 0
    @State private var campusName = "西土城"
    @State private var category = ""
    @State private var search = ""
    @FocusState private var placeSearchFocused: Bool
    @State private var onlyOpen = false
    @StateObject private var dateSelection: CampusQueryDateSelection
    @ScaledMetric(relativeTo: .subheadline) private var websiteFontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .subheadline) private var websiteIconSize: CGFloat = 16

    private let client: CampusPublicDataClient
    private let clock: @Sendable () -> Date
    private let allowsSampleHours: Bool

    private var showsServiceHours: Bool { !model.isSampleMode || allowsSampleHours }

    init(client: CampusPublicDataClient = .init(), dateSelection: CampusQueryDateSelection = .init(),
         clock: @escaping @Sendable () -> Date = CampusServiceHours.monotonicDate, allowsSampleHours: Bool = false) {
        self.client = client
        self.clock = clock
        self.allowsSampleHours = allowsSampleHours
        _dateSelection = StateObject(wrappedValue: dateSelection)
    }

    var body: some View {
        let _ = minuteRevision
        let current = showsServiceHours ? snapshot : nil
        let campus = current?.campuses.first(where: { $0.campus == campusName })
        let serviceClock = ServiceClockKey(serverDate: current?.serverDate, receivedAt: receivedAt)
        VStack(alignment: .leading, spacing: 8) {
            header(campus: campus)
            if error || !showsServiceHours {
                Text(model.localized("服务时间暂不可用"))
                    .foregroundStyle(theme.secondaryText)
            }
            if let current, let campus, let now = serviceClock.projectedTime(localTime: clock()) {
                let day = dateSelection.day(around: now, through: 6)
                serviceContent(current, campus: campus, day: day, now: now)
            }
            Link(destination: CampusPublicDataClient.serviceHoursPage) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: websiteIconSize, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(model.localized("查看官网"))
                        .font(.system(size: websiteFontSize, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(theme.primaryOnSoftSurface)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(theme.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.localized("查看官网"))
            .accessibilityIdentifier("services.website")
        }
        .task(id: ServiceLoadKey(revision: revision, enabled: showsServiceHours)) {
            guard showsServiceHours else { return }
            repeat {
                await loadServiceHours()
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: serviceClock) {
            while !Task.isCancelled, let now = serviceClock.projectedTime(localTime: clock()) {
                do { try await Task.sleep(for: .seconds(CampusServiceHours.nextMinuteDelay(from: now))) } catch { return }
                guard !Task.isCancelled else { return }
                minuteRevision &+= 1
            }
        }
        .onAppear { campusName = model.selectedCampusName }
        .onChange(of: campusName) { _ in category = "" }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queries.services")
    }

    @ViewBuilder
    private func header(campus: CampusServiceSnapshot.Campus?) -> some View {
        let title = Text(model.localized("服务时间")).font(.title2.bold())
        if let campus {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title.fixedSize()
                    Spacer(minLength: 4)
                    headerFilters(campus: campus, controlSize: .small)
                        .padding(.trailing, 4)
                    refreshButton
                }
                VStack(alignment: .leading, spacing: 4) {
                    #if os(iOS)
                    let campusFilter = QueryFilterSegments(selection: $campusName,
                        options: ["西土城", "沙河"].map { ($0, model.localized($0)) },
                        label: model.localized("校区"), identifier: "services.campus")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            title.fixedSize()
                            Spacer(minLength: 4)
                            campusFilter.fixedSize(horizontal: true, vertical: false)
                            refreshButton
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                title
                                Spacer(minLength: 4)
                                refreshButton
                            }
                            campusFilter
                        }
                    }
                    QueryFilterSegments(selection: categorySelection(in: campus),
                        options: [("", model.localized("全部"))] + categories(in: campus).map { ($0, model.localized($0)) },
                        label: model.localized("分类"), identifier: "services.category",
                        layout: AnyLayout(ServiceHoursFlowLayout(horizontalSpacing: 2, verticalSpacing: 2)))
                    #else
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 4)
                        refreshButton
                    }
                    ViewThatFits(in: .horizontal) {
                        headerFilters(campus: campus, controlSize: .mini)
                        HStack(spacing: 6) {
                            campusPicker.pickerStyle(.segmented).background(ThemeSegmentedSurface())
                            categoryPicker(campus).pickerStyle(.menu)
                        }
                        .controlSize(.small)
                        VStack(alignment: .leading, spacing: 4) {
                            campusPicker.pickerStyle(.segmented).background(ThemeSegmentedSurface())
                            categoryPicker(campus).pickerStyle(.menu)
                        }
                        .controlSize(.small)
                    }
                    #endif
                }
            }
        } else {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 4)
                refreshButton
            }
        }
    }

    private func categories(in campus: CampusServiceSnapshot.Campus) -> [String] {
        Array(Set(campus.entries.map(\.category))).sorted()
    }

    private func activeCategory(in campus: CampusServiceSnapshot.Campus) -> String {
        categories(in: campus).contains(category) ? category : ""
    }

    private func categorySelection(in campus: CampusServiceSnapshot.Campus) -> Binding<String> {
        Binding(get: { activeCategory(in: campus) }, set: { category = $0 })
    }

    private func headerFilters(campus: CampusServiceSnapshot.Campus, controlSize: ControlSize) -> some View {
        HStack(spacing: 6) {
            campusPicker.pickerStyle(.segmented).background(ThemeSegmentedSurface())
            categoryPicker(campus).pickerStyle(.segmented).background(ThemeSegmentedSurface())
        }
        .controlSize(controlSize)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var campusPicker: some View {
        Picker(model.localized("校区"), selection: $campusName) {
            Text(model.localized("西土城")).tag("西土城")
            Text(model.localized("沙河")).tag("沙河")
        }
        .labelsHidden()
        .accessibilityIdentifier("services.campus")
    }

    private func categoryPicker(_ campus: CampusServiceSnapshot.Campus) -> some View {
        Picker(model.localized("分类"), selection: categorySelection(in: campus)) {
            Text(model.localized("全部")).tag("")
            ForEach(categories(in: campus), id: \.self) { Text(model.localized($0)).tag($0) }
        }
        .labelsHidden()
        .accessibilityIdentifier("services.category")
    }

    private var refreshButton: some View {
        Button { revision &+= 1 } label: {
            if loading { ProgressView().controlSize(.small) }
            else { Label(model.localized("刷新"), systemImage: "arrow.clockwise").labelStyle(.iconOnly) }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(loading || !showsServiceHours)
        .accessibilityLabel(model.localized("刷新"))
        .accessibilityIdentifier("services.refresh")
    }

    private struct ServiceLoadKey: Equatable {
        let revision: Int
        let enabled: Bool
    }

    private struct ServiceClockKey: Equatable {
        let serverDate: Date?
        let receivedAt: Date?

        func projectedTime(localTime: Date) -> Date? {
            guard let serverDate, let receivedAt else { return nil }
            return serverDate.addingTimeInterval(max(0, localTime.timeIntervalSince(receivedAt)))
        }
    }

    private func loadServiceHours() async {
        loading = true
        defer { loading = false }
        do {
            let value = try await client.serviceHours()
            try Task.checkCancellation()
            snapshot = value
            receivedAt = clock()
            error = false
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }

    @ViewBuilder
    private func serviceContent(_ snapshot: CampusServiceSnapshot, campus: CampusServiceSnapshot.Campus,
                                day: CampusQueryDay, now: Date) -> some View {
        let date = day.date
        let entries = campus.entries
        let selectedCategory = activeCategory(in: campus)
        let components = Calendar.shanghai.dateComponents([.hour, .minute], from: now)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let confirmed = model.holidaysByYear.values.filter(HolidayDisplayLogic.isUsable)
        let holidays = Set(confirmed.flatMap(\.items).filter { $0.type == "holiday" }.map(\.date))
        let confirmedYears = Set(confirmed.map(\.year))
        let year = Calendar.shanghai.component(.year, from: date)
        let holidayStatus = HolidayDisplayLogic.dayStatus(on: date, snapshot: model.holidaysByYear[year])
        let matches = entries.filter { CampusServiceHours.matches($0, campus: campus.campus, category: selectedCategory, query: search) }
            .map { entry in
                (entry, CampusServiceHours.estimate(entry, campus: campus.campus, snapshot: snapshot,
                    date: date, minute: minute, now: now, holidays: holidays,
                    confirmedHolidayYears: confirmedYears, allowEstimates: !error))
            }
        let canFilter = matches.contains { $0.1.state != .pending }
        let visible = onlyOpen && canFilter ? matches.filter { $0.1.state == .open } : matches
        let scale = CampusServiceHours.TimelineScale(campus: campus, matches: matches.map(\.0))
        Surface(contentPadding: 10) {
            VStack(alignment: .leading, spacing: 7) {
                let searchField = TextField(model.localized("搜索地点"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($placeSearchFocused)
                    .submitLabel(.search)
                    .onSubmit { placeSearchFocused = false }
                    .accessibilityIdentifier("services.search")
                let openFilter = Toggle(model.localized("仅看开放"),
                    isOn: Binding(get: { onlyOpen && canFilter }, set: { onlyOpen = $0 }))
                    .disabled(!canFilter)
                let dates = datePicker(day: day, now: now)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        searchField.frame(minWidth: 120)
                        dates.fixedSize()
                        openFilter.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { searchField.frame(minWidth: 120); openFilter.fixedSize() }
                            VStack(alignment: .leading, spacing: 5) { searchField; openFilter }
                        }
                        dates
                    }
                }
                Text(model.localized(holidayStatus == .unknown ? "节假日安排未确认，仅供参考" : "按常规时段估算，以现场和学校通知为准。"))
                    .font(.caption).foregroundStyle(theme.secondaryText)
            }
        }
        if visible.isEmpty {
            Text(model.localized("暂无匹配地点")).foregroundStyle(theme.secondaryText)
        } else {
            let periods = visible.flatMap { $0.0.periods(on: date) }
            if !periods.isEmpty {
                timelineLegend(periods: periods, selfService: visible.contains { $0.0.selfService }, minute: minute)
            }
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(visible, id: \.0.id) { row in
                    serviceRow(row.0, estimate: row.1, date: date, minute: minute, scale: scale)
                }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            if let link = CampusPublicDataClient.sourceLink(snapshot.source) {
                Link(model.localized("数据来源"), destination: link)
            }
            if let link = CampusPublicDataClient.sourceLink(snapshot.notices) {
                Link(model.localized("校内通知"), destination: link)
            }
            if let time = CourseListEvidence.qmplusShanghaiTime(snapshot.checkedAt) {
                Text("\(model.localized("更新时间")) · \(time) \(model.localized("北京时间"))")
                    .font(.caption).foregroundStyle(theme.secondaryText)
            }
            ForEach((snapshot.noticeReview?.candidates ?? []).filter {
                $0.applies(on: StrictContractDateParser.string(from: date), campus: campus.campus)
            }, id: \.url) { notice in
                if let link = CampusPublicDataClient.sourceLink(notice.url) {
                    Link(notice.title, destination: link)
                }
            }
        }
        .font(.callout)
        .task(id: Calendar.shanghai.component(.year, from: date)) {
            model.ensureHolidays(for: Calendar.shanghai.component(.year, from: date))
        }
    }

    private func datePicker(day: CampusQueryDay, now: Date) -> some View {
        Picker(model.localized("查询日期"), selection: Binding(get: { day.id }, set: { dateSelection.date = $0 })) {
            ForEach(CampusQueryDay.options(around: now, through: 6)) { option in
                Text(option.label(language: model.appLanguage)).tag(option.id)
            }
        }.pickerStyle(.menu)
    }

    private func timelineLegend(periods: [CampusServiceSnapshot.Period], selfService: Bool, minute: Int) -> some View {
        ServiceHoursFlowLayout(horizontalSpacing: 14, verticalSpacing: 6) {
            if periods.contains(where: { $0.meal != nil }) {
                legendItem("分餐供应", style: .meal)
            }
            if periods.contains(where: { $0.meal == nil }) {
                legendItem("连续开放", style: .continuous)
            }
            if selfService {
                legendItem("自助售卖", style: .selfService)
            }
            HStack(spacing: 5) {
                ServiceHoursLegendMark(style: .moment).accessibilityHidden(true)
                Text("\(model.localized("查询时间")) \(CampusServiceHours.clockText(minute)) · \(model.localized("北京时间"))")
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private func legendItem(_ key: String, style: ServiceHoursLegendMark.Style) -> some View {
        HStack(spacing: 5) {
            ServiceHoursLegendMark(style: style).accessibilityHidden(true)
            Text(model.localized(key))
        }
    }

    private func serviceRow(_ entry: CampusServiceSnapshot.Entry, estimate: CampusServiceHours.Estimate, date: Date,
                            minute: Int, scale: CampusServiceHours.TimelineScale) -> some View {
        let periods = entry.periods(on: date)
        let muted = estimate.state == .pending || !entry.serves(on: date)
        let stateKey = estimate.selfService ? "自助售卖" :
            estimate.state == .open && entry.selfService ? "常规营业" : estimate.state.titleKey
        return Surface(contentPadding: 10) {
            VStack(alignment: .leading, spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.title).font(.headline)
                        Spacer(minLength: 10)
                        stateLabel(stateKey, state: estimate.state)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title).font(.headline)
                        stateLabel(stateKey, state: estimate.state)
                    }
                }
                Text("\(model.localized(entry.category)) · \(entry.subtitle)").font(.caption).foregroundStyle(theme.secondaryText)
                if entry.weekdaysOnly { Text(model.localized("仅工作日")).font(.caption) }
                if !periods.isEmpty {
                    ServiceHoursTimeline(scale: scale, periods: periods, minute: minute,
                                         open: estimate.state == .open, muted: muted, selfService: entry.selfService)
                        .padding(.top, 3)
                    if muted {
                        Text(model.localized("常规时段")).font(.caption).foregroundStyle(theme.secondaryText)
                    }
                    ServiceHoursFlowLayout(horizontalSpacing: 14, verticalSpacing: 4) {
                        ForEach(Array(periods.enumerated()), id: \.offset) { _, period in
                            let active = !muted && estimate.state == .open && CampusServiceHours.isActive(period, minute: minute)
                            let label = periodLabel(period) ?? (entry.selfService ? model.localized("常规营业") : nil)
                            ServiceHoursPeriodLabel(label: label, period: period, active: active, muted: muted)
                        }
                    }
                }
                if let next = estimate.next {
                    let dateKey = StrictContractDateParser.string(from: date)
                    let time = next.date == dateKey ? next.time : "\(next.date) \(next.time)"
                    let action = entry.selfService ? (next.opens ? "转常规" : "转自助") : (next.opens ? "开门" : "关门")
                    Text("\(model.localized(action)) · \(time)")
                        .font(.caption.monospacedDigit()).foregroundStyle(theme.secondaryText)
                }
                if entry.reference { Text(model.localized("仅供参考")).font(.caption).foregroundStyle(theme.secondaryText) }
                if let note = entry.note { Text(note).font(.caption).foregroundStyle(theme.secondaryText) }
                if let source = entry.source {
                    if let url = CampusPublicDataClient.sourceLink(source.url) {
                        Link(source.label, destination: url).font(.caption)
                    } else { Text(source.label).font(.caption).foregroundStyle(theme.secondaryText) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func stateLabel(_ key: String, state: CampusServiceHours.State) -> some View {
        ServiceHoursStateLabel(text: model.localized(key), state: state)
    }

    private func periodLabel(_ period: CampusServiceSnapshot.Period) -> String? {
        let days = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        if let meal = period.meal { return model.localized(meal) }
        if let weekdays = period.days, !weekdays.isEmpty {
            return weekdays.map { model.localized(days[$0]) }
                .joined(separator: model.appLanguage.usesChineseDateFormatting ? "、" : ", ")
        }
        return period.label.map(model.localized)
    }
}

private struct ServiceHoursPalette {
    let meal: Color
    let continuous: Color
    let moment: Color

    init(dark: Bool) {
        meal = dark ? AppThemeColor(red: 101, green: 199, blue: 165).color : AppThemeColor(red: 34, green: 133, blue: 104).color
        continuous = dark ? AppThemeColor(red: 130, green: 177, blue: 236).color : AppThemeColor(red: 78, green: 128, blue: 189).color
        moment = dark ? AppThemeColor(red: 255, green: 180, blue: 109).color : AppThemeColor(red: 189, green: 91, blue: 35).color
    }

    func color(for period: CampusServiceSnapshot.Period) -> Color { period.meal == nil ? continuous : meal }
}

private struct ServiceHoursStateLabel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appTheme) private var theme
    let text: String
    let state: CampusServiceHours.State

    var body: some View {
        let palette = ServiceHoursPalette(dark: scheme == .dark)
        HStack(spacing: 5) {
            if state == .open { Circle().fill(palette.meal).frame(width: 6, height: 6).accessibilityHidden(true) }
            Text(text).font(.callout.weight(.semibold))
                .foregroundStyle(state == .open ? palette.meal : state == .pending ? palette.moment : theme.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ServiceHoursPeriodLabel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appTheme) private var theme
    let label: String?
    let period: CampusServiceSnapshot.Period
    let active: Bool
    let muted: Bool

    var body: some View {
        let tint = ServiceHoursPalette(dark: scheme == .dark).color(for: period)
        Text([label, "\(period.start)–\(period.end)"].compactMap { $0 }.joined(separator: " · "))
            .font((active ? Font.callout.weight(.semibold) : .callout).monospacedDigit())
            .foregroundStyle(active ? tint : muted ? theme.secondaryText : theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ServiceHoursLegendMark: View {
    enum Style { case meal, continuous, selfService, moment }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appTheme) private var theme
    let style: Style

    var body: some View {
        let palette = ServiceHoursPalette(dark: scheme == .dark)
        Canvas { context, size in
            let rect = CGRect(x: 1, y: 3, width: size.width - 2, height: size.height - 6)
            switch style {
            case .meal, .continuous:
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(style == .meal ? palette.meal : palette.continuous))
            case .selfService:
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(theme.secondaryText.opacity(0.14)))
                ServiceHoursTimeline.stripes(context, rect: rect, tint: theme.secondaryText.opacity(0.45))
            case .moment:
                let x = size.width / 2
                context.fill(Path(CGRect(x: x - 1, y: 4, width: 2, height: size.height - 5)), with: .color(palette.moment))
                context.fill(Path(ellipseIn: CGRect(x: x - 3, y: 0, width: 6, height: 6)), with: .color(palette.moment))
            }
        }
        .frame(width: 14, height: 14)
    }
}

private struct ServiceHoursTimeline: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .caption2) private var axisHeight: CGFloat = 15
    let scale: CampusServiceHours.TimelineScale
    let periods: [CampusServiceSnapshot.Period]
    let minute: Int
    let open: Bool
    let muted: Bool
    let selfService: Bool

    var body: some View {
        let palette = ServiceHoursPalette(dark: scheme == .dark)
        Canvas { context, size in
            let tickInset: CGFloat = 4
            let trackWidth = max(0, size.width - tickInset * 2)
            let track = CGRect(x: tickInset, y: axisHeight + 6, width: trackWidth, height: 14)
            func x(_ minute: Int) -> CGFloat { track.minX + track.width * scale.position(minute) }

            let trackPath = Path(roundedRect: track, cornerRadius: 5)
            context.fill(trackPath, with: .color(theme.secondaryText.opacity(0.14)))
            if selfService { Self.stripes(context, rect: track, tint: theme.secondaryText.opacity(muted ? 0.2 : 0.35)) }

            for tick in scale.ticks.dropFirst().dropLast() {
                context.fill(Path(CGRect(x: x(tick) - 0.5, y: track.minY, width: 1, height: track.height)), with: .color(theme.secondaryText.opacity(0.22)))
            }
            for period in periods {
                guard let start = CampusServiceHours.minute(period.start), let end = CampusServiceHours.minute(period.end) else { continue }
                let left = max(track.minX, x(start))
                let right = min(track.maxX, x(end))
                guard right > left else { continue }
                let active = open && !muted && CampusServiceHours.isActive(period, minute: minute)
                let tint = muted ? theme.secondaryText.opacity(0.45) : palette.color(for: period).opacity(active ? 1 : 0.75)
                context.fill(Path(roundedRect: CGRect(x: left, y: track.minY, width: right - left, height: track.height),
                                  cornerRadius: 4), with: .color(tint))
            }
            if scale.contains(minute) {
                let position = x(minute)
                let line = CGRect(x: position - 1, y: track.minY - 4, width: 2, height: track.height + 8)
                context.fill(Path(line.insetBy(dx: -0.6, dy: -0.6)), with: .color(theme.surface))
                context.fill(Path(line), with: .color(palette.moment))
                context.fill(Path(ellipseIn: CGRect(x: position - 3, y: track.minY - 7, width: 6, height: 6)), with: .color(palette.moment))
            }

            let labels = scale.ticks.map { tick in
                context.resolve(Text(CampusServiceHours.clockText(tick)).font(.caption2.monospacedDigit()).foregroundColor(theme.secondaryText))
            }
            let labelWidths = labels.map { Double($0.measure(in: size).width) }
            let indices = scale.tickLabelIndices(trackWidth: Double(trackWidth), labelWidths: labelWidths)
            for index in indices {
                let anchor: UnitPoint = index == 0 ? .topLeading : index == labels.count - 1 ? .topTrailing : .top
                context.draw(labels[index], at: CGPoint(x: x(scale.ticks[index]), y: 0), anchor: anchor)
            }
        }
        .frame(height: axisHeight + 25)
        .accessibilityHidden(true)
    }

    static func stripes(_ context: GraphicsContext, rect: CGRect, tint: Color) {
        var clipped = context
        clipped.clip(to: Path(roundedRect: rect, cornerRadius: 4))
        var path = Path()
        for x in stride(from: rect.minX - rect.height, to: rect.maxX, by: 6) {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
        }
        clipped.stroke(path, with: .color(tint), lineWidth: 2)
    }
}

private struct ServiceHoursFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let items = arrangement(width: bounds.width, subviews: subviews).items
        for (subview, item) in zip(subviews, items) {
            subview.place(at: CGPoint(x: bounds.minX + item.minX, y: bounds.minY + item.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(item.size))
        }
    }

    private func arrangement(width: CGFloat, subviews: Subviews) -> (size: CGSize, items: [CGRect]) {
        var items: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width > width ? subview.sizeThatFits(.init(width: width, height: nil)) : ideal
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            items.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), items)
    }
}
