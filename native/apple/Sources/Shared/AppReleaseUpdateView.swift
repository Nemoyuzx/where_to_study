import SwiftUI

private enum AppReleaseLinks {
    static var prefersAppStore: Bool {
        #if os(macOS)
        QMplusCredentialBackend.current != .publicMacOS
        #else
        true
        #endif
    }
}

struct AppReleaseUpdateWindow: View {
    private struct Context: Equatable {
        let active: Bool
        let canPresentNotice: Bool
    }

    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @ObservedObject var updates: AppReleaseUpdateStore
    let scene: UUID
    let active: Bool
    let canPresentNotice: Bool

    private var context: Context { Context(active: active, canPresentNotice: canPresentNotice) }

    var body: some View {
        VStack(spacing: 0) {
            if active, canPresentNotice, let notice = updates.notice, notice.scene == scene {
                banner(notice.release)
                    .onAppear { updates.confirmNotice(for: scene, version: notice.release.version) }
            }
        }
        .onAppear { apply(context) }
        .onChange(of: context, perform: apply)
        .onDisappear { updates.updateScene(scene, active: false, canPresentNotice: false) }
    }

    private func apply(_ context: Context) {
        updates.updateScene(scene, active: context.active, canPresentNotice: context.canPresentNotice)
    }

    private func banner(_ release: AppReleaseUpdate) -> some View {
        let title = Label(
            model.localized("发现新版本") + " " + release.version.tag,
            systemImage: "arrow.up.circle"
        )
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(theme.text)
        .accessibilityElement(children: .combine)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title.fixedSize()
                Spacer(minLength: 0)
                actions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                actions
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceVariant, ignoresSafeAreaEdges: [])
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if AppReleaseLinks.prefersAppStore {
                Link(model.localized("前往应用商店"), destination: AppReleaseUpdateClient.appStore)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("action.release-update-store")
            } else {
                Link(model.localized("查看详情"), destination: AppReleaseUpdateClient.website)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("action.release-update-details")
            }
            Button {
                updates.dismissNotice(for: scene)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    #else
                    .frame(minWidth: 26, minHeight: 26)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.localized("关闭提示"))
            .accessibilityIdentifier("action.dismiss-release-update")
        }
        .controlSize(.small)
    }
}

struct AppReleaseUpdateSettings: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @ObservedObject var updates: AppReleaseUpdateStore
    let enabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !updates.installedVersionText.isEmpty {
                Text(model.localized("当前版本") + " " + updates.installedVersionText)
                    .font(.callout.weight(.semibold))
            }
            if enabled {
                Toggle(model.localized("自动检查更新"), isOn: Binding(
                    get: { updates.automaticEnabled },
                    set: { updates.setAutomaticEnabled($0) }
                ))
                .accessibilityIdentifier("settings.release-update-automatic")
                Text(model.localized("每天自动检查一次，仅获取公开版本信息。"))
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                Button {
                    updates.checkManually()
                } label: {
                    Label(model.localized("检查更新"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(updates.status == .checking)
                .accessibilityIdentifier("action.check-release-update")
                if let label = statusLabel {
                    Text(model.localized(label))
                        .font(.callout)
                        .foregroundStyle(theme.secondaryText)
                        .accessibilityIdentifier("settings.release-update-status")
                } else if let release = updates.latest {
                    releaseDetails(release)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { if enabled { updates.discardExpiredResults() } }
    }

    private var statusLabel: String? {
        switch updates.status {
        case .checking: "正在检查更新…"
        case .current: "已是最新版本"
        case .failed: "暂时无法检查更新"
        case .idle, .available: nil
        }
    }

    private func releaseDetails(_ release: AppReleaseUpdate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.localized("发现新版本") + " " + release.version.tag)
                .font(.callout.weight(.semibold))
                .accessibilityIdentifier("settings.release-update-version")
            if let summary = release.summary {
                Text(verbatim: summary)
                    .font(.callout)
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.release-update-summary")
            }
            if AppReleaseLinks.prefersAppStore {
                Link(destination: AppReleaseUpdateClient.appStore) {
                    Label(model.localized("前往应用商店"), systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("settings.release-update-store")
                Text(model.localized("商店可安装版本以应用商店为准。"))
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            Link(destination: AppReleaseUpdateClient.website) {
                Label(model.localized("查看更新说明"), systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("settings.release-update-notes")
        }
    }
}
