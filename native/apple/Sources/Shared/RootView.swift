import SwiftUI

#if os(iOS)
extension EnvironmentValues {
    @Entry var showsSampleModeInPageHeader = false
}
#endif

struct SampleModeIndicator: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingExplanation = false

    private var explanation: String { model.localized("示例数据 · 不连接北邮教务服务") }
    private var explanationEdge: Edge {
        #if os(macOS)
        .bottom
        #else
        .top
        #endif
    }

    var body: some View {
        Button {
            showingExplanation.toggle()
        } label: {
            Image(systemName: "eye")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.43, green: 0.25, blue: 0.03))
                .frame(width: 28, height: 26)
                .background(Color(red: 1, green: 0.9, blue: 0.69), in: RoundedRectangle(cornerRadius: 8))
                #if os(iOS)
                .frame(minHeight: 36)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(explanation)
        .accessibilityIdentifier("indicator.sample-mode")
        .help(explanation)
        .popover(isPresented: $showingExplanation, arrowEdge: explanationEdge) {
            #if os(iOS)
            if #available(iOS 16.4, *) {
                explanationText.presentationCompactAdaptation(.popover)
            } else {
                explanationText
            }
            #else
            explanationText
            #endif
        }
    }

    private var explanationText: some View {
        Text(explanation)
            .font(.subheadline)
            .padding(16)
            .frame(maxWidth: 260)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("indicator.sample-mode.explanation")
    }
}

enum AdaptiveHorizontalClass: Equatable {
    case compact
    case regular
}

enum PrimaryNavigationLayout: Equatable {
    case tabs
    case sidebar
}

enum CalendarPresentationLayout: Equatable {
    case compact
    case expanded
}

private struct PublicDeadlinePrewarmID: Equatable {
    let publicDeadlinesEnabled: Bool
    let sampleMode: Bool
    let isSceneActive: Bool
}

private struct CustomDeadlinePrewarmID: Equatable {
    let sourceURL: String?
    let sampleMode: Bool
    let isSceneActive: Bool
    let calendarYear: Int
}

private struct AssignmentDeadlinePrewarmID: Equatable {
    let account: String
    let credentialRevision: Int
    let scheduleFetchedAt: String?
    let sampleMode: Bool
    let isSceneActive: Bool
    let calendarYear: Int
}

private struct CourseStartupPrewarmID: Equatable {
    let account: String
    let credentialRevision: Int
    let sampleMode: Bool
    let isSceneActive: Bool
}

private struct AlmanacPrewarmID: Equatable {
    let date: String
    let enabled: Bool
    let isMonthMode: Bool
    let sampleMode: Bool
    let isSceneActive: Bool
}

private struct SampleCalendarPrewarmID: Equatable {
    let date: String
    let modeRawValue: String
    let sampleMode: Bool
}

enum AdaptiveLayoutPolicy {
    static let minimumSidebarWidth: CGFloat = 700
    static let minimumExpandedCalendarWidth: CGFloat = 760
    static let minimumTwoColumnWidth: CGFloat = 760

    static func primaryNavigation(
        width: CGFloat,
        horizontalClass: AdaptiveHorizontalClass,
        keepsPhoneTabs: Bool = false
    ) -> PrimaryNavigationLayout {
        if keepsPhoneTabs { return .tabs }
        return horizontalClass == .regular && width >= minimumSidebarWidth ? .sidebar : .tabs
    }

    static func calendarPresentation(
        width: CGFloat,
        horizontalClass: AdaptiveHorizontalClass
    ) -> CalendarPresentationLayout {
        guard horizontalClass == .regular else { return .compact }
        return width >= minimumExpandedCalendarWidth ? .expanded : .compact
    }

    static func contentColumnCount(width: CGFloat) -> Int {
        width >= minimumTwoColumnWidth ? 2 : 1
    }

    static func compactTabIdentity(languageRawValue _: String) -> String {
        "compact-tabs"
    }
}

@MainActor
final class PrimaryNavigationState: ObservableObject {
    @Published var selectedSection: AppSection = .planner
    init() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["WTS_QMPLUS_AUTH_TRACE_START_IN_SETTINGS"] == "1" { selectedSection = .settings }
        #endif
    }
}

@MainActor
final class CalendarModeDataServices {
    let dailyInfo = DailyInfoStore()
    let deadlines: CalendarDeadlineStore
    let teachingCloudCourses: TeachingCloudCourseStore
    let shuttle = ShuttleBusStore()
    let importantEvents = ImportantEventQueryStore()

    init() {
        let teachingCloud = UCloudAssignmentClient.shared
        deadlines = CalendarDeadlineStore(assignmentClient: teachingCloud)
        teachingCloudCourses = TeachingCloudCourseStore(client: teachingCloud)
    }
}

@MainActor
final class CalendarDataServices: ObservableObject {
    private let live = CalendarModeDataServices()
    private let sample = CalendarModeDataServices()

    func services(sampleMode: Bool) -> CalendarModeDataServices {
        sampleMode ? sample : live
    }

    func shuttleStore(sampleMode: Bool) -> ShuttleBusStore {
        services(sampleMode: sampleMode).shuttle
    }

    func prewarmInformationQueries(sampleMode: Bool) {
        let shuttle = shuttleStore(sampleMode: sampleMode)
        Task(priority: .utility) { [shuttle] in
            // Public deadlines already have their own root-level prewarm.
            // Only the shuttle was previously deferred until the query tab's
            // first frame, which made that navigation visibly data-bound.
            await shuttle.load(sampleMode: sampleMode)
        }
    }
}

struct RootView: View {
    private var theme: AppTheme { AppTheme(configuration: model.colorTheme) }
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: PrimaryNavigationState
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var newAssignmentNotices = NewAssignmentNoticeCenter.shared
    @State private var presentedAssignmentNotice: NewAssignmentNoticeCenter.Batch?
    @State private var dismissingAssignmentNotice = false
    @State private var assignmentNoticePresenterID = UUID()
    @State private var assignmentNoticePresenterVisible = false
    @StateObject private var teachingCalendarSession = TeachingCalendarSessionState()
    @StateObject private var calendarServices = CalendarDataServices()
    @State private var settingsSession = SettingsViewSession()
    @State private var coursesSession = CoursesViewSession()
    #if os(macOS)
    @State private var macSidebarVisibility: NavigationSplitViewVisibility = .all
    #endif
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isRegularSidebarExpanded = true
    #endif

    private var modeServices: CalendarModeDataServices {
        calendarServices.services(sampleMode: model.isSampleMode)
    }
    private var dailyInfo: DailyInfoStore { modeServices.dailyInfo }
    private var calendarDeadlines: CalendarDeadlineStore { modeServices.deadlines }

    var body: some View {
        VStack(spacing: 0) {
            AppReleaseUpdateWindow(
                updates: model.releaseUpdates,
                scene: model.releaseUpdateSceneID,
                active: scenePhase == .active && !model.isSampleMode && AppLaunchConfiguration.allowsReleaseUpdateRequests,
                canPresentNotice: selectedSection != .settings && presentedAssignmentNotice == nil
            )
            Group {
            #if os(macOS)
            splitNavigation
            #else
            GeometryReader { proxy in
                let horizontalClass = AdaptiveHorizontalClass(
                    horizontalSizeClass: horizontalSizeClass
                )
                switch AdaptiveLayoutPolicy.primaryNavigation(
                    width: proxy.size.width,
                    horizontalClass: horizontalClass,
                    keepsPhoneTabs: UIDevice.current.userInterfaceIdiom == .phone
                ) {
                case .sidebar:
                    regularNavigation
                case .tabs:
                    tabNavigation
                }
            }
            #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            await model.awaitInitialLocalData()
            guard !Task.isCancelled else { return }
            model.refreshScheduleAutomaticallyIfNeeded()
            model.refreshClassroomsIfNeeded()
            #if os(macOS)
            model.startDailyClassroomRefresh()
            #endif
            calendarServices.prewarmInformationQueries(sampleMode: model.isSampleMode)
        }
        .alert(model.localized("新作业提醒") + " (\(presentedAssignmentNotice?.totalCount ?? 0))", isPresented: Binding(
            get: { presentedAssignmentNotice != nil },
            set: { showing in
                if !showing {
                    dismissingAssignmentNotice = true
                    let id = presentedAssignmentNotice?.id
                    presentedAssignmentNotice = nil
                    newAssignmentNotices.acknowledge(owner: assignmentNoticePresenterID, batchID: id)
                    DispatchQueue.main.async {
                        dismissingAssignmentNotice = false
                        presentNextAssignmentNotice()
                    }
                }
            }
        ), presenting: presentedAssignmentNotice) { batch in
            let destination = NewAssignmentNotice.destination(for: batch.kind)
            Button(model.localized(destination.titleKey)) {
                coursesSession.selectedMode = destination
                selectSection(.courses)
            }
            Button(model.localized("确定"), role: .cancel) { }
        } message: { batch in
            Text(NewAssignmentNotice.preview(batch.items).map { item in
                [item.title, item.course, item.deadline ?? model.localized("未提供截止时间")]
                    .compactMap { $0 }.joined(separator: "\n")
            }.joined(separator: "\n\n") + (batch.totalCount > 8 ? "\n\n… +\(batch.totalCount - 8)" : ""))
        }
        .onReceive(newAssignmentNotices.$batches) { _ in requestAssignmentNoticeClaim() }
        .onReceive(newAssignmentNotices.$presentationRevision) { _ in requestAssignmentNoticeClaim() }
        .onReceive(model.qmplus.objectWillChange) { _ in requestAssignmentNoticeClaim() }
        .onAppear { assignmentNoticePresenterVisible = true; requestAssignmentNoticeClaim() }
        .onDisappear { assignmentNoticePresenterVisible = false; releaseAssignmentNoticeClaim() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { requestAssignmentNoticeClaim() } else { releaseAssignmentNoticeClaim() }
        }
        .task(id: PublicDeadlinePrewarmID(
            publicDeadlinesEnabled: model.hasEnabledBuiltInPublicDeadlines,
            sampleMode: model.isSampleMode,
            isSceneActive: scenePhase == .active
        )) {
            guard scenePhase == .active else { return }
            await calendarDeadlines.prewarmPublicIfNeeded(
                publicDeadlinesEnabled: model.hasEnabledBuiltInPublicDeadlines,
                sampleMode: model.isSampleMode
            )
        }
        .task(id: CustomDeadlinePrewarmID(
            sourceURL: model.customDeadlineSourceURL?.absoluteString,
            sampleMode: model.isSampleMode,
            isSceneActive: scenePhase == .active,
            calendarYear: Calendar.shanghai.component(
                .year,
                from: teachingCalendarSession.selectedDate
            )
        )) {
            guard scenePhase == .active,
                  let sourceURL = model.customDeadlineSourceURL
            else {
                if model.customDeadlineSourceURL == nil {
                    calendarDeadlines.clearCustomSource()
                }
                return
            }
            let dates = TeachingCalendarLogic.datesInYear(
                containing: teachingCalendarSession.selectedDate,
                calendar: .shanghai
            ).map { StrictContractDateParser.string(from: $0) }
            await calendarDeadlines.prewarmCustomIfNeeded(
                sourceURL: sourceURL,
                dates: dates,
                sampleMode: model.isSampleMode
            )
        }
        .task(id: CourseStartupPrewarmID(
            account: model.account,
            credentialRevision: model.assignmentCredentialRevision,
            sampleMode: model.isSampleMode,
            isSceneActive: scenePhase == .active
        )) {
            await model.awaitInitialLocalData()
            guard !Task.isCancelled, scenePhase == .active, !model.isSampleMode else { return }
            let account = model.account
            let revision = model.assignmentCredentialRevision
            let owner = "\(account)|\(revision)|false"
            let services = calendarServices.services(sampleMode: false)
            if model.hasSavedPassword {
                await TeachingCloudSyncDisplayRefresh.restore(
                    teachingCloudFailed: TeachingCloudSyncDisplayRefresh.hidesUnconfirmedSubmissionStatus(model.courseSync.teachingCloudState),
                    owner: owner, courses: services.teachingCloudCourses, deadlines: services.deadlines
                )
            }
            if model.qmplusEnabled {
                await model.qmplus.prepareCachedSnapshot()
            }
            guard !Task.isCancelled, scenePhase == .active, !model.isSampleMode,
                  account == model.account, revision == model.assignmentCredentialRevision else { return }
            await model.courseSync.triggerSync(.appLaunch)
            guard !Task.isCancelled, scenePhase == .active, !model.isSampleMode,
                  account == model.account, revision == model.assignmentCredentialRevision else { return }
            if model.hasSavedPassword {
                await TeachingCloudSyncDisplayRefresh.restore(
                    teachingCloudFailed: TeachingCloudSyncDisplayRefresh.hidesUnconfirmedSubmissionStatus(model.courseSync.teachingCloudState),
                    owner: owner, courses: services.teachingCloudCourses, deadlines: services.deadlines
                )
            }
        }
        .task(id: AssignmentDeadlinePrewarmID(
            account: model.account,
            credentialRevision: model.assignmentCredentialRevision,
            scheduleFetchedAt: model.schedule?.fetchedAt,
            sampleMode: model.isSampleMode,
            isSceneActive: scenePhase == .active,
            calendarYear: Calendar.shanghai.component(
                .year,
                from: teachingCalendarSession.selectedDate
            )
        )) {
            guard scenePhase == .active,
                  !model.isSampleMode,
                  !model.account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  model.schedule != nil
            else { return }
            let services = calendarServices.services(sampleMode: false)
            let owner = "\(model.account)|\(model.assignmentCredentialRevision)|false"
            await TeachingCloudSyncDisplayRefresh.restore(
                teachingCloudFailed: TeachingCloudSyncDisplayRefresh.hidesUnconfirmedSubmissionStatus(model.courseSync.teachingCloudState),
                owner: owner, courses: services.teachingCloudCourses, deadlines: calendarDeadlines
            )
        }
        .task(id: scenePhase == .active && !model.isSampleMode) {
            guard scenePhase == .active, !model.isSampleMode else { return }
            while !Task.isCancelled {
                model.ensureCurrentAndNextYearHolidays()
                let now = Date.now
                let calendar = Calendar.shanghai
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
                else { return }
                let delay = min(HolidayDefaults.retryInterval, max(1, tomorrow.timeIntervalSince(now)))
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
        .task(id: Calendar.shanghai.component(
            .year,
            from: teachingCalendarSession.selectedDate
        )) {
            await model.awaitInitialLocalData()
            guard !Task.isCancelled else { return }
            let selectedYear = Calendar.shanghai.component(
                .year,
                from: teachingCalendarSession.selectedDate
            )
            for year in (selectedYear - 1) ... (selectedYear + 1) {
                model.ensureHolidays(for: year)
            }
        }
        .task(id: AlmanacPrewarmID(
            date: StrictContractDateParser.string(from: teachingCalendarSession.selectedDate),
            enabled: model.almanacEnabled,
            isMonthMode: teachingCalendarSession.modeRawValue == "月",
            sampleMode: model.isSampleMode,
            isSceneActive: scenePhase == .active
        )) {
            guard scenePhase == .active,
                  model.almanacEnabled,
                  teachingCalendarSession.modeRawValue == "月"
            else { return }
            await dailyInfo.loadAlmanac(
                date: StrictContractDateParser.string(
                    from: teachingCalendarSession.selectedDate
                ),
                sampleMode: model.isSampleMode
            )
        }
        .task(id: SampleCalendarPrewarmID(
            date: StrictContractDateParser.string(from: teachingCalendarSession.selectedDate),
            modeRawValue: teachingCalendarSession.modeRawValue,
            sampleMode: model.isSampleMode
        )) {
            guard model.isSampleMode else { return }
            #if DEBUG
            if ProcessInfo.processInfo.environment["WHERE_TO_STUDY_UI_SKIP_SAMPLE_CALENDAR_EVENTS"] == "1" {
                return
            }
            #endif
            let dates = TeachingCalendarLogic.visibleDates(
                containing: teachingCalendarSession.selectedDate,
                modeRawValue: teachingCalendarSession.modeRawValue,
                calendar: .shanghai
            ).map { StrictContractDateParser.string(from: $0) }
            await calendarDeadlines.loadCalendarEvents(
                dates: dates,
                sampleMode: true,
                includesPublicDeadlines: model.hasEnabledBuiltInPublicDeadlines,
                customSourceURL: nil
            )
        }
        .onChange(of: scenePhase) { phase in
            #if os(iOS) || os(macOS)
            if phase != .active { settingsSession.languageTransition.finishImmediately() }
            #endif
            #if os(iOS)
            if !model.isSampleMode {
                model.courseSync.handleForegroundStateChanged(isForeground: phase == .active)
            }
            #endif
            if phase == .active {
                model.reloadPersonalActivities()
                model.refreshClassroomsIfNeeded()
                model.refreshDailyCourseNotificationAuthorization()
                if !model.isSampleMode {
                    Task { await model.courseSync.refreshNotificationAuthorization() }
                }
            }
        }
        .onReceive(model.courseSync.$teachingCloudSyncRevision.dropFirst()) { _ in
            guard !model.isSampleMode else { return }
            let owner = "\(model.account)|\(model.assignmentCredentialRevision)|false"
            let services = calendarServices.services(sampleMode: false)
            let teachingCloudFailed = TeachingCloudSyncDisplayRefresh.hidesUnconfirmedSubmissionStatus(
                model.courseSync.teachingCloudState
            )
            Task {
                await TeachingCloudSyncDisplayRefresh.restore(
                    teachingCloudFailed: teachingCloudFailed,
                    owner: owner,
                    courses: services.teachingCloudCourses,
                    deadlines: services.deadlines
                )
            }
        }
        .onChange(of: model.account) { _ in
            requestAssignmentNoticeClaim()
            calendarDeadlines.clearAssignments()
            modeServices.teachingCloudCourses.invalidate()
        }
        .onChange(of: model.assignmentCredentialRevision) { _ in
            requestAssignmentNoticeClaim()
            calendarDeadlines.clearAssignments()
            modeServices.teachingCloudCourses.invalidate()
        }
        .onChange(of: model.courseDataClearRevision) { _ in
            requestAssignmentNoticeClaim()
            calendarDeadlines.clearAssignments()
            modeServices.teachingCloudCourses.invalidate()
            coursesSession.reset()
        }
        .onChange(of: model.isSampleMode) { sampleMode in
            if sampleMode { releaseAssignmentNoticeClaim() } else { requestAssignmentNoticeClaim() }
            coursesSession.dismissDetails()
            // Live and built-in sample data use separate stores so an in-flight
            // live request can never overwrite the sample-mode query page (or
            // vice versa) when the runtime mode changes.
            calendarServices.prewarmInformationQueries(sampleMode: sampleMode)
        }
        .onChange(of: navigation.selectedSection) { section in
            if section != .settings { settingsSession.dismissPresentations() }
            if section != .courses { coursesSession.dismissDetails() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppKeyboardCommandNotification.name)) {
            notification in
            guard let action = AppKeyboardCommandNotification.action(from: notification) else { return }
            if action == .dismissOverlay || selectedSection == .calendar {
                if let targetMode = action.targetCalendarModeRawValue {
                    Task { @MainActor in
                        await teachingCalendarSession.requestModeChange(to: targetMode)
                    }
                } else {
                    withAnimation(TeachingCalendarNavigationMotion.pageAnimation) {
                        teachingCalendarSession.applyKeyboardAction(action)
                    }
                }
            }
        }
        .background { SettingsPresentationHost(session: settingsSession) }
        .background { QMplusConnectionPresentationHost(store: model.qmplus) }
        .background {
            CourseCatalogDetailPresentationHost(session: coursesSession,
                teachingCloud: modeServices.teachingCloudCourses, assignments: calendarDeadlines, qmplus: model.qmplus)
        }
        .windowModalOverlayHost()
        #if DEBUG && os(iOS)
        .background {
            if (AppLaunchConfiguration.isUITesting || AppLaunchConfiguration.isReviewDemo),
               ProcessInfo.processInfo.arguments.contains("--ui-test-language-geometry") {
                LanguageLayoutFrameProbe(language: model.appLanguage)
            }
        }
        #endif
        .environmentObject(dailyInfo)
        .environmentObject(calendarDeadlines)
        .environmentObject(coursesSession)
        .environmentObject(modeServices.teachingCloudCourses)
        .environmentObject(model.qmplus)
        .environment(\.appTheme, theme)
        .tint(theme.configuration.preset == .default ? nil : theme.primary)
        .foregroundStyle(theme.text)
        .background(theme.background.ignoresSafeArea())
        #if os(iOS)
        .toolbarBackground(theme.configuration.preset == .default ? AnyShapeStyle(.bar) : AnyShapeStyle(theme.surfaceVariant),
                           for: .navigationBar, .tabBar)
        .toolbarBackground(theme.configuration.preset == .default ? .automatic : .visible,
                           for: .navigationBar, .tabBar)
        #endif
    }

    private func requestAssignmentNoticeClaim() {
        // Published sends before its value is stored. Claim after that write;
        // all windows then arbitrate against the same MainActor-owned queue.
        DispatchQueue.main.async { presentNextAssignmentNotice() }
    }

    private func releaseAssignmentNoticeClaim() {
        presentedAssignmentNotice = nil
        newAssignmentNotices.release(owner: assignmentNoticePresenterID)
    }

    private func presentNextAssignmentNotice() {
        if let presented = presentedAssignmentNotice,
           !newAssignmentNotices.isClaimCurrent(owner: assignmentNoticePresenterID, batchID: presented.id) {
            presentedAssignmentNotice = nil
            newAssignmentNotices.release(owner: assignmentNoticePresenterID, batchID: presented.id)
        }
        guard assignmentNoticePresenterVisible, scenePhase == .active, !model.isSampleMode, !dismissingAssignmentNotice,
              presentedAssignmentNotice == nil else { return }
        presentedAssignmentNotice = newAssignmentNotices.claim(owner: assignmentNoticePresenterID)
    }

    #if os(macOS)
    private var splitNavigation: some View {
        NavigationSplitView(columnVisibility: $macSidebarVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 250)
        } detail: {
            sectionView(selectedSection)
                .toolbar {
                    if model.isSampleMode {
                        ToolbarItem(placement: .navigation) { SampleModeIndicator() }
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
    }
    #endif

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("独立非官方工具")
                    .font(.caption.bold())
                    .foregroundStyle(theme.secondaryText)
                Text("Where To Study")
                    .font(.headline)
                    .foregroundStyle(theme.text)
            }
            .padding(.horizontal, sidebarTitlePadding)

            Divider()

            List(AppSection.allCases) { section in
                Button {
                    selectSection(section)
                } label: {
                    Label(model.localized(section.titleKey), systemImage: section.systemImage)
                        .font(.body.weight(selectedSection == section ? .semibold : .regular))
                        .foregroundStyle(theme.text)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(
                    selectedSection == section
                        ? theme.primary.opacity(0.14)
                        : Color.clear
                )
                .accessibilityIdentifier(section.accessibilityIdentifier)
                .accessibilityAddTraits(selectedSection == section ? .isSelected : [])
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background((theme.configuration.preset == .default ? theme.surface : theme.surfaceVariant).ignoresSafeArea())
        .accessibilityIdentifier("layout.regular-sidebar")
    }

    #if os(iOS)
    private var regularNavigation: some View {
        HStack(spacing: 0) {
            regularSidebar
                .frame(width: isRegularSidebarExpanded ? 224 : 64)
                .animation(.easeInOut(duration: 0.22), value: isRegularSidebarExpanded)

            Divider()

            sectionView(selectedSection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.showsSampleModeInPageHeader, model.isSampleMode && !isRegularSidebarExpanded)
        }
        .background(theme.background)
    }

    private var regularSidebar: some View {
        VStack(alignment: isRegularSidebarExpanded ? .leading : .center, spacing: 12) {
            HStack(spacing: 6) {
                if model.isSampleMode && isRegularSidebarExpanded {
                    SampleModeIndicator()
                        .transition(.identity)
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isRegularSidebarExpanded.toggle()
                    }
                } label: {
                    Image(systemName: isRegularSidebarExpanded ? "sidebar.left" : "sidebar.right")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.primary)
                .accessibilityLabel(isRegularSidebarExpanded ? "收起侧栏" : "展开侧栏")
                .accessibilityIdentifier("navigation.sidebar-toggle")
            }

            if isRegularSidebarExpanded {
                VStack(alignment: .leading, spacing: 3) {
                    Text("独立非官方工具")
                        .font(.caption.bold())
                        .foregroundStyle(theme.secondaryText)
                    Text("Where To Study")
                        .font(.headline)
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .transition(.opacity)
            }

            Divider()

            ForEach(AppSection.allCases) { section in
                Button {
                    selectSection(section)
                } label: {
                    HStack(spacing: 11) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 24, height: 24, alignment: .center)
                        if isRegularSidebarExpanded {
                            Text(model.localized(section.titleKey))
                                .font(.body.weight(selectedSection == section ? .semibold : .regular))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                    }
                    .foregroundStyle(selectedSection == section ? theme.primaryOnSoftSurface : theme.text)
                    .frame(
                        maxWidth: isRegularSidebarExpanded ? .infinity : nil,
                        minHeight: 42,
                        alignment: isRegularSidebarExpanded ? .leading : .center
                    )
                    .frame(
                        width: isRegularSidebarExpanded ? nil : 42,
                        height: isRegularSidebarExpanded ? nil : 42,
                        alignment: .center
                    )
                    .padding(.horizontal, isRegularSidebarExpanded ? 12 : 0)
                    .background(
                        selectedSection == section
                            ? theme.primary.opacity(0.14)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: isRegularSidebarExpanded ? .infinity : nil, alignment: .center)
                .accessibilityIdentifier(section.accessibilityIdentifier)
                .accessibilityLabel(model.localized(section.titleKey))
                .accessibilityAddTraits(selectedSection == section ? .isSelected : [])
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, isRegularSidebarExpanded ? 12 : 10)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background((theme.configuration.preset == .default ? theme.surface : theme.surfaceVariant).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("layout.regular-sidebar")
    }

    private var tabNavigation: some View {
        TabView(selection: $navigation.selectedSection) {
            ForEach(AppSection.allCases) { section in
                compactTabSectionView(section)
                    .tabItem {
                        Label(CompactTabTitlePolicy.title(for: section, language: model.appLanguage),
                              systemImage: section.systemImage)
                            .accessibilityLabel(model.localized(section.titleKey))
                            .accessibilityIdentifier(section.accessibilityIdentifier)
                    }
                    .tag(section)
            }
        }
        .tint(theme.primary)
        .environment(\.showsSampleModeInPageHeader, model.isSampleMode)
        // Keep page/scroll/task identity; the native title probe refreshes the
        // tab bar's measured labels without replacing any hosted controller.
        .id(AdaptiveLayoutPolicy.compactTabIdentity(
            languageRawValue: model.appLanguage.rawValue
        ))
        .background(CompactTabLanguageLayout(language: model.appLanguage, transition: settingsSession.languageTransition))
        .accessibilityIdentifier("layout.compact-tabs")
    }

    @ViewBuilder
    private func compactTabSectionView(_ section: AppSection) -> some View {
        if section == .calendar {
            sectionView(section)
                .ignoresSafeArea(.container, edges: .bottom)
        } else {
            sectionView(section)
        }
    }
    #endif

    private var selectedSection: AppSection {
        navigation.selectedSection
    }

    private func selectSection(_ section: AppSection) {
        navigation.selectedSection = section
    }

    private var sidebarTitlePadding: CGFloat {
        #if os(macOS)
        40
        #else
        24
        #endif
    }

    @ViewBuilder
    private func sectionView(_ section: AppSection) -> some View {
        switch section {
        case .planner:
            if let fixture = AppLaunchConfiguration.campusQueryFixture {
                PlannerView(client: fixture.client, clock: { fixture.now }, allowsSampleForecast: true)
            } else {
                PlannerView()
            }
        case .calendar:
            #if os(iOS)
            AdaptiveTeachingCalendarView(
                session: teachingCalendarSession,
                calendarDeadlines: calendarDeadlines
            )
            #else
            TeachingCalendarView(session: teachingCalendarSession)
            #endif
        case .courses:
            CoursesView(session: coursesSession, teachingCloud: modeServices.teachingCloudCourses,
                        assignmentStore: calendarDeadlines)
        case .queries:
            InformationQueriesView(
                shuttleStore: modeServices.shuttle,
                eventQueryStore: modeServices.importantEvents
            )
        case .settings: SettingsView(session: settingsSession)
        }
    }
}

#if os(iOS)
private extension AdaptiveHorizontalClass {
    init(horizontalSizeClass: UserInterfaceSizeClass?) {
        self = horizontalSizeClass == .regular ? .regular : .compact
    }
}

private struct AdaptiveTeachingCalendarView: View {
    @ObservedObject var session: TeachingCalendarSessionState
    let calendarDeadlines: CalendarDeadlineStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @ViewBuilder
    var body: some View {
        GeometryReader { proxy in
            switch AdaptiveLayoutPolicy.calendarPresentation(
                width: proxy.size.width,
                horizontalClass: AdaptiveHorizontalClass(horizontalSizeClass: horizontalSizeClass)
            ) {
            case .compact:
                MobileTeachingCalendarView(
                    calendarDeadlines: calendarDeadlines,
                    session: session
                )
            case .expanded:
                TeachingCalendarView(session: session)
            }
        }
    }
}
#endif
