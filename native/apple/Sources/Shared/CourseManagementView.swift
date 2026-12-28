import SwiftUI

struct CourseDeletionControl: View {
    @EnvironmentObject private var model: AppModel
    let course: Course
    let date: Date
    var onDeleted: () -> Void = {}
    @State private var selectedScope: CourseDeletionScope?
    @State private var showingConfirmation = false
    @State private var showingFailure = false

    var body: some View {
        if !model.isSampleMode, !course.isExam, !course.isSharedSchedule {
            Menu {
                Button("仅删除本次课程", role: .destructive) { confirm(.occurrence) }
                Button("删除本学期整门课程", role: .destructive) { confirm(.course) }
            } label: {
                Label("删除课程", systemImage: "trash")
            }
            .accessibilityIdentifier("action.delete-course.\(course.id)")
            .confirmationDialog(
                model.localized(selectedScope == .course ? "删除本学期整门课程？" : "仅删除本次课程？"),
                isPresented: $showingConfirmation,
                titleVisibility: .visible
            ) {
                Button("确认删除", role: .destructive) {
                    guard let selectedScope else { return }
                    if model.deleteCourse(course, on: date, scope: selectedScope) {
                        onDeleted()
                    } else {
                        showingFailure = true
                    }
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text("仅修改此账号本学期的本地课表，刷新后仍保持，可在个人账户中恢复。不会退选学校课程、删除作业 DDL 或已导出的系统日历事件。")
            }
            .alert("操作未完成", isPresented: $showingFailure) {
                Button("完成", role: .cancel) { }
            } message: {
                Text(model.localized(model.statusMessage))
            }
        }
    }

    private func confirm(_ scope: CourseDeletionScope) {
        selectedScope = scope
        showingConfirmation = true
    }
}

struct CoursePeriodEndsSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    let course: Course

    var body: some View {
        let periods = course.periodEnds
        if !periods.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(model.localized("每节下课时间"))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("calendar.course.period-ends")
                ForEach(periods) { period in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(model.localizedFormat("第 %@ 节", period.slot.label))
                            .foregroundStyle(theme.secondaryText)
                        Text(period.slot.end)
                            .monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                        if let minutes = period.breakMinutes {
                            let label = model.localized("课间")
                            let duration = model.localizedFormat("%d 分钟", minutes)
                            Text(verbatim: "· \(label) \(duration)")
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("calendar.course.period-end.\(period.slot.label)")
                }
            }
        }
    }
}

/// Gives desktop timeline blocks and the planner the same editable detail as
/// the mobile calendar without changing their existing layout or data sources.
struct CourseManagementModifier: ViewModifier {
    @EnvironmentObject private var model: AppModel
    let course: Course
    let date: Date
    var allowsShareSelection = false
    var showsSelectionCheckmark = true
    @State private var showingDetail = false

    func body(content: Content) -> some View {
        Group {
            if allowsShareSelection {
                Button {
                    if model.toggleCalendarShareOccurrence(course, on: date) { return }
                    showingDetail = true
                } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .modifier(CalendarShareItemModifier(occurrence: model.calendarShareOccurrence(course, on: date),
                                                    showsCheckmark: showsSelectionCheckmark))
            } else {
                content.contentShape(Rectangle()).onTapGesture { showingDetail = true }
            }
        }
            .sheet(isPresented: $showingDetail) {
                VStack(alignment: .leading, spacing: 14) {
                    if course.isExam { Text(model.localized("考试")).font(.caption.bold()) }
                    Text(course.name).font(.title2.weight(.semibold))
                    if let source = course.sharedScheduleName {
                        Label(source, systemImage: "person.crop.circle")
                            .accessibilityLabel(ScheduleSharingCopy.sourceLabel(source, language: model.appLanguage))
                    }
                    Text(StrictContractDateParser.string(from: date))
                    Text(course.isExam && course.minuteInterval == nil ? model.localized("无时间") : course.timeRange)
                    CoursePeriodEndsSection(course: course)
                    Text(course.room)
                    Text(course.teacher)
                    if allowsShareSelection {
                        CalendarShareDetailButton(occurrence: model.calendarShareOccurrence(course, on: date)) { showingDetail = false }
                    }
                    CourseDeletionControl(course: course, date: date) { showingDetail = false }
                    HStack {
                        Spacer()
                        Button("完成") { showingDetail = false }
                    }
                }
                .padding(24)
                .frame(minWidth: 280)
                .environmentObject(model)
            }
    }
}
