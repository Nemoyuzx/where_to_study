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
    @State private var campusName = "西土城"
    @State private var category = ""
    @State private var search = ""
    @State private var onlyOpen = false
    @StateObject private var dateSelection: CampusQueryDateSelection
    @State private var selectedMinute: Int?

    private let client: CampusPublicDataClient
    private let clock: @Sendable () -> Date

    init(client: CampusPublicDataClient = .init(), dateSelection: CampusQueryDateSelection = .init(),
         clock: @escaping @Sendable () -> Date = Date.init) {
        self.client = client
        self.clock = clock
        _dateSelection = StateObject(wrappedValue: dateSelection)
    }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(model.localized("服务时间")).font(.title2.bold())
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                    Button { revision &+= 1 } label: {
                        Label(model.localized("刷新"), systemImage: "arrow.clockwise")
                    }
                    .disabled(loading || model.isSampleMode)
                    .accessibilityIdentifier("services.refresh")
                }
                if error || model.isSampleMode {
                    Text(model.localized("服务时间暂不可用"))
                        .foregroundStyle(theme.secondaryText)
                }
                if !model.isSampleMode, let snapshot, let serverDate = snapshot.serverDate, let receivedAt {
                    let now = serverDate.addingTimeInterval(max(0, clock().timeIntervalSince(receivedAt)))
                    let day = dateSelection.day(around: now, through: 6)
                    if let campus = snapshot.campuses.first(where: { $0.campus == campusName }) {
                        serviceContent(snapshot, campus: campus, day: day, now: now)
                    }
                }
                Link(model.localized("查看官网"), destination: CampusPublicDataClient.serviceHoursPage)
                    .buttonStyle(.bordered)
            }
        }
        .task(id: ServiceLoadKey(revision: revision, sampleMode: model.isSampleMode)) {
            guard !model.isSampleMode else { return }
            repeat {
                await loadServiceHours()
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
            } while !Task.isCancelled
        }
        .onAppear { campusName = model.selectedCampusName }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queries.services")
    }

    private struct ServiceLoadKey: Equatable {
        let revision: Int
        let sampleMode: Bool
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
        let categories = Array(Set(entries.map(\.category))).sorted()
        let selectedCategory = categories.contains(category) ? category : ""
        let components = Calendar.shanghai.dateComponents([.hour, .minute], from: now)
        let minute = selectedMinute ?? ((components.hour ?? 0) * 60 + (components.minute ?? 0))
        let holidays = Set(model.holidaysByYear.values.filter(HolidayDisplayLogic.isAuthoritativeRestDaySource)
            .flatMap(\.items).filter { $0.type == "holiday" }.map(\.date))
        let matches = entries.filter { CampusServiceHours.matches($0, campus: campus.campus, category: selectedCategory, query: search) }
            .map { entry in
                (entry, CampusServiceHours.estimate(entry, campus: campus.campus, snapshot: snapshot,
                    date: date, minute: minute, now: now, holidays: holidays, allowEstimates: !error))
            }
        let canFilter = matches.contains { $0.1.state != .pending }
        let visible = onlyOpen && canFilter ? matches.filter { $0.1.state == .open } : matches
        Surface {
            VStack(alignment: .leading, spacing: 12) {
                Picker(model.localized("校区"), selection: $campusName) {
                    Text(model.localized("西土城")).tag("西土城")
                    Text(model.localized("沙河")).tag("沙河")
                }
                .pickerStyle(.segmented)
                .background(ThemeSegmentedSurface())
                .onChange(of: campusName) { _ in category = "" }

                TextField(model.localized("搜索地点"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("services.search")
                Picker(model.localized("分类"), selection: Binding(get: { selectedCategory }, set: { category = $0 })) {
                    Text(model.localized("全部")).tag("")
                    ForEach(categories, id: \.self) { Text(model.localized($0)).tag($0) }
                }.pickerStyle(.menu)
                Picker(model.localized("查询日期"), selection: Binding(get: { day.id }, set: { dateSelection.date = $0 })) {
                    ForEach(CampusQueryDay.options(around: now, through: 6)) { option in
                        Text(option.label(language: model.appLanguage)).tag(option.id)
                    }
                }.pickerStyle(.menu)
                ViewThatFits(in: .horizontal) {
                    HStack { timePicker(date: date, minute: minute); nowButton(day: day) }
                    VStack(alignment: .leading) { timePicker(date: date, minute: minute); nowButton(day: day) }
                }
                Toggle(model.localized("仅看开放"), isOn: Binding(get: { onlyOpen && canFilter }, set: { onlyOpen = $0 }))
                    .disabled(!canFilter)
                Text(model.localized("按常规时段估算，以现场和学校通知为准。"))
                    .font(.caption).foregroundStyle(theme.secondaryText)
            }
        }
        if visible.isEmpty {
            Text(model.localized("暂无匹配地点")).foregroundStyle(theme.secondaryText)
        } else {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(visible, id: \.0.id) { row in
                    serviceRow(row.0, estimate: row.1, date: date)
                }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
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

    private func timePicker(date: Date, minute: Int) -> some View {
        DatePicker("\(model.localized("查询时间")) · \(model.localized("北京时间"))", selection: Binding(
            get: { Calendar.shanghai.startOfDay(for: date).addingTimeInterval(Double(minute) * 60) },
            set: { date in
                let components = Calendar.shanghai.dateComponents([.hour, .minute], from: date)
                selectedMinute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        ), displayedComponents: .hourAndMinute)
        .environment(\.timeZone, Calendar.shanghai.timeZone)
        .environment(\.calendar, .shanghai)
        .accessibilityIdentifier("services.query-time")
    }

    private func nowButton(day: CampusQueryDay) -> some View {
        Button(model.localized("当前时间")) { dateSelection.date = nil; selectedMinute = nil }
            .buttonStyle(.bordered)
            .disabled(day.offset == 0 && selectedMinute == nil)
    }

    private func serviceRow(_ entry: CampusServiceSnapshot.Entry, estimate: CampusServiceHours.Estimate, date: Date) -> some View {
        Surface {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.title).font(.headline)
                    Spacer(minLength: 10)
                    Text(model.localized(estimate.selfService ? "自助售卖" : estimate.state.titleKey)).font(.callout.weight(.semibold))
                        .foregroundStyle(estimate.state == .open ? theme.primary : theme.secondaryText)
                }
                Text("\(model.localized(entry.category)) · \(entry.subtitle)").font(.subheadline).foregroundStyle(theme.secondaryText)
                if entry.weekdaysOnly { Text(model.localized("仅工作日")).font(.caption) }
                if !entry.periods.isEmpty {
                    Text(model.localized("常规时段")).font(.subheadline.weight(.medium))
                    ForEach(Array(entry.periods.enumerated()), id: \.offset) { _, period in
                        Text([periodLabel(period), "\(period.start)–\(period.end)"].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption.monospacedDigit())
                    }
                }
                if let next = estimate.next {
                    let dateKey = StrictContractDateParser.string(from: date)
                    let time = next.date == dateKey ? next.time : "\(next.date) \(next.time)"
                    Text("\(model.localized(next.opens ? "开门" : "关门")) · \(time)")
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
