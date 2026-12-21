import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct ScheduleSharingView: View {
    let sharesSelectedOccurrences: Bool

    init(sharesSelectedOccurrences: Bool = false) {
        self.sharesSelectedOccurrences = sharesSelectedOccurrences
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var mode = Mode.share
    @State private var includesEntireTerm = true
    @State private var selectedIDs = Set<String>()
    @State private var copied = false
    @State private var showingAllCourses = false
    @State private var showingShareText = false
    @State private var qrPreview: (code: String, data: Data)?
    @State private var qrRequestID = UUID()
    @State private var importText = ""
    @FocusState private var isImportTextFocused: Bool
    @State private var importedPayload: SharedSchedulePayload?
    @State private var importedName = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showingFilePicker = false
    @State private var openedSchedule: ReceivedSchedule?
    @State private var pendingDeletion: ReceivedSchedule?
    @State private var error: ScheduleSharingError?

    private enum Mode: Hashable { case share, importSchedule, friends }

    private struct ScrollPage: Hashable {
        let mode: Mode
        let hasPreview: Bool
        let openedScheduleID: UUID?
    }

    private func text(_ chinese: String, _ english: String) -> String {
        ScheduleSharingCopy.text(model.appLanguage, chinese, english)
    }

    private func dynamicText(_ chinese: String, _ english: String) -> String {
        ScheduleSharingCopy.dynamicText(model.appLanguage, chinese, english)
    }

    private var ownCourses: [Course] {
        (model.schedule?.courses ?? []).filter { !$0.isExam && !$0.isSharedSchedule }
    }

    private var exportResult: Result<String, Error> {
        Result {
            if sharesSelectedOccurrences { return try model.calendarShareText() }
            return try ScheduleSharingCodec.export(schedule: model.schedule, selectedIDs: includesEntireTerm ? nil : selectedIDs)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                if openedSchedule == nil { modeStrip }
                if let error { errorBanner(error) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 5)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity)
            .background(theme.background)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let openedSchedule {
                        scheduleDetail(openedSchedule)
                    } else {
                        switch mode {
                        case .share: shareContent
                        case .importSchedule:
                            if let importedPayload { importPreview(importedPayload) }
                            else { importForm }
                        case .friends: friendsContent
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .id(ScrollPage(mode: mode, hasPreview: importedPayload != nil, openedScheduleID: openedSchedule?.id))
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("schedule-sharing.content")
        }
        .background(theme.background.ignoresSafeArea())
        .foregroundStyle(theme.text)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.schedule-sharing")
        .task(id: selectedPhoto) { await importPhoto() }
        .onChange(of: model.schedule) { schedule in
            selectedIDs.formIntersection((schedule?.courses ?? []).map(\.id))
            invalidateExportPreview()
        }
        .onChange(of: model.calendarShareSelection) { _ in
            if sharesSelectedOccurrences { invalidateExportPreview() }
        }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [.plainText]) { outcome in
            importFile(outcome)
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 550, minHeight: 450, idealHeight: 620)
        #endif
    }

    private var header: some View {
        HStack(spacing: 8) {
            if openedSchedule != nil {
                iconButton("chevron.left", label: text("返回好友", "Back to friends")) { openedSchedule = nil }
                    .accessibilityIdentifier("schedule-sharing.back")
            }
            Text(openedSchedule?.name ?? text("课表分享", "Schedule sharing"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            iconButton("xmark", label: text("关闭", "Close")) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("schedule-sharing.done")
        }
    }

    private func segmentBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 3, content: content)
            .padding(.horizontal, 3)
            .background {
                RoundedRectangle(cornerRadius: 11)
                    .fill(theme.primary.opacity(0.10))
                    .padding(.vertical, 3)
            }
            .accessibilityElement(children: .contain)
    }

    private var modeStrip: some View {
        segmentBar {
            segment(text("分享", "Share"), selected: mode == .share) { selectMode(.share) }
                .accessibilityIdentifier("schedule-sharing.mode.share")
            segment(text("导入", "Import"), selected: mode == .importSchedule) { selectMode(.importSchedule) }
                .accessibilityIdentifier("schedule-sharing.mode.import")
            segment(text("好友", "Friends"), selected: mode == .friends) { selectMode(.friends) }
                .accessibilityIdentifier("schedule-sharing.mode.friends")
        }
        .accessibilityIdentifier("schedule-sharing.mode")
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(SharingButtonStyle(foreground: selected ? theme.primary : theme.secondaryText,
                                       background: selected ? theme.elevated : .clear, radius: 8, touchInset: 6))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func selectMode(_ destination: Mode) {
        guard destination != mode else { return }
        isImportTextFocused = false
        pendingDeletion = nil
        error = nil
        mode = destination
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(theme.border.opacity(0.65))
                    .allowsHitTesting(false)
            }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(SharingButtonStyle(foreground: theme.secondaryText, background: theme.primary.opacity(0.09), radius: 9, touchInset: 6))
        .accessibilityLabel(label)
    }

    private var primaryAction: SharingButtonStyle {
        SharingButtonStyle(foreground: theme.onPrimary, background: theme.primaryFill, touchInset: 4)
    }

    private var secondaryAction: SharingButtonStyle {
        SharingButtonStyle(foreground: theme.primaryOnSoftSurface, background: theme.primary.opacity(0.10), touchInset: 4)
    }

    private var dangerAction: SharingButtonStyle {
        SharingButtonStyle(foreground: AppTheme.danger, background: AppTheme.danger.opacity(0.10), touchInset: 4)
    }

    private func status(_ title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func errorBanner(_ error: ScheduleSharingError) -> some View {
        HStack(spacing: 8) {
            status(error.title(model.appLanguage), icon: "exclamationmark.circle", tint: AppTheme.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("schedule-sharing.error")
            iconButton("xmark", label: text("清除提示", "Dismiss message")) { self.error = nil }
        }
        .padding(.leading, 12)
        .background(AppTheme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var shareContent: some View {
        if sharesSelectedOccurrences { selectedOccurrenceContent }
        else { standardShareContent }
    }

    @ViewBuilder
    private var selectedOccurrenceContent: some View {
        let selection = model.calendarShareSelection
        let result = exportResult
        panel {
            HStack {
                Text(text("已选日程", "Selected events")).font(.headline)
                Spacer(minLength: 0)
                Text(text("已选 {count} 项", "{count} selected").replacingOccurrences(of: "{count}", with: String(selection.occurrences.count)))
                    .font(.caption.monospacedDigit()).foregroundStyle(theme.secondaryText)
                    .accessibilityIdentifier("schedule-sharing.selection-count")
            }
            if selection.isCourseOnly, let start = model.schedule?.termStartDate { startDate(start) }
            switch result {
            case .success(let code): exportActions(code, allowsQR: selection.isCourseOnly)
            case .failure(let failure):
                status((failure as? ScheduleSharingError ?? .invalidFormat).title(model.appLanguage), icon: "exclamationmark.circle", tint: AppTheme.danger)
            }
        }
        if !selection.occurrences.isEmpty {
            panel {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(selection.orderedForSharing) { occurrence in
                        if let row = occurrence.course, selection.isCourseOnly {
                            courseSummary(row.n, details: [occurrence.id.date, row.period, row.t, row.r].filter { !$0.isEmpty }.joined(separator: " · "))
                        } else {
                            Text(occurrence.textLine(language: model.appLanguage))
                                .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        if case .success(let code) = result { shareTextPreview(code) }
    }

    @ViewBuilder
    private var standardShareContent: some View {
        let courses = ownCourses
        if courses.isEmpty {
            panel {
                status(ScheduleSharingError.unavailable.title(model.appLanguage), icon: "calendar", tint: theme.secondaryText)
            }
        } else {
            let count = includesEntireTerm ? courses.count : courses.filter { selectedIDs.contains($0.id) }.count
            let shareCode = count > 0 ? exportResult : nil
            panel {
                HStack(spacing: 8) {
                    Text(text("分享范围", "Share scope")).font(.headline)
                    Spacer(minLength: 0)
                    Text(includesEntireTerm ? courseCount(count) : dynamicText("已选 \(count) / \(courses.count)", "\(count) of \(courses.count) selected"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("schedule-sharing.selection-count")
                }
                segmentBar {
                    segment(text("整学期", "Entire term"), selected: includesEntireTerm) { selectScope(true) }
                        .accessibilityIdentifier("schedule-sharing.scope.entire-term")
                    segment(text("选择课程", "Select courses"), selected: !includesEntireTerm) { selectScope(false) }
                        .accessibilityIdentifier("schedule-sharing.scope.select-courses")
                }
                .accessibilityIdentifier("schedule-sharing.scope")
                Text(text("长按课程可多选分享", "Press and hold a course to select multiple events"))
                    .font(.caption).foregroundStyle(theme.secondaryText)
                if let start = model.schedule?.termStartDate { startDate(start) }
                if let shareCode {
                    switch shareCode {
                    case let .success(code): exportActions(code)
                    case let .failure(failure):
                        status((failure as? ScheduleSharingError ?? .invalidFormat).title(model.appLanguage),
                               icon: "exclamationmark.circle", tint: AppTheme.danger)
                    }
                } else {
                    Text(text("选择课程后即可分享", "Select courses to share"))
                        .font(.subheadline).foregroundStyle(theme.secondaryText)
                }
            }
            coursePicker(courses, selectionCount: count)
            if let shareCode, case let .success(code) = shareCode {
                shareTextPreview(code)
            }
        }
    }

    private func selectScope(_ entireTerm: Bool) {
        guard includesEntireTerm != entireTerm else { return }
        includesEntireTerm = entireTerm
        invalidateExportPreview()
    }

    private func coursePicker(_ courses: [Course], selectionCount: Int) -> some View {
        panel {
            HStack(spacing: 8) {
                Text(text("课程", "Courses")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !includesEntireTerm {
                    let allSelected = selectionCount == courses.count
                    Button {
                        selectedIDs = allSelected ? [] : Set(courses.map(\.id))
                        invalidateExportPreview()
                    } label: {
                        SharingActionLabel(allSelected ? text("清空选择", "Clear selection") : text("全选", "Select all"))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(secondaryAction)
                    .accessibilityIdentifier("schedule-sharing.select-all")
                }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                let visibleCourses = includesEntireTerm && !showingAllCourses ? Array(courses.prefix(3)) : courses
                ForEach(visibleCourses) { course in
                    if course.id != visibleCourses.first?.id { Divider().overlay(theme.border.opacity(0.55)) }
                    let details = [course.teacher, dayLabel(course.weekday), course.timeRange, course.room]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    if includesEntireTerm {
                        courseSummary(course.name, details: details)
                    } else {
                        courseSelection(course, details: details)
                    }
                }
            }
            if includesEntireTerm, courses.count > 3 {
                Button { showingAllCourses.toggle() } label: {
                    SharingActionLabel(showingAllCourses ? text("收起课程", "Show fewer courses")
                                : text("查看全部课程", "Show all courses"),
                                icon: showingAllCourses ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(secondaryAction)
            }
        }
    }

    private func courseSelection(_ course: Course, details: String) -> some View {
        let selected = selectedIDs.contains(course.id)
        return Button {
            if selected { selectedIDs.remove(course.id) }
            else { selectedIDs.insert(course.id) }
            invalidateExportPreview()
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? theme.primaryFill : theme.surfaceVariant)
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? .clear : theme.border) }
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(theme.onPrimary)
                        }
                    }
                    .frame(width: 23, height: 23)
                    .accessibilityHidden(true)
                courseSummary(course.name, details: details)
            }
        }
        .buttonStyle(SharingButtonStyle(foreground: theme.text, background: .clear))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("schedule-sharing.course.\(course.id)")
    }

    private func courseSummary(_ name: String, details: String, weeks: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.subheadline.weight(.semibold))
            if !details.isEmpty { Text(details).font(.caption).foregroundStyle(theme.secondaryText) }
            if let weeks { Text(weeks).font(.caption).foregroundStyle(theme.secondaryText) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func exportActions(_ code: String, allowsQR: Bool = true) -> some View {
        VStack(spacing: 0) {
            ShareLink(item: code) {
                SharingActionLabel(text("分享文本", "Share text"), icon: "square.and.arrow.up")
            }
            .buttonStyle(primaryAction)
            .accessibilityIdentifier("schedule-sharing.send-text")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { exportSecondaryActions(code, allowsQR: allowsQR) }
                VStack(spacing: 0) { exportSecondaryActions(code, allowsQR: allowsQR) }
            }
            if allowsQR, let qrPreview, qrPreview.code == code, let qrImage = qrImage(from: qrPreview.data) {
                qrImage.resizable().interpolation(.none).scaledToFit()
                    .frame(maxWidth: 360)
                    .padding(.vertical, 8)
                    .accessibilityLabel(text("课表二维码", "Schedule QR code"))
                    .accessibilityIdentifier("schedule-sharing.qr-image")
                ShareLink(item: ScheduleQRShareAsset(data: qrPreview.data),
                          preview: SharePreview(text("课表二维码", "Schedule QR code"), image: qrImage)) {
                    SharingActionLabel(text("分享二维码", "Share QR code"), icon: "square.and.arrow.up")
                }
                .buttonStyle(secondaryAction)
            }
        }
    }

    private func shareTextPreview(_ code: String) -> some View {
        VStack(spacing: 4) {
            Button { showingShareText.toggle() } label: {
                Label(text("查看分享文本", "View sharing text"),
                      systemImage: showingShareText ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(SharingButtonStyle(foreground: theme.secondaryText, background: .clear))
            .accessibilityAddTraits(showingShareText ? .isSelected : [])
            if showingShareText {
                Text(code).font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder
    private func exportSecondaryActions(_ code: String, allowsQR: Bool) -> some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(code, forType: .string)
            #else
            UIPasteboard.general.string = code
            copied = true
            #endif
        } label: {
            SharingActionLabel(copied ? text("已复制", "Copied") : text("复制文本", "Copy text"),
                        icon: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(secondaryAction)
        .accessibilityIdentifier("schedule-sharing.copy-text")
        if allowsQR {
            Button {
                Task { await generateQRCode(code) }
            } label: {
                SharingActionLabel(text("生成二维码", "Create QR"), icon: "qrcode")
            }
            .buttonStyle(secondaryAction)
            .accessibilityLabel(text("生成二维码", "Create QR code"))
            .accessibilityIdentifier("schedule-sharing.generate-qr")
        }
    }

    private var importForm: some View {
        panel {
            Text(text("导入课表", "Import a schedule")).font(.headline).accessibilityAddTraits(.isHeader)
            let placeholder = text("在此输入或粘贴分享文本", "Enter or paste shared schedule text")
            TextEditor(text: $importText)
                .font(.subheadline.monospaced())
                .scrollContentBackground(.hidden)
                .focused($isImportTextFocused)
                .padding(5)
                .frame(height: 98)
                .background(theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    if importText.isEmpty && !isImportTextFocused {
                        Text(placeholder).font(.subheadline).foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 10).padding(.vertical, 12)
                            .accessibilityHidden(true).allowsHitTesting(false)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isImportTextFocused ? theme.primary : theme.border)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel(text("课表分享文本", "Shared schedule text"))
                .accessibilityIdentifier("schedule-sharing.import-text")
            Button { preview(text: importText) } label: {
                SharingActionLabel(text("预览文本", "Preview text"), icon: "arrow.right")
            }
            .buttonStyle(primaryAction)
            .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("schedule-sharing.preview-text")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { importSources }
                VStack(spacing: 8) { importSources }
            }
        }
    }

    @ViewBuilder
    private var importSources: some View {
        Button {
            #if os(macOS)
            let contents = NSPasteboard.general.string(forType: .string)
            #else
            let contents = UIPasteboard.general.string
            #endif
            guard let contents else { error = .invalidFormat; return }
            preview(text: contents)
        } label: {
            SharingActionLabel(text("粘贴文本", "Paste text"), icon: "document.on.clipboard")
        }
        .buttonStyle(secondaryAction)
        .accessibilityIdentifier("schedule-sharing.paste-text")
        Button { showingFilePicker = true } label: {
            SharingActionLabel(text("文本文件", "Text file"), icon: "doc")
        }
        .buttonStyle(secondaryAction)
        .accessibilityIdentifier("schedule-sharing.choose-file")
        let photoLabel = text("二维码图片", "QR image")
        PhotosPicker(selection: $selectedPhoto, matching: .images) {
            SharingActionLabel(photoLabel, icon: "photo")
        }
        .buttonStyle(secondaryAction)
        .accessibilityIdentifier("schedule-sharing.choose-qr")
    }

    private func importPreview(_ payload: SharedSchedulePayload) -> some View {
        Group {
            panel {
                Text(text("导入预览", "Import preview")).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("schedule-sharing.import-preview")
                startDate(payload.start, count: payload.courses.count)
                VStack(alignment: .leading, spacing: 4) {
                    let nameLabel = text("好友课表名称", "Shared schedule name")
                    Text(nameLabel).font(.caption.weight(.semibold)).foregroundStyle(theme.secondaryText)
                    TextField(nameLabel, text: $importedName)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(theme.border).allowsHitTesting(false)
                        }
                        .accessibilityIdentifier("schedule-sharing.import-name")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { importPreviewActions(payload) }
                    VStack(spacing: 8) { importPreviewActions(payload) }
                }
            }
            panel { receivedCourseList(payload.courses) }
        }
    }

    @ViewBuilder
    private func importPreviewActions(_ payload: SharedSchedulePayload) -> some View {
        Button {
            attempt {
                try model.addReceivedSchedule(payload, name: importedName)
                importedPayload = nil
                importText = ""
                selectMode(.friends)
            }
        } label: {
            SharingActionLabel(text("保存好友课表", "Save shared schedule"), icon: "checkmark")
        }
        .buttonStyle(primaryAction)
        .disabled((try? ScheduleSharingCodec.name(importedName)) == nil)
        .accessibilityIdentifier("schedule-sharing.save-import")
        Button {
            importedPayload = nil
            error = nil
        } label: {
            SharingActionLabel(text("取消", "Cancel"))
        }
        .buttonStyle(secondaryAction)
        .accessibilityIdentifier("schedule-sharing.cancel-import")
    }

    private var friendsContent: some View {
        Group {
            if !model.allowsReceivedSchedules || model.receivedSchedules.isEmpty {
                panel {
                    status(text("暂无好友课表", "No shared schedules yet"), icon: "person.2", tint: theme.secondaryText)
                    Button { selectMode(.importSchedule) } label: {
                        SharingActionLabel(text("导入课表", "Import a schedule"), icon: "arrow.down.to.line")
                    }
                    .buttonStyle(secondaryAction)
                }
            } else {
                ForEach(model.receivedSchedules) { schedule in friendCard(schedule) }
            }
        }
    }

    private func friendCard(_ schedule: ReceivedSchedule) -> some View {
        panel {
            Button { openedSchedule = schedule } label: {
                HStack(spacing: 10) {
                    Image(systemName: "calendar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryOnSoftSurface)
                        .frame(width: 36, height: 36)
                        .background(theme.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(schedule.name).font(.headline)
                        startDate(schedule.payload.start, count: schedule.payload.courses.count)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                        .foregroundStyle(theme.secondaryText).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(SharingButtonStyle(foreground: theme.text, background: .clear))
            .accessibilityIdentifier("schedule-sharing.saved-detail")
            Divider().overlay(theme.border.opacity(0.55))
            Toggle(text("叠加到个人日程", "Show on personal calendar"), isOn: Binding(
                get: { model.receivedSchedules.first { $0.id == schedule.id }?.overlayEnabled ?? false },
                set: { enabled in attempt { try model.setReceivedScheduleOverlay(schedule.id, enabled: enabled) } }
            ))
            .toggleStyle(SharingSwitchStyle())
            .accessibilityIdentifier("schedule-sharing.show-overlay")
            if pendingDeletion?.id == schedule.id {
                deletionActions(schedule)
            } else {
                Button(role: .destructive) { pendingDeletion = schedule } label: {
                    SharingActionLabel(text("删除课表", "Delete schedule"), icon: "trash")
                }
                .buttonStyle(dangerAction)
                .accessibilityIdentifier("schedule-sharing.request-delete")
            }
        }
    }

    private func deletionActions(_ schedule: ReceivedSchedule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text("删除这份好友课表？", "Delete this shared schedule?"))
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { pendingDeletion = nil } label: { SharingActionLabel(text("取消", "Cancel")) }
                    .buttonStyle(secondaryAction)
                    .accessibilityIdentifier("schedule-sharing.cancel-delete")
                Button(role: .destructive) {
                    attempt {
                        try model.deleteReceivedSchedule(schedule.id)
                        pendingDeletion = nil
                    }
                } label: {
                    SharingActionLabel(text("删除", "Delete"), icon: "trash")
                }
                .buttonStyle(dangerAction)
                .accessibilityIdentifier("schedule-sharing.confirm-delete")
            }
        }
        .padding(10)
        .background(AppTheme.danger.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func scheduleDetail(_ schedule: ReceivedSchedule) -> some View {
        panel {
            startDate(schedule.payload.start, count: schedule.payload.courses.count)
            receivedCourseList(schedule.payload.courses)
        }
    }

    private func startDate(_ start: String, count: Int? = nil) -> some View {
        let details = [text("第一周周一", "First Monday"), start, count.map(courseCount)]
            .compactMap { $0 }.joined(separator: " · ")
        return Label {
            Text(details)
        } icon: {
            Image(systemName: "calendar").accessibilityHidden(true)
        }
        .font(.caption)
        .foregroundStyle(theme.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func courseCount(_ count: Int) -> String {
        dynamicText("\(count) 门课程", count == 1 ? "1 course" : "\(count) courses")
    }

    private func receivedCourseList(_ courses: [SharedScheduleCourse]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(courses.enumerated()), id: \.offset) { index, course in
                if index > 0 { Divider().overlay(theme.border.opacity(0.55)) }
                let details = [course.t, dayLabel(course.d), course.period, course.r].filter { !$0.isEmpty }.joined(separator: " · ")
                courseSummary(course.n, details: details,
                              weeks: "\(text("教学周", "Weeks")) · \(course.w.map(String.init).joined(separator: ", "))")
                    .accessibilityElement(children: .combine)
            }
        }
    }

    private func dayLabel(_ weekday: Int) -> String {
        let days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        return (1...7).contains(weekday) ? model.localized(days[weekday - 1]) : ""
    }

    private func invalidateExportPreview() {
        qrRequestID = UUID()
        qrPreview = nil
        if error == .qrTooLarge { error = nil }
        copied = false
    }

    private func generateQRCode(_ code: String) async {
        guard mode == .share, (try? exportResult.get()) == code else { return }
        let requestID = UUID()
        qrRequestID = requestID
        qrPreview = nil
        if error == .qrTooLarge { error = nil }
        do {
            let data = try await Task.detached { try ScheduleSharingQR.generatePNG(for: code) }.value
            guard !Task.isCancelled, qrRequestID == requestID, mode == .share, (try? exportResult.get()) == code else { return }
            qrPreview = (code, data)
        } catch {
            guard !Task.isCancelled, qrRequestID == requestID, mode == .share, (try? exportResult.get()) == code else { return }
            self.error = error as? ScheduleSharingError ?? .qrTooLarge
        }
    }

    private func qrImage(from data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map(Image.init(nsImage:))
        #else
        UIImage(data: data).map(Image.init(uiImage:))
        #endif
    }

    private func importPhoto() async {
        guard let photo = selectedPhoto else { return }
        do {
            guard let data = try await photo.loadTransferable(type: Data.self) else { throw ScheduleSharingError.unreadableFile }
            let payload = try await Task.detached { try ScheduleSharingQR.readPayload(from: data) }.value
            guard !Task.isCancelled, photo == selectedPhoto else { return }
            stage(payload)
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error as? ScheduleSharingError ?? .qrNotFound
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case let .success(url) = result else { return }
        Task {
            do {
                let code = try await Task.detached {
                    let hasScope = url.startAccessingSecurityScopedResource()
                    defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    let data = try file.read(upToCount: ScheduleSharingCodec.maximumBytes + 1) ?? Data()
                    guard data.count <= ScheduleSharingCodec.maximumBytes else { throw ScheduleSharingError.tooLarge }
                    guard let text = String(data: data, encoding: .utf8) else { throw ScheduleSharingError.unreadableFile }
                    return text
                }.value
                guard !Task.isCancelled else { return }
                preview(text: code)
            } catch { self.error = error as? ScheduleSharingError ?? .unreadableFile }
        }
    }

    private func preview(text: String) { attempt { stage(try ScheduleSharingCodec.decode(text)) } }

    private func stage(_ payload: SharedSchedulePayload) {
        isImportTextFocused = false
        error = nil
        mode = .importSchedule
        importedPayload = payload
        importedName = text("好友课表", "Shared schedule")
    }

    private func attempt(_ operation: () throws -> Void) {
        do {
            try operation()
            error = nil
        }
        catch { self.error = error as? ScheduleSharingError ?? .invalidFormat }
    }
}

private struct ScheduleQRShareAsset: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
    }
}

private struct SharingActionLabel: View {
    let title: String
    let icon: String?

    nonisolated init(_ title: String, icon: String? = nil) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).accessibilityHidden(true) }
            Text(title)
        }
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 36)
    }
}

private struct SharingButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.appTheme) private var theme
    let foreground: Color
    let background: Color
    var radius: CGFloat = 10
    // Keep the hit area outside the painted control, including when text wraps.
    var touchInset: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? foreground : theme.secondaryText)
            .background(isEnabled ? background : theme.surfaceVariant, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .fill(theme.text.opacity(configuration.isPressed ? 0.1 : 0))
                    .allowsHitTesting(false)
            }
            .padding(.vertical, touchInset)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

private struct SharingSwitchStyle: ToggleStyle {
    @Environment(\.appTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 10) {
                configuration.label.font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Capsule()
                    .fill(configuration.isOn ? theme.primaryFill : theme.surfaceVariant)
                    .overlay {
                        Capsule().strokeBorder(configuration.isOn ? .clear : theme.border)
                    }
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(configuration.isOn ? theme.onPrimary : theme.secondaryText)
                            .frame(width: 18, height: 18)
                            .padding(3)
                    }
                    .frame(width: 42, height: 24)
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(SharingButtonStyle(foreground: theme.text, background: .clear))
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}
