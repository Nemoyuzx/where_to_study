package com.nemoyu.wheretostudy.nativeapp

import android.content.Intent
import android.os.Environment
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Condition
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class AcademicQueryUiTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    @Before fun privacy() = ensurePrivacyConsentForUiTest()

    @Test fun jwtLifetimeAndClearingBetweenFetchAndPublicationAreEnforced() {
        assertEquals(0L, SessionExpiryMessage.jwtExpiresAtMillis("header.eyJleHAiOjB9.signature"))
        val beforePublish = CountDownLatch(1)
        val release = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val repository = CalendarDailyInfoRepository(usesSampleData = true,
            beforeAssignmentPublication = { beforePublish.countDown(); check(release.await(5, TimeUnit.SECONDS)) },
            afterAssignmentPublication = { finished.countDown() })
        try {
            instrumentation.runOnMainSync { repository.loadAllAssignments(force = true) }
            assertTrue(beforePublish.await(5, TimeUnit.SECONDS))
            instrumentation.runOnMainSync { repository.clearAssignments() }
            release.countDown()
            assertTrue(finished.await(5, TimeUnit.SECONDS))
            assertNull(repository.allAssignments())
            assertNull(repository.allAssignmentsError())
            assertFalse(repository.isLoadingAllAssignments())
        } finally { release.countDown(); repository.close() }
    }

    @Test fun gradesAreReadableInBothLanguagesWithFiveQuerySegments() {
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        try {
            listOf("zh-Hans", "en").forEach { language ->
                preferences.languageCode = language
                val grades = AcademicGradesRepository({ Credentials("synthetic-only", "synthetic-only") },
                    { AcademicTerms("2026-2027-1", listOf(AcademicTerm("2026-2027-1", "2026-2027-1"))) },
                    { _, term, type -> fixture(term, type) })
                val shuttles = ShuttleBusRepository(usesSampleData = true)
                val events = CalendarDailyInfoRepository(usesSampleData = true)
                val schedules = ScheduleRepository(context, SecureCredentialStore(context), preferences)
                try {
                    ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                        .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                        scenario.onActivity { activity ->
                            activity.findViewById<View>(R.id.navigation_courses).performClick()
                        }
                        instrumentation.waitForIdleSync()
                        scenario.onActivity { activity ->
                            val original = activity.findViewById<View>(R.id.information_query_page)
                            val parent = original.parent as ViewGroup
                            val params = original.layoutParams
                            parent.removeView(original)
                            parent.addView(InformationQueryPage(activity, shuttles, events, AppPreferences(activity),
                                (parent.width / activity.resources.displayMetrics.density).toInt(),
                                InformationQuerySessionState(InformationQueryMode.GRADES.name),
                                activity.findViewById<View?>(R.id.phone_navigation) != null, grades, schedules,
                                modes = InformationQueryMode.courseModes, pageTitleText = "课程").build(), params)
                            assertFalse(grades.isLoading)
                            assertNull(grades.snapshot)
                            activity.findViewById<View>(R.id.information_query_grades_refresh).performClick()
                        }
                        val device = UiDevice.getInstance(instrumentation)
                        assertTrue(device.wait(Until.hasObject(By.text("Synthetic grades / 合成成绩示例")), 5_000))
                        instrumentation.waitForIdleSync()
                        scenario.onActivity { activity ->
                            val selector = activity.findViewById<ViewGroup>(R.id.information_query_mode_switch)
                            assertTrue("Four course segments must remain a compact control", selector.height <= activity.dp(100))
                            assertEquals(4, (selector.getChildAt(1) as ViewGroup).childCount)
                            descendants(selector).filterIsInstance<TextView>().forEach { label ->
                                assertTrue("Query labels must not be clipped", label.layout.height <= label.height - label.compoundPaddingTop - label.compoundPaddingBottom)
                            }
                            val rows = descendants(activity.findViewById(R.id.information_query_grades_scroll))
                                .filter { it.tag == "academic.grade.row" }
                            assertEquals(3, rows.size)
                            assertTrue(descendants(rows[0]).filterIsInstance<TextView>().any { it.text.contains("0") })
                            val thumb = activity.findViewById<View>(R.id.information_query_mode_thumb)
                            assertTrue(thumb.right + thumb.translationX <= selector.width - selector.paddingRight + 1)
                        }
                        val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "academic-query").apply { mkdirs() }
                        assertTrue(device.takeScreenshot(File(directory, "$language-${context.resources.configuration.screenWidthDp}.png")))
                    }
                } finally { grades.close(); shuttles.close(); events.close(); schedules.close() }
            }
        } finally { preferences.languageCode = previousLanguage }
    }

    @Test fun assignmentAndExamTabsRenderWithoutFetchingOnSelection() {
        ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
            .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
            scenario.onActivity { activity ->
                activity.findViewById<View>(R.id.navigation_courses).performClick()
                activity.findViewById<View>(R.id.information_query_assignments_tab).performClick()
                val page = activity.findViewById<View>(R.id.information_query_assignments_scroll)
                assertTrue(descendants(page).filterIsInstance<TextView>().any {
                    it.text == activity.uiText("点击刷新课程作业获取 DDL；使用设置中已保存的教学云平台密码。")
                })
                activity.findViewById<View>(R.id.information_query_assignments_refresh).performClick()
            }
            val device = UiDevice.getInstance(instrumentation)
            awaitAssignmentBody(scenario, device)
            scenario.onActivity { activity ->
                // The sample row follows credential/source/action cards. Wait
                // for the actual deferred publication, then reveal it rather
                // than treating an offscreen accessibility node as missing data.
                activity.findViewById<ScrollView>(R.id.information_query_assignments_scroll)
                    .fullScroll(View.FOCUS_DOWN)
            }
            assertTrue(device.wait(Until.hasObject(By.text("示例课程作业")), 5_000))
            scenario.onActivity { activity ->
                activity.findViewById<View>(R.id.information_query_exams_tab).performClick()
                assertNotNull(activity.findViewById<View>(R.id.information_query_exams_refresh))
                activity.findViewById<View>(R.id.information_query_assignments_tab).performClick()
            }
            awaitAssignmentBody(scenario, device)
            scenario.onActivity { activity ->
                assertEquals(1, descendants(activity.findViewById(R.id.information_query_assignments_scroll))
                    .count { it.tag == "assignment.query.row" })
                assertTrue(activity.findViewById<View>(R.id.information_query_assignments_refresh).isEnabled)
            }
        }
    }

    private fun awaitAssignmentBody(scenario: ActivityScenario<MainActivity>, device: UiDevice) {
        var diagnostic = "The current assignment body was not published"
        val ready = device.wait(object : Condition<UiDevice, Boolean> {
            override fun apply(args: UiDevice): Boolean {
                var rendered = false
                scenario.onActivity { activity ->
                    val page = activity.findViewById<ScrollView?>(R.id.information_query_assignments_scroll)
                    val rows = page?.let(::descendants).orEmpty().filter { it.tag == "assignment.query.row" }
                    val body = (page?.getChildAt(0) as? ViewGroup)?.getChildAt(0)
                    diagnostic = "Assignment publication rows=${rows.size} bodyAlpha=${body?.alpha} " +
                        "attached=${page?.isAttachedToWindow} laidOut=${page?.isLaidOut} " +
                        "texts=${page?.let(::descendants).orEmpty().filterIsInstance<TextView>().map { it.text.toString() }}"
                    rendered = page?.isAttachedToWindow == true && page.isLaidOut && body?.alpha == 1f &&
                        rows.size == 1 && rows.single().height > 0 &&
                        descendants(rows.single()).filterIsInstance<TextView>().any { it.text.toString() == "示例课程作业" }
                }
                return rendered
            }
        }, 5_000)
        assertTrue(diagnostic, ready == true)
    }

    @Test fun assignmentCloudActionUsesFullPlatformNameInBothLanguages() {
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        try {
            listOf("zh-Hans", "en").forEach { language ->
                preferences.languageCode = language
                ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                    .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                    scenario.onActivity { activity ->
                        activity.findViewById<View>(R.id.navigation_courses).performClick()
                        activity.findViewById<View>(R.id.information_query_assignments_tab).performClick()
                        val labels = descendants(activity.findViewById(R.id.information_query_assignments_scroll))
                            .filterIsInstance<TextView>()
                        val actionLabel = if (language == "en") "Open Teaching Cloud Platform" else "打开教学云平台"
                        val sourceLabel = if (language == "en") "Teaching Cloud Platform · Assignments ↗" else
                            "教学云平台 · 课程作业 ↗"
                        val action = labels.single { it.text.toString() == actionLabel }
                        assertEquals(actionLabel, action.contentDescription.toString())
                        assertTrue(action.isClickable && action.isFocusable)
                        assertNotNull(action.compoundDrawablesRelative[0])
                        assertTrue(labels.any { it.text.toString() == sourceLabel })
                        assertFalse(labels.any {
                            it.text.toString() in setOf("打开教学云", "Open Teaching Cloud")
                        })
                    }
                }
            }
        } finally { preferences.languageCode = previousLanguage }
    }

    @Test fun changedPasswordRejectsLatePrivateGradesAndClearsMemory() {
        val credentials = AtomicReference(Credentials("synthetic-account", "first-password"))
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val completed = CountDownLatch(1)
        val repository = AcademicGradesRepository(credentials::get,
            { AcademicTerms("2026-2027-1", listOf(AcademicTerm("2026-2027-1", "Synthetic term"))) },
            { _, term, type -> entered.countDown(); release.await(5, TimeUnit.SECONDS); fixture(term, type) })
        try {
            instrumentation.runOnMainSync { repository.load() }
            assertTrue(entered.await(3, TimeUnit.SECONDS))
            instrumentation.runOnMainSync {
                credentials.set(Credentials("synthetic-account", "changed-password"))
                repository.reconcile()
                repository.addObserver { if (!repository.isLoading) completed.countDown() }
            }
            release.countDown()
            assertTrue(completed.await(3, TimeUnit.SECONDS))
            instrumentation.runOnMainSync { assertNull(repository.snapshot); assertNull(repository.terms) }
        } finally { release.countDown(); repository.close() }
    }

    @Test fun exactExamTimeRendersWithoutTheConflictingCourse() {
        ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
            .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
            scenario.onActivity { activity ->
                val day = AcademicScheduleLogic.parseDate("2026-09-07")!!
                val regular = Course("conflicting", "Hidden synthetic course", "", "", "1", listOf(1), emptyList(),
                    1, 2, 3, "3-4", "09:50-11:25")
                val exam = ExamArrangement("synthetic", "Synthetic exam / 合成考试示例", "2026-09-07", "10:07", "11:43", "Synthetic room")
                val schedule = ScheduleSnapshot("2026-2027-1", "2026-09-07", "synthetic", listOf(regular),
                    ExamSchedule("2026-2027-1", "synthetic", "synthetic", "fresh", "", listOf(exam)))
                val courses = ScheduleLogic.courses(schedule, day)
                assertEquals(1, courses.size)
                assertEquals("10:07-11:43", courses.single().timeRange)
                val body = ScrollView(activity).apply {
                    addView(LinearLayout(activity).apply {
                        orientation = LinearLayout.VERTICAL
                        addView(TextView(activity).apply {
                            text = "Synthetic exam fixture / 合成考试示例"; textSize = 18f
                            setPadding(activity.dp(16), activity.dp(16), activity.dp(16), activity.dp(16))
                        })
                        addView(CalendarTimelineView(activity, listOf(TimelineDay(day, courses, emptyList())), day, compact = true))
                    })
                }
                android.app.Dialog(activity).apply {
                    setContentView(body)
                    show()
                    window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                }
            }
            instrumentation.waitForIdleSync()
            assertTrue(UiDevice.getInstance(instrumentation).wait(
                Until.hasObject(By.text("Synthetic exam fixture / 合成考试示例")), 5_000))
            val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "academic-query").apply { mkdirs() }
            assertTrue(UiDevice.getInstance(instrumentation).takeScreenshot(File(directory,
                "exam-${context.resources.configuration.screenWidthDp}.png")))
        }
    }

    @Test fun pendingExamTimeUsesTheSelectedLanguageInAllCalendarModes() {
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        val examName = "Synthetic pending exam"
        val day = CampusPublicDay.date()
        val snapshot = ScheduleSnapshot("2026-2027-1", "2026-09-07", "synthetic", emptyList(),
            ExamSchedule("2026-2027-1", "synthetic", "synthetic", "fresh", "",
                listOf(ExamArrangement("pending", examName, day, "", "", "Synthetic room"))))
        try {
            listOf("zh-Hans" to "无时间", "en" to "No time").forEach { (language, label) ->
                preferences.languageCode = language
                ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                    .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                    lateinit var repository: ScheduleRepository
                    scenario.onActivity { activity ->
                        repository = (MainActivity::class.java.getDeclaredMethod("getActivitySession")
                            .apply { isAccessible = true }.invoke(activity) as ActivitySessionState).schedule
                    }
                    repository.awaitCacheRestoreForTest()
                    scenario.onActivity { activity ->
                        ScheduleRepository::class.java.getDeclaredField("schedule").apply { isAccessible = true }
                            .set(repository, snapshot)
                        activity.findViewById<View>(R.id.navigation_calendar).performClick()
                        activity.scheduleDidRefresh()
                    }
                    listOf(R.id.calendar_mode_day, R.id.calendar_mode_week, R.id.calendar_mode_month).forEach { mode ->
                        scenario.onActivity { activity -> activity.findViewById<View>(mode).performClick() }
                        instrumentation.waitForIdleSync()
                        scenario.onActivity { activity ->
                            val detailID = if (mode == R.id.calendar_mode_month) R.id.calendar_month_selected_details
                                else R.id.calendar_day_week_course_area
                            val views = descendants(activity.findViewById(detailID))
                            val row = views.firstOrNull { it.contentDescription?.contains(examName) == true }
                            assertNotNull("The dated exam must be listed in every calendar mode", row)
                            assertTrue("The exam accessibility description must use $language: ${row?.contentDescription}",
                                row?.contentDescription?.contains(label) == true)
                            assertTrue("The exam row must display the localized pending time",
                                views.filterIsInstance<TextView>().any { it.text.contains(label) })
                            if (mode == R.id.calendar_mode_month) {
                                val cells = descendants(activity.findViewById(R.id.calendar_month_grid))
                                assertTrue("The month cell must announce the localized pending time",
                                    cells.any { it.contentDescription?.contains(examName) == true &&
                                        it.contentDescription?.contains(label) == true })
                            }
                        }
                    }
                }
            }
        } finally { preferences.languageCode = previousLanguage }
    }

    private fun fixture(term: String, type: String) = AcademicGrades(term, type, "synthetic", "3.50", listOf(
        AcademicGrade("zero", "Synthetic grades / 合成成绩示例", "0", "0", "DEMO-0", "Synthetic data", null, null),
        AcademicGrade("text", "Text result / 文字成绩示例", "通过 / Pass", "2", "DEMO-1", null, null, null),
        AcademicGrade("missing", "Not published / 尚未公布示例", null, null, null, null, null, null),
    ))
    private fun descendants(view: View): List<View> = listOf(view) + if (view is ViewGroup)
        (0 until view.childCount).flatMap { descendants(view.getChildAt(it)) } else emptyList()
}
