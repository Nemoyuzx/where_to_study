import SwiftUI

extension ExamArrangement {
    private var datePattern: String? {
        guard !date.isEmpty else { return nil }
        let parts = date.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) else {
            return NSRegularExpression.escapedPattern(for: date)
        }
        let year = NSRegularExpression.escapedPattern(for: String(parts[0]))
        let monthText = month < 10 ? "0?\(month)" : "\(month)"
        let dayText = day < 10 ? "0?\(day)" : "\(day)"
        return #"\#(year)(?:-\#(monthText)-\#(dayText)|/\#(monthText)/\#(dayText)|年\#(monthText)月\#(dayText)日?)(?![0-9])"#
    }

    private var rangePattern: String? {
        guard let start = AcademicTime.minute(startTime), let end = AcademicTime.minute(endTime), start < end else {
            return nil
        }
        let first = startTime.hasPrefix("0") ? "0?" + startTime.dropFirst() : startTime
        let last = endTime.hasPrefix("0") ? "0?" + endTime.dropFirst() : endTime
        return #"\#(first)(?:\s*[-~～–—至]\s*|\s+)\#(last)(?![0-9:])"#
    }

    // Preserve the snapshot text and remove only labels and values already
    // represented by the structured fields from its displayed/exported notes.
    var timeNote: String {
        let separators = CharacterSet(charactersIn: "·,，、;；\n")
        let edges = CharacterSet.whitespacesAndNewlines.union(separators).union(CharacterSet(charactersIn: "~～_:-–—：/／"))
        let emptyNote = edges.union(CharacterSet(charactersIn: ".。()（）"))
        let datePrefix = datePattern.map { "^" + $0 + #"(?:T(?=[0-9]))?"# }
        let rangePrefix = rangePattern.map { "^" + $0 }
        let placeholder = #"^(?:(?:考试|考試)?(?:时间待定|時間待定|日期待定|日期[和与或與](?:时间待定|時間待定))|待定|无时间|無時間|tbd|(?:exam\s+)?(?:time|date)\s+(?:pending|tbd)|no\s+time(?:\s+listed)?)(?=$|[\s~～·:：,，、;；/／–—()（）-])"#
        return timeText.components(separatedBy: separators).compactMap { part -> String? in
            var note = part.trimmingCharacters(in: edges)
            while !note.isEmpty {
                let previous = note
                if let datePrefix {
                    note = note.replacingOccurrences(of: datePrefix, with: "", options: .regularExpression)
                        .trimmingCharacters(in: edges)
                }
                if let rangePrefix {
                    note = note.replacingOccurrences(of: rangePrefix, with: "", options: .regularExpression)
                        .trimmingCharacters(in: edges)
                }
                note = note.replacingOccurrences(of: placeholder, with: "", options: [.regularExpression, .caseInsensitive])
                    .trimmingCharacters(in: edges)
                if note == previous { break }
            }
            return note.trimmingCharacters(in: emptyNote).isEmpty ? nil : note
        }.joined(separator: " · ")
    }

    func displayTime(language: AppLanguage) -> String {
        if let rangePattern {
            let original = timeText.trimmingCharacters(in: .whitespacesAndNewlines)
            let datePrefix = date.isEmpty ? "" : #"(?:\#(NSRegularExpression.escapedPattern(for: date))[ T]+)?"#
            if original.range(of: "^" + datePrefix + rangePattern + "$", options: .regularExpression) != nil {
                return date.isEmpty || original.hasPrefix(date) ? original : date + " " + original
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
