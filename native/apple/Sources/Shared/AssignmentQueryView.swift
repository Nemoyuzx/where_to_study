import SwiftUI

enum AssignmentQueryLogic {
    static func filtered(_ items: [AssignmentDeadlineItem], query: String, showsEnded: Bool, today: String) -> [AssignmentDeadlineItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            (showsEnded || item.deadlineDay >= today)
                && (needle.isEmpty || [item.title, item.courseName ?? "", item.status ?? "", item.displayDeadline, item.deadline]
                    .contains { $0.localizedCaseInsensitiveContains(needle) })
        }.sorted { ($0.deadlineDate ?? .distantFuture, $0.courseName ?? "", $0.title, $0.id, $0.courseID ?? "")
            < ($1.deadlineDate ?? .distantFuture, $1.courseName ?? "", $1.title, $1.id, $1.courseID ?? "") }
    }
}

struct PersonalAccountQueryButton: View {
    @EnvironmentObject private var model: AppModel

    let identifier: String

    var body: some View {
        Button {
            model.navigation.selectedSection = .settings
        } label: {
            Label(model.localized("前往个人账户"), systemImage: "person.crop.circle")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel(model.localized("前往个人账户"))
        .accessibilityHint(model.localized("打开设置中的个人账户"))
        .accessibilityIdentifier(identifier)
    }
}

@MainActor
final class AssignmentQuerySession: ObservableObject {
    @Published var query = ""
    @Published var showsEnded = false
}

struct AssignmentQueryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @ObservedObject var store: CalendarDeadlineStore
    @ObservedObject private var session: AssignmentQuerySession

    init(store: CalendarDeadlineStore, session: AssignmentQuerySession? = nil) {
        self.store = store
        self.session = session ?? AssignmentQuerySession()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(model.localized("课程作业 DDL")).font(.title2.bold())
                Spacer()
                Button {
                    Task { await store.loadAssignmentQuery(sampleMode: model.isSampleMode, force: true) }
                } label: { Label(model.localized("刷新"), systemImage: "arrow.clockwise") }
                    .disabled(store.isLoadingAssignmentQuery)
                    .accessibilityIdentifier("assignments.refresh")
            }
            TextField(model.localized("搜索课程或作业"), text: $session.query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("assignments.search")
            Toggle(model.localized("显示已截止作业"), isOn: $session.showsEnded)
            if model.isSampleMode {
                Label(model.localized("示例作业，未连接教学云"), systemImage: "info.circle")
                    .foregroundStyle(theme.secondaryText)
            }
            if store.isLoadingAssignmentQuery { ProgressView(model.localized("正在获取课程作业…")) }
            if !store.assignmentQueryError.isEmpty {
                Text(model.localized(store.assignmentQueryError)).foregroundStyle(theme.secondaryText)
                if store.assignmentQueryItems != nil {
                    Text(model.localized("当前展示上次成功获取的作业，请留意更新时间。"))
                        .font(.caption).foregroundStyle(theme.secondaryText)
                }
                PersonalAccountQueryButton(identifier: "assignments.account")
            }
            if let items = store.displayAssignmentQueryItems {
                let filtered = AssignmentQueryLogic.filtered(items, query: session.query, showsEnded: session.showsEnded,
                    today: StrictContractDateParser.string(from: .now))
                if filtered.isEmpty {
                    Text(model.localized("暂无符合条件的课程作业")).foregroundStyle(theme.secondaryText)
                }
                ForEach(filtered, id: \.teachingCloudDisplayID) { item in
                    Surface {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.title).font(.headline)
                            if let course = item.courseName { Text(course) }
                            Label(item.displayDeadline, systemImage: "calendar.badge.clock")
                            if let status = item.status { Text(model.localized(status)).font(.caption) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if let timestamp = store.assignmentQueryFetchedAt {
                Text(model.localized("更新时间") + "：" + timestamp).font(.caption).foregroundStyle(theme.secondaryText)
            }
            Text(model.localized("作业来自教学云，与日历共享缓存；提交状态和截止时间以教学云为准。"))
                .font(.caption).foregroundStyle(theme.secondaryText)
            Link(destination: CalendarDeadlineSources.assignments) {
                Label(model.localized("打开教学云平台"), systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel(model.localized("打开教学云平台"))
            .accessibilityHint(model.localized("在浏览器中打开教学云平台作业列表"))
            .accessibilityIdentifier("assignments.open-teaching-cloud")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queries.assignments")
    }
}

struct ExamQueryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(model.localized("考试安排")).font(.title2.bold())
                Spacer()
                Button { model.refreshSchedule() } label: {
                    Label(model.localized("刷新"), systemImage: "arrow.clockwise")
                }
                .disabled(model.isRefreshingSchedule || model.isSampleMode)
                .accessibilityIdentifier("exams.refresh")
            }
            if model.isSampleMode {
                Text(model.localized("示例考试，未连接学校服务")).foregroundStyle(theme.secondaryText)
            }
            if model.isRefreshingSchedule { ProgressView() }
            if let exams = model.schedule?.examSchedule {
                #if os(macOS)
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.localized("学期") + "：" + exams.termID)
                    ExamScheduleNotice(exams: exams)
                    if !exams.message.isEmpty { Text(model.localized(exams.message)).foregroundStyle(theme.secondaryText) }
                }
                #else
                Text(model.localized("学期") + "：" + exams.termID)
                if !exams.message.isEmpty { Text(model.localized(exams.message)).foregroundStyle(theme.secondaryText) }
                #endif
                if exams.items.isEmpty, exams.status != "failed" {
                    Text(model.localized("该学期暂无已公布考试安排")).foregroundStyle(theme.secondaryText)
                }
                ForEach(exams.items.sorted { ($0.date, $0.startTime, $0.name) < ($1.date, $1.startTime, $1.name) }) { exam in
                    Surface {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(exam.name).font(.headline)
                            Text(examTimeText(exam))
                            if !exam.room.isEmpty { Label(exam.room, systemImage: "mappin.and.ellipse") }
                            if !exam.seat.isEmpty { Text(model.localized("座位") + "：" + exam.seat) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text(model.localized("更新时间") + "：" + exams.fetchedAt).font(.caption).foregroundStyle(theme.secondaryText)
            } else {
                Text(model.localized("刷新课表后可查看学校公布的考试安排。"))
                    .foregroundStyle(theme.secondaryText)
            }
            if !model.statusMessage.isEmpty { Text(model.statusMessage).font(.caption).foregroundStyle(theme.secondaryText) }
            if !model.hasSavedPassword, !model.isSampleMode {
                PersonalAccountQueryButton(identifier: "exams.account")
            }
            Text(model.localized("考试与个人课表共享缓存，以学校公布的安排为准。"))
                .font(.caption).foregroundStyle(theme.secondaryText)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queries.exams")
    }

    private func examTimeText(_ exam: ExamArrangement) -> String {
        guard !exam.timeText.isEmpty else { return model.localized("考试时间待定") }
        #if os(macOS)
        if exam.isTimePending, !exam.timeText.contains("时间待定"),
           !exam.timeText.contains(model.localized("时间待定")) {
            return exam.timeText + " · " + model.localized("时间待定")
        }
        #endif
        return exam.timeText
    }
}
