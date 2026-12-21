package com.nemoyu.wheretostudy.nativeapp

import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.os.Environment
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** Uses a deterministic public service response in the actual information-query page. */
@RunWith(AndroidJUnit4::class)
class CampusServiceTimelineUiTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val device get() = UiDevice.getInstance(instrumentation)

    @Before fun privacy() = ensurePrivacyConsentForUiTest()

    @Test fun serviceTracksAndExactHoursFitTheCurrentViewport() {
        val preferences = AppPreferences(context)
        val originalLanguage = preferences.languageCode
        val language = InstrumentationRegistry.getArguments().getString("language") ?: "zh-Hans"
        preferences.languageCode = language
        val shuttles = ShuttleBusRepository(usesSampleData = true)
        val events = CalendarDailyInfoRepository(usesSampleData = true)
        val grades = AcademicGradesRepository({ null })
        val schedules = ScheduleRepository(context, SecureCredentialStore(context), preferences)
        val offline = AtomicBoolean(false)
        val publicQueries = CampusPublicQueryRepository(CampusPublicQueries {
            if (offline.get()) throw IOException("Fixture offline") else JSONObject(fixture)
        })
        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                scenario.onActivity { activity -> activity.findViewById<View>(R.id.navigation_query).performClick() }
                instrumentation.waitForIdleSync()
                scenario.onActivity { activity ->
                    val original = activity.findViewById<View>(R.id.information_query_page)
                    val parent = original.parent as ViewGroup
                    val params = original.layoutParams
                    val index = parent.indexOfChild(original)
                    val state = InformationQuerySessionState(InformationQueryMode.SERVICE_HOURS.name)
                    state.campusServices.campus = "西土城"
                    parent.removeView(original)
                    parent.addView(InformationQueryPage(activity, shuttles, events, preferences,
                        (parent.width / activity.resources.displayMetrics.density).toInt(), state,
                        activity.findViewById<View?>(R.id.phone_navigation) != null, grades, schedules,
                        campusPublicQueries = publicQueries).build(), index, params)
                }
                assertTrue(device.wait(Until.hasObject(By.text("示例食堂 · 合成分餐服务")), 10_000))
                instrumentation.waitForIdleSync()
                device.waitForIdle()
                var screenshotName = ""
                scenario.onActivity { activity ->
                    val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
                    val tracks = descendants(scroll).filterIsInstance<CampusServiceTimelineView>()
                    assertEquals(3, tracks.size)
                    tracks.forEach { track ->
                        assertTrue(track.width >= activity.dp(100))
                        assertEquals(View.IMPORTANT_FOR_ACCESSIBILITY_NO, track.importantForAccessibility)
                        assertEquals(690, track.minute)
                    }
                    val labels = descendants(scroll).filterIsInstance<TextView>()
                    val tabs = labels.filter { it.tag in listOf("西土城", "沙河", "全部", "食堂", "商铺", "体育场馆", "生活场馆", "图书馆") }
                    assertEquals(8, tabs.size)
                    assertEquals(if (language == "en") "Library" else "图书馆", tabs.first { it.tag == "图书馆" }.text.toString())
                    tabs.forEach { tab ->
                        val visible = Rect()
                        assertTrue("All filter tabs must be visible: ${tab.text}", tab.getGlobalVisibleRect(visible))
                        assertEquals("Filter tab must not clip horizontally: ${tab.text}", tab.width, visible.width())
                    }
                    val periods = labels.filter { it.contentDescription?.toString()?.startsWith(activity.uiText("常规时段")) == true }
                    assertEquals(5, periods.size)
                    val legendLabels = labels.filter { it.text in listOf(activity.uiText("分餐供应"), activity.uiText("连续开放"),
                        activity.uiText("自助售卖")) || it.text.startsWith(activity.uiText("查询时间")) }
                    assertTrue(legendLabels.size >= 4)
                    (periods + legendLabels + tabs).forEach { label ->
                        val layout = requireNotNull(label.layout)
                        assertEquals(0, (0 until layout.lineCount).sumOf(layout::getEllipsisCount))
                        assertTrue((0 until layout.lineCount).all { layout.getLineMax(it) <= label.width - label.compoundPaddingLeft - label.compoundPaddingRight + 1 })
                    }
                    assertTrue(periods.first { activity.uiText("午餐") in it.text }.typeface.isBold)
                    assertFalse(periods.first { activity.uiText("早餐") in it.text }.typeface.isBold)
                    assertTrue(labels.any { it.text == activity.uiText("待确认") })
                    assertTrue(labels.any { it.text == activity.uiText("自助售卖") })
                    val website = labels.first { it.text == activity.uiText("查看官网") }
                    val source = website.parent as ViewGroup
                    assertTrue(website.isClickable && website.isFocusable)
                    assertEquals(website.text, website.contentDescription)
                    assertEquals(source.paddingLeft, website.left)
                    assertTrue(website.width < source.width - source.paddingLeft - source.paddingRight)
                    assertTrue(website.height >= activity.dp(44))
                    assertEquals(activity.dp(14), website.paddingStart)
                    assertEquals(activity.dp(14), website.paddingEnd)
                    assertEquals(activity.dp(6), website.compoundDrawablePadding)
                    assertEquals(activity.dp(16), website.compoundDrawablesRelative[0].bounds.width())
                    assertEquals(Palette.primaryText, website.currentTextColor)
                    assertEquals(Palette.primaryText, website.compoundDrawableTintList!!.defaultColor)
                    assertEquals(ColorUtils.blendARGB(Palette.surface, Palette.primaryFill, .10f),
                        (website.background as GradientDrawable).color!!.defaultColor)
                    assertEquals(activity.dp(12).toFloat(), (website.background as GradientDrawable).cornerRadius, .01f)
                    assertTrue(descendants(source).filterIsInstance<TextView>().filter { it !== website }.all {
                        it.compoundDrawablesRelative[0] == null
                    })
                    assertColorPresent(tracks[0], ServiceTimelineColors.meal(activity))
                    assertColorPresent(tracks[1], ServiceTimelineColors.continuous(activity))
                    tracks.forEach { assertColorPresent(it, ServiceTimelineColors.moment(activity)) }
                    val config = activity.resources.configuration
                    val mode = if (config.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES) "dark" else "light"
                    screenshotName = "$language-$mode-${config.screenWidthDp}dp-font${config.fontScale}"
                }
                screenshot("$screenshotName-top")
                scrollToTrack(scenario, 0)
                screenshot("$screenshotName-meal")
                scrollToTrack(scenario, 1)
                screenshot("$screenshotName-shops")
                scrollToFooter(scenario)
                screenshot("$screenshotName-end")
                scenario.onActivity { activity ->
                    val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
                    val openOnly = descendants(scroll).filterIsInstance<Switch>().single()
                    openOnly.performClick()
                    assertTrue(openOnly.isChecked)
                    scroll.findViewWithTag<View>("沙河").performClick()
                    assertFalse(openOnly.isEnabled)
                    assertFalse(openOnly.isChecked)
                    scroll.fullScroll(View.FOCUS_UP)
                }
                instrumentation.waitForIdleSync()
                device.waitForIdle()
                screenshot("$screenshotName-unconfirmed")
                scenario.onActivity { activity ->
                    val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
                    val unknown = descendants(scroll).filterIsInstance<CampusServiceTimelineView>().single()
                    val gray = ColorUtils.compositeColors(ColorUtils.setAlphaComponent(Palette.muted, 115), Palette.surfaceVariant)
                    assertColorPresent(unknown, gray, tolerance = 2)
                    val labels = descendants(scroll).filterIsInstance<TextView>()
                    assertTrue(labels.any { it.text == activity.uiText("待确认") })
                    assertFalse(labels.first { it.contentDescription?.toString()?.startsWith(activity.uiText("常规时段")) == true }.typeface.isBold)
                    val openOnly = descendants(scroll).filterIsInstance<Switch>().single()
                    scroll.findViewWithTag<View>("西土城").performClick()
                    assertTrue(openOnly.isEnabled)
                    assertTrue(openOnly.isChecked)
                    assertFalse(scroll.findViewWithTag<TextView>("沙河").typeface.isBold)
                    assertFalse(descendants(scroll).filterIsInstance<TextView>().any { it.text == "合成位置服务" })
                    descendants(scroll).filterIsInstance<EditText>().single().setText("合成位置服务")
                    assertFalse(openOnly.isEnabled)
                    assertFalse(openOnly.isChecked)
                    assertTrue(descendants(scroll).filterIsInstance<TextView>().any { it.text == "合成位置服务" })
                    assertTrue(descendants(scroll).none { it is CampusServiceTimelineView || it is ServiceTimelineLegendMark })
                }
                instrumentation.waitForIdleSync()
                device.waitForIdle()
                screenshot("$screenshotName-location-only")
                scenario.onActivity { activity ->
                    val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
                    descendants(scroll).filterIsInstance<EditText>().single().setText("")
                    scroll.findViewWithTag<View>("食堂").performClick()
                    assertTrue(descendants(scroll).filterIsInstance<Switch>().single().isChecked)
                    offline.set(true)
                    descendants(scroll).filterIsInstance<TextView>().first { it.text == activity.uiText("刷新") }.performClick()
                }
                assertTrue(device.wait(Until.hasObject(By.text(if (language == "en") "Unconfirmed" else "待确认")), 10_000))
                instrumentation.waitForIdleSync()
                scenario.onActivity { activity ->
                    val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
                    val openOnly = descendants(scroll).filterIsInstance<Switch>().single()
                    assertTrue(publicQueries.services.failed)
                    assertFalse(openOnly.isEnabled)
                    assertFalse(openOnly.isChecked)
                    assertEquals(1, descendants(scroll).filterIsInstance<CampusServiceTimelineView>().size)
                    val periods = descendants(scroll).filterIsInstance<TextView>().filter {
                        it.contentDescription?.toString()?.startsWith(activity.uiText("常规时段")) == true
                    }
                    assertEquals(3, periods.size)
                    assertTrue(periods.none { it.typeface.isBold })
                }
                device.waitForIdle()
                screenshot("$screenshotName-failed-refresh")
            }
        } finally {
            publicQueries.close()
            shuttles.close()
            events.close()
            grades.close()
            schedules.close()
            preferences.languageCode = originalLanguage
        }
    }

    private fun scrollToFooter(scenario: ActivityScenario<MainActivity>) {
        val drawn = CountDownLatch(1)
        scenario.onActivity { activity ->
            val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
            scroll.scrollTo(0, (scroll.getChildAt(0).bottom + scroll.paddingBottom - scroll.height).coerceAtLeast(0))
            scroll.postOnAnimation { scroll.postOnAnimation { drawn.countDown() } }
        }
        assertTrue(drawn.await(5, TimeUnit.SECONDS))
        instrumentation.waitForIdleSync()
        device.waitForIdle()
        scenario.onActivity { activity ->
            val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
            val website = descendants(scroll).filterIsInstance<TextView>().first { it.text == activity.uiText("查看官网") }
            val visible = Rect()
            assertTrue(website.getGlobalVisibleRect(visible))
            assertEquals(website.height, visible.height())
            activity.findViewById<View?>(R.id.phone_navigation)?.let { nav ->
                val navBounds = Rect().also(nav::getGlobalVisibleRect)
                assertTrue("Website action must clear the floating navigation", visible.bottom <= navBounds.top)
            }
        }
    }

    private fun scrollToTrack(scenario: ActivityScenario<MainActivity>, index: Int) {
        val drawn = CountDownLatch(1)
        scenario.onActivity { activity ->
            val scroll = activity.findViewById<ScrollView>(R.id.information_query_service_hours_scroll)
            val track = descendants(scroll).filterIsInstance<CampusServiceTimelineView>()[index]
            val scrollPosition = IntArray(2).also(scroll::getLocationOnScreen)
            val trackPosition = IntArray(2).also(track::getLocationOnScreen)
            scroll.scrollTo(0, scroll.scrollY + trackPosition[1] - scrollPosition[1] - activity.dp(85))
            scroll.postOnAnimation { scroll.postOnAnimation { drawn.countDown() } }
        }
        assertTrue(drawn.await(5, TimeUnit.SECONDS))
        instrumentation.waitForIdleSync()
        device.waitForIdle()
    }

    private fun assertColorPresent(view: View, color: Int, tolerance: Int = 0) {
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        try {
            view.draw(Canvas(bitmap))
            val pixels = IntArray(bitmap.width * bitmap.height)
            bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
            val distance = pixels.minOf { pixel -> maxOf(kotlin.math.abs(Color.red(pixel) - Color.red(color)),
                kotlin.math.abs(Color.green(pixel) - Color.green(color)), kotlin.math.abs(Color.blue(pixel) - Color.blue(color)),
                kotlin.math.abs(Color.alpha(pixel) - Color.alpha(color))) }
            assertTrue("Missing semantic timeline color ${color.toUInt().toString(16)} (nearest distance $distance)", distance <= tolerance)
        } finally { bitmap.recycle() }
    }

    private fun screenshot(name: String) {
        val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "v0421-timeline").apply { mkdirs() }
        assertTrue(device.takeScreenshot(File(directory, "$name.png")))
    }

    private fun descendants(view: View): List<View> = listOf(view) + if (view is ViewGroup)
        (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) } else emptyList()

    private val fixture = """
        {"schema_version":"1.0","timeZone":"Asia/Shanghai","status":"healthy",
        "serverTime":"2026-12-14T03:30:00Z","checkedAt":"2026-12-14T03:15:00Z",
        "published":"2026-08-19","source":"https://hq.bupt.edu.cn/fwdt.htm",
        "notices":"https://hq.bupt.edu.cn/tzgg.htm","noticeReview":{"candidates":[
        {"title":"合成临时调整公告","campus":"沙河","published":"2026-12-14","start":"2026-12-14","end":"2026-12-14"}]},
        "campuses":[{"campus":"西土城","rows":[
            {"hall":"示例食堂","room":"合成分餐服务","weekdaysOnly":true,"periods":[
            {"meal":"早餐","start":"06:00","end":"08:30"},{"meal":"午餐","start":"11:00","end":"13:30"},
            {"meal":"晚餐","start":"17:00","end":"19:30"}]}],"services":[
            {"category":"商铺","place":"合成连续服务","hours":[{"start":"09:00","end":"24:00"}]},
            {"category":"商铺","place":"合成自助服务","selfService":true,"hours":[{"start":"07:00","end":"11:00"}]},
            {"category":"商铺","place":"合成位置服务","hours":[]},
            {"category":"体育场馆","place":"合成体育地点","hours":[]},
            {"category":"生活场馆","place":"合成生活地点","hours":[]},
            {"category":"图书馆","place":"合成图书馆地点","hours":[]}]},
            {"campus":"沙河","rows":[{"hall":"示例食堂","room":"合成待确认服务","periods":[
            {"meal":"午餐","start":"11:00","end":"13:30"}]}],"services":[]}]}
    """.trimIndent()
}
