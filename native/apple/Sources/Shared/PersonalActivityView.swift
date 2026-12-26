import SwiftUI

enum PersonalActivityPresentation: Identifiable {
    case add(Date)
    case view(PersonalActivity)

    var id: String {
        switch self {
        case .add(let date): "add-\(StrictContractDateParser.string(from: date))"
        case .view(let activity): activity.id.uuidString
        }
    }
}

struct AddPersonalActivityButton: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    var compact = false
    let action: () -> Void

    var body: some View {
        if model.allowsPersonalActivities {
            Button(action: action) {
                if compact {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(theme.primary.opacity(0.10), in: Circle())
                } else {
                    Label(model.localized("添加活动"), systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 9)
                        .frame(minHeight: 32)
                        .background(theme.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.primary)
            .accessibilityLabel(model.localized("添加活动"))
            .accessibilityIdentifier("calendar.activity.add")
        }
    }
}

struct PersonalActivityButton<Content: View>: View {
    @EnvironmentObject private var model: AppModel
    let activity: PersonalActivity
    let open: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        let occurrence = model.calendarShareOccurrence(activity)
        Button {
            if let occurrence, model.toggleCalendarShareOccurrence(occurrence) { return }
            open()
        } label: {
            content()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(CalendarShareItemModifier(occurrence: occurrence))
        .accessibilityLabel("\(activity.title), \(activity.timeRange ?? model.localized("全天"))")
        .accessibilityIdentifier("calendar.activity.item.\(activity.id.uuidString)")
    }
}

struct PersonalActivityRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    let activity: PersonalActivity
    let open: () -> Void

    var body: some View {
        PersonalActivityButton(activity: activity, open: open) {
            HStack(spacing: 9) {
                Image(systemName: "calendar")
                    .foregroundStyle(theme.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.title).font(.subheadline.weight(.semibold)).foregroundStyle(theme.text)
                    Text(activity.timeRange ?? model.localized("全天"))
                        .font(.caption.monospacedDigit()).foregroundStyle(theme.secondaryText)
                }
                Spacer(minLength: 8)
            }
            .padding(8)
            .background(theme.accentText.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct PersonalActivityTimelineBlock: View {
    @Environment(\.appTheme) private var theme
    let activity: PersonalActivity
    let width: CGFloat
    let height: CGFloat
    let compact: Bool
    let open: () -> Void

    var body: some View {
        PersonalActivityButton(activity: activity, open: open) {
            let shape = RoundedRectangle(cornerRadius: 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(activity.title)
                    .font(.system(size: compact ? 9 : 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if height >= 37, compact, width < 62,
                   let start = activity.startTime, let end = activity.endTime {
                    Text("\(start)\n\(end)")
                        .font(.system(size: 8, design: .monospaced))
                        .lineLimit(2)
                } else if height >= 26, let time = activity.timeRange {
                    Text(time).font(.system(size: compact ? 8 : 9, design: .monospaced)).lineLimit(1)
                }
            }
            .foregroundStyle(theme.text)
            .padding(compact ? 2 : 4)
            .frame(width: width, height: height, alignment: .topLeading)
            .background {
                shape.fill(theme.surface)
                    .overlay { shape.fill(theme.accentText.opacity(0.19)) }
            }
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1).fill(theme.accentText).frame(width: 2).allowsHitTesting(false)
            }
            .clipped()
        }
    }
}

struct PersonalActivitySheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private let activity: PersonalActivity?
    @State private var editing: Bool
    @State private var title: String
    @State private var date: Date
    @State private var allDay: Bool
    @State private var startTime: String
    @State private var endTime: String
    @State private var location: String
    @State private var notes: String
    @State private var error: String?
    @State private var confirmingDeletion = false

    init(_ presentation: PersonalActivityPresentation) {
        let initial: PersonalActivity?
        let selectedDay: Date
        switch presentation {
        case .add(let day):
            initial = nil
            selectedDay = day
        case .view(let value):
            initial = value
            selectedDay = StrictContractDateParser.date(from: value.date) ?? .now
        }
        activity = initial
        _editing = State(initialValue: initial == nil)
        _title = State(initialValue: initial?.title ?? "")
        _date = State(initialValue: min(max(Calendar.shanghai.startOfDay(for: selectedDay),
                                            PersonalActivity.validDates.lowerBound), PersonalActivity.validDates.upperBound))
        _allDay = State(initialValue: initial?.isAllDay ?? false)
        _startTime = State(initialValue: initial?.startTime ?? "09:00")
        _endTime = State(initialValue: initial?.endTime ?? "10:00")
        _location = State(initialValue: initial?.location ?? "")
        _notes = State(initialValue: initial?.notes ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(theme.border)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error {
                        Text(model.localized(error)).foregroundStyle(AppTheme.danger)
                            .accessibilityIdentifier("calendar.activity.error")
                    } else if model.personalActivityLoadFailed {
                        Text(model.localized("活动加载失败")).foregroundStyle(AppTheme.danger)
                    }
                    if editing {
                        fields
                        Text(model.localized("仅保存在本机"))
                            .font(.footnote).foregroundStyle(theme.secondaryText)
                    } else if let activity {
                        details(activity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
        }
        .foregroundStyle(theme.text)
        .background(theme.surface)
        .tint(theme.primary)
        .environment(\.locale, model.appLanguage.locale)
        .environment(\.timeZone, Calendar.shanghai.timeZone)
        .environment(\.calendar, Calendar.shanghai)
        #if os(macOS)
        .frame(width: 480, height: editing ? 540 : 380)
        #endif
        .onChange(of: title) { _ in error = nil }
        .onChange(of: date) { _ in error = nil }
        .onChange(of: allDay) { _ in error = nil }
        .onChange(of: startTime) { _ in error = nil }
        .onChange(of: endTime) { _ in error = nil }
        .onChange(of: location) { _ in error = nil }
        .onChange(of: notes) { _ in error = nil }
        .alert(model.localized("删除此活动？"), isPresented: $confirmingDeletion) {
            Button(model.localized("取消"), role: .cancel) {}
            Button(model.localized("确认删除"), role: .destructive) { delete() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar.activity.sheet")
    }

    private var header: some View {
        HStack {
            Button(model.localized("取消")) { dismiss() }
                .accessibilityIdentifier("calendar.activity.cancel")
            Spacer(minLength: 8)
            Text(model.localized(activity == nil ? "添加活动" : (editing ? "编辑活动" : "查看活动")))
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 8)
            if editing {
                Button(model.localized("保存"), action: save)
                    .fontWeight(.semibold)
                    .disabled(model.personalActivityLoadFailed)
                    .accessibilityIdentifier("calendar.activity.save")
            } else {
                Button(model.localized("编辑活动")) { editing = true }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("calendar.activity.edit")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 13) {
            field("活动名称", text: $title, identifier: "title")
            DatePicker(model.localized("日期"), selection: $date, in: PersonalActivity.validDates, displayedComponents: .date)
                .accessibilityIdentifier("calendar.activity.date")
            Toggle(model.localized("全天"), isOn: $allDay)
                .toggleStyle(.switch)
                .accessibilityIdentifier("calendar.activity.all-day")
            if !allDay {
                Text(model.localized("北京时间")).font(.caption).foregroundStyle(theme.secondaryText)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        timeField("开始时间", text: $startTime, identifier: "start")
                        timeField("结束时间", text: $endTime, identifier: "end")
                    }
                    VStack(spacing: 10) {
                        timeField("开始时间", text: $startTime, identifier: "start")
                        timeField("结束时间", text: $endTime, identifier: "end")
                    }
                }
            }
            field("地点", text: $location, identifier: "location")
            VStack(alignment: .leading, spacing: 5) {
                Text(model.localized("备注")).font(.subheadline.weight(.medium))
                TextField(model.localized("备注"), text: $notes, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(ThemeTextFieldStyle())
                    .accessibilityIdentifier("calendar.activity.notes")
            }
        }
    }

    private func field(_ key: String, text: Binding<String>, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(model.localized(key)).font(.subheadline.weight(.medium))
            TextField(model.localized(key), text: text)
                .textFieldStyle(ThemeTextFieldStyle())
                .accessibilityIdentifier("calendar.activity.\(identifier)")
        }
    }

    private func timeField(_ key: String, text: Binding<String>, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(model.localized(key)).font(.subheadline.weight(.medium))
            TextField("HH:mm", text: text)
                .monospacedDigit()
                .textFieldStyle(ThemeTextFieldStyle())
                .accessibilityLabel(model.localized(key))
                .accessibilityIdentifier("calendar.activity.\(identifier)")
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                #endif
        }
    }

    private func details(_ activity: PersonalActivity) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(activity.title).font(.title2.bold())
            Text("\(activity.date) · \(activity.timeRange ?? model.localized("全天"))")
                .monospacedDigit().foregroundStyle(theme.secondaryText)
            if !activity.location.isEmpty { Label(activity.location, systemImage: "mappin") }
            if !activity.notes.isEmpty { Text(activity.notes) }
            CalendarShareDetailButton(occurrence: model.calendarShareOccurrence(activity)) { dismiss() }
            Button(model.localized("删除活动"), role: .destructive) { confirmingDeletion = true }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("calendar.activity.delete")
        }
    }

    private func save() {
        do {
            try model.savePersonalActivity(PersonalActivity(
                id: activity?.id ?? UUID(), title: title, date: StrictContractDateParser.string(from: date),
                startTime: allDay ? nil : startTime, endTime: allDay ? nil : endTime,
                location: location, notes: notes
            ), editing: activity != nil)
            dismiss()
        } catch let validation as PersonalActivity.ValidationError {
            error = validation.rawValue
        } catch {
            self.error = "活动保存失败"
        }
    }

    private func delete() {
        guard let activity else { return }
        do {
            try model.deletePersonalActivity(id: activity.id)
            dismiss()
        } catch {
            self.error = "活动删除失败"
        }
    }
}
