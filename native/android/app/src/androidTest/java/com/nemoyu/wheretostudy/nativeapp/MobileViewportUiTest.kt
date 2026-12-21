package com.nemoyu.wheretostudy.nativeapp

import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Environment
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import java.io.File
import java.io.IOException
import java.net.URI
import java.time.Instant
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
@SdkSuppress(minSdkVersion = 30)
class MobileViewportUiTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val device get() = UiDevice.getInstance(instrumentation)
    private val arguments get() = InstrumentationRegistry.getArguments()
    private val serviceRequests = AtomicInteger()

    @Test fun weatherSummaryWrapsWithoutObscuringTheDisclosureIndicator() {
        ensurePrivacyConsentForUiTest()
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        val previousWeather = preferences.weatherEnabled
        preferences.languageCode = "zh-Hans"
        preferences.weatherEnabled = true
        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                assertTrue(device.wait(Until.hasObject(By.textContains("27°")), 5_000))
                settled()
                var arrow = Rect()
                scenario.onActivity { activity ->
                    val weather = activity.findViewById<View>(R.id.planner_weather_surface)
                    val summary = descendants(weather).filterIsInstance<TextView>()
                        .single { it.text.contains("27°") }
                    val layout = requireNotNull(summary.layout)
                    for (line in 0 until layout.lineCount) assertEquals(0, layout.getEllipsisCount(line))
                    assertEquals(summary.text.length, layout.getLineEnd(layout.lineCount - 1))
                    val summaryBounds = Rect().also(summary::getGlobalVisibleRect)
                    assertTrue(activity.findViewById<View>(R.id.planner_weather_indicator).getGlobalVisibleRect(arrow))
                    assertTrue(summaryBounds.right <= arrow.left)
                }
                assertTrue(device.click(arrow.centerX(), arrow.centerY()))
                SystemClock.sleep(300)
                settled()
                scenario.onActivity { activity ->
                    assertEquals(View.VISIBLE, activity.findViewById<View>(R.id.planner_weather_content).visibility)
                    assertEquals(180f, activity.findViewById<View>(R.id.planner_weather_indicator).rotation, 0.5f)
                }
            }
        } finally {
            preferences.languageCode = previousLanguage
            preferences.weatherEnabled = previousWeather
        }
    }

    @Test fun allForecastDatesFitAndTheLastDateIsDirectlyClickable() {
        ensurePrivacyConsentForUiTest()
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        preferences.languageCode = arguments.getString("mobileLanguage", "zh-Hans")
        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                scenario.onActivity { activity ->
                    installPublicFixture(activity)
                    activity.refreshCurrentPage()
                }
                settled()
                var dates = emptyList<String>()
                scenario.onActivity { activity ->
                    val today = CampusPublicDay.date()
                    val session = activitySession(activity)
                    dates = listOf(today) + ClassroomForecastCalendar.forecastDays(today) { day ->
                        session.publicQueries.forecastReportedHoliday(today, day) ||
                            ShuttleBusLogic.isPublicHoliday(session.holidays.authoritativeSnapshot(day.take(4).toInt()), day)
                    }
                    org.junit.Assume.assumeTrue("The test needs an instructional day with forecast choices", dates.size > 1)
                    val page = activity.findViewById<ScrollView>(R.id.page_planner)
                    revealInScroll(page, page.findViewWithTag("planner.forecast.weekdays"))
                }
                settled()
                screenshot("weekday-strip")
                var x = 0
                var y = 0
                var initialRows = 0
                var initialLabels = emptyList<String>()
                scenario.onActivity { activity ->
                    val strip = activity.findViewById<View>(R.id.page_planner)
                        .findViewWithTag<ViewGroup>("planner.forecast.weekdays")
                    val choices = descendants(strip).filterIsInstance<TextView>().filter { it.isClickable }
                    assertEquals(dates.size, choices.size)
                    val expectedLabels = dates.mapIndexed { index, day ->
                        activity.uiText(if (index == 0) "今天" else CampusPublicDay.weekdayLabel(day))
                    }
                    assertEquals(expectedLabels, choices.map { it.contentDescription.toString() })
                    initialLabels = choices.map { it.text.toString() }
                    val chinese = AppLocale.resolvedLanguage(activity) in setOf(AppLanguage.SIMPLIFIED_CHINESE, AppLanguage.TRADITIONAL_CHINESE)
                    val compactLabels = dates.mapIndexed { index, day ->
                        if (index == 0) expectedLabels.first() else CampusPublicDay.weekdayLabel(day).takeLast(1)
                    }
                    val expectedCompact = arguments.getString("weekdayCompact")?.toBooleanStrictOrNull()
                    if (!chinese || expectedCompact == false) assertEquals(expectedLabels, initialLabels)
                    else if (expectedCompact == true) assertEquals(compactLabels, initialLabels)
                    else assertTrue(initialLabels == expectedLabels || initialLabels == compactLabels)
                    val stripBounds = Rect()
                    assertTrue(strip.getGlobalVisibleRect(stripBounds))
                    choices.forEach { choice ->
                        val location = IntArray(2).also(choice::getLocationOnScreen)
                        val bounds = Rect(location[0], location[1], location[0] + choice.width, location[1] + choice.height)
                        val visibleBounds = Rect()
                        assertTrue("Date ${choice.text} must be directly visible inside $stripBounds; actual $bounds",
                            stripBounds.contains(bounds) && choice.getGlobalVisibleRect(visibleBounds) && visibleBounds == bounds)
                        val text = requireNotNull(choice.layout)
                        for (line in 0 until text.lineCount) {
                            assertEquals(0, text.getEllipsisCount(line))
                            assertTrue(text.getLineMax(line) <= choice.width - choice.compoundPaddingLeft - choice.compoundPaddingRight + 1)
                        }
                    }
                    assertFalse("The weekday strip must not need horizontal scrolling", strip is HorizontalScrollView)
                    initialRows = choices.map { IntArray(2).also(it::getLocationOnScreen)[1] }.distinct().size
                    arguments.getString("weekdayRows")?.toInt()?.let {
                        assertEquals(it, initialRows)
                        if (it == 1) assertTrue(choices.all { choice -> choice.lineCount == 1 })
                    }
                    assertTrue(choices.first().isSelected)
                    val lastBounds = Rect().also(choices.last()::getGlobalVisibleRect)
                    x = lastBounds.centerX()
                    y = lastBounds.centerY()
                    println("Forecast date strip: ${dates.size} options, ${strip.width}px, $initialRows rows, font scale ${activity.resources.configuration.fontScale}")
                }
                assertTrue(device.click(x, y))
                settled()
                scenario.onActivity { activity ->
                    assertEquals(dates.last(), activitySession(activity).planner.forecastDate)
                    val strip = activity.findViewById<View>(R.id.page_planner).findViewWithTag<ViewGroup>("planner.forecast.weekdays")
                    val choices = descendants(strip).filterIsInstance<TextView>().filter { it.isClickable }
                    assertEquals(dates.size, choices.size)
                    assertTrue(choices.last().isSelected)
                    assertFalse(choices.first().isSelected)
                    assertEquals("Making the last date bold must not reflow the date strip", initialRows,
                        choices.map { IntArray(2).also(it::getLocationOnScreen)[1] }.distinct().size)
                    assertEquals(initialLabels, choices.map { it.text.toString() })
                    val firstBounds = Rect()
                    assertTrue(choices.first().getGlobalVisibleRect(firstBounds))
                    x = firstBounds.centerX()
                    y = firstBounds.centerY()
                }
                screenshot("weekday-last-selected")
                assertTrue(device.click(x, y))
                settled()
                scenario.onActivity { activity ->
                    assertNull(activitySession(activity).planner.forecastDate)
                    val strip = activity.findViewById<View>(R.id.page_planner).findViewWithTag<ViewGroup>("planner.forecast.weekdays")
                    val choices = descendants(strip).filterIsInstance<TextView>().filter { it.isClickable }
                    assertTrue(choices.first().isSelected)
                    assertEquals(initialRows, choices.map { IntArray(2).also(it::getLocationOnScreen)[1] }.distinct().size)
                    assertEquals(initialLabels, choices.map { it.text.toString() })
                }
            }
        } finally { preferences.languageCode = previousLanguage }
    }

    @Test fun changingForecastDatesKeepsWeatherAndPageAndReusesMatchingRequests() {
        ensurePrivacyConsentForUiTest()
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        val previousCampus = preferences.campusID
        val previousWeather = preferences.weatherEnabled
        preferences.languageCode = "zh-Hans"
        preferences.campusID = "01"
        preferences.weatherEnabled = true
        val today = CampusPublicDay.date()
        val dates = ClassroomForecastCalendar.forecastDays(today)
        org.junit.Assume.assumeTrue(dates.size >= 2)
        val first = dates.first()
        val last = dates.last()
        val firstEntered = CountDownLatch(1)
        val releaseFirst = CountDownLatch(1)
        val weatherRequests = AtomicInteger()
        val requests = ConcurrentHashMap<String, AtomicInteger>()
        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                settled()
                scenario.onActivity { activity ->
                    val session = activitySession(activity)
                    session.publicQueries.close()
                    session.weather.close()
                    val repo = CampusPublicQueryRepository(CampusPublicQueries { url ->
                        val date = URI.create(url).query.split('&').first { it.startsWith("date=") }.substringAfter('=')
                        val attempts = requests.computeIfAbsent(date) { AtomicInteger() }.incrementAndGet()
                        if (date == first && attempts == 1) {
                            firstEntered.countDown()
                            check(releaseFirst.await(10, TimeUnit.SECONDS))
                        }
                        forecastFixture(url).apply { getJSONArray("rooms").getJSONObject(0).put("room", "Fixture $date") }
                    })
                    val weather = WeatherRepository(usesSampleData = false, fetchOverride = {
                        weatherRequests.incrementAndGet()
                        throw IOException("Synthetic weather unavailable")
                    })
                    ActivitySessionState::class.java.getDeclaredField("publicQueriesDelegate").apply {
                        isAccessible = true; set(session, lazyOf(repo))
                    }
                    ActivitySessionState::class.java.getDeclaredField("weatherDelegate").apply {
                        isAccessible = true; set(session, lazyOf(weather))
                    }
                    session.planner.selectedBuildings.add("教1")
                    activity.refreshCurrentPage()
                }
                fun await(condition: (MainActivity) -> Boolean) {
                    val deadline = SystemClock.elapsedRealtime() + 5_000
                    var ready = false
                    while (!ready && SystemClock.elapsedRealtime() < deadline) {
                        scenario.onActivity { ready = condition(it) }
                        if (!ready) SystemClock.sleep(40)
                    }
                    assertTrue("The synthetic repository state must complete", ready)
                }
                await { activitySession(it).weather.error("01") != null }
                scenario.onActivity { it.findViewById<View>(R.id.planner_weather_toggle).performClick() }
                settled()
                lateinit var page: ScrollView
                lateinit var weather: View
                lateinit var weatherContent: View
                lateinit var dateStrip: ViewGroup
                var scrollY = 0
                scenario.onActivity { activity ->
                    page = activity.findViewById(R.id.page_planner)
                    weather = activity.findViewById(R.id.planner_weather_surface)
                    weatherContent = activity.findViewById(R.id.planner_weather_content)
                    assertEquals(View.VISIBLE, weatherContent.visibility)
                    dateStrip = page.findViewWithTag("planner.forecast.weekdays")
                    revealInScroll(page, dateStrip)
                }
                settled()
                scenario.onActivity { scrollY = page.scrollY }
                fun assertStable(activity: MainActivity) {
                    assertSame(page, activity.findViewById(R.id.page_planner))
                    assertSame(weather, activity.findViewById(R.id.planner_weather_surface))
                    assertSame(weatherContent, activity.findViewById(R.id.planner_weather_content))
                    assertSame(dateStrip, page.findViewWithTag<View>("planner.forecast.weekdays"))
                    assertEquals(View.VISIBLE, weatherContent.visibility)
                    assertEquals(scrollY, page.scrollY)
                    assertEquals(1, weatherRequests.get())
                }
                fun select(index: Int) {
                    scenario.onActivity { activity ->
                        assertTrue(dateStrip.getChildAt(index).performClick())
                        assertStable(activity)
                    }
                }
                fun showsResult(activity: MainActivity, date: String): Boolean = descendants(activity.findViewById(R.id.planner_results_content))
                    .filterIsInstance<TextView>().any { it.text.contains("Fixture $date") }
                select(1)
                assertTrue(firstEntered.await(5, TimeUnit.SECONDS))
                select(dateStrip.childCount - 1)
                await { showsResult(it, last) }
                select(1)
                assertEquals(1, requests[first]?.get())
                select(dateStrip.childCount - 1)
                await { showsResult(it, last) }
                releaseFirst.countDown()
                await { activitySession(it).publicQueries.forecast(ClassroomForecastRequest.create("01", first, today)!!).data != null }
                settled()
                scenario.onActivity { activity ->
                    assertStable(activity)
                    assertTrue(showsResult(activity, last))
                    assertFalse(showsResult(activity, first))
                }
                select(1)
                await { showsResult(it, first) }
                scenario.onActivity { activity ->
                    assertStable(activity)
                    assertEquals(1, requests[first]?.get())
                    assertEquals(1, requests[last]?.get())
                    activity.findViewById<View>(R.id.page_planner).findViewWithTag<View>("planner.forecast.refresh").performClick()
                }
                await { requests[first]?.get() == 2 && showsResult(it, first) }
                select(0)
                scenario.onActivity { activity ->
                    assertNull(activitySession(activity).planner.forecastDate)
                    assertStable(activity)
                    val retry = descendants(weatherContent).filterIsInstance<TextView>()
                        .first { it.text.contains("Synthetic weather unavailable") && it.isClickable }
                    retry.performClick()
                }
                await { weatherRequests.get() == 2 }
            }
        } finally {
            releaseFirst.countDown()
            preferences.languageCode = previousLanguage
            preferences.campusID = previousCampus
            preferences.weatherEnabled = previousWeather
        }
    }

    @Test fun primaryTabsAndPublicControlsRemainReachableOnThePhoneViewport() {
        ensurePrivacyConsentForUiTest()
        val prefs = AppPreferences(context)
        val originalLanguage = prefs.languageCode
        val landscape = arguments.getString("mobileOrientation") == "landscape"
        prefs.languageCode = arguments.getString("mobileLanguage", "zh-Hans")
        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                scenario.onActivity { it.requestedOrientation = if (landscape)
                    ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }
                assertTrue("The emulator must actually rotate for this profile", awaitOrientation(scenario, landscape))
                scenario.onActivity(::installPublicFixture)
                visit(scenario, R.id.navigation_calendar, R.id.page_calendar, "calendar")
                visit(scenario, R.id.navigation_courses, R.id.page_courses, "courses")
                visit(scenario, R.id.navigation_settings, R.id.page_settings, "settings")
                scenario.onActivity { activity ->
                    val page = activity.findViewById<ScrollView>(R.id.page_settings)
                    page.fullScroll(View.FOCUS_DOWN)
                }
                settled()
                scenario.onActivity { activity ->
                    assertTrue(activity.findViewById<ScrollView>(R.id.page_settings).scrollY > 0)
                }
                screenshot("settings-bottom")
                visit(scenario, R.id.navigation_planner, R.id.page_planner, "planner")
                checkPlannerFilters(scenario)
                visit(scenario, R.id.navigation_query, R.id.page_query, "query")
                checkServiceFilters(scenario)
            }
        } finally {
            prefs.languageCode = originalLanguage
        }
    }

    @Test fun unchangedServiceResultsKeepTheirViewsAcrossTwoCompletedRefreshes() {
        ensurePrivacyConsentForUiTest()
        ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
            .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
            scenario.onActivity { activity ->
                installPublicFixture(activity)
                activity.findViewById<View>(R.id.navigation_query).performClick()
                activity.findViewById<View>(R.id.information_query_service_hours_tab).performClick()
            }
            assertTrue(awaitServiceRefresh(scenario, 1))
            var replacedCards = 0
            repeat(2) {
                var before: TextView? = null
                val nextRequest = serviceRequests.get() + 1
                scenario.onActivity { activity ->
                    before = serviceResultLabel(activity)
                    val refresh = descendants(activity.findViewById<View>(R.id.information_query_service_hours_scroll))
                        .filterIsInstance<TextView>().first { it.text == activity.uiText("刷新") && it.isClickable }
                    assertTrue(refresh.performClick())
                }
                assertTrue(awaitServiceRefresh(scenario, nextRequest))
                scenario.onActivity { if (serviceResultLabel(it) !== before) replacedCards++ }
            }
            Log.i("MobileViewportQa", "Completed service refreshes: 2; replaced stable result cards: $replacedCards")
            assertEquals("A refresh with unchanged results must retain the rendered cards", 0, replacedCards)
        }
    }

    private fun visit(scenario: ActivityScenario<MainActivity>, navigation: Int, page: Int, capture: String) {
        val target = context.resources.getResourceName(navigation)
        val selector = By.res(target)
        revealRailDestination(scenario, navigation)
        assertTrue("Navigation entry must be available: $capture", device.wait(Until.hasObject(selector), 5_000))
        device.findObject(selector).click()
        settled()
        scenario.onActivity { activity ->
            assertNotNull("Primary page must be mounted: $capture", activity.findViewById<View>(page))
            val root = activity.findViewById<View>(R.id.adaptive_root)
            val nav = activity.findViewById<View>(R.id.phone_navigation)
                ?: activity.findViewById<View>(R.id.tablet_navigation)
            assertNotNull(nav)
            val rootBounds = Rect().also(root::getGlobalVisibleRect)
            val navBounds = Rect().also(nav::getGlobalVisibleRect)
            assertTrue("Navigation must fit inside the window", rootBounds.contains(navBounds))
            val bars = root.rootWindowInsets.getInsets(WindowInsets.Type.systemBars())
            assertTrue("Navigation must clear the system bottom inset",
                navBounds.bottom <= rootBounds.bottom - bars.bottom + activity.dp(1))
            // Test preferences and fixtures contain no saved private data.
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        screenshot(capture)
    }

    private fun revealRailDestination(scenario: ActivityScenario<MainActivity>, navigation: Int) {
        repeat(4) {
            var viewport: Rect? = null
            var downward = false
            scenario.onActivity { activity ->
                val rail = activity.findViewById<View>(R.id.tablet_navigation) ?: return@onActivity
                val destination = activity.findViewById<View>(navigation)
                val railBounds = Rect().also(rail::getGlobalVisibleRect)
                railBounds.top += rail.paddingTop
                railBounds.bottom -= rail.paddingBottom
                val coordinates = IntArray(2).also(destination::getLocationOnScreen)
                val top = coordinates[1]
                val bottom = top + destination.height
                if (top < railBounds.top || bottom > railBounds.bottom) {
                    viewport = railBounds
                    downward = bottom > railBounds.bottom
                }
            }
            val bounds = viewport ?: return
            val start = bounds.top + bounds.height() / 5
            val end = bounds.bottom - bounds.height() / 5
            assertTrue(device.swipe(bounds.centerX(), if (downward) end else start,
                bounds.centerX(), if (downward) start else end, 24))
            settled()
        }
    }

    private fun checkPlannerFilters(scenario: ActivityScenario<MainActivity>) {
        val today = CampusPublicDay.date()
        if (ClassroomForecastCalendar.forecastDays(today).isNotEmpty()) {
            scenario.onActivity { activity ->
                val dates = activity.findViewById<View>(R.id.page_planner)
                    .findViewWithTag<ViewGroup>("planner.forecast.weekdays")
                assertNotNull(dates)
                assertTrue("Future classrooms must be selectable from the weekday strip", dates.childCount > 1)
                dates.getChildAt(1).performClick()
            }
            settled()
            scenario.onActivity { activity ->
                val results = activity.findViewById<View>(R.id.planner_results_surface)
                val source = descendants(results).filterIsInstance<TextView>()
                    .first { it.text.toString() == activity.uiText("推测") }
                revealInScroll(activity.findViewById(R.id.page_planner), source)
            }
            settled()
            assertTrue(device.wait(Until.hasObject(By.text(localized(scenario, "推测"))), 5_000))
            screenshot("planner-forecast")
            scenario.onActivity { activity ->
                val dates = activity.findViewById<View>(R.id.page_planner)
                    .findViewWithTag<ViewGroup>("planner.forecast.weekdays")
                dates.getChildAt(0).performClick()
            }
            settled()
        }
        var actionBefore = false
        scenario.onActivity { activity ->
            val toggle = activity.findViewById<View>(R.id.page_planner)
                .findViewWithTag<TextView>("planner.slot.exclude_past")
            assertNotNull("Today exposes the past-period toggle", toggle)
            val slots = activity.findViewById<View>(R.id.page_planner).findViewWithTag<View>("planner.slot.controls")
            descendants(slots).filterIsInstance<TextView>().filter { it.text.isNotBlank() }.forEach { slot ->
                assertEquals("The period title and complete time range need two lines: ${slot.text}", 2, slot.lineCount)
            }
            actionBefore = toggle.isSelected
            revealInScroll(activity.findViewById(R.id.page_planner), toggle.parent as View)
        }
        settled()
        screenshot("planner-actions")
        val toggle = device.wait(Until.findObject(By.desc(localized(scenario, "排除已过节次"))), 5_000)
        assertNotNull("The past-period toggle must be reachable through the viewport", toggle)
        toggle.click()
        settled()
        scenario.onActivity { activity ->
            assertEquals(!actionBefore, activity.findViewById<View>(R.id.page_planner)
                .findViewWithTag<TextView>("planner.slot.exclude_past").isSelected)
        }
        screenshot("planner-slot-filter")
    }

    private fun checkServiceFilters(scenario: ActivityScenario<MainActivity>) {
        device.findObject(By.res(context.packageName, "information_query_service_hours_tab")).click()
        settled()
        val searchDescription = localized(scenario, "搜索地点")
        assertTrue(device.wait(Until.hasObject(By.desc(searchDescription)), 5_000))
        val data = localized(scenario, "仅看开放")
        assertTrue(device.hasObject(By.text(data)))
        screenshot("services")

        val search = device.findObject(By.desc(searchDescription))
        search.click()
        val keyboardShown = waitForIme(scenario)
        assertTrue("Tapping the search must open the device keyboard", keyboardShown)
        search.text = "Fixture"
        settled()
        screenshot("services-ime")
        scenario.onActivity { activity ->
            val edit = descendants(activity.findViewById<View>(R.id.information_query_service_hours_scroll))
                .filterIsInstance<EditText>().single()
            assertEquals("Fixture", edit.text.toString())
            val root = activity.findViewById<View>(R.id.adaptive_root)
            val ime = root.rootWindowInsets.getInsets(WindowInsets.Type.ime())
            val viewport = Rect().also(root::getGlobalVisibleRect)
            val field = Rect()
            assertTrue("Service search must remain visible with the keyboard", edit.getGlobalVisibleRect(field))
            assertTrue("Service search $field must be above keyboard top ${device.displayHeight - ime.bottom}",
                field.bottom <= device.displayHeight - ime.bottom + activity.dp(1) && field.top >= viewport.top)
        }
        device.pressBack()
        settled()
        scenario.onActivity { activity ->
            val date = descendants(activity.findViewById<View>(R.id.information_query_service_hours_scroll))
                .filterIsInstance<TextView>().first { it.contentDescription?.startsWith(activity.uiText("查询日期")) == true }
            date.requestRectangleOnScreen(Rect(0, 0, date.width, date.height), true)
            date.performClick()
        }
        settled()
        assertTrue(device.wait(Until.hasObject(By.text(localized(scenario, "查询日期"))), 5_000))
        screenshot("services-date")
        device.pressBack()
    }

    private fun installPublicFixture(activity: MainActivity) {
        val session = activitySession(activity)
        session.publicQueries.close()
        val repo = CampusPublicQueryRepository(CampusPublicQueries { url ->
            if (url == CampusPublicQueries.SERVICES_URL) {
                serviceRequests.incrementAndGet()
                serviceFixture()
            } else forecastFixture(url)
        })
        ActivitySessionState::class.java.getDeclaredField("publicQueriesDelegate").apply {
            isAccessible = true
            set(session, lazyOf(repo))
        }
    }

    private fun activitySession(activity: MainActivity): ActivitySessionState =
        MainActivity::class.java.getDeclaredMethod("getActivitySession").apply { isAccessible = true }
            .invoke(activity) as ActivitySessionState

    private fun serviceResultLabel(activity: MainActivity): TextView =
        descendants(activity.findViewById<View>(R.id.information_query_service_hours_scroll)).filterIsInstance<TextView>()
            .first { it.text.toString() == "Fixture dining · First Floor" }

    private fun awaitServiceRefresh(scenario: ActivityScenario<MainActivity>, count: Int): Boolean {
        val deadline = SystemClock.elapsedRealtime() + 5_000
        while (SystemClock.elapsedRealtime() < deadline) {
            var ready = false
            scenario.onActivity { activity ->
                val result = activitySession(activity).publicQueries.services
                ready = serviceRequests.get() >= count && result.data != null && !result.loading
            }
            if (ready) return true
            SystemClock.sleep(100)
        }
        return false
    }

    private fun serviceFixture(): JSONObject = JSONObject("""
        {"schema_version":"1.0","timeZone":"Asia/Shanghai","status":"healthy","published":"2026-08-19",
        "noticeReview":{"candidates":[]},"campuses":[
        {"campus":"西土城","rows":[{"hall":"Fixture dining","room":"First Floor","periods":[
          {"meal":"早餐","start":"07:00","end":"09:00"},{"meal":"午餐","start":"11:00","end":"13:00"}]}],
         "services":[{"category":"商铺","place":"Fixture shop","location":"Ground floor","hours":[{"start":"07:00","end":"21:00"}]},
          {"category":"体育场馆","place":"Fixture court","hours":[{"start":"08:00","end":"22:00"}]}]},
        {"campus":"沙河","rows":[{"hall":"Fixture dining","room":"Second Floor","periods":[
          {"start":"07:00","end":"19:00"}]}],"services":[]}]}
        """.trimIndent()).apply {
        val time = Instant.now().toString()
        put("serverTime", time)
        put("checkedAt", time)
    }

    private fun forecastFixture(url: String): JSONObject {
        val parameters = URI.create(url).query.split('&').associate { it.substringBefore('=') to it.substringAfter('=') }
        val today = CampusPublicDay.date()
        val reference = requireNotNull(CampusPublicDay.calendar(today)).apply { add(java.util.Calendar.DATE, -7) }
        val slots = AppMetadata.slots.indices.toList()
        val room = JSONObject().put("building", "教1").put("room", "Fixture 101").put("size", 66)
            .put("available_slots", JSONArray(slots)).put("unavailable_slots", JSONArray())
            .put("predicted_slots", JSONArray(slots)).put("sample_count_by_slot", JSONArray(slots.map { 1 }))
            .put("free_count_by_slot", JSONArray(slots.map { 1 }))
        return JSONObject().put("today", today).put("date", parameters.getValue("date"))
            .put("campus_name", parameters.getValue("campus")).put("is_holiday", false)
            .put("observed_at", JSONObject.NULL).put("observed_slots", JSONArray())
            .put("sample_dates", JSONArray(listOf(CampusPublicDay.date(reference.timeInMillis))))
            .put("rooms", JSONArray(listOf(room)))
    }

    private fun waitForIme(scenario: ActivityScenario<MainActivity>): Boolean {
        val deadline = SystemClock.elapsedRealtime() + 5_000
        while (SystemClock.elapsedRealtime() < deadline) {
            var visible = false
            scenario.onActivity { activity ->
                visible = activity.window.decorView.rootWindowInsets?.isVisible(WindowInsets.Type.ime()) == true
            }
            if (visible) return true
            SystemClock.sleep(100)
        }
        return false
    }

    private fun awaitOrientation(scenario: ActivityScenario<MainActivity>, landscape: Boolean): Boolean {
        val wanted = if (landscape) Configuration.ORIENTATION_LANDSCAPE else Configuration.ORIENTATION_PORTRAIT
        val deadline = SystemClock.elapsedRealtime() + 5_000
        while (SystemClock.elapsedRealtime() < deadline) {
            var ready = false
            scenario.onActivity { activity ->
                val root = activity.findViewById<View>(R.id.adaptive_root)
                ready = activity.resources.configuration.orientation == wanted && root?.isLaidOut == true
            }
            if (ready && (device.displayWidth > device.displayHeight) == landscape) return true
            SystemClock.sleep(100)
        }
        return false
    }

    private fun localized(scenario: ActivityScenario<MainActivity>, source: String): String {
        var value = source
        scenario.onActivity { value = it.uiText(source) }
        return value
    }

    private fun settled() {
        instrumentation.waitForIdleSync()
        device.waitForIdle(2_000)
        val frame = CountDownLatch(1)
        instrumentation.runOnMainSync {
            Choreographer.getInstance().postFrameCallback {
                Choreographer.getInstance().postFrameCallback { frame.countDown() }
            }
        }
        assertTrue("The emulator must produce a rendered frame", frame.await(5, TimeUnit.SECONDS))
    }

    private fun revealInScroll(scroll: ScrollView, view: View) {
        val bounds = Rect().also(view::getDrawingRect)
        scroll.offsetDescendantRectToMyCoords(view, bounds)
        scroll.scrollTo(0, (bounds.top - scroll.height / 5).coerceAtLeast(0))
    }

    private fun screenshot(name: String) {
        val profile = arguments.getString("mobileProfile", "default").replace(Regex("[^a-zA-Z0-9_-]"), "")
        val language = arguments.getString("mobileLanguage", "zh-Hans")
        val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "mobile-viewport").apply { mkdirs() }
        assertTrue(device.takeScreenshot(File(directory, "$profile-$language-$name.png")))
    }

    private fun descendants(view: View): List<View> = listOf(view) + if (view is ViewGroup)
        (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) } else emptyList()
}
