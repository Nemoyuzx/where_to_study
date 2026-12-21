package com.nemoyu.wheretostudy.nativeapp

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Environment
import android.provider.MediaStore
import android.view.View
import android.view.ViewGroup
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
                    }
                }
                screenshot("shared-week-overlay")
                scenario.onActivity { it.findViewById<View>(R.id.calendar_mode_month).performClick() }
                assertTrue(device.wait(Until.hasObject(By.descContains("[Study partner] Synthetic seminar")), 5_000))
                screenshot("shared-month-overlay")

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
