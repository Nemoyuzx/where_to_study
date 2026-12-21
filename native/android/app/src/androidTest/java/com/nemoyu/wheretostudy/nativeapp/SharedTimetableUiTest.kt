package com.nemoyu.wheretostudy.nativeapp

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import java.io.File
import java.util.Calendar
import java.util.UUID
import java.util.regex.Pattern
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
@SdkSuppress(minSdkVersion = 28)
class SharedTimetableUiTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val device get() = UiDevice.getInstance(instrumentation)

    @Test fun concreteCourseMultiSelectionSurvivesCanvasWeekMonthAndYearNavigation() {
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        preferences.languageCode = "en"
        ensurePrivacyConsentForUiTest()
        val day = requireNotNull(CampusPublicDay.calendar(CampusPublicDay.date()))
        val weekday = (day.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
        val monday = (day.clone() as Calendar).apply { add(Calendar.DATE, 1 - weekday) }
        val start = CampusPublicDay.date(monday.timeInMillis)
        val first = Course("fixture-one", "Selection alpha", "", "Room 1", "1–2",
            listOf(1, 2), emptyList(), weekday, 0, 1, "1–2", "08:00–09:35")
        val second = first.copy(id = "fixture-two", name = "Selection beta", startSlot = 2, endSlot = 3, timeRange = "09:50–11:25")
        val store = ScheduleStore(context)
        store.save(ScheduleSnapshot(SemesterLogic.suggestTermForDate(monday).termId, start, "fixture", listOf(first, second)))
        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                awaitCalendarSchedule(scenario, 2)
                scenario.onActivity { activity ->
                    activity.findViewById<View>(R.id.navigation_calendar).performClick()
                    activity.findViewById<View>(R.id.calendar_mode_day).performClick()
                }
                lateinit var canvas: View
                var downTime = 0L
                var x = 0f
                var y = 0f
                scenario.onActivity { activity ->
                    canvas = allViews(activity.findViewById(R.id.calendar_timeline)).first {
                        it.javaClass.simpleName == "CalendarTimelineCanvas" && it.isClickable
                    }
                    x = canvas.width / 2f
                    y = activity.dp(20).toFloat()
                    downTime = SystemClock.uptimeMillis()
                    MotionEvent.obtain(downTime, downTime, MotionEvent.ACTION_DOWN, x, y, 0).also {
                        assertTrue(canvas.dispatchTouchEvent(it)); it.recycle()
                    }
                }
                SystemClock.sleep(ViewConfiguration.getLongPressTimeout().toLong() + 150)
                scenario.onActivity {
                    MotionEvent.obtain(downTime, SystemClock.uptimeMillis(), MotionEvent.ACTION_UP, x, y, 0).also { event ->
                        assertTrue(canvas.dispatchTouchEvent(event)); event.recycle()
                    }
                }
                visible("1 selected")
                assertTrue(device.findObject(By.descStartsWith("Selection alpha")).isSelected)
                scenario.onActivity { it.findViewById<View>(R.id.calendar_mode_week).performClick() }
                click("›")
                visible("1 selected")
                requireNotNull(device.wait(Until.findObject(By.descStartsWith("Selection alpha")), 5_000)).click()
                visible("2 selected")
                scenario.onActivity { it.findViewById<View>(R.id.calendar_mode_month).performClick() }
                openMonthDayForCourse(scenario, "Selection alpha")
                scenario.onActivity { activity ->
                    val row = selectedEventRow(activity, "Selection alpha")
                    assertTrue(row.isSelected)
                    row.performClick()
                }
                visible("1 selected")
                scenario.onActivity { selectedEventRow(it, "Selection alpha").performClick() }
                visible("2 selected")
                scenario.onActivity { it.findViewById<View>(R.id.calendar_mode_year).performClick() }
                scenario.onActivity { activity ->
                    val year = activity.findViewById<YearCalendarView>(R.id.calendar_year_view)
                    val target = requireNotNull(CampusPublicDay.calendar(requireNotNull(year.selectedDateKey())))
                    val center = requireNotNull(year.dateCenter(target))
                    val down = SystemClock.uptimeMillis()
                    listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP).forEach { action ->
                        MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, center.first, center.second, 0).also { event ->
                            assertTrue(year.dispatchTouchEvent(event)); event.recycle()
                        }
                    }
                }
                requireNotNull(device.wait(Until.findObject(By.descStartsWith("Selection beta")), 5_000)).click()
                visible("3 selected")
                device.pressBack()
                click("Share selected")
                visible("Review what you’re sharing")
                click("Copy text")
                val copied = SharedTimetableCodec.decode(awaitClipboard(scenario))
                assertEquals(setOf("Selection alpha" to listOf(1), "Selection alpha" to listOf(2),
                    "Selection beta" to listOf(2)), copied.courses.map { it.name to it.weeks }.toSet())
                screenshot("multi-selected-course-preview")
                device.pressBack()
                visible("3 selected")
                click("Cancel selection")
                assertTrue(device.wait(Until.gone(selector("Cancel selection")), 5_000))
            }
        } finally {
            store.clear()
            preferences.languageCode = previousLanguage
        }
    }

    @Test fun mixedSelectedCourseExamAssignmentAndCustomEventShareOnlyReadableFields() {
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        val previousCustom = preferences.customDeadlinesEnabled
        preferences.languageCode = "en"
        preferences.customDeadlinesEnabled = true
        ensurePrivacyConsentForUiTest()
        val day = requireNotNull(CampusPublicDay.calendar(CampusPublicDay.date()))
        val date = CampusPublicDay.date(day.timeInMillis)
        val weekday = (day.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
        val monday = (day.clone() as Calendar).apply { add(Calendar.DATE, 1 - weekday) }
        val term = SemesterLogic.suggestTermForDate(monday).termId
        val first = Course("private-course-id", "Mixed course", "Teacher", "Room", "1", listOf(1), emptyList(),
            weekday, 0, 1, "1–2", "08:00–09:35")
        val snapshot = ScheduleSnapshot(term, CampusPublicDay.date(monday.timeInMillis), "fixture", listOf(first))
        val store = ScheduleStore(context)
        store.save(snapshot)
        try {
            ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                awaitCalendarSchedule(scenario, 1)
                scenario.onActivity { activity ->
                    val session = activitySession(activity)
                    val exam = ExamSchedule(term, "private-account-id", "fixture", "fresh", "",
                        listOf(ExamArrangement("private-exam-id", "Mixed exam", date, "10:00", "11:00", "Room 2", "private-seat")))
                    ScheduleRepository::class.java.getDeclaredField("schedule").apply { isAccessible = true }
                        .set(session.schedule, snapshot.copy(examSchedule = exam))
                    val daily = session.dailyInfo
                    @Suppress("UNCHECKED_CAST")
                    val assignments = daily.javaClass.getDeclaredField("assignmentsByDate").apply { isAccessible = true }
                        .get(daily) as MutableMap<String, List<AssignmentDeadlineItem>>
                    assignments[date] = listOf(AssignmentDeadlineItem("private-assignment-id", "Mixed assignment", "Subject",
                        "$date 12:00", "private-status", "private-course-key"))
                    @Suppress("UNCHECKED_CAST")
                    val deadlines = daily.javaClass.getDeclaredField("deadlinesByDate").apply { isAccessible = true }
                        .get(daily) as MutableMap<String, PublicDeadlineSnapshot>
                    deadlines[date] = PublicDeadlineSnapshot(date, listOf(PublicDeadlineItem("private-custom-id", "Mixed custom",
                        PublicDeadlineKind.CUSTOM, PublicDeadlineSource.CUSTOM, "$date 17:00", "Private organizer",
                        "https://example.invalid/private")), "fixture", false)
                    activity.findViewById<View>(R.id.navigation_calendar).performClick()
                    activity.findViewById<View>(R.id.calendar_mode_month).performClick()
                }
                openMonthDayForCourse(scenario, "Mixed course")
                listOf("Mixed course", "Mixed exam", "Mixed assignment", "Mixed custom").forEachIndexed { index, title ->
                    scenario.onActivity { activity ->
                        val row = selectedEventRow(activity, title)
                        assertTrue(if (index == 0) row.performLongClick() else row.performClick())
                    }
                    visible("${index + 1} selected")
                }
                click("Share selected")
                visible("Review what you’re sharing")
                assertFalse(device.hasObject(selector("Show QR code")))
                click("Copy text")
                val text = awaitClipboard(scenario)
                listOf("Mixed course", "Mixed exam", "Mixed assignment", "Mixed custom", "12:00", "17:00").forEach {
                    assertTrue(text.contains(it))
                }
                listOf("WTS1:", "private-", "https://", "Private organizer", "Subject", "Teacher", "Room").forEach { assertFalse(text.contains(it)) }
                screenshot("multi-selected-mixed-preview")
                device.pressBack()
                click("Cancel selection")
            }
        } finally {
            store.clear()
            preferences.customDeadlinesEnabled = previousCustom
            preferences.languageCode = previousLanguage
        }
    }

    private fun activitySession(activity: MainActivity): ActivitySessionState =
        MainActivity::class.java.getDeclaredMethod("getActivitySession").apply { isAccessible = true }
            .invoke(activity) as ActivitySessionState

    private fun awaitCalendarSchedule(scenario: ActivityScenario<MainActivity>, count: Int) {
        val deadline = SystemClock.elapsedRealtime() + 5_000
        var ready = false
        while (!ready && SystemClock.elapsedRealtime() < deadline) {
            scenario.onActivity { ready = activitySession(it).schedule.schedule?.courses?.size == count }
            if (!ready) SystemClock.sleep(100)
        }
        assertTrue(ready)
    }

    private fun selectedEventRow(activity: MainActivity, title: String): View {
        val page = activity.findViewById<View>(R.id.page_calendar)
        return allViews(page).filterIsInstance<TextView>().filter { it.text.toString() == title }.mapNotNull { label ->
            generateSequence(label as View) { it.parent as? View }.firstOrNull { it.isLongClickable }
        }.first()
    }

    private fun openMonthDayForCourse(scenario: ActivityScenario<MainActivity>, title: String) {
        scenario.onActivity { activity ->
            val selectedDay = activitySession(activity).calendar!!.selectedDate.get(Calendar.DAY_OF_MONTH).toString()
            val grid = activity.findViewById<View>(R.id.calendar_month_grid)
            val cell = allViews(grid).filterIsInstance<ViewGroup>().first { view ->
                view.isClickable && view.contentDescription?.contains(title) == true &&
                    (0 until view.childCount).map(view::getChildAt).filterIsInstance<TextView>()
                        .any { it.id == R.id.calendar_month_day_label && it.text.toString() == selectedDay }
            }
            assertTrue(cell.performClick())
        }
    }

    @Test fun incomingShareWaitsForPrivacyConsentAcrossActivityRecreation() {
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        val consent = PrivacyConsentStore(context)
        val previouslyAccepted = consent.hasAcceptedCurrentPolicy
        val packet = SharedTimetable("2026-09-07",
            listOf(SharedTimetableCourse("Pending synthetic seminar", "", "", 1, 0, 1, listOf(1))))
        val launch = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, SharedTimetableCodec.encode(packet))
            .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)
        preferences.languageCode = "zh-Hans"
        consent.clear()
        try {
            ActivityScenario.launch<MainActivity>(launch).use { scenario ->
                val consentDialog = By.res(context.packageName, "privacy_consent_dialog_content")
                assertTrue(device.wait(Until.hasObject(consentDialog), 5_000))
                assertFalse(device.hasObject(By.text("Pending synthetic seminar")))
                scenario.recreate()
                assertTrue(device.wait(Until.hasObject(consentDialog), 5_000))
                assertFalse(device.hasObject(By.text("Pending synthetic seminar")))
                click("同意并继续")
                visible("预览共享课表")
                assertTrue(device.wait(Until.hasObject(By.textContains("Pending synthetic seminar")), 5_000))
                screenshot("incoming-share-after-consent-recreation")
            }
        } finally {
            preferences.languageCode = previousLanguage
            if (previouslyAccepted) consent.acceptCurrentPolicy() else consent.clear()
        }
    }

    @Test fun clearingLocalDataRemovesSavedSharedSchedulesAndClosesTheImportPreview() {
        val preferences = AppPreferences(context)
        val previousLanguage = preferences.languageCode
        preferences.languageCode = "en"
        ensurePrivacyConsentForUiTest()
        val library = SharedTimetableLibrary(context)
        val stored = SharedTimetable("2026-09-07",
            listOf(SharedTimetableCourse("Saved synthetic seminar", "", "", 1, 0, 1, listOf(1))))
        val incoming = stored.copy(courses = listOf(stored.courses.single().copy(name = "Unsaved synthetic seminar")))
        library.clear()
        library.add("Synthetic library record", stored)
        library.setVisible(library.snapshot().single().id, true)
        val launch = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, SharedTimetableCodec.encode(incoming))
            .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)
        try {
            listOf(
                Triple("zh-Hans", "已导入的好友课表也会删除。", "取消"),
                Triple("en", "Imported friends’ timetables will also be deleted.", "Cancel"),
            ).forEach { (language, notice, cancel) ->
                preferences.languageCode = language
                ActivityScenario.launch<MainActivity>(Intent(context, MainActivity::class.java)
                    .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)).use { scenario ->
                    scenario.onActivity { activity ->
                        activity.findViewById<View>(R.id.navigation_settings).performClick()
                        val section = activity.findViewById<View>(R.id.settings_local_data_section)
                        val clear = allViews(section).filterIsInstance<TextView>()
                            .first { it.text.toString() == activity.uiText("清除本地数据") }
                        assertTrue(clear.performClick())
                    }
                    assertTrue(device.wait(Until.hasObject(By.textContains(notice)), 5_000))
                    screenshot("clear-shared-timetables-$language")
                    click(cancel)
                    assertTrue(library.snapshot().single().visible)
                }
            }
            ActivityScenario.launch<MainActivity>(launch).use { scenario ->
                visible("Preview shared timetable")
                scenario.onActivity { it.clearAllLocalData() }
                assertTrue(device.wait(Until.gone(By.textContains("Unsaved synthetic seminar")), 5_000))
                assertTrue(library.snapshot().isEmpty())
                assertFalse(File(context.noBackupFilesDir, "shared-timetables-v1.json").exists())
            }
        } finally {
            library.clear()
            preferences.languageCode = previousLanguage
        }
    }

    @Test fun receivedTextPreviewsAndSavesThenTogglesAndRemovesCalendarOverlay() {
        val prefs = AppPreferences(context)
        val language = prefs.languageCode
        prefs.languageCode = "en"
        ensurePrivacyConsentForUiTest()
        val library = SharedTimetableLibrary(context)
        library.clear()
        try {
            val date = requireNotNull(CampusPublicDay.calendar(CampusPublicDay.date()))
            val weekday = (date.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
            date.add(Calendar.DATE, 1 - weekday)
            val packet = SharedTimetable(CampusPublicDay.date(date.timeInMillis),
                listOf(SharedTimetableCourse("Synthetic seminar", "Test teacher", "Test 101", weekday, 0, 1, listOf(1))))
            val launch = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_SEND).setType("text/plain")
                .putExtra(Intent.EXTRA_TEXT, SharedTimetableCodec.encode(packet))
                .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)
            ActivityScenario.launch<MainActivity>(launch).use { scenario ->
                visible("Preview shared timetable")
                val name = device.wait(Until.findObject(By.clazz("android.widget.EditText")), 5_000)
                assertNotNull(name)
                name.click()
                val keyboardDeadline = android.os.SystemClock.elapsedRealtime() + 5_000
                while (!keyboardIsShown() && android.os.SystemClock.elapsedRealtime() < keyboardDeadline) {
                    android.os.SystemClock.sleep(100)
                }
                assertTrue("The editor should open the keyboard", keyboardIsShown())
                if (device.hasObject(By.text("Keyboard font size updated"))) click("OK")
                visible("Save on this device")
                screenshot("import-preview-keyboard")
                device.pressBack()
                name.text = "Study partner"
                visible("Study partner")
                screenshot("import-preview")
                click("Save on this device")
                visible("Show in calendar")
                assertEquals("Study partner", library.snapshot().single().name)
                assertFalse(library.snapshot().single().visible)
                assertTrue(runCatching { library.add("Duplicate", packet) }.exceptionOrNull() is DuplicateSharedTimetable)
                visible("Study partner")
                screenshot("friends")
                click("View timetable")
                assertTrue(device.wait(Until.hasObject(By.textContains("Synthetic seminar")), 5_000))
                device.pressBack()
                click("Show in calendar")
                assertTrue(device.wait(Until.hasObject(selector("Show in calendar").checked(true)), 5_000))
                assertTrue(library.snapshot().single().visible)
                device.pressBack()

                listOf(R.id.calendar_mode_day, R.id.calendar_mode_week).forEach { id ->
                    scenario.onActivity { activity ->
                        activity.findViewById<View>(id).performClick()
                    }
                    instrumentation.waitForIdleSync()
                    scenario.onActivity { activity ->
                        assertTrue(allViews(activity.findViewById(R.id.calendar_timeline)).any { view ->
                            view.contentDescription?.contains("[Study partner] Synthetic seminar") == true
                        })
                        val agenda = activity.findViewById<View>(R.id.calendar_day_week_course_area)
                        assertTrue(allViews(agenda).filterIsInstance<TextView>().any {
                            it.text.contains(activity.uiText("教师：") + "Test teacher")
                        })
                    }
                }
                screenshot("shared-week-overlay")
                scenario.onActivity { it.findViewById<View>(R.id.calendar_mode_month).performClick() }
                assertTrue(device.wait(Until.hasObject(By.descContains("[Study partner] Synthetic seminar")), 5_000))
                screenshot("shared-month-overlay")
                scenario.onActivity { it.findViewById<View>(R.id.calendar_mode_year).performClick() }
                assertTrue(device.wait(Until.hasObject(By.descContains("1 course occurrences")), 5_000))
                screenshot("shared-year-overlay")
                scenario.onActivity { it.findViewById<View>(R.id.calendar_mode_month).performClick() }

                openCalendarSharing(scenario)
                click("Friends")
                click("Show in calendar")
                assertTrue(device.wait(Until.hasObject(selector("Show in calendar").checked(false)), 5_000))
                assertFalse(library.snapshot().single().visible)
                click("Remove timetable")
                visible("Remove this timetable?")
                screenshot("delete-confirmation")
                click("Cancel")
                visible("Show in calendar")
                assertEquals(1, library.snapshot().size)
                click("Remove timetable")
                click("Remove")
                val deadline = android.os.SystemClock.elapsedRealtime() + 5_000
                while (library.snapshot().isNotEmpty() && android.os.SystemClock.elapsedRealtime() < deadline) {
                    android.os.SystemClock.sleep(100)
                }
                assertTrue("The confirmed removal must clear the local record", library.snapshot().isEmpty())
            }
        } finally {
            library.clear()
            prefs.languageCode = language
        }
    }

    @Test
    @SdkSuppress(minSdkVersion = 29)
    fun decodesAContentUriQRCodeWithoutCameraPermission() {
        val packet = SharedTimetable("2026-09-07",
            listOf(SharedTimetableCourse("二维码示例", "", "", 1, 0, 1, listOf(1))))
        val bitmap = SharedTimetableQr.bitmap(SharedTimetableCodec.encode(packet))
        val resolver = context.contentResolver
        val uri = requireNotNull(resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "wts-fixture-timetable-qr-${UUID.randomUUID()}.png")
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        }))
        try {
            requireNotNull(resolver.openOutputStream(uri)).use { assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
            assertEquals(packet, SharedTimetableQr.readImage(resolver, uri))
            @Suppress("DEPRECATION")
            val requested = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
                .requestedPermissions.orEmpty()
            assertFalse(android.Manifest.permission.CAMERA in requested)
        } finally {
            bitmap.recycle()
            resolver.delete(uri, null, null)
        }
    }

    @Test fun compressedTimetableOpensFromAndroidShareAndClipboard() {
        val prefs = AppPreferences(context)
        val language = prefs.languageCode
        prefs.languageCode = "en"
        ensurePrivacyConsentForUiTest()
        val packet = fullSemester("2026-09-07")
        val payload = SharedTimetableCodec.qrPayload(SharedTimetableCodec.encode(packet))
        assertTrue(payload.startsWith("WTSZ2:"))
        val legacy = "WTSZ1:eNoLDwk2tKpWKlOyMtRRKi5JLCpRslIyMjAy0zWw1DUwV9JRSs4vLSpOLVayiq5WygNKPpu64enaZUAJkMqnexa8aGh8uqMDyC8CS840BDJTIMYpWRnoKKWC2eVA_YY6xrG1sbUAW3glEw"
        try {
            listOf("compact" to payload, "legacy-z1" to legacy).forEach { (format, code) ->
                val name = SharedTimetableCodec.decode(code).courses.first().name
                val launch = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, " \n$code\n ")
                    .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)
                ActivityScenario.launch<MainActivity>(launch).use { scenario ->
                    visible("Preview shared timetable")
                    assertTrue(device.wait(Until.hasObject(By.textContains(name)), 5_000))
                    screenshot("$format-android-share")
                    device.pressBack()
                    visible("Paste from clipboard")
                    scenario.onActivity { activity ->
                        activity.getSystemService(ClipboardManager::class.java)
                            .setPrimaryClip(ClipData.newPlainText("Synthetic compressed timetable", code))
                    }
                    click("Paste from clipboard")
                    click("Preview")
                    visible("Preview shared timetable")
                    assertTrue(device.wait(Until.hasObject(By.textContains(name)), 5_000))
                    screenshot("$format-manual-import")
                    scenario.onActivity { it.getSystemService(ClipboardManager::class.java).clearPrimaryClip() }
                }
            }
        } finally {
            prefs.languageCode = language
        }
    }

    @Test
    @SdkSuppress(minSdkVersion = 29)
    fun fullSemesterCompressedQrSavesAnImageAndReadsItBack() {
        val prefs = AppPreferences(context)
        val language = prefs.languageCode
        prefs.languageCode = "en"
        ensurePrivacyConsentForUiTest()
        val today = requireNotNull(CampusPublicDay.calendar(CampusPublicDay.date()))
        today.add(Calendar.DATE, 1 - ((today.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1))
        val start = CampusPublicDay.date(today.timeInMillis)
        val term = SemesterLogic.suggestTermForDate(today).termId
        val packet = fullSemester(start)
        val store = ScheduleStore(context)
        val library = SharedTimetableLibrary(context)
        val importedName = "Synthetic QR fixture ${UUID.randomUUID().toString().take(8)}"
        val fileName = "wts-compact-fixture-${UUID.randomUUID()}.png"
        val personal = packet.courses.mapIndexed { index, course ->
            Course("private-synthetic-$index", course.name, course.teacher, course.room,
                course.weeks.joinToString(","), course.weeks, emptyList(), course.weekday,
                course.firstSlot, course.lastSlot, "", "")
        }
        store.save(ScheduleSnapshot(term, start, "fixture", personal))
        try {
            val launch = Intent(context, MainActivity::class.java).putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)
            ActivityScenario.launch<MainActivity>(launch).use { scenario ->
                val deadline = android.os.SystemClock.elapsedRealtime() + 5_000
                var ready = false
                while (!ready && android.os.SystemClock.elapsedRealtime() < deadline) {
                    scenario.onActivity { activity ->
                        val session = MainActivity::class.java.getDeclaredMethod("getActivitySession").apply { isAccessible = true }
                            .invoke(activity) as ActivitySessionState
                        ready = session.schedule.schedule?.courses?.size == packet.courses.size
                    }
                    if (!ready) android.os.SystemClock.sleep(100)
                }
                assertTrue(ready)
                openCalendarSharing(scenario)
                visible("4 of 4 selected")
                click("Preview share")
                click("Copy text")
                val plain = awaitClipboard(scenario)
                assertTrue(plain.startsWith("WTS1:"))
                assertTrue(plain.toByteArray(Charsets.UTF_8).size > 2_950)
                val canonical = SharedTimetableCodec.decode(plain)
                assertEquals(55, canonical.courses.size)
                click("Show QR code")
                visible("Timetable QR code")
                screenshot("full-semester-qr")

                val bitmap = SharedTimetableQr.bitmap(plain)
                val pixels = IntArray(bitmap.width * bitmap.height)
                val output = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "shared-timetable").apply { mkdirs() }
                try {
                    bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
                    val packed = SharedTimetableQr.decodePixels(bitmap.width, bitmap.height, pixels)
                    assertTrue(packed.startsWith("WTSZ2:") && packed.length <= 512)
                    assertEquals(canonical, SharedTimetableCodec.decode(packed))
                    File(output, "full-semester-compact-qr.png").outputStream().use {
                        assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
                    }
                    File(output, "full-semester-compact.txt").writeText(packed)
                    File(output, "full-semester-plain.txt").writeText(plain)
                } finally {
                    bitmap.recycle()
                }

                click("Save image")
                visible("Save")
                val documentName = requireNotNull(device.wait(Until.findObject(By.clazz("android.widget.EditText")), 5_000))
                documentName.text = fileName
                screenshot("compressed-save-picker")
                click("Save")
                visible("Timetable QR code")
                device.pressBack()
                visible("Review what you’re sharing")
                device.pressBack()
                click("Import")
                click("Import QR image")
                val saved = device.wait(Until.findObject(By.descStartsWith(fileName)), 8_000)
                    ?: device.wait(Until.findObject(By.text(fileName)), 5_000)
                assertNotNull("Saved QR image should be discoverable in the document picker", saved)
                saved.click()
                visible("Preview shared timetable")
                assertTrue(device.wait(Until.hasObject(By.textContains(canonical.courses.first().name)), 5_000))
                screenshot("compressed-saved-image-import")
                val name = requireNotNull(device.wait(Until.findObject(By.clazz("android.widget.EditText")), 5_000))
                name.text = importedName
                click("Save on this device")
                visible(importedName)
                assertEquals(canonical, library.snapshot().single { it.name == importedName }.timetable)
                val stored = JSONArray(File(context.noBackupFilesDir, "shared-timetables-v1.json").readText())
                val storedRecord = (0 until stored.length()).map(stored::getJSONObject).single { it.getString("name") == importedName }
                assertTrue(storedRecord.getString("payload").startsWith("WTS1:"))
                scenario.onActivity { it.getSystemService(ClipboardManager::class.java).clearPrimaryClip() }
            }
        } finally {
            library.snapshot().firstOrNull { it.name == importedName }?.let { library.remove(it.id) }
            store.clear()
            prefs.languageCode = language
        }
    }

    private fun fullSemester(start: String): SharedTimetable {
        val names = listOf("数学分析", "数据结构", "计算机网络", "学术英语")
        val teachers = listOf("教师甲", "教师乙", "教师丙", "教师丁", "Teacher E", "教师己")
        val pairs = listOf(0 to 0, 0 to 1, 0 to 2, 1 to 2, 1 to 3, 1 to 4, 2 to 0, 2 to 4, 2 to 5, 3 to 1, 3 to 5)
        val rooms = listOf("教一101", "教二302", "实验楼 A", "Room 4", "", "主楼201")
        val weeks = listOf(listOf(1), listOf(4), (1..16).toList(), (1..4).toList(), (5..10).toList(),
            listOf(2, 3), listOf(1, 3, 5), listOf(2, 4, 6), listOf(1, 5, 9, 13),
            listOf(3, 8, 12, 16), listOf(1, 2, 3, 5))
        return SharedTimetable(start, (0 until 55).map { index ->
            val (name, teacher) = pairs[index * 7 % pairs.size]
            SharedTimetableCourse(names[name], teachers[teacher], rooms[(index * 3 + index / 4) % rooms.size],
                index % 7 + 1, index % 13, index % 13 + 1, weeks[(index + index / 11) % weeks.size])
        })
    }

    @Test fun selectedCourseCopiesCanonicalTextAndProducesAQRCode() {
        val prefs = AppPreferences(context)
        val language = prefs.languageCode
        prefs.languageCode = "en"
        ensurePrivacyConsentForUiTest()
        val today = requireNotNull(CampusPublicDay.calendar(CampusPublicDay.date()))
        val weekday = (today.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
        today.add(Calendar.DATE, 1 - weekday)
        val start = CampusPublicDay.date(today.timeInMillis)
        val logicTerm = SemesterLogic.suggestTermForDate(today).termId
        val course = Course("private-synthetic-id", "Alpha seminar", "Fixture teacher", "Test 201", "1",
            listOf(1), emptyList(), weekday, 0, 1, "1–2", "08:00–09:35")
        val scheduleStore = ScheduleStore(context)
        scheduleStore.save(ScheduleSnapshot(logicTerm, start, "fixture", listOf(course, course.copy(id = "second", name = "Beta seminar"))))
        try {
            val launch = Intent(context, MainActivity::class.java).putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true)
            ActivityScenario.launch<MainActivity>(launch).use { scenario ->
                val deadline = android.os.SystemClock.elapsedRealtime() + 5_000
                var ready = false
                while (!ready && android.os.SystemClock.elapsedRealtime() < deadline) {
                    scenario.onActivity { activity ->
                        val session = MainActivity::class.java.getDeclaredMethod("getActivitySession").apply { isAccessible = true }
                            .invoke(activity) as ActivitySessionState
                        ready = session.schedule.schedule?.courses?.size == 2
                    }
                    if (!ready) android.os.SystemClock.sleep(100)
                }
                assertTrue(ready)
                openCalendarSharing(scenario)
                visible("Full semester")
                assertTrue(device.findObject(selector("Share")).isSelected)
                screenshot("share")
                click("Import")
                visible("Paste from clipboard")
                screenshot("import")
                click("Share")
                click("Select courses")
                visible("0 of 2 selected")
                assertFalse(device.findObject(selector("Preview share")).isEnabled)
                click("Select all")
                visible("2 of 2 selected")
                click("Clear selection")
                visible("0 of 2 selected")
                val alpha = requireNotNull(device.wait(Until.findObject(By.textStartsWith("Alpha seminar")), 5_000))
                alpha.click()
                visible("1 of 2 selected")
                assertTrue(device.findObject(By.textStartsWith("Alpha seminar")).isChecked)
                screenshot("selected-courses")
                click("Preview share")
                visible("Review what you’re sharing")
                screenshot("share-preview")
                click("Copy text")
                val payload = awaitClipboard(scenario)
                val shared = SharedTimetableCodec.decode(payload)
                assertEquals(listOf("Alpha seminar"), shared.courses.map(SharedTimetableCourse::name))
                assertFalse(payload.contains("private-synthetic-id"))
                device.pressBack()
                visible("1 of 2 selected")
                click("Import")
                click("Paste from clipboard")
                click("Preview")
                visible("Preview shared timetable")
                assertTrue(device.wait(Until.hasObject(By.textContains("Alpha seminar")), 5_000))
                assertFalse(device.hasObject(By.textContains("Beta seminar")))
                device.pressBack()
                click("Preview")
                visible("Preview shared timetable")
                scenario.onActivity { it.getSystemService(ClipboardManager::class.java).clearPrimaryClip() }
                device.pressBack()
                click("Share")
                click("Full semester")
                visible("2 of 2 selected")
                click("Preview share")
                click("Show QR code")
                visible("Timetable QR code")
                screenshot("share-qr")
            }
        } finally {
            scheduleStore.clear()
            prefs.languageCode = language
        }
    }

    private fun openCalendarSharing(scenario: ActivityScenario<MainActivity>) {
        scenario.onActivity { activity ->
            activity.findViewById<View>(R.id.navigation_calendar).performClick()
            activity.findViewById<View>(R.id.calendar_overflow_button).performClick()
        }
        click("Schedule sharing")
    }

    private fun selector(text: String) = By.text(Pattern.compile(Pattern.quote(text), Pattern.CASE_INSENSITIVE))

    private fun allViews(view: View): List<View> = listOf(view) + if (view is ViewGroup)
        (0 until view.childCount).flatMap { allViews(view.getChildAt(it)) } else emptyList()

    private fun awaitClipboard(scenario: ActivityScenario<MainActivity>): String {
        val deadline = android.os.SystemClock.elapsedRealtime() + 5_000
        while (android.os.SystemClock.elapsedRealtime() < deadline) {
            var payload: String? = null
            scenario.onActivity { activity ->
                payload = activity.getSystemService(ClipboardManager::class.java)
                    ?.primaryClip?.getItemAt(0)?.text?.toString()
            }
            payload?.let { return it }
            android.os.SystemClock.sleep(100)
        }
        error("App clipboard never became readable from the share preview")
    }

    private fun keyboardIsShown() =
        "mInputShown=true" in device.executeShellCommand("dumpsys input_method")

    private fun click(text: String) { visible(text); device.findObject(selector(text)).click() }

    private fun visible(text: String) {
        assertTrue("Missing text: $text", device.wait(Until.hasObject(selector(text)), 8_000))
    }

    private fun screenshot(name: String) {
        val output = File(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES), "shared-timetable").apply { mkdirs() }
        assertTrue(device.takeScreenshot(File(output, "$name.png")))
    }
}
