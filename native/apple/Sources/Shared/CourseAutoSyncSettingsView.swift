import SwiftUI

struct CourseAutoSyncSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appTheme) private var theme
    @ObservedObject var scheduler: CourseSyncScheduler

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(model.localized("自动同步课程与作业"), systemImage: "arrow.triangle.2.circlepath")
                .font(.headline)

            Toggle(
                model.localized("进入应用时刷新"),
                isOn: Binding(
                    get: { scheduler.configuration.refreshOnAppLaunch },
                    set: { enabled in
                        AppHaptics.selection()
                        scheduler.updateConfiguration { $0.refreshOnAppLaunch = enabled }
                    }
                )
            )
            .toggleStyle(.switch)
            .tint(theme.primary)
            .accessibilityIdentifier("settings.course-sync.launch")
            .disabled(model.isSampleMode && !model.isReviewDemo)

            Toggle(
                model.localized("后台自动刷新"),
                isOn: Binding(
                    get: { scheduler.configuration.backgroundAutoRefreshEnabled },
                    set: { enabled in
                        AppHaptics.selection()
                        scheduler.updateConfiguration { $0.backgroundAutoRefreshEnabled = enabled }
                    }
                )
            )
            .toggleStyle(.switch)
            .tint(theme.primary)
            .accessibilityIdentifier("settings.course-sync.background")
            .disabled(model.isSampleMode && !model.isReviewDemo)

            Picker(
                model.localized("后台刷新间隔"),
                selection: Binding(
                    get: { scheduler.configuration.backgroundRefreshIntervalMinutes },
                    set: { minutes in
                        AppHaptics.selection()
                        scheduler.updateConfiguration { $0.backgroundRefreshIntervalMinutes = minutes }
                    }
                )
            ) {
                ForEach(CourseAutoSyncSettings.allowedBackgroundIntervals, id: \.self) { minutes in
                    Text(model.localizedFormat("%d 分钟", minutes)).tag(minutes)
                }
            }
            .accessibilityIdentifier("settings.course-sync.interval")
            .disabled(!scheduler.configuration.backgroundAutoRefreshEnabled || (model.isSampleMode && !model.isReviewDemo))

            Toggle(
                model.localized("临近截止日期时加快刷新"),
                isOn: Binding(
                    get: { scheduler.configuration.accelerateNearDeadline },
                    set: { enabled in
                        AppHaptics.selection()
                        scheduler.updateConfiguration { $0.accelerateNearDeadline = enabled }
                    }
                )
            )
            .toggleStyle(.switch)
            .tint(theme.primary)
            .accessibilityIdentifier("settings.course-sync.accelerate")
            .disabled(model.isSampleMode && !model.isReviewDemo)

            Text(model.localized("距离作业截止不足 24 小时时，自动加快为每 10 分钟刷新一次。"))
                .font(.caption)
                .foregroundStyle(theme.secondaryText)

            Toggle(
                model.localized("新作业通知"),
                isOn: Binding(
                    get: { scheduler.configuration.newAssignmentNotificationsEnabled },
                    set: { enabled in
                        AppHaptics.selection()
                        Task { await scheduler.setNewAssignmentNotificationsEnabled(enabled) }
                    }
                )
            )
            .toggleStyle(.switch)
            .tint(theme.primary)
            .accessibilityIdentifier("settings.course-sync.new-assignment-notify")
            .disabled(model.isSampleMode && !model.isReviewDemo)

            Text(model.localized("仅控制系统通知，不影响应用内新作业弹窗提醒。"))
                .font(.caption)
                .foregroundStyle(theme.secondaryText)

            HStack(spacing: 8) {
                Text(model.localized("系统通知权限"))
                    .foregroundStyle(theme.secondaryText)
                Spacer()
                Text(notificationAuthorizationText)
                    .foregroundStyle(
                        scheduler.notificationAuthorizationState == .denied
                            ? .red
                            : theme.secondaryText
                    )
            }
            .font(.caption)
            .accessibilityIdentifier("settings.course-sync.notification-auth-state")

            if scheduler.configuration.newAssignmentNotificationsEnabled,
               scheduler.notificationAuthorizationState == .notDetermined
            {
                Button(model.localized("申请通知权限")) {
                    Task { await scheduler.setNewAssignmentNotificationsEnabled(true) }
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("settings.course-sync.request-notification-auth")
            }

            if !scheduler.notificationStatusMessage.isEmpty {
                Text(model.localized(scheduler.notificationStatusMessage))
                    .font(.caption)
                    .foregroundStyle(
                        scheduler.notificationAuthorizationState == .denied
                            ? .red
                            : theme.secondaryText
                    )
                    .accessibilityIdentifier("settings.course-sync.notification-status")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(model.localized("上次成功同步"))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Text(lastSyncText)
                        .monospacedDigit()
                }
                .font(.callout)

                HStack {
                    Text(model.localized("教学云上次同步"))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Text(sourceSyncText(
                        date: scheduler.teachingCloudLastSuccessfulSyncAt,
                        state: scheduler.teachingCloudState
                    ))
                    .monospacedDigit()
                }
                .font(.caption)

                if model.qmplusEnabled || scheduler.qmplusLastSuccessfulSyncAt != nil {
                    HStack {
                        Text(model.localized("QMplus 上次同步"))
                            .foregroundStyle(theme.secondaryText)
                        Spacer()
                        Text(sourceSyncText(
                            date: scheduler.qmplusLastSuccessfulSyncAt,
                            state: scheduler.qmplusState
                        ))
                        .monospacedDigit()
                    }
                    .font(.caption)
                }

                HStack {
                    Text(model.localized("下次预计同步"))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Text(nextSyncText)
                        .monospacedDigit()
                }
                .font(.callout)

                if scheduler.hasNearDeadlineAcceleration {
                    Text(model.localized("当前有作业将在 24 小时内截止，已自动切换为每 10 分钟同步。"))
                        .font(.caption)
                        .foregroundStyle(theme.primary)
                }

                if scheduler.teachingCloudState.isPausedForAuthentication {
                    Text(model.localized("教学云后台同步已暂停，请确认账号密码或重新认证后恢复。"))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }

                if scheduler.qmplusState.isPausedForAuthentication {
                    HStack(spacing: 8) {
                        Text(model.localized(
                            scheduler.qmplusState.requiresMFA
                                ? "QMplus 需要完成 MFA 验证，后台同步已暂停。"
                                : "QMplus 登录已失效，后台同步已暂停。"
                        ))
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        Spacer()
                        Button(model.localized("重新连接")) {
                            model.qmplus.connect(sampleMode: model.isSampleMode)
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(.top, 2)

            Button {
                AppHaptics.impact()
                model.refreshCoursesAndAssignmentsNow()
            } label: {
                Label(
                    model.localized(scheduler.isSyncing ? "正在同步课程与作业…" : "立即同步课程与作业"),
                    systemImage: "arrow.clockwise"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(scheduler.isSyncing || model.isSampleMode)
            .accessibilityIdentifier("settings.course-sync.refresh-now")

            #if os(macOS)
            Text(model.localized("统一调度教学云与 QMplus。开启后台刷新后，教学云优先复用有效会话，过期时可静默重登；遇到密码错误、验证码或 MFA 会自动暂停。"))
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            #else
            Text(model.localized("统一调度教学云与 QMplus。后台刷新由 iOS 系统按电量与使用习惯安排，教学云会话过期时可静默重登；返回前台时会补刷 QMplus。"))
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            #endif
        }
        .task {
            guard !model.isSampleMode else { return }
            await scheduler.refreshNotificationAuthorization()
        }
    }

    private var notificationAuthorizationText: String {
        switch scheduler.notificationAuthorizationState {
        case .authorized:
            model.localized("已开启")
        case .denied:
            model.localized("已拒绝")
        case .notDetermined:
            model.localized("未授权")
        }
    }

    private func sourceSyncText(date: Date?, state: CourseSyncSourceState) -> String {
        let base = date.map {
            CourseSyncPolicy.formattedTimestamp($0, language: model.appLanguage)
        } ?? model.localized("暂无记录")
        switch state {
        case .ready:
            return base
        case .backingOff:
            return "\(base) · \(model.localized("将重试"))"
        case .pausedAuthExpired, .pausedMFARequired:
            return "\(base) · \(model.localized("已暂停"))"
        }
    }

    private var lastSyncText: String {
        guard let date = scheduler.lastSuccessfulSyncAt else {
            return model.localized("暂无记录")
        }
        return CourseSyncPolicy.formattedTimestamp(date, language: model.appLanguage)
    }

    private var nextSyncText: String {
        if scheduler.isSystemSleeping {
            return model.localized("系统休眠暂停")
        }
        if let date = scheduler.nextScheduledSyncAt {
            return CourseSyncPolicy.formattedTimestamp(date, language: model.appLanguage)
        }
        if scheduler.teachingCloudState.isPausedForAuthentication && scheduler.qmplusState.isPausedForAuthentication {
            return model.localized("等待重新认证")
        }
        return model.localized("未安排")
    }
}
