import SwiftUI

extension ExamArrangement {
    // The service sometimes sends only a range separator or repeats the date.
    // Keep the original value in the snapshot and filter placeholders at display time.
    var timeNote: String {
        var note = timeText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !date.isEmpty && note.hasPrefix(date) { note.removeFirst(date.count) }
        note = note.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "~～-–—·:：")))
        switch note.lowercased() {
        case "时间待定", "時間待定", "考试时间待定", "日期待定", "待定", "无时间", "無時間", "tbd", "time pending", "no time":
            return ""
        default: return note
        }
    }

    func displayTime(language: AppLanguage) -> String {
        if let start = AcademicTime.minute(startTime), let end = AcademicTime.minute(endTime), start < end {
            let original = timeText.trimmingCharacters(in: .whitespacesAndNewlines)
            if original.contains(startTime) && original.contains(endTime) {
                return date.isEmpty || original.contains(date) ? original : date + " " + original
            }
            let range = [date, startTime + "–" + endTime].filter { !$0.isEmpty }.joined(separator: " ")
            return timeNote.isEmpty ? range : range + " · " + timeNote
        }
        return [date, AppLocalization.string("无时间", language: language), timeNote]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension ExamSchedule {
    var noticeTitleKey: String? {
        switch status {
        case "stale": return "考试安排使用缓存"
        case "failed": return "考试安排暂不可用"
        default: return nil
        }
    }
}

struct ExamScheduleNotice: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    let exams: ExamSchedule

    var body: some View {
        if let title = exams.noticeTitleKey {
            // The exam page already lists the individual entries and owns refresh.
            Label(model.localized(title), systemImage: "calendar.badge.exclamationmark")
                .font(.callout)
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("schedule.exam-status")
        }
    }
}
