package com.nemoyu.wheretostudy.nativeapp

import android.animation.ValueAnimator
import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.content.res.Resources
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Rect
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import android.view.animation.AccelerateDecelerateInterpolator
import android.window.OnBackInvokedDispatcher
import androidx.core.util.Consumer
import androidx.window.java.layout.WindowInfoTrackerCallbackAdapter
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import androidx.window.layout.WindowLayoutInfo
import androidx.window.layout.WindowMetricsCalculator
import java.util.concurrent.Executor
import kotlin.math.ceil

data class LocalDataClearResult(val failedItems: List<String>, val pendingItems: List<String> = emptyList()) {
    val isComplete: Boolean
        get() = failedItems.isEmpty() && pendingItems.isEmpty()
}

class MainActivity : Activity() {
    private var languageResources: Resources? = null
    private val languageTransition = LanguageChangeTransition()
    private val languageResourceRevision = java.util.concurrent.atomic.AtomicLong()
    private var languageResourcesAcknowledged = false
    override fun getResources(): Resources = languageResources ?: super.getResources()
    private enum class Destination(
        val label: String,
        val navigationViewID: Int,
        val pageViewID: Int,
        val iconResource: Int,
    ) {
        PLANNER("空教室", R.id.navigation_planner, R.id.page_planner, R.drawable.ic_nav_classroom),
        CALENDAR("教学日历", R.id.navigation_calendar, R.id.page_calendar, R.drawable.ic_nav_calendar),
        COURSES("课程", R.id.navigation_courses, R.id.page_courses, R.drawable.ic_course_book),
        QUERY("查询", R.id.navigation_query, R.id.page_query, R.drawable.ic_nav_query),
        SETTINGS("设置", R.id.navigation_settings, R.id.page_settings, R.drawable.ic_nav_settings),
    }

    private enum class SettingsRoute { MAIN, FAVORITES }
    private enum class CalendarImportKind { SCHEDULE, FAVORITES }

    private val activitySession by lazy {
        (lastNonConfigurationInstance as? ActivitySessionState) ?: ActivitySessionState(applicationContext)
    }

    private lateinit var content: FrameLayout
    private var updateBanner: UpdateBanner? = null
    internal val updates get() = activitySession.updates
    private lateinit var adaptiveRoot: FrameLayout
    private val navigationViews = mutableMapOf<Destination, TextView>()
    private var phoneNavigationBar: PhoneNavigationBar? = null
    private var keyboardVisible = false
    private val credentialStore get() = activitySession.credentials
    private var qmWarmRefreshForeground = false
    private val preferences get() = activitySession.preferences
    private val privacyConsentStore by lazy { PrivacyConsentStore(this) }
    private val plannerQueryState get() = activitySession.planner
    private lateinit var teachingCalendarSessionState: TeachingCalendarSessionState
    private lateinit var informationQuerySessionState: InformationQuerySessionState
    private var informationQueryPage: InformationQueryPage? = null
    private lateinit var courseSessionState: InformationQuerySessionState
    private var coursesPage: InformationQueryPage? = null
    private var settingsPage: SettingsPage? = null
    private var restoringUiState = false
    private var uiRestoreRevision = 0
    private var skipFirstResumeResourceLoads = false
    private val scheduleRepository get() = activitySession.schedule
    private val classroomRepository get() = activitySession.classrooms
    private val sharedTimetableUiDelegate = lazy {
        SharedTimetableUi(this, activitySession.sharedTimetables) { scheduleRepository.schedule }
    }
    private val sharedTimetableUi by sharedTimetableUiDelegate
    private val weatherRepository get() = activitySession.weather
    private val shuttleBusRepository get() = activitySession.shuttles
    private val academicGradesRepository get() = activitySession.grades
    private val calendarDailyInfoRepository get() = activitySession.dailyInfo
    private val holidayRepository get() = activitySession.holidays
    private val systemCalendarImporterDelegate = lazy {
        SystemCalendarImporter(this)
    }
    private val systemCalendarImporter by systemCalendarImporterDelegate
    private var selectedDestination = Destination.PLANNER
    private var settingsRoute = SettingsRoute.MAIN
    private var calendarImportInFlight = false
    private var calendarPermissionRequestPending = false
    private var calendarImportToken: Long? = null
    private var calendarImportKind = CalendarImportKind.SCHEDULE
    private var pendingCalendarImport: PendingCalendarImport? = null
    private var notificationPermissionRequestPending = false
    private var notificationPermissionKind = CourseNotificationKind.DAILY_SUMMARY
    private var notificationPermissionAccountKey = ""
    private var pendingNotificationPermissionCompletion: ((Boolean) -> Unit)? = null
    private var currentLayoutSpec: AdaptiveLayoutSpec? = null
    private var navigationRailCollapsedOverride: Boolean? = null
    private var navigationRail: ScrollView? = null
    private var navigationRailHeader: LinearLayout? = null
    private var navigationRailBrand: LinearLayout? = null
    private var navigationRailToggle: TextView? = null
    private var foldingFeatureSpacer: View? = null
    private var favoriteDeadlinesOverlay: View? = null
    private var favoriteDeadlinesPage: FavoriteDeadlinesPage? = null
    private var navigationRailAnimator: ValueAnimator? = null
    private var plannerPage: PlannerPage? = null
    internal var controlHapticEventCount = 0
        private set
    private var currentFoldingFeature: FoldingFeature? = null
    private var applicationContentStarted = false
    private var holidayRefreshForeground = false
    private val holidayRefreshTask = Runnable(::refreshHolidayYears)
    private var privacyConsentDialog: AlertDialog? = null
    private var newAssignmentsDialog: AlertDialog? = null
    private var newAssignmentsDialogBatchID: Long? = null
    private var windowLayoutListenerRegistered = false
    private val windowInfoTracker by lazy {
        WindowInfoTrackerCallbackAdapter(WindowInfoTracker.getOrCreate(this))
    }
    private val windowLayoutExecutor = Executor { command -> runOnUiThread(command) }
    private val windowLayoutInfoListener = Consumer<WindowLayoutInfo> { layoutInfo ->
        currentFoldingFeature = layoutInfo.displayFeatures
            .filterIsInstance<FoldingFeature>()
            .firstOrNull(::shouldAvoidFoldingFeature)
        scheduleAdaptiveLayout()
    }
    private val applyAdaptiveLayout = Runnable { updateAdaptiveLayout() }

    override fun attachBaseContext(newBase: Context) {
        val languageCode = AppPreferences(newBase).languageCode
        super.attachBaseContext(AppLocale.wrap(newBase, languageCode))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        DailyCourseNotificationRuntimeMode.activateFrom(intent)
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) collectIncomingTimetable(intent)
        activitySession.uiOwner.attach(this)
        activitySession.newAssignments.onPending = {
            activitySession.uiOwner.current()?.let { owner -> owner.runOnUiThread { owner.showNewAssignmentNotices() } }
        }
        restoringUiState = lastNonConfigurationInstance is ActivitySessionState
        skipFirstResumeResourceLoads = restoringUiState
        Palette.configure(this)
        bindWindowColorTheme(window)
        calendarPermissionRequestPending = savedInstanceState
            ?.getBoolean(CALENDAR_PERMISSION_PENDING_KEY, false)
            ?: false
        calendarImportToken = savedInstanceState
            ?.getLong(CALENDAR_IMPORT_TOKEN_KEY, NO_CALENDAR_IMPORT_TOKEN)
            ?.takeUnless { it == NO_CALENDAR_IMPORT_TOKEN }
        calendarImportKind = savedInstanceState
            ?.getString(CALENDAR_IMPORT_KIND_KEY)
            ?.let { saved -> CalendarImportKind.entries.firstOrNull { it.name == saved } }
            ?: CalendarImportKind.SCHEDULE
        calendarImportInFlight = calendarImportToken != null
        notificationPermissionRequestPending = savedInstanceState
            ?.getBoolean(NOTIFICATION_PERMISSION_PENDING_KEY, false)
            ?: false
        notificationPermissionKind = savedInstanceState?.getString(NOTIFICATION_PERMISSION_KIND_KEY)
            ?.let { value -> CourseNotificationKind.entries.firstOrNull { it.name == value } }
            ?: CourseNotificationKind.DAILY_SUMMARY
        notificationPermissionAccountKey = savedInstanceState?.getString(NOTIFICATION_PERMISSION_ACCOUNT_KEY).orEmpty()
        navigationRailCollapsedOverride = savedInstanceState
            ?.takeIf { it.containsKey(NAVIGATION_RAIL_COLLAPSED_KEY) }
            ?.getBoolean(NAVIGATION_RAIL_COLLAPSED_KEY)
        selectedDestination = savedInstanceState
            ?.getString(SELECTED_DESTINATION_KEY)
            ?.let { saved -> Destination.entries.firstOrNull { it.name == saved } }
            ?: Destination.PLANNER
        settingsRoute = savedInstanceState
            ?.getString(SETTINGS_ROUTE_KEY)
            ?.let { saved -> SettingsRoute.entries.firstOrNull { it.name == saved } }
            ?: SettingsRoute.MAIN
        teachingCalendarSessionState = activitySession.calendar ?: TeachingCalendarSessionState(
            selectedDateMillis = savedInstanceState
                ?.getLong(TEACHING_CALENDAR_DATE_KEY, System.currentTimeMillis())
                ?: System.currentTimeMillis(),
            selectedModeName = savedInstanceState
                ?.getString(TEACHING_CALENDAR_MODE_KEY)
                ?: TeachingCalendarMode.WEEK.name,
            monthExpanded = savedInstanceState
                ?.getBoolean(TEACHING_CALENDAR_MONTH_EXPANDED_KEY, true)
                ?: true,
            initialMonthSheetPosition = savedInstanceState
                ?.takeIf { it.containsKey(TEACHING_CALENDAR_MONTH_POSITION_KEY) }
                ?.getFloat(TEACHING_CALENDAR_MONTH_POSITION_KEY),
            initialMonthDetailsDateKey = savedInstanceState
                ?.getString(TEACHING_CALENDAR_MONTH_DETAILS_DATE_KEY),
            initialMonthDetailsScrollY = savedInstanceState
                ?.getInt(TEACHING_CALENDAR_MONTH_DETAILS_SCROLL_Y_KEY, 0)
                ?: 0,
            initialDayWeekAgendaExpanded = savedInstanceState
                ?.getBoolean(TEACHING_CALENDAR_DAY_WEEK_AGENDA_EXPANDED_KEY, true)
                ?: true,
        ).also { activitySession.calendar = it }
        informationQuerySessionState = activitySession.query
            ?: InformationQuerySessionState(
                savedInstanceState?.getString(INFORMATION_QUERY_MODE_KEY),
            ).also { activitySession.query = it }
        courseSessionState = activitySession.courses ?: InformationQuerySessionState(
            savedInstanceState?.getString(COURSE_MODE_KEY) ?: InformationQueryMode.COURSES.name,
        ).also { activitySession.courses = it }
        if (informationQuerySessionState.selectedMode in InformationQueryMode.courseModes) {
            courseSessionState.selectedMode = informationQuerySessionState.selectedMode
            informationQuerySessionState.selectedMode = InformationQueryMode.SHUTTLE
            if (selectedDestination == Destination.QUERY) selectedDestination = Destination.COURSES
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
            ) {
                if (!handleAppBack()) finishAfterTransition()
            }
        }
        if (privacyConsentStore.hasAcceptedCurrentPolicy) {
            startApplicationContent()
        } else {
            DailyClassroomRefreshScheduler.cancel(this)
            DailyCourseSummaryScheduler.cancel(this)
            CourseReminderScheduler.cancel(this)
            showPrivacyConsentDialog()
        }
    }

    private fun startApplicationContent() {
        if (applicationContentStarted || isFinishing || isDestroyed) return
        applicationContentStarted = true
        val firstSessionStart = !activitySession.applicationStarted
        activitySession.applicationStarted = true
        installAdaptiveRoot()
        configureSystemBarIcons()
        if (firstSessionStart) {
            prewarmPublicDeadlinesIfEnabled()
            calendarDailyInfoRepository.loadImportantEvents()
            shuttleBusRepository.load()
        }
        updateAdaptiveLayout(force = true)
        refreshHolidayYears()
        activitySession.ensureClassroomRefreshScheduled()
        if (firstSessionStart) {
            refreshScheduleAtStartup()
            refreshClassroomsAtStartup()
        }
        if (calendarPermissionRequestPending && hasCalendarPermissions()) {
            resumeCalendarImportAfterRecreation()
        } else {
            calendarImportToken?.let(::reattachCalendarImport)
        }
        showIncomingTimetableIfReady()
        updates.check()
    }

    private fun installAdaptiveRoot() {
        check(!::adaptiveRoot.isInitialized) { "Application root is already installed." }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            @Suppress("DEPRECATION")
            window.setDecorFitsSystemWindows(false)
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        }
        adaptiveRoot = FrameLayout(this).apply {
            id = R.id.adaptive_root
            setThemeBackgroundColor { Palette.background }
            addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
                if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) {
                    scheduleAdaptiveLayout()
                }
            }
        }
        applySystemInsets(adaptiveRoot)
        setContentView(adaptiveRoot)
    }

    override fun onResume() {
        super.onResume()
        holidayRefreshForeground = true
        if (!applicationContentStarted) return
        if (!DailyCourseNotificationRuntimeMode.isUiTesting) holidayRepository.refreshDeviceHolidays()
        refreshHolidayYears()
        showNewAssignmentNotices()
        updates.check()
        updateCheckDidChange()
        qmWarmRefreshForeground = true
        activitySession.qmplus.addObserver(this) { maybeStartWarmQMplusRefresh() }
        window.decorView.post { maybeStartWarmQMplusRefresh() }
        if (skipFirstResumeResourceLoads) skipFirstResumeResourceLoads = false else {
            prewarmPublicDeadlinesIfEnabled()
            calendarDailyInfoRepository.loadImportantEvents()
            shuttleBusRepository.load()
        }
        plannerPage?.let {
            if (!it.refreshAtDayChange()) {
                it.refreshPeriodClock()
                it.refreshTodayClassroomsIfNeeded()
            }
        }
        activitySession.reconcileNotifications()
    }

    internal fun notificationSettingsDidChange() {
        if (::content.isInitialized && selectedDestination == Destination.SETTINGS) refreshCurrentPage()
    }

    override fun onStart() {
        super.onStart()
        if (!windowLayoutListenerRegistered) {
            windowInfoTracker.addWindowLayoutInfoListener(
                this,
                windowLayoutExecutor,
                windowLayoutInfoListener,
            )
            windowLayoutListenerRegistered = true
        }
    }

    override fun onStop() {
        holidayRefreshForeground = false
        if (::adaptiveRoot.isInitialized) adaptiveRoot.removeCallbacks(holidayRefreshTask)
        qmWarmRefreshForeground = false
        languageResourceRevision.incrementAndGet()
        languageTransition.finishImmediately()
        if (windowLayoutListenerRegistered) {
            windowInfoTracker.removeWindowLayoutInfoListener(windowLayoutInfoListener)
            windowLayoutListenerRegistered = false
        }
        super.onStop()
    }

    private fun refreshHolidayYears() {
        if (!holidayRefreshForeground || !applicationContentStarted || !::adaptiveRoot.isInitialized ||
            DailyCourseNotificationRuntimeMode.isUiTesting || !isCurrentUiOwner()) return
        adaptiveRoot.removeCallbacks(holidayRefreshTask)
        val now = System.currentTimeMillis()
        holidayRepository.ensureCurrentAndNextYears(now)
        adaptiveRoot.postDelayed(holidayRefreshTask, HolidayRefreshClock.nextForegroundRefreshDelay(now))
    }

    internal fun updateCheckDidChange() {
        if (!applicationContentStarted || !isCurrentUiOwner()) return
        updateBanner?.render()
        settingsPage?.updateCheckDidChange()
    }

    internal fun showUpdateInfo() {
        if (selectedDestination != Destination.SETTINGS) navigate(Destination.SETTINGS)
        content.findViewById<View>(R.id.settings_update_info)?.let { card ->
            card.post {
                if (card.isAttachedToWindow) {
                    card.requestRectangleOnScreen(Rect(0, 0, card.width, card.height), true)
                }
            }
        }
    }

    private fun updateContentColumn(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        addView(UpdateBanner(this@MainActivity, updates).also { updateBanner = it; it.render() },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        content = FrameLayout(this@MainActivity).apply { setThemeBackgroundColor { Palette.background } }
        addView(content, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
    }

    private fun phoneLayout(): FrameLayout = FrameLayout(this).apply {
        setThemeBackgroundColor { Palette.background }
        addView(updateContentColumn(), FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        addView(PhoneNavigationBar(this@MainActivity).apply {
            id = R.id.phone_navigation
            setItems(Destination.entries.map { destination -> navigationTab(destination, compact = true) })
            phoneNavigationBar = this
        }, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            dp(PhoneNavigationLayoutLogic.HEIGHT_DP),
            Gravity.BOTTOM,
        ).apply {
            marginStart = dp(PhoneNavigationLayoutLogic.HORIZONTAL_MARGIN_DP)
            marginEnd = dp(PhoneNavigationLayoutLogic.HORIZONTAL_MARGIN_DP)
            bottomMargin = dp(PhoneNavigationLayoutLogic.BOTTOM_MARGIN_DP)
        })
    }

    private fun sideNavigationLayout(spec: AdaptiveLayoutSpec): LinearLayout =
        LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        setThemeBackgroundColor { Palette.background }
        val railContent = LinearLayout(this@MainActivity).apply {
            orientation = LinearLayout.VERTICAL
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                navigationRailHeader = this
                minimumHeight = dp(64)
                val brand = LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(TextView(this@MainActivity).apply {
                        text = getString(R.string.brand_eyebrow)
                        textSize = 12f
                        setThemeTextColor { Palette.muted }
                        setTypeface(typeface, Typeface.BOLD)
                    })
                    addView(TextView(this@MainActivity).apply {
                        text = getString(R.string.brand_name)
                        textSize = 17f
                        setThemeTextColor { Palette.text }
                        setTypeface(typeface, Typeface.BOLD)
                        setPadding(0, dp(4), 0, 0)
                    })
                }
                navigationRailBrand = brand
                addView(
                    brand,
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
                )
                val toggle = TextView(this@MainActivity).apply {
                    id = R.id.navigation_rail_toggle
                    textSize = 28f
                    gravity = Gravity.CENTER
                    includeFontPadding = false
                    setThemeTextColor { Palette.primaryText }
                    isClickable = true
                    isFocusable = true
                    background = themedRoundedBackground(
                        this@MainActivity, { Palette.surfaceVariant },
                        radius = UiMetrics.controlRadiusDp)
                    setOnClickListener { toggleNavigationRail(it) }
                }
                navigationRailToggle = toggle
                addView(toggle, LinearLayout.LayoutParams(dp(48), dp(48)))
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            Destination.entries.forEach { destination ->
                addView(navigationTab(destination, compact = false))
            }
        }
        val rail = ScrollView(this@MainActivity).apply {
            id = R.id.tablet_navigation
            isFillViewport = true
            setThemeBackgroundColor { Palette.surface }
            addView(railContent, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        navigationRail = rail
        addView(rail, LinearLayout.LayoutParams(dp(spec.navigationWidthDp), ViewGroup.LayoutParams.MATCH_PARENT))
        if (spec.avoidsVerticalHinge) {
            val spacer = View(this@MainActivity).apply {
                id = R.id.folding_feature_spacer
                setThemeBackgroundColor { Palette.background }
            }
            foldingFeatureSpacer = spacer
            addView(
                spacer,
                LinearLayout.LayoutParams(hingeSpacerWidthPx(spec), ViewGroup.LayoutParams.MATCH_PARENT),
            )
        }
        addView(updateContentColumn(), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
        updateNavigationRailPresentation(spec)
    }

    private fun scheduleAdaptiveLayout() {
        if (!applicationContentStarted || !::adaptiveRoot.isInitialized) return
        adaptiveRoot.removeCallbacks(applyAdaptiveLayout)
        adaptiveRoot.postDelayed(applyAdaptiveLayout, ADAPTIVE_LAYOUT_DEBOUNCE_MILLIS)
    }

    private fun updateAdaptiveLayout(force: Boolean = false) {
        if (!applicationContentStarted || !::adaptiveRoot.isInitialized) return
        val windowBounds = currentWindowBounds()
        if (windowBounds.isEmpty) return
        val spec = resolveAdaptiveLayout(windowBounds)
        if (!force && spec == currentLayoutSpec) return
        captureUiSession()

        navigationRailAnimator?.cancel()
        navigationRailAnimator = null
        currentLayoutSpec = spec
        navigationViews.clear()
        phoneNavigationBar = null
        navigationRail = null
        navigationRailHeader = null
        navigationRailBrand = null
        navigationRailToggle = null
        foldingFeatureSpacer = null
        favoriteDeadlinesOverlay = null
        favoriteDeadlinesPage = null
        adaptiveRoot.removeAllViews()
        val layout = if (spec.usesBottomNavigation) {
            phoneLayout()
        } else {
            sideNavigationLayout(spec)
        }
        adaptiveRoot.addView(
            layout,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        navigate(selectedDestination)
        if (settingsRoute == SettingsRoute.FAVORITES) showFavoriteManagementOverlay()
    }

    private fun resolveAdaptiveLayout(
        windowBounds: Rect = currentWindowBounds(),
    ): AdaptiveLayoutSpec {
        val availableWidthPx = if (adaptiveRoot.width > 0) {
            adaptiveRoot.width - adaptiveRoot.paddingLeft - adaptiveRoot.paddingRight
        } else {
            windowBounds.width()
        }
        return AdaptiveLayoutLogic.resolve(
            windowWidthDp = pxToDp(windowBounds.width()),
            windowHeightDp = pxToDp(windowBounds.height()),
            availableWidthDp = pxToDp(availableWidthPx),
            verticalHinge = verticalHingeBoundsDp(),
            navigationCollapsed = navigationRailCollapsedOverride,
        )
    }

    private fun currentWindowBounds(): Rect = WindowMetricsCalculator.getOrCreate()
        .computeCurrentWindowMetrics(this).bounds

    private fun currentWindowWidthDp(): Int = pxToDp(currentWindowBounds().width())

    private fun pxToDp(px: Int): Int = (px.coerceAtLeast(0) / resources.displayMetrics.density).toInt()

    private fun hingeSpacerWidthPx(spec: AdaptiveLayoutSpec): Int =
        dp(spec.navigationWidthDp + spec.hingeSpacerDp) - dp(spec.navigationWidthDp)

    private fun verticalHingeBoundsDp(): VerticalHingeBoundsDp? {
        val feature = currentFoldingFeature ?: return null
        if (!shouldAvoidFoldingFeature(feature) || adaptiveRoot.width <= 0) return null
        val contentWidthPx = adaptiveRoot.width - adaptiveRoot.paddingLeft - adaptiveRoot.paddingRight
        if (contentWidthPx <= 0) return null
        val rootLocation = IntArray(2).also(adaptiveRoot::getLocationInWindow)
        val contentOriginX = rootLocation[0] + adaptiveRoot.paddingLeft
        val leftPx = (feature.bounds.left - contentOriginX).coerceIn(0, contentWidthPx)
        val rightPx = (feature.bounds.right - contentOriginX).coerceIn(0, contentWidthPx)
        if (rightPx < leftPx || leftPx >= contentWidthPx) return null
        val density = resources.displayMetrics.density
        return VerticalHingeBoundsDp(
            left = (leftPx / density).toInt(),
            right = ceil(rightPx / density.toDouble()).toInt(),
        )
    }

    private fun shouldAvoidFoldingFeature(feature: FoldingFeature): Boolean =
        feature.orientation == FoldingFeature.Orientation.VERTICAL &&
            (feature.isSeparating || feature.occlusionType == FoldingFeature.OcclusionType.FULL)

    private fun navigationTab(destination: Destination, compact: Boolean): TextView =
        TextView(this).apply {
            id = destination.navigationViewID
            textSize = if (compact) 11f else 15f
            gravity = Gravity.CENTER
            includeFontPadding = false
            isClickable = true
            isFocusable = true
            contentDescription = destination.label
            if (compact) {
                val showsCaption = phoneNavigationCaptionsFit()
                text = if (showsCaption) destination.label else null
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                val icon = getDrawable(destination.iconResource)?.mutate()?.apply {
                    setBounds(0, 0, dp(24), dp(24))
                }
                if (showsCaption) {
                    setCompoundDrawablesRelative(null, icon, null, null)
                } else {
                    foreground = icon
                    foregroundGravity = Gravity.CENTER
                }
                compoundDrawablePadding = dp(2)
                setPadding(dp(1), dp(3), dp(1), dp(2))
                if (android.os.Build.VERSION.SDK_INT >= 26) tooltipText = uiText(destination.label)
            }
            setOnClickListener {
                performControlHaptic(it)
                if (destination == Destination.SETTINGS && destination == selectedDestination &&
                    settingsRoute == SettingsRoute.MAIN && content.childCount > 0) {
                    return@setOnClickListener
                }
                if (destination == Destination.SETTINGS) settingsRoute = SettingsRoute.MAIN
                navigate(destination)
            }
            layoutParams = if (compact) {
                LinearLayout.LayoutParams(
                    0,
                    dp(PhoneNavigationLayoutLogic.ITEM_HEIGHT_DP),
                    1f,
                ).apply {
                    marginEnd = dp(4)
                }
            } else {
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48)).apply {
                    bottomMargin = dp(4)
                }
            }
            navigationViews[destination] = this
        }

    private fun phoneNavigationCaptionsFit(): Boolean {
        val height = dp(PhoneNavigationLayoutLogic.ITEM_HEIGHT_DP - 24 - 2 - 5)
        val pageWidth = currentLayoutSpec?.contentWidthDp ?: resources.configuration.screenWidthDp
        val width = (dp(pageWidth) - dp(PhoneNavigationLayoutLogic.HORIZONTAL_MARGIN_DP * 2 + 8)) /
            Destination.entries.size - dp(2)
        // Account for localized glyphs, CJK fallback fonts and the longest caption.
        // Switch all items together to centered icons if any caption cannot fit.
        return Destination.entries.all { destination ->
            val label = TextView(this).apply {
                text = uiText(destination.label)
                textSize = 11f
                includeFontPadding = false
                setTypeface(typeface, Typeface.BOLD)
                measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
            }
            label.measuredHeight <= height && label.measuredWidth <= width
        }
    }

    private fun applyNavigationRailTabPresentation(view: TextView, destination: Destination, collapsed: Boolean) {
        view.text = if (collapsed) null else uiText(destination.label)
        view.gravity = if (collapsed) Gravity.CENTER else Gravity.CENTER_VERTICAL
        if (collapsed) {
            // Foreground gravity centers the icon against the selected square
            // itself. TextView compound drawables retain an empty text line
            // and can sit a few pixels high even when the label is null.
            view.setCompoundDrawablesRelativeWithIntrinsicBounds(0, 0, 0, 0)
            view.foreground = getDrawable(destination.iconResource)?.mutate()
            view.foregroundGravity = Gravity.CENTER
        } else {
            view.foreground = null
            view.setCompoundDrawablesRelativeWithIntrinsicBounds(
                destination.iconResource,
                0,
                0,
                0,
            )
        }
        view.compoundDrawablePadding = if (collapsed) 0 else dp(10)
        view.setPadding(if (collapsed) 0 else dp(12), 0, 0, 0)
        view.layoutParams = (view.layoutParams as? LinearLayout.LayoutParams
            ?: LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48))).apply {
            width = if (collapsed) {
                dp(AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_ITEM_SIZE_DP)
            } else {
                ViewGroup.LayoutParams.MATCH_PARENT
            }
            height = dp(AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_ITEM_SIZE_DP)
            gravity = if (collapsed) Gravity.CENTER_HORIZONTAL else Gravity.NO_GRAVITY
            bottomMargin = dp(4)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            view.tooltipText = uiText(destination.label)
        }
    }

    private fun updateNavigationRailPresentation(spec: AdaptiveLayoutSpec) {
        val collapsed = spec.navigationCollapsed
        val horizontalPadding = AdaptiveLayoutLogic.navigationHorizontalPaddingDp(
            collapsed = collapsed,
            widthClass = spec.widthClass,
        )
        navigationRail?.setPadding(dp(horizontalPadding), dp(8), dp(horizontalPadding), dp(16))
        navigationRailBrand?.visibility = if (collapsed) View.GONE else View.VISIBLE
        navigationRailHeader?.gravity = if (collapsed) {
            Gravity.CENTER
        } else {
            Gravity.CENTER_VERTICAL
        }
        navigationRailToggle?.apply {
            text = if (collapsed) "›" else "‹"
            contentDescription = uiText(
                if (collapsed) "展开导航栏" else "收起导航栏",
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                tooltipText = contentDescription
            }
        }
        navigationViews.forEach { (destination, view) ->
            applyNavigationRailTabPresentation(view, destination, collapsed)
        }
    }

    private fun toggleNavigationRail(source: View) {
        val oldSpec = currentLayoutSpec ?: return
        val rail = navigationRail ?: return
        if (oldSpec.usesBottomNavigation) return
        val previousAnimator = navigationRailAnimator
        navigationRailAnimator = null
        previousAnimator?.cancel()

        performControlHaptic(source)
        val targetCollapsed = !(navigationRailCollapsedOverride ?: oldSpec.navigationCollapsed)
        navigationRailCollapsedOverride = targetCollapsed
        val targetSpec = resolveAdaptiveLayout()
        if (targetSpec.usesBottomNavigation || targetSpec.avoidsVerticalHinge != oldSpec.avoidsVerticalHinge) {
            updateAdaptiveLayout()
            return
        }
        val startNavigationWidth = rail.layoutParams.width
            .takeIf { it > 0 }
            ?: dp(oldSpec.navigationWidthDp)
        val targetNavigationWidth = dp(targetSpec.navigationWidthDp)
        val spacer = foldingFeatureSpacer
        val startContentOffset = startNavigationWidth + (spacer?.layoutParams?.width ?: 0)
        val targetContentOffset = targetNavigationWidth + hingeSpacerWidthPx(targetSpec)
        var presentationUpdated = false
        var cancelled = false

        val nextAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = NAVIGATION_RAIL_ANIMATION_MILLIS
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener { animation ->
                val fraction = animation.animatedFraction
                if (!presentationUpdated && fraction >= 0.35f) {
                    presentationUpdated = true
                    updateNavigationRailPresentation(targetSpec)
                }
                val navigationWidth = lerp(startNavigationWidth, targetNavigationWidth, fraction)
                rail.layoutParams = rail.layoutParams.apply {
                    width = navigationWidth
                }
                spacer?.let { spacerView ->
                    spacerView.layoutParams = spacerView.layoutParams.apply {
                        width = lerp(startContentOffset, targetContentOffset, fraction) - navigationWidth
                    }
                }
                (rail.parent as? View)?.requestLayout()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: Animator) {
                    cancelled = true
                }

                override fun onAnimationEnd(animation: Animator) {
                    if (navigationRailAnimator !== animation) return
                    navigationRailAnimator = null
                    if (cancelled) return
                    currentLayoutSpec = targetSpec
                    updateNavigationRailPresentation(targetSpec)
                    if (oldSpec.contentWidthDp != targetSpec.contentWidthDp) {
                        navigate(selectedDestination)
                    }
                    navigationRailToggle?.announceForAccessibility(
                        uiText(if (targetCollapsed) "导航栏已收起" else "导航栏已展开"),
                    )
                }
            })
        }
        navigationRailAnimator = nextAnimator
        nextAnimator.start()
    }

    private fun lerp(start: Int, end: Int, fraction: Float): Int =
        (start + (end - start) * fraction).toInt()

    private fun navigate(destination: Destination) {
        if(destination != selectedDestination) languageTransition.finishImmediately()
        captureUiSession()
        val previousDestination = selectedDestination
        if (previousDestination == Destination.COURSES && destination != Destination.COURSES)
            courseSessionState.courseDetailKey = null
        selectedDestination = destination
        if (destination == Destination.SETTINGS && !restoringUiState) prewarmPublicDeadlinesIfEnabled()
        if (destination == Destination.SETTINGS) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        navigationViews.forEach { (item, view) ->
            val selected = item == destination
            view.isSelected = selected
            view.setThemeTextColor {
                if (!selected) Palette.muted
                else if (Palette.selection.preset == "default") Palette.primaryText
                else ColorThemeLogic.readableText(
                    Palette.primaryText,
                    if (currentLayoutSpec?.usesBottomNavigation == true) Palette.surface else Palette.selectionSurface,
                )
            }
            view.bindTheme("navigationTint") {
                val color = ColorStateList.valueOf(if (selected) Palette.primaryText else Palette.muted)
                view.compoundDrawableTintList = color
                view.foregroundTintList = color
            }
            view.setTypeface(Typeface.DEFAULT, if (item == destination) Typeface.BOLD else Typeface.NORMAL)
            if (currentLayoutSpec?.usesBottomNavigation == true) {
                view.animate().cancel()
                view.scaleX = 1f
                view.scaleY = 1f
                view.background = null
                UiText.localizeTree(view)
                return@forEach
            }
            view.animate().cancel()
            view.scaleX = 1f
            view.scaleY = 1f
            view.background = themedRoundedBackground(
                this, { if (selected) Palette.selectionSurface else Color.TRANSPARENT },
                radius = UiMetrics.controlRadiusDp)
            UiText.localizeTree(view)
        }
        phoneNavigationBar?.select(destination.ordinal, previousDestination != destination)
        updatePhoneNavigationVisibility()
        plannerPage = null
        informationQueryPage = null
        coursesPage = null
        settingsPage = null
        val page = when (destination) {
            Destination.PLANNER -> PlannerPage(
                this,
                plannerQueryState,
                scheduleRepository,
                classroomRepository,
                weatherRepository,
                activitySession.publicQueries,
                holidayRepository,
                preferences,
                currentLayoutSpec?.contentWidthDp ?: currentWindowWidthDp(),
                currentLayoutSpec?.usesBottomNavigation == true,
            ).also { plannerPage = it }.build()
            Destination.CALENDAR -> TeachingCalendarPage(
                this,
                scheduleRepository,
                holidayRepository,
                calendarDailyInfoRepository,
                preferences,
                currentLayoutSpec?.contentWidthDp ?: currentWindowWidthDp(),
                teachingCalendarSessionState,
                currentLayoutSpec?.usesBottomNavigation == true,
                activitySession.personalActivities,
                activitySession.sharedTimetables.snapshot(),
            ).build()
            Destination.QUERY -> FrameLayout(this).apply {
                setThemeBackgroundColor { Palette.background }
                addView(
                    InformationQueryPage(
                        activity = this@MainActivity,
                        shuttleRepository = shuttleBusRepository,
                        holidayRepository = holidayRepository,
                        dailyInfoRepository = calendarDailyInfoRepository,
                        preferences = preferences,
                        availableWidthDp = currentLayoutSpec?.contentWidthDp
                            ?: currentWindowWidthDp(),
                        sessionState = informationQuerySessionState,
                        usesBottomNavigation = currentLayoutSpec?.usesBottomNavigation == true,
                        gradesRepository = academicGradesRepository,
                        scheduleRepository = scheduleRepository,
                        campusPublicQueries = activitySession.publicQueries,
                    ).also { informationQueryPage = it }.build(),
                    FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    ),
                )
            }
            Destination.COURSES -> FrameLayout(this).apply {
                setThemeBackgroundColor { Palette.background }
                addView(InformationQueryPage(
                    activity = this@MainActivity,
                    shuttleRepository = shuttleBusRepository,
                    dailyInfoRepository = calendarDailyInfoRepository,
                    preferences = preferences,
                    availableWidthDp = currentLayoutSpec?.contentWidthDp ?: currentWindowWidthDp(),
                    sessionState = courseSessionState,
                    usesBottomNavigation = currentLayoutSpec?.usesBottomNavigation == true,
                    gradesRepository = academicGradesRepository,
                    scheduleRepository = scheduleRepository,
                    modes = InformationQueryMode.courseModes,
                    pageTitleText = "课程",
                    qmplusRepository = activitySession.qmplus,
                ).also { coursesPage = it }.build(), FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            }
            Destination.SETTINGS -> SettingsPage(
                this,
                credentialStore,
                preferences,
                scheduleRepository,
                classroomRepository,
                currentLayoutSpec?.contentWidthDp ?: currentWindowWidthDp(),
                currentLayoutSpec?.usesBottomNavigation == true,
                activitySession.settings,
            ).also { settingsPage = it }.build()
        }
        page.id = destination.pageViewID
        UiText.localizeTree(page)
        page.refreshColorTheme()
        content.removeAllViews()
        content.addView(
            page,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        restoreUiAnchor(page)
    }

    private fun captureUiSession() {
        if (restoringUiState) return
        settingsPage?.let { activitySession.settings = it.captureDraft() }
        if (!::content.isInitialized) return
        uiDescendants(content).filterIsInstance<android.widget.ScrollView>().filter { it.isAttachedToWindow }
            .forEach { scroll -> scroll.sessionKey()?.let { activitySession.scrollAnchors[it] = scroll.captureAnchor() } }
    }

    private fun restoreUiAnchor(page: View) {
        val revision = ++uiRestoreRevision
        restoringUiState = true
        page.postOnAnimation { page.postOnAnimation restore@ {
            if (revision != uiRestoreRevision) return@restore
            if (!page.isAttachedToWindow) { restoringUiState = false; return@restore }
            uiDescendants(page).filterIsInstance<android.widget.ScrollView>().forEach { scroll ->
                scroll.sessionKey()?.let { activitySession.scrollAnchors[it] }?.let(scroll::restoreAnchor)
            }
            restoringUiState = false
            plannerPage?.refreshTodayClassroomsIfNeeded()
        } }
    }

    fun refreshCurrentPage() {
        if (settingsRoute == SettingsRoute.FAVORITES) {
            favoriteDeadlinesPage?.refresh() ?: showFavoriteManagementOverlay()
            return
        }
        navigate(selectedDestination)
    }

    internal fun qmplusState(): QmplusRepository = activitySession.qmplus

    internal fun setQMplusEnabled(enabled: Boolean): Boolean {
        val repository = activitySession.qmplus
        if (!enabled) repository.setFeatureEnabled(false)
        return try {
            preferences.qmplusEnabled = enabled
            if (!repository.setFeatureEnabled(enabled) || repository.isFeatureEnabled != enabled) {
                if (enabled) runCatching { preferences.qmplusEnabled = false }
                throw IllegalStateException("无法保存本地偏好。")
            }
            true
        } catch (_: Exception) {
            Toast.makeText(this, uiText("无法保存本地偏好。"), Toast.LENGTH_LONG).show()
            false
        }
    }

    private fun maybeStartWarmQMplusRefresh() {
        if (!qmWarmRefreshForeground || isFinishing || isDestroyed || activitySession.uiOwner.current() !== this) return
        if (activitySession.qmplus.claimWarmRefresh()) connectQmplus(silentRefresh = true)
    }

    internal fun connectQmplus(startURL: String = QmplusPolicy.START_URL, silentRefresh: Boolean = false) {
        if (isFinishing || isDestroyed || activitySession.uiOwner.current() !== this) return
        if (!QmplusPolicy.isBusinessPage(startURL)) return
        val repository = activitySession.qmplus
        if (!repository.isFeatureEnabled) return
        val connection = repository.beginConnection() ?: return
        captureUiSession()
        runCatching {
            startActivityForResult(Intent(this, QmplusActivity::class.java)
                .putExtra(QmplusActivity.EXTRA_GENERATION, connection.generation)
                .putExtra(QmplusActivity.EXTRA_CONNECTION_TOKEN, connection.token)
                .putExtra(QmplusActivity.EXTRA_FEATURE_REVISION, connection.featureRevision)
                .putExtra(QmplusActivity.EXTRA_START_URL, startURL)
                .putExtra(QmplusActivity.EXTRA_SILENT_REFRESH, silentRefresh)
                .putExtra(QmplusActivity.EXTRA_MANUAL_CONTINUATION, !silentRefresh && repository.manualContinuationRequired)
                .putExtra(QmplusActivity.EXTRA_SAVED_LOGIN_ENABLED, repository.savedLoginStatus.enabled)
                .putExtra(QmplusActivity.EXTRA_SAVED_LOGIN_REVISION, repository.savedLoginStatus.revision)
                .putExtra(QmplusActivity.EXTRA_CLEAR_FIRST, repository.cookiesNeedClearing), QMPLUS_REQUEST_CODE)
        }.onFailure {
            repository.finishConnection(connection.token)
            repository.synchronizationFailed(connection.generation)
        }
    }

    internal fun disconnectQmplus() {
        runCatching { activitySession.qmplus.clear() }.onFailure {
            Toast.makeText(this, getString(R.string.qmplus_clear_failed), Toast.LENGTH_LONG).show()
        }
        if (!clearQmplusWebSession()) activitySession.qmplus.cookieClearCouldNotStart()
    }

    internal fun saveQmplusLogin(account: String, password: CharArray, onComplete: (Result<Unit>) -> Unit) {
        val repository = activitySession.qmplus
        val owner = activitySession.uiOwner
        repository.saveLogin(account, password, explicitOptIn = true) { result ->
            owner.current()?.let { current ->
                if (repository.pendingCookieClearAttempt != null && !current.clearQmplusWebSession())
                    repository.cookieClearCouldNotStart()
            }
            onComplete(result)
        }
    }

    internal fun disableQmplusSavedLogin(onComplete: (Result<Unit>) -> Unit) {
        activitySession.qmplus.disableSavedLogin(onComplete)
    }

    private fun clearQmplusWebSession(): Boolean = runCatching {
        val repository = activitySession.qmplus
        val attempt = checkNotNull(repository.pendingCookieClearAttempt)
        startService(Intent(this, QmplusClearService::class.java)
            .putExtra(QmplusActivity.EXTRA_GENERATION, attempt.generation)
            .putExtra(QmplusClearService.EXTRA_RECEIVER, QmplusClearReceiver(repository, attempt)))
    }.isSuccess

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        collectIncomingTimetable(intent)
        showIncomingTimetableIfReady()
    }

    private fun collectIncomingTimetable(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND || intent.type != "text/plain") return
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)
        intent.removeExtra(Intent.EXTRA_TEXT)
        if (text != null && text.length <= SharedTimetableCodec.maximumBytes) {
            val trimmed = text.trim()
            if (trimmed.startsWith(SharedTimetableCodec.prefix) || trimmed.startsWith(SharedTimetableCodec.compressedPrefix) ||
                trimmed.startsWith(SharedTimetableCodec.compactPrefix)) {
                activitySession.pendingIncomingTimetable = text.toString()
            }
        }
    }

    private fun showIncomingTimetableIfReady() {
        if (!applicationContentStarted || !privacyConsentStore.hasAcceptedCurrentPolicy) return
        val payload = activitySession.pendingIncomingTimetable ?: return
        selectedDestination.takeUnless { it == Destination.CALENDAR }?.let { navigate(Destination.CALENDAR) }
        adaptiveRoot.post {
            if (isCurrentUiOwner() && activitySession.pendingIncomingTimetable == payload) {
                activitySession.pendingIncomingTimetable = null
                sharedTimetableUi.previewText(payload)
            }
        }
    }

    internal fun showSharedTimetableMenu() = sharedTimetableUi.showMenu()
    internal fun calendarShareCredentialScope(): String? = credentialStore.cachedScope()
    internal fun previewSelectedTimetable(timetable: SharedTimetable) = sharedTimetableUi.previewSelectedTimetable(timetable)
    internal fun previewSelectedEvents(text: String) = sharedTimetableUi.previewSelectedEvents(text)

    internal fun sharedTimetableDidChange() {
        if (selectedDestination == Destination.CALENDAR) refreshCurrentPage()
    }

    internal fun pickSharedTimetableQr() {
        runCatching {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("image/*"), SHARED_TIMETABLE_READ_QR)
        }.onFailure { Toast.makeText(this, timetableShareText("无法打开图片选择器。", "Could not open the image picker."), Toast.LENGTH_LONG).show() }
    }

    internal fun saveSharedTimetableQr(payload: String) {
        activitySession.pendingSharedQrText = payload
        runCatching {
            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("image/png").putExtra(Intent.EXTRA_TITLE, "where-to-study-qr.png"), SHARED_TIMETABLE_SAVE_QR)
        }.onFailure {
            activitySession.pendingSharedQrText = null
            Toast.makeText(this, timetableShareText("无法打开保存位置选择器。", "Could not open the document picker."), Toast.LENGTH_LONG).show()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SHARED_TIMETABLE_READ_QR || requestCode == SHARED_TIMETABLE_SAVE_QR) {
            val payload = activitySession.pendingSharedQrText
            if (requestCode == SHARED_TIMETABLE_SAVE_QR) activitySession.pendingSharedQrText = null
            val uri = data?.data?.takeIf { it.scheme == "content" }
            if (resultCode != RESULT_OK || uri == null || !privacyConsentStore.hasAcceptedCurrentPolicy || isFinishing || isDestroyed) return
            if (requestCode == SHARED_TIMETABLE_READ_QR) {
                activitySession.localSharedTimetableWork({ SharedTimetableQr.readImage(it.contentResolver, uri) }) { activity, result ->
                    result.onSuccess { activity.sharedTimetableUi.preview(it) }.onFailure {
                        Toast.makeText(activity, activity.timetableShareText("没有读到有效的课表二维码。", "No valid timetable QR code was found."), Toast.LENGTH_LONG).show()
                    }
                }
            } else if (payload != null) {
                activitySession.localSharedTimetableWork({ context ->
                    val image = SharedTimetableQr.bitmap(payload)
                    try {
                        requireNotNull(context.contentResolver.openOutputStream(uri)).use {
                            check(image.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it))
                        }
                    } finally { image.recycle() }
                }) { activity, result ->
                    val text = if (result.isSuccess) activity.timetableShareText("二维码已保存。", "QR image saved.")
                        else activity.timetableShareText("无法保存二维码。", "Could not save the QR image.")
                    Toast.makeText(activity, text, Toast.LENGTH_LONG).show()
                }
            }
            return
        }
        if (requestCode != QMPLUS_REQUEST_CODE || isFinishing || isDestroyed) return
        val repository = activitySession.qmplus
        if (data?.getBooleanExtra(QmplusActivity.EXTRA_RECONNECT_REQUEST, false) == true) {
            val current = repository.connection
            val token = data.getStringExtra(QmplusActivity.EXTRA_CONNECTION_TOKEN)
            val generation = data.getLongExtra(QmplusActivity.EXTRA_GENERATION, -1)
            val featureRevision = data.getLongExtra(QmplusActivity.EXTRA_FEATURE_REVISION, -1)
            if (repository.isFeatureEnabled && current != null && current.token == token &&
                current.generation == generation && current.featureRevision == featureRevision &&
                repository.finishConnection(token)) connectQmplus()
            return // A recovery request never accepts the old page's result.
        }
        if (data?.getBooleanExtra(QmplusActivity.EXTRA_OWNER_EXPIRED, false) == true) {
            val expiredToken = data.getStringExtra(QmplusActivity.EXTRA_CONNECTION_TOKEN)
            if (repository.isFeatureEnabled &&
                (repository.finishConnection(expiredToken) || repository.connection == null))
                repository.connectionExpired()
            return
        }
        val token = data?.getStringExtra(QmplusActivity.EXTRA_CONNECTION_TOKEN) ?: repository.connection?.token
        if (!repository.finishConnection(token) || data == null) return
        val generation = data.getLongExtra(QmplusActivity.EXTRA_GENERATION, -1)
        if (data.getBooleanExtra(QmplusActivity.EXTRA_PAGE_NOT_READY, false)) {
            repository.synchronizationNotReady(generation)
            return
        }
        if (data.getBooleanExtra(QmplusActivity.EXTRA_CONNECT_REQUIRED, false)) {
            repository.connectionRequired(generation)
            return
        }
        if (data.getBooleanExtra(QmplusActivity.EXTRA_COOKIES_CLEARED, false))
            activitySession.qmplus.cookiesCleared(generation)
        data.getByteArrayExtra(QmplusActivity.EXTRA_SNAPSHOT)?.takeIf { resultCode == RESULT_OK }
            ?.let { activitySession.qmplus.accept(it, generation) }
        if (data.getBooleanExtra(QmplusActivity.EXTRA_SYNC_FAILED, false))
            activitySession.qmplus.synchronizationFailed(generation)
    }

    /** UI-only appearance update. Existing pages, input fields and scroll state stay mounted. */
    fun applyColorTheme(selection: ColorThemeSelection): Boolean {
        if (!ColorThemePreferences(this).save(selection)) return false
        Palette.configure(this)
        ThemeBindings.refreshAll(window.decorView)
        TodayCourseWidgetProvider.refresh(this)
        return true
    }

    fun openFavoriteManagement() {
        settingsRoute = SettingsRoute.FAVORITES
        showFavoriteManagementOverlay()
    }

    fun closeFavoriteManagement() {
        settingsRoute = SettingsRoute.MAIN
        favoriteDeadlinesOverlay?.let(adaptiveRoot::removeView)
        favoriteDeadlinesOverlay = null
        favoriteDeadlinesPage = null
        settingsPage?.favoriteDeadlinesDidChange()
    }

    internal fun favoriteDeadlinesDidChange() = settingsPage?.favoriteDeadlinesDidChange()

    private fun updatePhoneNavigationVisibility() {
        if (currentLayoutSpec?.usesBottomNavigation != true) return
        phoneNavigationBar?.visibility = if (keyboardVisible) View.INVISIBLE else View.VISIBLE
    }

    private fun showFavoriteManagementOverlay() {
        if (!::adaptiveRoot.isInitialized || selectedDestination != Destination.SETTINGS) return
        favoriteDeadlinesOverlay?.let(adaptiveRoot::removeView)
        val page = FavoriteDeadlinesPage(
            activity = this,
            preferences = preferences,
            availableWidthDp = currentWindowWidthDp(),
        )
        favoriteDeadlinesPage = page
        val overlay = page.build().apply {
            elevation = dp(24).toFloat()
            UiText.localizeTree(this)
        }
        favoriteDeadlinesOverlay = overlay
        adaptiveRoot.addView(
            overlay,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
    }

    @SuppressLint("GestureBackNavigation")
    @Deprecated("Legacy fallback below API 33; predictive back is registered in onCreate")
    override fun onBackPressed() {
        if (!handleAppBack()) super.onBackPressed()
    }

    private fun handleAppBack(): Boolean {
        if(languageTransition.phase != "idle"){languageTransition.finishImmediately();return true}
        if (selectedDestination == Destination.CALENDAR && teachingCalendarSessionState.shareSelection.active) {
            teachingCalendarSessionState.shareSelection.cancel()
            refreshCurrentPage()
            return true
        }
        if (selectedDestination != Destination.SETTINGS ||
            settingsRoute != SettingsRoute.FAVORITES
        ) return false
        closeFavoriteManagement()
        return true
    }

    fun updateAppLanguage(language: AppLanguage) {
        if (!isCurrentUiOwner()) return
        if(preferences.languageCode == language.code){languageTransition.cancel();return}
        if(!::adaptiveRoot.isInitialized) return
        val weakOwner=java.lang.ref.WeakReference(this)
        val systemLocales=Resources.getSystem().configuration.locales
        val systemLocale=AppLocale.preferredSupportedLocale((0 until systemLocales.size()).map(systemLocales::get))
        val target=AppLanguage.fromLocale(AppLocale.resolvedLocale(language,systemLocale)) ?: AppLanguage.ENGLISH
        val decor=window.decorView as? ViewGroup ?: return
        languageTransition.request(decor,adaptiveRoot,uiText("正在切换界面语言"),change={
            weakOwner.get()?.takeIf(MainActivity::isCurrentUiOwner)?.applyLanguageInPlace(language)
        },ready={
            weakOwner.get()?.let {owner -> owner.isCurrentUiOwner() && !owner.restoringUiState &&
                owner.languageResourcesAcknowledged && AppLocale.resolvedLanguage(owner)==target &&
                AppLanguage.fromLocale(owner.resources.configuration.locales[0])==target && owner.content.childCount>0 &&
                owner.content.getChildAt(0).isLaidOut && !owner.content.getChildAt(0).isLayoutRequested}==true
        })
    }

    private fun applyLanguageInPlace(language: AppLanguage) {
        if (!isCurrentUiOwner()) return
        languageResourcesAcknowledged = false
        val languageOwner = languageResourceRevision.incrementAndGet()
        captureUiSession()
        try{preferences.languageCode=language.code}catch(_:Exception){
            Toast.makeText(this,uiText("无法保存语言设置"),Toast.LENGTH_LONG).show();return
        }
        languageResources=AppLocale.wrap(applicationContext,language.code).resources
        activitySession.detachObservers()
        restoringUiState=true
        updateAdaptiveLayout(force=true)
        val weakOwner = java.lang.ref.WeakReference(this)
        val app = applicationContext
        languageTransition.runLocalLanguageWork {
            val current = { weakOwner.get()?.let { it.isCurrentUiOwner() && it.languageResourceRevision.get() == languageOwner &&
                it.preferences.languageCode == language.code } == true && !Thread.currentThread().isInterrupted }
            val complete = runCatching {
                if (!current()) return@runCatching false
                val widget = TodayCourseWidgetProvider.refreshTracked(app, current)
                val summary = DailyCourseSummaryScheduler.reconcileAt(app, forceReschedule = true, isActive = current)
                val reminders = CourseReminderScheduler.reconcile(app, force = true, isActive = current)
                widget && summary && reminders && current()
            }.getOrDefault(false)
            weakOwner.get()?.runOnUiThread {
                weakOwner.get()?.takeIf { it.isCurrentUiOwner() && it.languageResourceRevision.get() == languageOwner &&
                    it.preferences.languageCode == language.code }?.languageResourcesAcknowledged = complete
            }
        }
    }

    internal fun languageTransitionPhase(): String = languageTransition.phase
    internal fun languageTransitionReadyFrames(): Int = languageTransition.readyFrameCount

    internal fun showCachedCourseDetails(key: String): Boolean {
        if (!isCurrentUiOwner()) return false
        val cloud = calendarDailyInfoRepository.currentTeachingCloudCourses()?.any { "teaching-cloud.course.${it.id}" == key } == true
        val qm = qmplusState().takeIf { it.isFeatureEnabled }?.snapshot?.let(QmplusSnapshotCodec::assessmentCourses)
            ?.courses?.any { "qmplus.course.${it.id}" == key } == true
        if (!cloud && !qm) return false
        courseSessionState.selectedMode = InformationQueryMode.COURSES
        courseSessionState.automaticCourseLoadAttempted = true
        courseSessionState.courseDetailKey = key
        navigate(Destination.COURSES)
        return true
    }

    internal fun calendarShowsOtherQMplusCourses(): Boolean = courseSessionState.showsOtherQmCourses

    internal fun isCurrentUiOwner(): Boolean = !isFinishing && !isDestroyed && activitySession.uiOwner.current() === this
    internal fun allowsAutomaticPageLoads(): Boolean = !restoringUiState

    private fun showsCurrentClassrooms(campusID: String?): Boolean =
        selectedDestination == Destination.PLANNER &&
            (campusID == null || plannerQueryState.campusID == campusID) &&
            plannerPage?.showsTodayClassrooms() == true

    fun refreshPlannerIfVisible(campusID: String? = null) {
        if (showsCurrentClassrooms(campusID)) plannerPage?.refreshClassroomsInPlace()
    }

    fun refreshPlannerWeatherIfVisible() {
        if (selectedDestination == Destination.PLANNER) plannerPage?.refreshWeatherInPlace()
    }

    internal fun weatherCompletionCallback(): () -> Unit {
        val owner = activitySession.uiOwner
        return { owner.current()?.refreshPlannerWeatherIfVisible() }
    }

    internal fun classroomCompletionCallback(
        userRequested: Boolean = false,
        campusID: String? = null,
        automaticRequest: Boolean = false,
    ): (Result<ClassroomsCache>) -> Unit {
        val owner = activitySession.uiOwner
        val day = ClassroomRepository.today()
        val generation = LocalDataCoordinator.snapshot()
        val gate = activitySession.plannerClassroomRefresh
        return completion@{ result ->
            if (automaticRequest && campusID != null) gate.complete(day, campusID, generation, result.isSuccess)
            if (!LocalDataCoordinator.isCurrent(generation) || ClassroomRepository.today() != day) return@completion
            owner.current()?.let { current ->
                if (!current.isCurrentUiOwner() || !current.showsCurrentClassrooms(campusID)) return@let
                current.refreshPlannerIfVisible(campusID)
                if (userRequested) Toast.makeText(current, current.uiText(if (result.isSuccess)
                    "当天空教室已更新" else result.exceptionOrNull()?.message ?: "当天空教室获取失败"), Toast.LENGTH_LONG).show()
            }
        }
    }

    internal fun scheduleCompletionCallback(userRequested: Boolean = false,
        refreshOtherPages: Boolean = true): (Result<ScheduleSnapshot>) -> Unit {
        val owner = activitySession.uiOwner
        return { result -> owner.current()?.publishScheduleCompletion(result, userRequested, refreshOtherPages) }
    }

    private fun publishScheduleCompletion(result: Result<ScheduleSnapshot>, userRequested: Boolean,
        refreshOtherPages: Boolean) {
        if (result.isSuccess) reconcileDailyCourseNotifications()
        if (userRequested) Toast.makeText(this, uiText(result.fold(
            onSuccess = { "个人课表已更新，共 ${it.courses.size} 门课程" },
            onFailure = { it.message ?: "个人课表获取失败" })), Toast.LENGTH_LONG).show()
        scheduleDidRefresh(result.isSuccess, refreshOtherPages)
    }

    fun refreshCalendarIfVisible() {
        if (selectedDestination == Destination.CALENDAR) refreshCurrentPage()
    }

    internal fun clearAcademicGrades() { academicGradesRepository.clear(); academicGradesRepository.reconcile() }

    fun prewarmPublicDeadlinesIfEnabled() {
        if (!preferences.hasEnabledPublicDeadlines) return
        calendarDailyInfoRepository.prewarmDeadlines()
    }

    fun validateCustomDeadlineFeed(
        sourceURL: String,
        onComplete: (Result<CustomDeadlineFeedMetadata>) -> Unit,
    ) {
        calendarDailyInfoRepository.validateCustomFeed(sourceURL, onComplete)
    }

    internal fun isCustomValidationPending() = activitySession.customValidationPending

    internal fun validateAndSaveCustomDeadlineFeed(sourceURL: String, enabled: Boolean) {
        val retained = activitySession
        if (retained.customValidationPending) return
        val token = ++retained.customValidationToken
        val generation = LocalDataCoordinator.snapshot()
        retained.customValidationPending = true
        retained.dailyInfo.validateCustomFeed(sourceURL) { result ->
            if (token != retained.customValidationToken) return@validateCustomFeed
            retained.customValidationPending = false
            if (!LocalDataCoordinator.isCurrent(generation)) return@validateCustomFeed
            result.onSuccess {
                retained.preferences.customDeadlinesURL = sourceURL
                retained.preferences.customDeadlinesEnabled = enabled
                retained.dailyInfo.reloadDeadlineSettings()
                val key = "id/${R.id.settings_custom_deadlines_url}"
                retained.settings?.let { draft -> draft.inputs[key]?.takeIf { it.text.trim() == sourceURL }?.let { input ->
                    retained.settings = draft.copy(inputs = draft.inputs + (key to input.copy(text = sourceURL)))
                } }
            }
            retained.uiOwner.current()?.let { current ->
                current.settingsPage?.customValidationDidComplete(sourceURL, result)
                Toast.makeText(current, current.uiText(result.fold(
                    onSuccess = { "自定义日程已保存：${it.sourceName}，${it.itemCount} 项" },
                    onFailure = { it.message ?: "自定义日程校验失败。" })), Toast.LENGTH_LONG).show()
            }
        }
    }

    fun reloadDeadlineSettings() {
        calendarDailyInfoRepository.reloadDeadlineSettings()
        if (selectedDestination == Destination.CALENDAR) refreshCurrentPage()
    }

    fun performControlHaptic(source: View? = null) {
        if (DailyCourseNotificationRuntimeMode.isUiTesting) {
            controlHapticEventCount += 1
        }
        val target = source?.takeIf(View::isAttachedToWindow) ?: window.decorView
        target.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
    }

    fun setDailyCourseNotificationsEnabled(
        enabled: Boolean,
        onComplete: (Boolean) -> Unit,
    ) = setCourseNotificationEnabled(CourseNotificationKind.DAILY_SUMMARY, enabled, onComplete)

    fun setCourseRemindersEnabled(enabled: Boolean, onComplete: (Boolean) -> Unit) =
        setCourseNotificationEnabled(CourseNotificationKind.PRE_CLASS, enabled, onComplete)

    private fun notificationPermissionGranted(kind: CourseNotificationKind): Boolean = when (kind) {
        CourseNotificationKind.DAILY_SUMMARY -> DailyCourseSummaryNotificationRuntime.hasPermission(this)
        CourseNotificationKind.PRE_CLASS -> CourseReminderNotificationRuntime.hasPermission(this)
    }

    private fun authorizeCourseNotification(kind: CourseNotificationKind): Boolean = when (kind) {
        CourseNotificationKind.DAILY_SUMMARY -> DailyCourseSummaryScheduler.authorize(this).also {
            if (it) DailyCourseSummaryScheduler.reconcile(this)
        }
        CourseNotificationKind.PRE_CLASS -> CourseReminderScheduler.authorize(this)
    }

    private fun revokeCourseNotification(kind: CourseNotificationKind): Boolean = when (kind) {
        CourseNotificationKind.DAILY_SUMMARY -> DailyCourseSummaryScheduler.revoke(this)
        CourseNotificationKind.PRE_CLASS -> CourseReminderScheduler.revoke(this)
    }

    private fun setCourseNotificationEnabled(kind: CourseNotificationKind, enabled: Boolean, onComplete: (Boolean) -> Unit) {
        if (!enabled) {
            if (notificationPermissionRequestPending && notificationPermissionKind == kind) {
                notificationPermissionRequestPending = false
                pendingNotificationPermissionCompletion = null
            }
            val disabled = revokeCourseNotification(kind)
            onComplete(!disabled)
            return
        }
        if (notificationPermissionRequestPending) { onComplete(false); return }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermissionRequestPending = true
            notificationPermissionKind = kind
            notificationPermissionAccountKey = CourseReminderScheduler.accountKey(this)
            pendingNotificationPermissionCompletion = onComplete
            runCatching {
                requestPermissions(
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    NOTIFICATION_PERMISSION_REQUEST_CODE,
                )
            }.onFailure {
                notificationPermissionRequestPending = false
                pendingNotificationPermissionCompletion = null
                revokeCourseNotification(kind)
                onComplete(false)
            }
            return
        }
        if (!notificationPermissionGranted(kind)) {
            revokeCourseNotification(kind)
            onComplete(false)
            return
        }
        onComplete(authorizeCourseNotification(kind))
    }

    fun clearDailyCourseNotificationsForAccountChange(): Boolean {
        notificationPermissionRequestPending = false
        pendingNotificationPermissionCompletion = null
        val dailyRevoked = DailyCourseSummaryScheduler.revoke(this)
        val preClassRevoked = CourseReminderScheduler.revoke(this)
        return dailyRevoked && preClassRevoked
    }

    fun reconcileDailyCourseNotifications() {
        activitySession.reconcileNotifications(force = true)
    }

    fun personalScheduleWasEdited() {
        // Cancel an already displayed summary and invalidate any in-flight draft
        // before a deleted occurrence can be delivered from its older snapshot.
        DailyCourseSummaryNotificationRuntime.cancel(this)
        CourseReminderNotificationRuntime.cancel(this)
        activitySession.reconcileNotifications(force = true)
        if (selectedDestination == Destination.SETTINGS) settingsPage?.scheduleDidRefresh()
        else refreshCurrentPage()
    }

    fun importCachedScheduleToSystemCalendar(
        onComplete: (Result<SystemCalendarImportResult>) -> Unit,
    ) {
        val schedule = scheduleRepository.schedule
        if (schedule == null) {
            onComplete(Result.failure(SystemCalendarImportException("请先获取个人课表。")))
            return
        }
        if (calendarImportInFlight || systemCalendarImporter.isImporting) {
            onComplete(Result.failure(SystemCalendarImportException("课表正在导入系统日历。")))
            return
        }

        calendarImportInFlight = true
        calendarImportKind = CalendarImportKind.SCHEDULE
        val pending = PendingCalendarImport.Schedule(schedule, onComplete)
        if (hasCalendarPermissions()) {
            startCalendarImport(pending)
            return
        }
        pendingCalendarImport = pending
        calendarPermissionRequestPending = true
        runCatching {
            requestPermissions(CALENDAR_PERMISSIONS, CALENDAR_PERMISSION_REQUEST_CODE)
        }.onFailure { error ->
            finishCalendarImport(
                pending,
                Result.failure(SystemCalendarImportException("无法申请系统日历权限。", error)),
            )
        }
    }

    fun importFavoriteDeadlinesToSystemCalendar(
        onComplete: (Result<SystemCalendarImportResult>) -> Unit,
    ) {
        val favorites = preferences.favoriteDeadlines
        if (favorites.isEmpty()) {
            onComplete(Result.failure(SystemCalendarImportException("暂无已收藏日程。")))
            return
        }
        if (calendarImportInFlight || systemCalendarImporter.isImporting) {
            onComplete(Result.failure(SystemCalendarImportException("日历正在导入，请稍后重试。")))
            return
        }
        calendarImportInFlight = true
        calendarImportKind = CalendarImportKind.FAVORITES
        val pending = PendingCalendarImport.Favorites(favorites, onComplete)
        if (hasCalendarPermissions()) {
            startCalendarImport(pending)
            return
        }
        pendingCalendarImport = pending
        calendarPermissionRequestPending = true
        runCatching {
            requestPermissions(CALENDAR_PERMISSIONS, CALENDAR_PERMISSION_REQUEST_CODE)
        }.onFailure { error ->
            finishCalendarImport(
                pending,
                Result.failure(SystemCalendarImportException("无法申请系统日历权限。", error)),
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            val currentRequest = CourseReminderPlanning.requestMatchesAccount(notificationPermissionRequestPending,
                notificationPermissionAccountKey, CourseReminderScheduler.accountKey(this))
            val kind = notificationPermissionKind
            val enabled = currentRequest && notificationPermissionGranted(kind) && authorizeCourseNotification(kind)
            if (currentRequest && !enabled) revokeCourseNotification(kind)
            notificationPermissionRequestPending = false
            pendingNotificationPermissionCompletion?.invoke(enabled)
            pendingNotificationPermissionCompletion = null
            if (selectedDestination == Destination.SETTINGS) refreshCurrentPage()
            return
        }
        if (requestCode != CALENDAR_PERMISSION_REQUEST_CODE) return
        if (applicationContentStarted && !DailyCourseNotificationRuntimeMode.isUiTesting) {
            holidayRepository.refreshDeviceHolidays()
            refreshHolidayYears()
        }
        val pending = pendingCalendarImport
        pendingCalendarImport = null
        val shouldResume = calendarPermissionRequestPending
        calendarPermissionRequestPending = false
        if (hasCalendarPermissions()) {
            if (pending != null) {
                startCalendarImport(pending)
            } else if (shouldResume) {
                resumeCalendarImportAfterRecreation()
            }
        } else {
            val failure = Result.failure<SystemCalendarImportResult>(
                SystemCalendarImportException("需要允许日历读写权限才能导入日程。"),
            )
            if (pending != null) {
                finishCalendarImport(pending, failure)
            } else if (shouldResume) {
                showCalendarImportResult(failure)
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString(SELECTED_DESTINATION_KEY, selectedDestination.name)
        outState.putString(SETTINGS_ROUTE_KEY, settingsRoute.name)
        outState.putString(
            INFORMATION_QUERY_MODE_KEY,
            informationQuerySessionState.selectedMode.name,
        )
        outState.putString(COURSE_MODE_KEY, courseSessionState.selectedMode.name)
        navigationRailCollapsedOverride?.let { outState.putBoolean(NAVIGATION_RAIL_COLLAPSED_KEY, it) }
        outState.putBoolean(
            CALENDAR_PERMISSION_PENDING_KEY,
            calendarPermissionRequestPending || pendingCalendarImport != null,
        )
        outState.putLong(
            CALENDAR_IMPORT_TOKEN_KEY,
            calendarImportToken ?: NO_CALENDAR_IMPORT_TOKEN,
        )
        outState.putString(CALENDAR_IMPORT_KIND_KEY, calendarImportKind.name)
        outState.putBoolean(
            NOTIFICATION_PERMISSION_PENDING_KEY,
            notificationPermissionRequestPending,
        )
        outState.putString(NOTIFICATION_PERMISSION_KIND_KEY, notificationPermissionKind.name)
        outState.putString(NOTIFICATION_PERMISSION_ACCOUNT_KEY, notificationPermissionAccountKey)
        outState.putLong(
            TEACHING_CALENDAR_DATE_KEY,
            teachingCalendarSessionState.selectedDate.timeInMillis,
        )
        outState.putString(
            TEACHING_CALENDAR_MODE_KEY,
            teachingCalendarSessionState.selectedMode.name,
        )
        outState.putBoolean(
            TEACHING_CALENDAR_MONTH_EXPANDED_KEY,
            teachingCalendarSessionState.monthExpanded,
        )
        outState.putFloat(
            TEACHING_CALENDAR_MONTH_POSITION_KEY,
            teachingCalendarSessionState.monthSheetPosition,
        )
        teachingCalendarSessionState.monthDetailsDateKey?.let { dateKey ->
            outState.putString(TEACHING_CALENDAR_MONTH_DETAILS_DATE_KEY, dateKey)
        }
        outState.putInt(
            TEACHING_CALENDAR_MONTH_DETAILS_SCROLL_Y_KEY,
            teachingCalendarSessionState.monthDetailsScrollY,
        )
        outState.putBoolean(
            TEACHING_CALENDAR_DAY_WEEK_AGENDA_EXPANDED_KEY,
            teachingCalendarSessionState.dayWeekAgendaExpanded,
        )
        super.onSaveInstanceState(outState)
    }

    fun clearAllLocalData(): LocalDataClearResult {
        val failures = mutableListOf<String>()
        fun clearItem(label: String, operation: () -> Unit) {
            runCatching(operation).onFailure { failures += label }
        }

        notificationPermissionRequestPending = false
        pendingNotificationPermissionCompletion = null
        if (!DailyClassroomRefreshScheduler.cancel(this)) {
            failures += "空教室后台刷新"
            runCatching(::refreshCurrentPage)
            return LocalDataClearResult(failures)
        }
        if (!clearDailyCourseNotificationsForAccountChange()) {
            failures += "课程提醒授权"
            runCatching(::refreshCurrentPage)
            return LocalDataClearResult(failures)
        }
        LocalDataCoordinator.clear {
            academicGradesRepository.clear()
            calendarDailyInfoRepository.clearAssignments()
            clearItem("QMplus 课程缓存") {
                setQMplusEnabled(false)
                activitySession.qmplus.clear()
            }
            clearItem("账号和密码") { credentialStore.clear() }
            updates.invalidate()
            clearItem("应用设置") { preferences.clear() }
            clearItem("颜色主题") { ColorThemePreferences(this).clear() }
            clearItem("后台刷新状态") { DailyClassroomRetryStore(this).clear() }
            clearItem("个人课表") { scheduleRepository.clearLocalDataCoordinated() }
            clearItem(timetableShareText("他人课表", "Shared timetables")) { activitySession.sharedTimetables.clear() }
            clearItem(uiText("个人活动")) { activitySession.personalActivities.clear() }
            clearItem("空教室缓存") { classroomRepository.clearLocalDataCoordinated() }
            clearItem("节假日缓存") {
                if (activitySession.holidayDelegate.isInitialized()) {
                    holidayRepository.clearLocalDataCoordinated()
                } else {
                    HolidayStore(this).clear()
                }
            }
        }
        if (!DailyClassroomRefreshScheduler.cancel(this)) {
            failures += "空教室后台刷新"
        }
        clearItem("颜色主题界面") {
            Palette.configure(this)
            ThemeBindings.refreshAll(window.decorView)
            TodayCourseWidgetProvider.refresh(this)
        }
        activitySession.settings = null
        if (sharedTimetableUiDelegate.isInitialized()) sharedTimetableUi.dismiss()
        activitySession.pendingSharedQrText = null
        activitySession.pendingIncomingTimetable = null
        activitySession.calendar?.shareSelection?.cancel()
        activitySession.customValidationToken++
        activitySession.customValidationPending = false
        activitySession.scrollAnchors.clear()
        settingsPage = null
        runCatching(::refreshCurrentPage)
        val cookieClearStarted = clearQmplusWebSession()
        if (!cookieClearStarted) {
            failures += "QMplus 网页会话"
            activitySession.qmplus.cookieClearCouldNotStart()
        }
        return LocalDataClearResult(failures, if (cookieClearStarted) listOf("QMplus 网页会话") else emptyList())
    }

    fun clearCalendarAssignmentData() {
        calendarDailyInfoRepository.clearAssignments()
        activitySession.courses?.automaticCourseLoadAttempted = false
    }

    private fun refreshClassroomsAtStartup() {
        if (DailyCourseNotificationRuntimeMode.isUiTesting) return
        val owner = activitySession.uiOwner
        val generation = LocalDataCoordinator.snapshot()
        classroomRepository.whenCacheRestored {
            if (LocalDataCoordinator.isCurrent(generation)) owner.current()?.let { current ->
                val campusID = current.plannerQueryState.campusID
                if (current.classroomRepository.campus(campusID) != null) current.refreshPlannerIfVisible(campusID)
            }
        }
        refreshPlannerClassroomsIfNeeded(ClassroomRepository.today(), showsToday = plannerQueryState.forecastDate == null, startup = true)
    }

    internal fun refreshPlannerClassroomsIfNeeded(day: String, showsToday: Boolean, startup: Boolean = false) {
        if (!isCurrentUiOwner() || day != ClassroomRepository.today()) return
        val campusID = plannerQueryState.campusID
        val generation = LocalDataCoordinator.snapshot()
        if (activitySession.plannerClassroomRefresh.claim(
                day, campusID, showsToday, (startup || allowsAutomaticPageLoads()) && privacyConsentStore.hasAcceptedCurrentPolicy,
                DailyCourseNotificationRuntimeMode.isUiTesting, classroomRepository.campus(campusID)?.targetDate, generation
            )) {
            classroomRepository.refresh(
                force = false,
                campusID = campusID,
                onComplete = classroomCompletionCallback(campusID = campusID, automaticRequest = true),
            )
            if (classroomRepository.isRefreshing(campusID)) refreshPlannerIfVisible(campusID)
        }
    }

    private fun refreshScheduleAtStartup() {
        val retained = activitySession
        scheduleRepository.whenCacheRestored {
            retained.uiOwner.current()?.let { current ->
                current.scheduleDidRefresh()
                current.informationQueryPage?.credentialsDidRestore()
                current.coursesPage?.credentialsDidRestore()
            }
            retained.schedule.refreshAtStartup { result ->
                retained.uiOwner.current()?.publishScheduleCompletion(result, false, true)
            }
        }
    }

    internal fun scheduleDidRefresh(succeeded: Boolean = true, refreshOtherPages: Boolean = true) {
        if (!::content.isInitialized) return
        when (selectedDestination) {
            Destination.QUERY -> informationQueryPage?.scheduleDidRefresh()
            Destination.COURSES -> coursesPage?.scheduleDidRefresh()
            Destination.SETTINGS -> settingsPage?.scheduleDidRefresh()
            else -> if (succeeded && refreshOtherPages) refreshCurrentPage()
        }
    }

    override fun onRetainNonConfigurationInstance(): Any {
        captureUiSession()
        activitySession.detachObservers()
        return activitySession
    }

    override fun onDestroy() {
        if (sharedTimetableUiDelegate.isInitialized()) sharedTimetableUi.dismiss()
        newAssignmentsDialog?.setOnDismissListener(null)
        newAssignmentsDialog?.dismiss()
        newAssignmentsDialog = null
        newAssignmentsDialogBatchID = null
        qmWarmRefreshForeground = false
        if (applicationContentStarted) activitySession.qmplus.removeObserver(this)
        languageTransition.close()
        if (::adaptiveRoot.isInitialized) adaptiveRoot.removeCallbacks(applyAdaptiveLayout)
        navigationRailAnimator?.cancel()
        pendingCalendarImport = null
        pendingNotificationPermissionCompletion = null
        activitySession.uiOwner.detach(this)
        activitySession.detachObservers()
        if (!isChangingConfigurations) activitySession.close()
        if (systemCalendarImporterDelegate.isInitialized()) {
            systemCalendarImporter.close()
        }
        super.onDestroy()
    }

    private fun showNewAssignmentNotices() {
        val batch = activitySession.newAssignments.current()
        if (newAssignmentsDialog != null) {
            if (newAssignmentsDialogBatchID == batch?.id) return
            newAssignmentsDialog?.setOnDismissListener(null)
            newAssignmentsDialog?.dismiss()
            newAssignmentsDialog = null
            newAssignmentsDialogBatchID = null
        }
        if (!applicationContentStarted || isFinishing || isDestroyed ||
            privacyConsentDialog?.isShowing == true) return
        if (batch == null) return
        val items = batch.items
        newAssignmentsDialogBatchID = batch.id
        newAssignmentsDialog = AlertDialog.Builder(this)
            .setTitle(getString(R.string.new_assignments_title, items.size))
            .setMessage(NewAssignmentNotice.preview(items).joinToString("\n\n") { item ->
                listOfNotNull(item.title, item.course, item.deadline).joinToString("\n")
            } + if (items.size > 8) "\n\n… +${items.size - 8}" else "")
            .setPositiveButton(android.R.string.ok, null)
            .setNeutralButton(if (batch.destination == InformationQueryMode.COURSES) uiText(batch.destination.label)
                else getString(R.string.course_open_assignments_query)) { _, _ ->
                courseSessionState.selectedMode = batch.destination
                navigate(Destination.COURSES)
            }
            .create().also { dialog ->
                dialog.setOnDismissListener {
                    newAssignmentsDialog = null
                    newAssignmentsDialogBatchID = null
                    activitySession.newAssignments.acknowledge(batch.id)
                    if (!isDestroyed && !isFinishing) showNewAssignmentNotices()
                }
                dialog.show()
            }
    }

    private fun hasCalendarPermissions(): Boolean = CALENDAR_PERMISSIONS.all { permission ->
        checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    }

    private fun startCalendarImport(pending: PendingCalendarImport) {
        pendingCalendarImport = null
        calendarPermissionRequestPending = false
        val registration = when (pending) {
            is PendingCalendarImport.Schedule -> systemCalendarImporter.importSchedule(
                pending.schedule,
            ) { result -> finishCalendarImport(pending, result) }
            is PendingCalendarImport.Favorites -> systemCalendarImporter.importFavorites(
                pending.favorites,
            ) { result -> finishCalendarImport(pending, result) }
        }
        registration.onSuccess { calendarImportToken = it.token }
            .onFailure { error ->
                finishCalendarImport(pending, Result.failure(error))
            }
    }

    private fun finishCalendarImport(
        pending: PendingCalendarImport,
        result: Result<SystemCalendarImportResult>,
    ) {
        calendarImportInFlight = false
        calendarPermissionRequestPending = false
        calendarImportToken = null
        if (pendingCalendarImport === pending) pendingCalendarImport = null
        pending.onComplete(result)
    }

    private fun reattachCalendarImport(token: Long) {
        calendarImportInFlight = true
        if (systemCalendarImporter.attach(token) { result ->
                calendarImportInFlight = false
                calendarImportToken = null
                showCalendarImportResult(result)
            }
        ) {
            return
        }
        calendarImportInFlight = false
        calendarImportToken = null
        showCalendarImportResult(
            Result.failure(SystemCalendarImportException("系统日历同步已中断，请重试。")),
        )
    }

    private fun resumeCalendarImportAfterRecreation() {
        calendarPermissionRequestPending = false
        if (systemCalendarImporter.isImporting) return
        calendarImportInFlight = true
        when (calendarImportKind) {
            CalendarImportKind.SCHEDULE -> {
                val schedule = scheduleRepository.schedule
                if (schedule == null) {
                    calendarImportInFlight = false
                    showCalendarImportResult(
                        Result.failure(SystemCalendarImportException("请先获取个人课表。")),
                    )
                    return
                }
                startCalendarImport(PendingCalendarImport.Schedule(schedule, ::showCalendarImportResult))
            }
            CalendarImportKind.FAVORITES -> startCalendarImport(
                PendingCalendarImport.Favorites(
                    preferences.favoriteDeadlines,
                    ::showCalendarImportResult,
                ),
            )
        }
    }

    private fun showCalendarImportResult(result: Result<SystemCalendarImportResult>) {
        result.onSuccess { summary ->
            android.widget.Toast.makeText(
                this,
                uiText("已同步 ${summary.totalEvents} 条${summary.itemLabel}到系统日历。"),
                android.widget.Toast.LENGTH_LONG,
            ).show()
        }.onFailure { error ->
            android.widget.Toast.makeText(
                this,
                uiText(error.message ?: "系统日历导入失败。"),
                android.widget.Toast.LENGTH_LONG,
            ).show()
        }
    }

    private fun applySystemInsets(root: View) {
        root.setOnApplyWindowInsetsListener { view, insets ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val safe = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
                view.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                val imeVisible = insets.isVisible(WindowInsets.Type.ime())
                if (keyboardVisible != imeVisible) {
                    keyboardVisible = imeVisible
                    updatePhoneNavigationVisibility()
                    if (imeVisible) view.post {
                        currentFocus?.takeIf { it.isAttachedToWindow }?.let { field ->
                            field.requestRectangleOnScreen(Rect(0, 0, field.width, field.height), true)
                        }
                    }
                }
            } else {
                @Suppress("DEPRECATION")
                view.setPadding(
                    insets.systemWindowInsetLeft,
                    insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight,
                    insets.systemWindowInsetBottom,
                )
            }
            scheduleAdaptiveLayout()
            insets
        }
    }

    private fun configureSystemBarIcons() {
        val isLight = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK !=
            Configuration.UI_MODE_NIGHT_YES
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val lightBars = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            window.insetsController?.setSystemBarsAppearance(if (isLight) lightBars else 0, lightBars)
            return
        }

        @Suppress("DEPRECATION")
        var flags = if (isLight) View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR else 0
        if (isLight && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            flags = flags or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
        }
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = flags
    }

    private fun showPrivacyConsentDialog() {
        if (privacyConsentDialog?.isShowing == true || isFinishing || isDestroyed) return

        val dialogContent = LinearLayout(this).apply {
            id = R.id.privacy_consent_dialog_content
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), dp(4), dp(24), dp(4))
            addView(TextView(this@MainActivity).apply {
                text = getString(R.string.privacy_consent_summary)
                textSize = 14f
                setThemeTextColor { Palette.text }
                setLineSpacing(0f, 1.15f)
            })
            addView(TextView(this@MainActivity).apply {
                id = R.id.privacy_consent_full_policy
                text = getString(R.string.view_full_privacy_policy)
                textSize = 15f
                gravity = Gravity.CENTER
                setThemeTextColor { Palette.primaryText }
                setTypeface(typeface, Typeface.BOLD)
                background = themedRoundedBackground(
                    this@MainActivity, { Palette.surface }, { Palette.primary },
                    radius = UiMetrics.controlRadiusDp)
                isClickable = true
                isFocusable = true
                contentDescription = getString(R.string.view_full_privacy_policy)
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    dp(UiMetrics.controlHeightDp),
                ).apply { topMargin = dp(18) }
                setOnClickListener { source ->
                    performControlHaptic(source)
                    runCatching {
                        startActivity(
                            Intent(
                                Intent.ACTION_VIEW,
                                Uri.parse(PrivacyConsentStore.PRIVACY_POLICY_URL),
                            ),
                        )
                    }.onFailure {
                        Toast.makeText(
                            this@MainActivity,
                            getString(R.string.privacy_policy_open_failed),
                            Toast.LENGTH_LONG,
                        ).show()
                    }
                }
            })
        }

        val dialog = AlertDialog.Builder(this)
            .setTitle(R.string.privacy_consent_title)
            .setView(dialogContent)
            .setNegativeButton(R.string.privacy_consent_decline, null)
            .setPositiveButton(R.string.privacy_consent_accept, null)
            .create()
            .apply {
                setCancelable(false)
                setCanceledOnTouchOutside(false)
                setOnShowListener {
                    getButton(AlertDialog.BUTTON_NEGATIVE).setOnClickListener {
                        performControlHaptic(it)
                        dismiss()
                        privacyConsentDialog = null
                        finishAffinity()
                    }
                    getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                        performControlHaptic(it)
                        runCatching(privacyConsentStore::acceptCurrentPolicy)
                            .onSuccess {
                                dismiss()
                                privacyConsentDialog = null
                                startApplicationContent()
                            }
                            .onFailure {
                                Toast.makeText(
                                    this@MainActivity,
                                    getString(R.string.privacy_consent_save_failed),
                                    Toast.LENGTH_LONG,
                                ).show()
                            }
                    }
                }
            }
        privacyConsentDialog = dialog
        dialog.show()
        UiText.localizeDialog(dialog)
    }

    private companion object {
        const val ADAPTIVE_LAYOUT_DEBOUNCE_MILLIS = 80L
        const val NAVIGATION_RAIL_ANIMATION_MILLIS = 240L
        const val NAVIGATION_RAIL_COLLAPSED_KEY = "navigation_rail_collapsed_override"
        const val SELECTED_DESTINATION_KEY = "selected_destination"
        const val SETTINGS_ROUTE_KEY = "settings_route"
        const val INFORMATION_QUERY_MODE_KEY = "information_query_mode"
        const val COURSE_MODE_KEY = "course_mode"
        const val QMPLUS_REQUEST_CODE = 7401
        const val SHARED_TIMETABLE_READ_QR = 7402
        const val SHARED_TIMETABLE_SAVE_QR = 7403
        const val CALENDAR_PERMISSION_REQUEST_CODE = 4107
        const val CALENDAR_PERMISSION_PENDING_KEY = "calendar_permission_request_pending"
        const val CALENDAR_IMPORT_TOKEN_KEY = "calendar_import_token"
        const val CALENDAR_IMPORT_KIND_KEY = "calendar_import_kind"
        const val NO_CALENDAR_IMPORT_TOKEN = 0L
        const val NOTIFICATION_PERMISSION_REQUEST_CODE = 4108
        const val NOTIFICATION_PERMISSION_PENDING_KEY = "notification_permission_request_pending"
        const val NOTIFICATION_PERMISSION_KIND_KEY = "notification_permission_kind"
        const val NOTIFICATION_PERMISSION_ACCOUNT_KEY = "notification_permission_account"
        const val TEACHING_CALENDAR_DATE_KEY = "teaching_calendar_date"
        const val TEACHING_CALENDAR_MODE_KEY = "teaching_calendar_mode"
        const val TEACHING_CALENDAR_MONTH_EXPANDED_KEY = "teaching_calendar_month_expanded"
        const val TEACHING_CALENDAR_MONTH_POSITION_KEY = "teaching_calendar_month_position"
        const val TEACHING_CALENDAR_MONTH_DETAILS_DATE_KEY =
            "teaching_calendar_month_details_date"
        const val TEACHING_CALENDAR_MONTH_DETAILS_SCROLL_Y_KEY =
            "teaching_calendar_month_details_scroll_y"
        const val TEACHING_CALENDAR_DAY_WEEK_AGENDA_EXPANDED_KEY =
            "teaching_calendar_day_week_agenda_expanded"
        val CALENDAR_PERMISSIONS = arrayOf(
            Manifest.permission.READ_CALENDAR,
            Manifest.permission.WRITE_CALENDAR,
        )
    }

    private sealed class PendingCalendarImport(
        open val onComplete: (Result<SystemCalendarImportResult>) -> Unit,
    ) {
        data class Schedule(
            val schedule: ScheduleSnapshot,
            override val onComplete: (Result<SystemCalendarImportResult>) -> Unit,
        ) : PendingCalendarImport(onComplete)

        data class Favorites(
            val favorites: List<PublicDeadlineItem>,
            override val onComplete: (Result<SystemCalendarImportResult>) -> Unit,
        ) : PendingCalendarImport(onComplete)
    }
}
