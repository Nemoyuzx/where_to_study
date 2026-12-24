package com.nemoyu.wheretostudy.nativeapp

import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.Rect
import android.os.Environment
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.ScrollView
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import java.io.File
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters.previousOrSame
import java.util.Calendar
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SquareViewportUiTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val arguments get() = InstrumentationRegistry.getArguments()
    private val context get() = instrumentation.targetContext
    private val device get() = UiDevice.getInstance(instrumentation)
    private val shanghai = ZoneId.of("Asia/Shanghai")
    private val courseName = "布局演示课程"

    @Test fun nearSquareWindowKeepsPagesAndMonthDetailsAccessible() {
        val profile = arguments.getString("squareProfile")
        assumeTrue("Explicitly opt in with an isolated emulator and squareProfile", profile != null)
        requireNotNull(profile)
        require(profile.matches(Regex("[a-zA-Z0-9_-]+")))
        assertEquals("The isolated emulator must be offline", "1",
            device.executeShellCommand("settings get global airplane_mode_on").trim())
        assertTrue(device.executeShellCommand("getprop ro.kernel.qemu").trim() == "1")

        val portrait = arguments.getString("squarePortrait") == "true"
        val width = if (portrait) 2172 else 2352
        val height = if (portrait) 2352 else 2172
        assertEquals(width, device.displayWidth)
        assertEquals(height, device.displayHeight)
        val baseline = arguments.getString("squareBaseline") == "true"
        val density = arguments.getString("squareDensity", "480").toInt()
        val failures = mutableListOf<String>()
        val today = LocalDate.now(shanghai)
        val firstDayOfSixRowMonth = generateSequence(today.withDayOfMonth(1)) { it.plusMonths(1) }.first {
            it.dayOfWeek.value - 1 + it.lengthOfMonth() > 35
        }
        val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "square-viewport/$profile")
        assertTrue(directory.isDirectory || directory.mkdirs())
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        val previousWeather = preferences.weatherEnabled
        val previousCampus = preferences.campusID
        val schedules = ScheduleStore(context)
        val previousSchedule = schedules.load()
        val classrooms = ClassroomStore(context)
        val previousClassrooms = classrooms.load()
        ensurePrivacyConsentForUiTest()
        preferences.languageCode = "zh-Hans"
        preferences.weatherEnabled = false
        preferences.campusID = "01"
        schedules.save(scheduleFixture(today, firstDayOfSixRowMonth))
        classrooms.save(classroomFixture(today))

        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                settle()
                val initialRail = geometry(scenario, R.id.tablet_navigation)
                scenario.onActivity { activity ->
                    val config = activity.resources.configuration
                    assertEquals("Density profile", density, config.densityDpi)
                    println("$profile root=${geometry(activity, R.id.adaptive_root)} " +
                        "configuration=${config.screenWidthDp}x${config.screenHeightDp}dp font=${config.fontScale} rail=$initialRail")
                    if (!baseline && initialRail.width() != activity.dp(72)) failures += "Default rail is $initialRail"
                }
                for (railState in listOf("collapsed", "expanded")) {
                    val railToggle = geometry(scenario, R.id.navigation_rail_toggle)
                    var railIsCollapsed = false
                    scenario.onActivity { activity ->
                        val rail = activity.findViewById<View>(R.id.tablet_navigation)
                        railIsCollapsed = rail.width == activity.dp(72)
                    }
                    if (railIsCollapsed != (railState == "collapsed")) {
                        assertTrue(device.click(railToggle.centerX(), railToggle.centerY()))
                    }
                    settle()
                    capturePrimaryPages(scenario, railState, directory, width, height, failures)
                    click(R.id.navigation_calendar)
                    click(R.id.calendar_mode_month)
                    scenario.onActivity { activity ->
                        val calendar = checkNotNull(session(activity).calendar)
                        calendar.selectedDate.timeInMillis = firstDayOfSixRowMonth.plusDays(12)
                            .atTime(12, 0).atZone(shanghai).toInstant().toEpochMilli()
                        calendar.preferredDayOfMonth = 13
                        calendar.monthSheetPosition = 0f
                        activity.refreshCalendarIfVisible()
                    }
                    settle()
                    capture(directory, "$railState-month", width, height)

                    var cell = Rect()
                    scenario.onActivity { activity ->
                        val grid = activity.findViewById<ViewGroup>(R.id.calendar_month_grid)
                        assertEquals("Fixture must render a six-row month", 6, grid.childCount)
                        cell = visibleBounds((grid.getChildAt(2) as ViewGroup).getChildAt(2))
                    }
                    assertTrue("Middle-row target must be touchable", !cell.isEmpty)
                    assertTrue(device.click(cell.centerX(), cell.centerY()))
                    settle()
                    checkMonthDetails(scenario, "$railState-day-selected", 1f, failures)
                    capture(directory, "$railState-month-day-selected", width, height)

                    val handle = geometry(scenario, R.id.calendar_month_drag_handle)
                    var travelToWeek = 0
                    scenario.onActivity { activity ->
                        val grid = activity.findViewById<ViewGroup>(R.id.calendar_month_grid)
                        val viewport = activity.findViewById<View>(R.id.calendar_month_grid_viewport)
                        travelToWeek = viewport.height - grid.getChildAt(0).height
                    }
                    assertTrue("The month drag handle must be visible", !handle.isEmpty)
                    assertTrue(device.swipe(handle.centerX(), handle.centerY(), handle.centerX(),
                        handle.centerY() - travelToWeek * 3 / 4, 32))
                    settle()
                    checkMonthDetails(scenario, "$railState-single-week", 2f, failures)
                    capture(directory, "$railState-month-single-week", width, height)
                }
            }
        } finally {
            preferences.languageCode = previousLanguage
            preferences.weatherEnabled = previousWeather
            preferences.campusID = previousCampus
            if (previousSchedule == null) schedules.clear() else schedules.save(previousSchedule)
            if (previousClassrooms == null) classrooms.clear() else classrooms.save(previousClassrooms)
        }
        failures.forEach { println("$profile issue: $it") }
        if (!baseline) assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    private fun capturePrimaryPages(
        scenario: ActivityScenario<MainActivity>, railState: String, directory: File,
        width: Int, height: Int, failures: MutableList<String>,
    ) {
        val pages = listOf(
            Triple("planner", R.id.navigation_planner, R.id.page_planner),
            Triple("calendar-week", R.id.navigation_calendar, R.id.page_calendar),
            Triple("courses", R.id.navigation_courses, R.id.page_courses),
            Triple("query", R.id.navigation_query, R.id.page_query),
            Triple("settings", R.id.navigation_settings, R.id.page_settings),
        )
        for ((name, tab, page) in pages) {
            click(tab)
            if (page == R.id.page_calendar) click(R.id.calendar_mode_week)
            if (page == R.id.page_planner) scenario.onActivity {
                it.findViewById<ScrollView>(R.id.page_planner).scrollTo(0, 0)
            }
            if (page == R.id.page_settings) scenario.onActivity {
                it.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            settle()
            scenario.onActivity { activity ->
                val rail = geometry(activity, R.id.tablet_navigation)
                val content = geometry(activity, page)
                println("$railState-$name rail=$rail page=$content")
                if (content.isEmpty || Rect.intersects(rail, content)) {
                    failures += "$railState-$name overlaps navigation or has no visible page: $rail, $content"
                }
            }
            capture(directory, "$railState-$name", width, height)
            if (page == R.id.page_planner) {
                showPlannerResults(scenario)
                capture(directory, "$railState-planner-results", width, height)
            }
        }
    }

    private fun showPlannerResults(scenario: ActivityScenario<MainActivity>) {
        var selected = false
        scenario.onActivity { activity ->
            selected = "教1" in session(activity).planner.selectedBuildings
            scrollPlannerTo(activity, R.id.planner_buildings_surface)
        }
        settle()
        if (!selected) {
            val building = device.wait(Until.findObject(By.desc("教1")), 5_000)
            checkNotNull(building) { "The fixture building must be touchable" }.click()
        }
        scenario.onActivity { scrollPlannerTo(it, R.id.planner_results_surface) }
        settle()
        assertTrue("The selected building must show its synthetic room",
            device.wait(Until.hasObject(By.text("教1 演示 101")), 5_000))
    }

    private fun scrollPlannerTo(activity: MainActivity, id: Int) {
        val planner = activity.findViewById<ScrollView>(R.id.page_planner)
        val target = Rect().also(activity.findViewById<View>(id)::getDrawingRect)
        planner.offsetDescendantRectToMyCoords(activity.findViewById<View>(id), target)
        planner.scrollTo(0, target.top)
    }

    private fun checkMonthDetails(
        scenario: ActivityScenario<MainActivity>, stage: String, expectedPosition: Float,
        failures: MutableList<String>,
    ) = scenario.onActivity { activity ->
        val details = activity.findViewById<ScrollView>(R.id.calendar_month_selected_details)
        val title = descendants(details).filterIsInstance<TextView>().first { it.text == "当日日程" }
        val date = (title.parent as ViewGroup).getChildAt(1)
        val course = descendants(details).filterIsInstance<TextView>().firstOrNull { it.text == "$courseName 1" }
        val bounds = visibleBounds(details)
        val dateBounds = visibleBounds(date)
        val dateIsFullyVisible = !dateBounds.isEmpty && dateBounds.height() == date.height
        val courseIsFullyVisible = course != null && course.height > 0 && visibleBounds(course).height() == course.height
        val grid = activity.findViewById<ViewGroup>(R.id.calendar_month_grid)
        val viewport = activity.findViewById<View>(R.id.calendar_month_grid_viewport)
        val position = checkNotNull(session(activity).calendar).monthSheetPosition
        println("$stage date=${details.tag} position=$position details=$bounds (${details.height}px) scroll=${details.scrollY} " +
            "dateVisible=$dateIsFullyVisible courseVisible=$courseIsFullyVisible monthView=${geometry(activity, R.id.calendar_month_view)} " +
            "gridViewport=${viewport.height}px firstRow=${grid.getChildAt(0).height}px")
        if (position != expectedPosition) failures += "$stage expected anchor $expectedPosition, got $position"
        if (!dateIsFullyVisible || !courseIsFullyVisible) failures += "$stage selected date or first course is clipped ($bounds)"
        if (expectedPosition == 2f && viewport.height != grid.getChildAt(0).height) {
            failures += "$stage must leave only the selected week in the viewport"
        }
    }

    private fun scheduleFixture(today: LocalDate, month: LocalDate): ScheduleSnapshot {
        val date = Calendar.getInstance(TimeZone.getTimeZone(shanghai)).apply {
            timeInMillis = today.atTime(12, 0).atZone(shanghai).toInstant().toEpochMilli()
        }
        val start = minOf(today, month).with(previousOrSame(DayOfWeek.MONDAY))
        val courses = (1..7).flatMap { day ->
            listOf(0, 2, 4).mapIndexed { index, slot ->
                val period = AppMetadata.slots[slot]
                Course("square-$day-$index", "$courseName ${index + 1}", "演示教师", "演示教室",
                    "每周", (1..40).toList(), emptyList(), day, slot, slot,
                    "第${period.label}节", "${period.start}-${period.end}")
            }
        }
        return ScheduleSnapshot(SemesterLogic.suggestTermForDate(date).termId, start.toString(),
            Instant.now().toString(), courses)
    }

    private fun classroomFixture(today: LocalDate): ClassroomsCache {
        val date = today.toString()
        val now = Instant.now().toString()
        val campuses = AppMetadata.campuses.map { campus ->
            val building = if (campus.id == "01") "教1" else "教室楼"
            val rooms = (101..106).map { room ->
                Classroom("square-${campus.id}-$room", building, "演示 $room", "$building 演示 $room", 60,
                    "普通教室", AppMetadata.slots.indices.toList(), "sjd")
            }
            CampusClassrooms(campus.id, campus.name, date, now, true, "sjd", rooms)
        }
        return ClassroomsCache(AppMetadata.classroomsCacheVersion, date, now, true, "sjd", campuses)
    }

    private fun session(activity: MainActivity): ActivitySessionState =
        MainActivity::class.java.getDeclaredMethod("getActivitySession").apply { isAccessible = true }
            .invoke(activity) as ActivitySessionState

    private fun click(id: Int) {
        val selector = By.res(context.packageName, context.resources.getResourceEntryName(id))
        val element = device.wait(Until.findObject(selector), 5_000)
        checkNotNull(element) { "Missing ${context.resources.getResourceEntryName(id)}" }.click()
        settle()
    }

    private fun settle() {
        instrumentation.waitForIdleSync()
        SystemClock.sleep(450)
        instrumentation.waitForIdleSync()
    }

    private fun geometry(scenario: ActivityScenario<MainActivity>, id: Int): Rect {
        var bounds = Rect()
        scenario.onActivity { bounds = geometry(it, id) }
        return bounds
    }

    private fun geometry(activity: MainActivity, id: Int): Rect = visibleBounds(activity.findViewById(id))

    private fun visibleBounds(view: View): Rect = Rect().apply {
        if (!view.getGlobalVisibleRect(this)) setEmpty()
    }

    private fun descendants(view: View): Sequence<View> = sequence {
        yield(view)
        if (view is ViewGroup) for (index in 0 until view.childCount) yieldAll(descendants(view.getChildAt(index)))
    }

    private fun capture(directory: File, name: String, width: Int, height: Int) {
        val file = File(directory, "$name.png")
        assertTrue("Could not capture $file", device.takeScreenshot(file))
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        assertEquals("$name screenshot width", width, bounds.outWidth)
        assertEquals("$name screenshot height", height, bounds.outHeight)
    }
}
