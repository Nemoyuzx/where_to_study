import SwiftUI

enum CalendarSharePresentation: String, Identifiable {
    case schedule, selected

    var id: Self { self }
}

struct CalendarShareSelectionBar: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    let share: () -> Void

    var body: some View {
        if model.calendarShareSelection.isActive {
            HStack(spacing: 8) {
                Text(copy("已选 {count} 项", "{count} selected").replacingOccurrences(of: "{count}", with: String(model.calendarShareSelection.occurrences.count)))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier("calendar.share-selection.count")
                Spacer(minLength: 0)
                Button { model.cancelCalendarShareSelection() } label: {
                    Text(copy("取消多选", "Cancel selection")).lineLimit(1).minimumScaleFactor(0.75)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("calendar.share-selection.cancel")
                Button(action: share) {
                    Text(copy("分享所选", "Share selected")).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(theme.onPrimary)
                }
                .buttonStyle(.borderedProminent)
                .tint(theme.primaryFill)
                .disabled(model.calendarShareSelection.occurrences.isEmpty)
                .accessibilityIdentifier("calendar.share-selection.share")
            }
            .font(.caption.weight(.semibold))
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(theme.text)
            .background(theme.surface)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calendar.share-selection")
        }
    }

    private func copy(_ chinese: String, _ english: String) -> String {
        ScheduleSharingCopy.text(model.appLanguage, chinese, english)
    }
}

struct CalendarShareItemModifier: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    let occurrence: CalendarShareOccurrence?
    var showsCheckmark = true
    @State private var recognizedLongPress = false

    func body(content: Content) -> some View {
        if let occurrence {
            let selected = model.calendarShareSelection.contains(occurrence.id)
            let actionLabel = selectionLabel(kind: occurrence.id.kind, selected: selected)
            content
                .contentShape(Rectangle())
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(theme.accent, lineWidth: 2.5)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selected && showsCheckmark {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.onPrimary)
                            .padding(4)
                            .background(theme.primaryFill, in: Circle())
                            .padding(2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .simultaneousGesture(selectionGesture(occurrence))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityAction(named: Text(actionLabel)) { changeSelection(occurrence) }
                .accessibilityIdentifier("calendar.share-selection.item.\(occurrence.id.sourceID).\(occurrence.id.date)")
                #if os(macOS)
                .contextMenu { Button(actionLabel) { changeSelection(occurrence) } }
                #endif
        } else {
            content
        }
    }

    private func selectionGesture(_ occurrence: CalendarShareOccurrence) -> some Gesture {
        LongPressGesture(minimumDuration: 0.5, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                if case .second(true, _) = value, !recognizedLongPress {
                    recognizedLongPress = true
                    model.beginCalendarShareSelectionFromLongPress(occurrence)
                    AppHaptics.selection()
                }
            }
            .onEnded { value in
                if case .second(true, _) = value {
                    if !recognizedLongPress {
                        model.beginCalendarShareSelectionFromLongPress(occurrence)
                        AppHaptics.selection()
                    }
                    model.endCalendarShareLongPress(occurrence)
                }
                recognizedLongPress = false
            }
    }

    private func selectionLabel(kind: CalendarShareOccurrence.Kind, selected: Bool) -> String {
        if !model.calendarShareSelection.isActive {
            return initialCalendarSelectionLabel(kind: kind, language: model.appLanguage)
        }
        return selected ? ScheduleSharingCopy.text(model.appLanguage, "已选择", "Selected")
            : ScheduleSharingCopy.text(model.appLanguage, "未选择", "Not selected")
    }

    private func changeSelection(_ occurrence: CalendarShareOccurrence) {
        if !model.toggleCalendarShareOccurrence(occurrence) { model.beginCalendarShareSelection(occurrence) }
        AppHaptics.selection()
    }
}

struct CalendarShareDetailButton: View {
    @EnvironmentObject private var model: AppModel
    let occurrence: CalendarShareOccurrence?
    var onSelected: () -> Void = {}

    var body: some View {
        if let occurrence {
            let selected = model.calendarShareSelection.contains(occurrence.id)
            Button {
                if !model.toggleCalendarShareOccurrence(occurrence) { model.beginCalendarShareSelection(occurrence) }
                AppHaptics.selection()
                onSelected()
            } label: {
                Label(model.calendarShareSelection.isActive
                      ? ScheduleSharingCopy.text(model.appLanguage, selected ? "已选择" : "未选择", selected ? "Selected" : "Not selected")
                      : initialCalendarSelectionLabel(kind: occurrence.id.kind, language: model.appLanguage),
                      systemImage: selected ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(.bordered)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("calendar.share-selection.detail.\(occurrence.id.sourceID).\(occurrence.id.date)")
        }
    }
}

private func initialCalendarSelectionLabel(kind: CalendarShareOccurrence.Kind, language: AppLanguage) -> String {
    if kind == .personalActivity { return AppLocalization.string("多选日程", language: language) }
    return ScheduleSharingCopy.text(language, "多选课程", "Select multiple courses")
}
