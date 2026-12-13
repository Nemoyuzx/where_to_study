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
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var mode = Mode.send
    @State private var includesEntireTerm = true
    @State private var selectedIDs = Set<String>()
    @State private var copied = false
    @State private var qrPreview: (code: String, data: Data)?
    @State private var importText = ""
    @FocusState private var isImportTextFocused: Bool
    @State private var importedPayload: SharedSchedulePayload?
    @State private var importedName = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showingFilePicker = false
    @State private var pendingDeletion: ReceivedSchedule?
    @State private var error: ScheduleSharingError?

    private enum Mode: Hashable { case send, receive }

    private func text(_ chinese: String, _ english: String) -> String {
        ScheduleSharingCopy.text(model.appLanguage, chinese, english)
    }

    private var ownCourses: [Course] {
        (model.schedule?.courses ?? []).filter { !$0.isExam && !$0.isSharedSchedule }
    }

    private var exportResult: Result<String, Error> {
        Result {
            try ScheduleSharingCodec.export(schedule: model.schedule, selectedIDs: includesEntireTerm ? nil : selectedIDs)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker(text("课表分享", "Share schedule"), selection: $mode) {
                        Text(text("发送", "Send")).tag(Mode.send)
                        Text(text("接收", "Receive")).tag(Mode.receive)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("schedule-sharing.mode")
                    switch mode {
                    case .send: sendContent
                    case .receive: receiveContent
                    }
                }
                .padding(16)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("schedule-sharing.content")
            .background(theme.background)
            .navigationTitle(text("课表分享", "Share schedule"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(text("完成", "Done")) { dismiss() }
                        .accessibilityIdentifier("schedule-sharing.done")
                }
            }
        }
        .accessibilityIdentifier("screen.schedule-sharing")
        .task(id: selectedPhoto) { await importPhoto() }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: [.plainText]) { outcome in
            importFile(outcome)
        }
        .alert(text("无法完成操作", "Could not complete this action"), isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button(text("确定", "OK"), role: .cancel) {}
        } message: {
            Text(error?.title(model.appLanguage) ?? "")
        }
        .confirmationDialog(text("删除这份好友课表？", "Delete this shared schedule?"), isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button(text("删除", "Delete"), role: .destructive) {
                guard let pendingDeletion else { return }
                attempt { try model.deleteReceivedSchedule(pendingDeletion.id) }
                self.pendingDeletion = nil
            }
            Button(text("取消", "Cancel"), role: .cancel) {}
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 550, minHeight: 450, idealHeight: 680)
        #endif
    }

    @ViewBuilder
    private var sendContent: some View {
        if ownCourses.isEmpty {
            Text(ScheduleSharingError.unavailable.title(model.appLanguage)).foregroundStyle(theme.secondaryText)
        } else {
            Surface {
                VStack(alignment: .leading, spacing: 10) {
                    Picker(text("分享范围", "Share scope"), selection: $includesEntireTerm) {
                        Text(text("整学期", "Entire term")).tag(true)
                        Text(text("选择课程", "Select courses")).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("schedule-sharing.scope")
                    .onChange(of: includesEntireTerm) { _ in invalidateExportPreview() }
                    .onChange(of: model.schedule) { _ in invalidateExportPreview() }
                    if let start = model.schedule?.termStartDate {
                        Text("\(text("第一周周一", "First Monday")) · \(start)")
                            .font(.caption).foregroundStyle(theme.secondaryText)
                    }
                    if !includesEntireTerm {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(ownCourses) { course in
                                Toggle(isOn: Binding(get: { selectedIDs.contains(course.id) }, set: { selected in
                                    if selected { selectedIDs.insert(course.id) }
                                    else { selectedIDs.remove(course.id) }
                                    invalidateExportPreview()
                                })) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(course.name).font(.subheadline.weight(.semibold))
                                        Text([dayLabel(course.weekday), course.timeRange, course.room]
                                            .filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(theme.secondaryText)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            switch exportResult {
            case let .success(code):
                exportActions(code)
            case let .failure(failure):
                Text((failure as? ScheduleSharingError ?? .invalidFormat).title(model.appLanguage))
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }

    private func exportActions(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { shareTextButton(code); copyTextButton(code) }
                VStack(alignment: .leading, spacing: 8) { shareTextButton(code); copyTextButton(code) }
            }
            Button {
                Task { await generateQRCode(code) }
            } label: {
                Label(text("生成二维码", "Create QR code"), systemImage: "qrcode")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("schedule-sharing.generate-qr")
            if let qrPreview, qrPreview.code == code, let qrImage = qrImage(from: qrPreview.data) {
                VStack(alignment: .leading, spacing: 8) {
                    qrImage.resizable().interpolation(.none).scaledToFit()
                        .frame(maxWidth: 300)
                        .accessibilityLabel(text("课表二维码", "Schedule QR code"))
                    ShareLink(item: ScheduleQRShareAsset(data: qrPreview.data),
                              preview: SharePreview(text("课表二维码", "Schedule QR code"), image: qrImage)) {
                        Label(text("分享二维码", "Share QR code"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
            }
            DisclosureGroup(text("查看分享文本", "View sharing text")) {
                Text(code).font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shareTextButton(_ code: String) -> some View {
        ShareLink(item: code) {
            Label(text("系统分享", "Share text"), systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("schedule-sharing.send-text")
    }

    private func copyTextButton(_ code: String) -> some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(code, forType: .string)
            #else
            UIPasteboard.general.string = code
            copied = true
            #endif
        } label: {
            Label(copied ? text("已复制", "Copied") : text("复制文本", "Copy text"), systemImage: "doc.on.doc")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("schedule-sharing.copy-text")
    }

    @ViewBuilder
    private var receiveContent: some View {
        Surface {
            VStack(alignment: .leading, spacing: 10) {
                Text(text("导入课表", "Import a schedule")).font(.headline)
                TextEditor(text: $importText)
                    .font(.caption.monospaced())
                    .focused($isImportTextFocused)
                    .frame(minHeight: 76, idealHeight: 100, maxHeight: 130)
                    .border(theme.border)
                    .accessibilityLabel(text("课表分享文本", "Shared schedule text"))
                    .accessibilityIdentifier("schedule-sharing.import-text")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { importTextButtons }
                    VStack(alignment: .leading, spacing: 8) { importTextButtons }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { importFileButtons }
                    VStack(alignment: .leading, spacing: 8) { importFileButtons }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let importedPayload { importPreview(importedPayload) }
        savedSchedules
    }

    @ViewBuilder
    private var importTextButtons: some View {
        Button(text("预览文本", "Preview text")) { preview(text: importText) }
            .buttonStyle(.borderedProminent)
            .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("schedule-sharing.preview-text")
        Button {
            #if os(macOS)
            let contents = NSPasteboard.general.string(forType: .string)
            #else
            let contents = UIPasteboard.general.string
            #endif
            guard let contents else { error = .invalidFormat; return }
            preview(text: contents)
        } label: {
            Label(text("粘贴文本", "Paste text"), systemImage: "document.on.clipboard")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("schedule-sharing.paste-text")
    }

    @ViewBuilder
    private var importFileButtons: some View {
        let photoLabel = text("选取二维码图片", "Choose QR image")
        Button { showingFilePicker = true } label: {
            Label(text("选取文本文件", "Choose text file"), systemImage: "doc")
        }
        .buttonStyle(.bordered)
        PhotosPicker(selection: $selectedPhoto, matching: .images) {
            Label(photoLabel, systemImage: "photo")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("schedule-sharing.choose-qr")
    }

    private func importPreview(_ payload: SharedSchedulePayload) -> some View {
        Surface {
            VStack(alignment: .leading, spacing: 10) {
                Text(text("接收预览", "Import preview")).font(.headline)
                    .accessibilityIdentifier("schedule-sharing.import-preview")
                Text("\(text("第一周周一", "First Monday")) · \(payload.start)").font(.caption).foregroundStyle(theme.secondaryText)
                TextField(text("好友课表名称", "Name this schedule"), text: $importedName)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("schedule-sharing.import-name")
                receivedCourseList(payload.courses)
                HStack {
                    Button(text("保存好友课表", "Save shared schedule")) {
                        attempt {
                            try model.addReceivedSchedule(payload, name: importedName)
                            importedPayload = nil
                            importText = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled((try? ScheduleSharingCodec.name(importedName)) == nil)
                    .accessibilityIdentifier("schedule-sharing.save-import")
                    Button(text("取消", "Cancel")) { importedPayload = nil }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var savedSchedules: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("好友课表", "Shared schedules")).font(.headline)
            if !model.allowsReceivedSchedules || model.receivedSchedules.isEmpty {
                Text(text("暂无好友课表", "No shared schedules yet")).foregroundStyle(theme.secondaryText)
            } else {
                ForEach(model.receivedSchedules) { schedule in
                    Surface {
                        VStack(alignment: .leading, spacing: 8) {
                            NavigationLink {
                                ScrollView {
                                    receivedCourseList(schedule.payload.courses).padding(16)
                                }
                                .navigationTitle(schedule.name)
                            } label: {
                                Label(schedule.name, systemImage: "calendar")
                            }
                            .accessibilityIdentifier("schedule-sharing.saved-detail")
                            Text(schedule.payload.start).font(.caption).foregroundStyle(theme.secondaryText)
                            Toggle(text("叠加到个人日程", "Show on personal calendar"), isOn: Binding(
                                get: { model.receivedSchedules.first { $0.id == schedule.id }?.overlayEnabled ?? false },
                                set: { enabled in attempt { try model.setReceivedScheduleOverlay(schedule.id, enabled: enabled) } }
                            ))
                            .accessibilityIdentifier("schedule-sharing.show-overlay")
                            Button(role: .destructive) { pendingDeletion = schedule } label: {
                                Label(text("删除课表", "Delete schedule"), systemImage: "trash")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func receivedCourseList(_ courses: [SharedScheduleCourse]) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(Array(courses.enumerated()), id: \.offset) { _, course in
                VStack(alignment: .leading, spacing: 2) {
                    Text(course.n).font(.subheadline.weight(.semibold))
                    Text([dayLabel(course.d), course.period, course.r, course.t].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(theme.secondaryText)
                    Text("\(text("教学周", "Weeks")) · \(course.w.map(String.init).joined(separator: ", "))")
                        .font(.caption).foregroundStyle(theme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(theme.background, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func dayLabel(_ weekday: Int) -> String {
        let days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        return (1...7).contains(weekday) ? model.localized(days[weekday - 1]) : ""
    }

    private func invalidateExportPreview() {
        qrPreview = nil
        copied = false
    }

    private func generateQRCode(_ code: String) async {
        do {
            let data = try await Task.detached { try ScheduleSharingQR.generatePNG(for: code) }.value
            guard !Task.isCancelled, (try? exportResult.get()) == code else { return }
            qrPreview = (code, data)
        } catch { self.error = .qrTooLarge }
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
        importedPayload = payload
        importedName = text("好友课表", "Shared schedule")
    }

    private func attempt(_ operation: () throws -> Void) {
        do { try operation() }
        catch { self.error = error as? ScheduleSharingError ?? .invalidFormat }
    }
}

private struct ScheduleQRShareAsset: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
    }
}
