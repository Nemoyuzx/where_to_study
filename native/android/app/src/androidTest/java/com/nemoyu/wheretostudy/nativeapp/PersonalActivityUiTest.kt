package com.nemoyu.wheretostudy.nativeapp

import android.content.ClipboardManager
import android.content.Intent
import android.os.Environment
import android.view.View
import android.widget.ScrollView
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import java.io.File
import java.util.regex.Pattern
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PersonalActivityUiTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private val device get() = UiDevice.getInstance(instrumentation)
    private val oldDate = "2026-12-31"
    private val nextDate = "2027-01-01"
    private val title = "Project rehearsal"
    private val changedTitle = "Rehearsal and review"
    private val location = "Practice room"
    private val notes = "Synthetic note for the rehearsal"

    @Test fun localActivitiesCreateMoveMixShareReopenAndDeleteWithoutAnAccount() {
        val profile = InstrumentationRegistry.getArguments().getString("personalActivityProfile")
        assumeTrue("Run only on a dedicated offline emulator", profile != null)
        requireNotNull(profile)
        assertTrue(profile.matches(Regex("[a-zA-Z0-9_-]+")))
        assertEquals("1", device.executeShellCommand("getprop ro.kernel.qemu").trim())
        assertEquals("1", device.executeShellCommand("settings get global airplane_mode_on").trim())
        assertEquals(null, SecureCredentialStore(context).load())
        val preferences = AppPreferences(context)
        preferences.languageCode = "en"
        preferences.weatherEnabled = false
        val activities = PersonalActivityStore(context)
        fun onDate(date: String) = activities.snapshot().filter { it.date == date }
        activities.clear()
        ensurePrivacyConsentForUiTest()
        val file = File(context.noBackupFilesDir, "personal-activities-v1.json")

        try {
            launch().use { scenario ->
                navigateTo(scenario, oldDate)
                openEditor()
                assertEquals(oldDate, control(R.id.personal_activity_date).text)
                objectFor(By.text("Save")).click()
                assertEquals("Enter an event name", control(R.id.personal_activity_error).text)
                control(R.id.personal_activity_title).text = title
                control(R.id.personal_activity_location).text = location
                control(R.id.personal_activity_notes).text = notes
                nodeWithoutKeyboard(control(R.id.personal_activity_all_day)).click()
                assertEquals("09:00", control(R.id.personal_activity_start).text)
                assertEquals("10:00", control(R.id.personal_activity_end).text)
                screenshot(profile, "activity-editor")
                objectFor(By.text("Save")).click()
                gone(By.text("Save"))
                val saved = PersonalActivityCodec.decode(file.readText()).single()
                assertEquals(oldDate, saved.date)
                assertEquals("09:00–10:00", saved.timeRange)
                assertEquals(location, saved.location)
                assertEquals(notes, saved.notes)

                objectFor(By.desc("View event")).click()
                objectFor(By.descStartsWith(title)).click()
                assertTrue(objectFor(By.text(notes)).visibleBounds.height() > 0)
                objectFor(By.text("Edit event")).click()
                control(R.id.personal_activity_title).text = changedTitle
                control(R.id.personal_activity_date).click()
                objectFor(By.res("android", "next")).click()
                objectFor(By.desc(Pattern.compile("0?1 January 2027"))).click()
                objectFor(By.res("android", "button1")).click()
                assertEquals(nextDate, control(R.id.personal_activity_date).text)
                objectFor(By.text("Save")).click()
                gone(By.text("Save"))
                assertEquals(saved.id, onDate(nextDate).single().id)
                assertTrue(onDate(oldDate).isEmpty())

                click(R.id.calendar_mode_week)
                objectFor(By.descContains(changedTitle))
                openEditor()
                assertEquals(nextDate, control(R.id.personal_activity_date).text)
                control(R.id.personal_activity_title).text = "Open studio"
                objectFor(By.text("Save")).click()
                gone(By.text("Save"))
                assertEquals(2, onDate(nextDate).size)
                assertTrue(objectFor(By.descContains("Open studio")).visibleBounds.height() > 0)
                screenshot(profile, "activity-week")

                click(R.id.calendar_mode_month)
                scenario.onActivity { activity ->
                    val page = activity.findViewById<View>(R.id.calendar_month_grid)
                    val cell = uiDescendants(page).first {
                        it.isClickable && it.contentDescription?.contains(changedTitle) == true
                    }
                    assertTrue(cell.performClick())
                }
                scenario.onActivity { activity ->
                    val session = activitySession(activity)
                    val daily = session.dailyInfo
                    @Suppress("UNCHECKED_CAST")
                    val assignments = daily.javaClass.getDeclaredField("assignmentsByDate").apply { isAccessible = true }
                        .get(daily) as MutableMap<String, List<AssignmentDeadlineItem>>
                    assignments[nextDate] = listOf(AssignmentDeadlineItem(
                        "fixture-assignment", "Synthetic coursework", "Example subject", "$nextDate 14:30", "Example status", null,
                    ))
                    activity.refreshCalendarIfVisible()
                }
                screenshot(profile, "activity-month")
                scenario.onActivity { activity ->
                    assertTrue(eventRow(activity, changedTitle).performLongClick())
                    assertTrue(eventRow(activity, "Open studio").performClick())
                    assertTrue(eventRow(activity, "Synthetic coursework").performClick())
                }
                objectFor(By.text("3 selected"))
                objectFor(By.text("Share selected")).click()
                objectFor(By.text("Review what you’re sharing"))
                objectFor(By.text("Copy text")).click()
                var copied = ""
                scenario.onActivity { activity ->
                    copied = activity.getSystemService(ClipboardManager::class.java).primaryClip?.getItemAt(0)?.text.toString()
                }
                listOf(changedTitle, "09:00–10:00", "Open studio", "All day", "Synthetic coursework", nextDate).forEach {
                    assertTrue("Expected shared field $it", copied.contains(it))
                }
                listOf(location, notes, saved.id, "Example subject", "Example status").forEach {
                    assertFalse("Unexpected shared field $it", copied.contains(it))
                }
                screenshot(profile, "activity-mixed-share")
            }
            launch().use { scenario ->
                navigateTo(scenario, nextDate)
                objectFor(By.desc("View event")).click()
                objectFor(By.descStartsWith(changedTitle)).click()
                objectFor(By.text(notes))
                screenshot(profile, "activity-details")
                objectFor(By.text("Delete event")).click()
                objectFor(By.text("Cancel")).click()
                gone(By.text("Confirm deletion"))
                assertEquals(2, onDate(nextDate).size)
                objectFor(By.text("Delete event")).click()
                objectFor(By.text("Confirm deletion")).click()
                gone(By.text("Delete event"))
                assertEquals(listOf("Open studio"), onDate(nextDate).map(PersonalActivity::title))

                verifyAdjacentTimedBlocks(scenario, activities)
                scenario.onActivity { activity -> activity.clearAllLocalData() }
                assertTrue(activities.snapshot().isEmpty())
                assertFalse(file.exists())
            }
        } finally {
            activities.clear()
        }
    }

    private fun launch(): ActivityScenario<MainActivity> =
        ActivityScenario.launch(Intent(context, MainActivity::class.java)
            .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true))

    private fun navigateTo(scenario: ActivityScenario<MainActivity>, date: String) {
        scenario.onActivity { activity ->
            activity.findViewById<View>(R.id.navigation_calendar).performClick()
            val calendar = requireNotNull(activitySession(activity).calendar)
            calendar.selectedDate.timeInMillis = requireNotNull(CampusPublicDay.calendar(date)).timeInMillis
            activity.refreshCalendarIfVisible()
            activity.findViewById<View>(R.id.calendar_mode_day).performClick()
        }
        control(R.id.calendar_add_personal_activity)
    }

    private fun activitySession(activity: MainActivity): ActivitySessionState =
        MainActivity::class.java.getDeclaredMethod("getActivitySession").apply { isAccessible = true }
            .invoke(activity) as ActivitySessionState

    private fun verifyAdjacentTimedBlocks(scenario: ActivityScenario<MainActivity>, store: PersonalActivityStore) {
        listOf(
            "Morning first" to 9 * 60,
            "Morning second" to 9 * 60 + 1,
            "Evening first" to 23 * 60 + 38,
            "Evening second" to 23 * 60 + 58,
        ).forEach { (name, start) ->
            store.save(PersonalActivityLogic.make(name, nextDate, false, start, start + 1, "", ""), editing = false)
        }
        scenario.onActivity(MainActivity::refreshCalendarIfVisible)
        val pairClicks = listOf(
            Triple("Morning first", 9 * 60 + 1, 0.25f),
            Triple("Morning second", 9 * 60 + 1, 0.75f),
            Triple("Evening first", 23 * 60 + 58, 0.25f),
            Triple("Evening second", 23 * 60 + 58, 0.75f),
        )
        pairClicks.forEach { (name, minute, across) ->
            var clickX = 0
            var clickY = 0
            scenario.onActivity { activity ->
                val scroll = activity.findViewById<ScrollView>(R.id.calendar_timeline_scroll)
                val canvas = uiDescendants(activity.findViewById(R.id.calendar_timeline)).first {
                    it.javaClass.simpleName == "CalendarTimelineCanvas" && it.isClickable
                }
                val relativeY = (minute - 8 * 60) * activity.dp(72) / 60 + activity.dp(4)
                scroll.scrollTo(0, (relativeY - scroll.height / 2).coerceAtLeast(0))
                val origin = IntArray(2).also(canvas::getLocationOnScreen)
                clickX = origin[0] + (canvas.width * across).toInt()
                clickY = origin[1] + relativeY
            }
            assertTrue("Timeline space for $name", device.click(clickX, clickY))
            objectFor(By.text(name))
            device.pressBack()
        }
    }

    private fun eventRow(activity: MainActivity, title: String): View =
        uiDescendants(activity.findViewById(R.id.page_calendar)).filterIsInstance<TextView>()
            .filter { it.text.toString() == title }.mapNotNull { label ->
                generateSequence(label as View) { it.parent as? View }.firstOrNull { it.isLongClickable }
            }.first()

    private fun openEditor() = click(R.id.calendar_add_personal_activity)

    private fun control(id: Int): UiObject2 = objectFor(By.res(context.resources.getResourceName(id)))

    private fun click(id: Int) = control(id).click()

    private fun objectFor(selector: BySelector): UiObject2 =
        requireNotNull(device.wait(Until.findObject(selector), 5_000)) { "No visible node for $selector" }

    private fun gone(selector: BySelector) {
        assertTrue("Node still visible for $selector", device.wait(Until.gone(selector), 5_000))
    }

    private fun nodeWithoutKeyboard(view: UiObject2): UiObject2 {
        if (device.hasObject(By.pkg("com.google.android.inputmethod.latin"))) device.pressBack()
        return view
    }

    private fun screenshot(profile: String, name: String) {
        val directory = File(requireNotNull(context.getExternalFilesDir(Environment.DIRECTORY_PICTURES)),
            "personal-activity/$profile").apply { mkdirs() }
        device.waitForIdle()
        assertTrue(device.takeScreenshot(File(directory, "$name.png")))
    }
}
