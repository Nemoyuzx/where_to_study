package com.nemoyu.wheretostudy.nativeapp

import android.app.AlertDialog
import android.app.AlarmManager
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.ContextThemeWrapper
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.os.BundleCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Until
import java.io.File
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Real AppWidgetHost rendering. Run once at system font_scale=1 and once at font_scale=2. */
@RunWith(AndroidJUnit4::class)
class WidgetSizingUiTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext.applicationContext

    private fun testEmulator(requireDedicatedProfile: Boolean): UiDevice {
        val profile = InstrumentationRegistry.getArguments().getString("periodWidgetProfile")
        if (requireDedicatedProfile) {
            assumeTrue("Requires an explicitly named dedicated offline emulator", !profile.isNullOrBlank())
        }
        val device = UiDevice.getInstance(instrumentation)
        assertEquals("1", device.executeShellCommand("getprop ro.kernel.qemu").trim())
        if (!profile.isNullOrBlank()) {
            assertEquals(profile, device.executeShellCommand("getprop ro.boot.qemu.avd_name").trim())
            assertEquals("1", device.executeShellCommand("settings get global airplane_mode_on").trim())
        }
        assertEquals(null, SecureCredentialStore(context).load())
        return device
    }

    @Test
    fun smallestAndResizableHostsKeepTodayVisibleInBothLanguages() {
        val device = testEmulator(requireDedicatedProfile = false)
        AppWidgetHost(context, 908_110).deleteHost()
        ensurePrivacyConsentForUiTest()
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        val previousAutomaticTerm = preferences.automaticTermDetectionEnabled
        val previousLimit = preferences.widgetCourseLimit
        val scheduleStore = ScheduleStore(context)
        val previousSchedule = scheduleStore.load()
        val content = TodayCourseWidgetLogic.previewContent(System.currentTimeMillis())
        val monday = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            add(Calendar.DAY_OF_MONTH, -((get(Calendar.DAY_OF_WEEK) + 5) % 7) - 7 * 7)
        }
        val start = String.format(Locale.US, "%04d-%02d-%02d", monday.get(Calendar.YEAR),
            monday.get(Calendar.MONTH) + 1, monday.get(Calendar.DAY_OF_MONTH))
        val manager = AppWidgetManager.getInstance(context)
        val provider = ComponentName(context, TodayCourseWidgetProvider::class.java)
        val providerInfo = manager.installedProviders.single { it.provider == provider }
        try {
            preferences.automaticTermDetectionEnabled = false
            preferences.widgetCourseLimit = 6
            scheduleStore.save(ScheduleSnapshot("widget-fixture", start, "fixture", content.courses + content.tomorrowCourses))
            for (language in listOf("zh-Hans", "en")) {
                preferences.languageCode = language
                ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                    .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                    for ((width, height) in listOf(180 to 110, 250 to 205, 320 to 328)) {
                        lateinit var spec: WidgetLayoutSpec
                        val widgetHost = AppWidgetHost(context, 908_110)
                        var widgetID = 0
                        var dialog: AlertDialog? = null
                        var root: ViewGroup? = null
                        var preview: View? = null
                        scenario.onActivity { activity ->
                            widgetID = widgetHost.allocateAppWidgetId()
                            instrumentation.uiAutomation.adoptShellPermissionIdentity("android.permission.BIND_APPWIDGET")
                            try { assertTrue(manager.bindAppWidgetIdIfAllowed(widgetID, provider)) }
                            finally { instrumentation.uiAutomation.dropShellPermissionIdentity() }
                            widgetHost.startListening()
                            // A launcher doesn't inherit MainActivity's 0.92 typography adjustment.
                            val hostView = widgetHost.createView(ContextThemeWrapper(context, R.style.Theme_WhereToStudy), widgetID, providerInfo)
                            hostView.setPadding(0, 0, 0, 0)
                            hostView.updateAppWidgetSize(Bundle(), listOf(SizeF(width.toFloat(), height.toFloat())))
                            // The launcher reports usable widget bounds after removing its own outer insets.
                            val sizes = manager.getAppWidgetOptions(widgetID)
                            val effective = BundleCompat.getParcelableArrayList(sizes, AppWidgetManager.OPTION_APPWIDGET_SIZES, SizeF::class.java)
                                ?.singleOrNull()
                            val effectiveWidth = effective?.width?.toInt() ?: sizes.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, width)
                            val effectiveHeight = effective?.height?.toInt() ?: sizes.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height)
                            spec = TodayCourseWidgetLayout.forSize(context, content, effectiveWidth, effectiveHeight, 6)
                            val remote = TodayCourseWidgetProvider.sizedRemoteViews(context, content, preferences, effectiveWidth, effectiveHeight)
                            manager.updateAppWidget(widgetID, remote)
                            val holder = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
                            val previewView = LayoutInflater.from(activity).inflate(R.layout.widget_today_course, holder, false)
                            TodayCourseWidgetPreviewBinder.bind(previewView, content, true, true, 6, spec)
                            holder.addView(hostView, LinearLayout.LayoutParams(activity.dp(width), activity.dp(height)))
                            holder.addView(previewView, LinearLayout.LayoutParams(activity.dp(width), activity.dp(height)))
                            dialog = AlertDialog.Builder(activity).setView(holder).show()
                            root = hostView
                            preview = previewView
                        }
                        instrumentation.waitForIdleSync()
                        // Provider updates run through goAsync. Wait for the actual host hierarchy.
                        val deadline = System.currentTimeMillis() + 5_000
                        while (root?.findViewById<View?>(R.id.widget_course_name_1) == null && System.currentTimeMillis() < deadline) {
                            Thread.sleep(50)
                            instrumentation.waitForIdleSync()
                        }
                        assertTrue(device.wait(Until.hasObject(
                            By.res(context.packageName, "widget_course_name_1")), 5_000))
                        Thread.sleep(200) // Allow the dialog's first rendered frame before capturing it.
                        val font = context.resources.configuration.fontScale
                        assertTrue(device.takeScreenshot(File(context.getExternalFilesDir(null),
                            "widget-sizing-$language-${width}x$height-font$font.png")))
                        scenario.onActivity {
                            val widget = checkNotNull(root?.findViewById<ViewGroup>(R.id.widget_root))
                            assertTrue("At least today's first course survives $width x $height", spec.capacity >= 1)
                            val first = widget.findViewById<TextView>(R.id.widget_course_name_1)
                            assertEquals(preview!!.findViewById<TextView>(R.id.widget_course_name_1).text.toString(), first.text.toString())
                            if (spec.inlineSummary == null) {
                                val expected = TodayCourseWidgetLogic.displayRows(content, spec.capacity).first().course
                                assertEquals(expected.name, first.text.toString())
                            }
                            else assertEquals(spec.inlineSummary, first.text.toString())
                            assertFalse(first.text.startsWith(if (language == "en") "Tomorrow" else "明日"))
                            val day = widget.findViewById<TextView>(R.id.widget_day_context)
                            val periodEnds = widget.findViewById<TextView>(R.id.widget_course_period_ends_1)
                            assertEquals(preview!!.findViewById<TextView>(R.id.widget_day_context).text.toString(), day.text.toString())
                            assertEquals(spec.periodEnds[0].orEmpty(), periodEnds.text.toString())
                            content.highlightedBoundaryTime?.let { boundary ->
                                val visibleStatus = if (spec.showsDate) day else first
                                assertTrue("$boundary should remain visible at $width x $height", visibleStatus.text.contains(boundary))
                                assertEquals("The measured status should fit", 0, visibleStatus.layout.getEllipsisCount(0))
                            }
                            val header = widget.findViewById<TextView>(R.id.widget_theme_title)
                            assertEquals(spec.headerText, header.text.toString())
                            assertEquals(0, header.layout.getEllipsisCount(0))
                            assertNoVerticalClipping(widget, widget, "host $width x $height $spec")
                            assertNoVerticalClipping(preview as ViewGroup, preview as ViewGroup, "preview $width x $height $spec")
                        }
                        scenario.onActivity { dialog?.dismiss(); widgetHost.stopListening(); widgetHost.deleteAppWidgetId(widgetID) }
                    }
                }
            }
        } finally {
            AppWidgetHost(context, 908_110).deleteHost()
            if (previousSchedule == null) scheduleStore.clear() else scheduleStore.save(previousSchedule)
            preferences.languageCode = previousLanguage
            preferences.automaticTermDetectionEnabled = previousAutomaticTerm
            preferences.widgetCourseLimit = previousLimit
        }
    }

    @Test
    fun realWidgetProviderRefreshesAtTheEndOfEachPeriodAndTheNextStart() {
        val device = testEmulator(requireDedicatedProfile = true)
        assertTrue(Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms())

        val originalTime = System.currentTimeMillis()
        val startedAt = android.os.SystemClock.elapsedRealtime()
        fun setBeijingTime(hour: Int, minute: Int, second: Int = 0) {
            val at = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
                clear()
                set(2026, Calendar.MARCH, 2, hour, minute, second)
            }.timeInMillis
            device.executeShellCommand("cmd alarm set-time $at")
            assertTrue(kotlin.math.abs(System.currentTimeMillis() - at) < 5_000)
        }
        val preferences = AppPreferences(context)
        val manager = AppWidgetManager.getInstance(context)
        val provider = ComponentName(context, TodayCourseWidgetProvider::class.java)
        val providerInfo = manager.installedProviders.single { it.provider == provider }
        val host = AppWidgetHost(context, 908_115)
        var widgetID = 0
        try {
            host.deleteHost()
            setBeijingTime(8, 40)
            ensurePrivacyConsentForUiTest()
            preferences.languageCode = "zh-Hans"
            preferences.automaticTermDetectionEnabled = false
            preferences.widgetCourseLimit = 1
            val fixture = TodayCourseWidgetLogic.previewContent(System.currentTimeMillis())
            ScheduleStore(context).save(ScheduleSnapshot("widget-period-fixture", "2026-01-12", "fixture", fixture.courses))
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                lateinit var hostView: ViewGroup
                scenario.onActivity { activity ->
                    widgetID = host.allocateAppWidgetId()
                    instrumentation.uiAutomation.adoptShellPermissionIdentity("android.permission.BIND_APPWIDGET")
                    try { assertTrue(manager.bindAppWidgetIdIfAllowed(widgetID, provider)) }
                    finally { instrumentation.uiAutomation.dropShellPermissionIdentity() }
                    host.startListening()
                    hostView = host.createView(ContextThemeWrapper(context, R.style.Theme_WhereToStudy), widgetID, providerInfo)
                    hostView.setPadding(0, 0, 0, 0)
                    (hostView as android.appwidget.AppWidgetHostView).updateAppWidgetSize(Bundle(), listOf(SizeF(350f, 226f)))
                    val holder = LinearLayout(activity).apply {
                        orientation = LinearLayout.VERTICAL
                        addView(hostView, LinearLayout.LayoutParams(activity.dp(350), activity.dp(226)))
                        val preview = LayoutInflater.from(activity).inflate(R.layout.widget_today_course, this, false)
                        val previewData = TodayCourseWidgetLogic.previewContent()
                        val spec = TodayCourseWidgetLayout.forSize(context, previewData, 350, 226, 1)
                        TodayCourseWidgetPreviewBinder.bind(preview, previewData, true, true, 1, spec)
                        addView(preview, LinearLayout.LayoutParams(activity.dp(350), activity.dp(226)))
                    }
                    AlertDialog.Builder(activity).setView(holder).show()
                }

                fun awaitStatus(status: String, title: String) {
                    val deadline = android.os.SystemClock.elapsedRealtime() + 20_000L
                    var actual = ""
                    while (android.os.SystemClock.elapsedRealtime() < deadline) {
                        scenario.onActivity {
                            actual = hostView.findViewById<TextView?>(R.id.widget_day_context)?.text?.toString().orEmpty()
                            if (actual.contains(status)) {
                                assertTrue(hostView.findViewById<TextView>(R.id.widget_course_name_1).text.contains(title))
                            }
                        }
                        if (actual.contains(status)) return
                        Thread.sleep(100)
                    }
                    fail("Expected $status in the actual widget provider output, observed $actual")
                }

                fun capture(name: String) {
                    device.waitForIdle()
                    assertTrue(device.takeScreenshot(File(context.getExternalFilesDir(null), "widget-period-$name.png")))
                }

                awaitStatus("进行中 · 08:45 下课", "高等数学")
                capture("first-period")
                setBeijingTime(8, 44, 54)
                awaitStatus("课间 · 08:50 继续", "高等数学")
                capture("break")
                setBeijingTime(8, 49, 54)
                awaitStatus("进行中 · 09:35 下课", "高等数学")
                capture("resumed")
                setBeijingTime(9, 34, 54)
                awaitStatus("下一节 · 09:50", "数据挖掘")
                capture("next-course")
            }
        } finally {
            try {
                host.stopListening()
                if (widgetID != 0) host.deleteAppWidgetId(widgetID)
                ScheduleStore(context).clear()
                preferences.clear()
            } finally {
                val restoredTime = originalTime + android.os.SystemClock.elapsedRealtime() - startedAt
                device.executeShellCommand("cmd alarm set-time $restoredTime")
            }
        }
    }

    private fun assertNoVerticalClipping(root: ViewGroup, view: View, label: String) {
        if (view.visibility != View.VISIBLE) return
        if (view is TextView && view.text.isNotEmpty()) {
            val bounds = Rect(0, 0, view.width, view.height)
            root.offsetDescendantRectToMyCoords(view, bounds)
            assertTrue("${view.text}: top $bounds outside ${root.height}", bounds.top >= root.paddingTop)
            assertTrue("${view.text}: bottom $bounds outside ${root.height}", bounds.bottom <= root.height - root.paddingBottom)
            val layout = checkNotNull(view.layout)
            assertTrue("$label ${view.text}: line bottom ${layout.getLineBottom(layout.lineCount - 1)} clipped inside ${view.height}, padding ${view.totalPaddingTop}/${view.totalPaddingBottom}, size ${view.textSize}, metrics ${view.paint.fontMetricsInt}",
                layout.getLineBottom(layout.lineCount - 1) <= view.height - view.totalPaddingTop - view.totalPaddingBottom)
        }
        if (view is ViewGroup) for (index in 0 until view.childCount) assertNoVerticalClipping(root, view.getChildAt(index), label)
    }
}
