import SwiftUI

extension ExamArrangement {
    var isTimePending: Bool { date.isEmpty || startTime.isEmpty || endTime.isEmpty }
}

extension ExamSchedule {
    var noticeTitleKey: String? {
        switch status {
        case "stale": return "考试安排使用缓存"
        case "failed": return "考试安排暂不可用"
        default: return items.contains(where: \.isTimePending) ? "部分考试时间待定" : nil
        }
    }
}

struct ExamScheduleNotice: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    let exams: ExamSchedule

    var body: some View {
        if let title = exams.noticeTitleKey {
            #if os(macOS)
            // The exam page already lists the individual entries and owns refresh.
            Label(model.localized(title), systemImage: "calendar.badge.exclamationmark")
                .font(.callout)
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("schedule.exam-status")
            #else
            disclosure(title: title)
            #endif
        }
    }

    #if os(iOS)
    private func disclosure(title: String) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                if !exams.message.isEmpty { Text(model.localized(exams.message)) }
                ForEach(exams.items.filter(\.isTimePending)) { exam in
                    Text(exam.name + " · " + model.localized("时间待定") + (exam.timeText.isEmpty ? "" : " · " + exam.timeText))
                }
                Button(model.localized("刷新课表和考试")) { model.refreshSchedule() }
                    .disabled(model.isRefreshingSchedule)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(model.localized(title), systemImage: "calendar.badge.exclamationmark")
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityIdentifier("schedule.exam-status")
    }
    #endif
}
