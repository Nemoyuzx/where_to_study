package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.content.Intent
import android.graphics.Rect
import android.os.SystemClock
import android.view.View
import android.view.WindowManager
import android.widget.Switch
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppUpdateUiTest {
    @Test fun consentNoticeSettingsAndRestart() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val app = inst.targetContext
        val device = UiDevice.getInstance(inst)
        assumeTrue(InstrumentationRegistry.getArguments().getString("isolatedUpdates") == "true")
        assertEquals("1", device.executeShellCommand("getprop ro.kernel.qemu").trim())
        assertEquals("1", device.executeShellCommand("settings get global airplane_mode_on").trim())
        val prefs = app.getSharedPreferences(AppPreferences.PREFERENCES_NAME, Context.MODE_PRIVATE)
        val consent = PrivacyConsentStore(app)
        val previouslyAccepted = consent.hasAcceptedCurrentPolicy
        val oldLanguage = AppPreferences(app).languageCode
        val calls = AtomicInteger()
        val dir = File(app.getExternalFilesDir(null), "update-qa").apply { mkdirs() }
        fun resetUpdateHistory() {
            val editor = prefs.edit()
            for (key in listOf("check_updates", "update_checked_at", "update_notified", "update_version", "update_notes")) {
                editor.remove(key)
            }
            assertTrue(editor.commit())
        }
        fun launch() = ActivityScenario.launch<MainActivity>(Intent(app, MainActivity::class.java)
            .putExtra(DailyCourseNotificationRuntimeMode.UI_TEST_INTENT_EXTRA, true))
        fun capture(name: String) {
            device.waitForIdle()
            SystemClock.sleep(300)
            assertTrue(device.takeScreenshot(File(dir, "$name.png")))
        }
        fun awaitText(value: String) = requireNotNull(device.wait(Until.findObject(By.textContains(value)), 8000))
        try {
            resetUpdateHistory()
            consent.clear()
            AppPreferences(app).languageCode = "zh-Hans"
            AppUpdateCheck.testRelease = {
                calls.incrementAndGet()
                UpdateRelease("99.0.0", "测试用更新说明 · 仅本地演示")
            }
            launch().use { scene ->
                val accept = requireNotNull(device.wait(Until.findObject(By.text("同意并继续").clickable(true)), 8000))
                assertEquals(0, calls.get())
                accept.click()
                assertTrue("App not ready after consent", device.wait(Until.hasObject(By.res(app.packageName, "navigation_planner")), 10000))
                capture("first-layout")
                scene.onActivity { activity ->
                    val bar = activity.findViewById<View>(R.id.update_banner)
                    val state = activity.updates
                    println("Update state after consent: ${state.status}, calls=${calls.get()}, auto=${state.automatic}, " +
                        "banner=${state.banner?.version}, shown=${bar?.isShown}, bounds=${bar?.width}x${bar?.height}")
                }
                awaitText("发现新版本")
                capture("banner")
                scene.onActivity { owner ->
                    val banner = owner.findViewById<View>(R.id.update_banner)
                    val page = owner.findViewById<View>(R.id.page_planner)
                    val rect = Rect()
                    val content = Rect()
                    assertTrue(banner.getGlobalVisibleRect(rect))
                    assertTrue(page.getGlobalVisibleRect(content))
                    assertFalse(Rect.intersects(rect, content))
                    assertEquals(1, calls.get())
                    owner.findViewById<View>(R.id.update_view_notes).performClick()
                }
                awaitText("测试用更新说明")
                scene.onActivity { owner ->
                    // Only this opt-in emulator, displaying synthetic data, may take Settings screenshots.
                    owner.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    assertFalse(owner.findViewById<View>(R.id.update_banner).isShown)
                }
                capture("about")
                scene.onActivity { owner ->
                    owner.findViewById<Switch>(R.id.settings_update_auto).performClick()
                    assertFalse(owner.updates.automatic)
                    owner.findViewById<TextView>(R.id.settings_update_check).performClick()
                }
                awaitText("测试用更新说明")
                assertEquals(2, calls.get())
                scene.recreate()
                scene.onActivity { owner ->
                    assertFalse(owner.updates.automatic)
                    assertFalse(owner.findViewById<View>(R.id.update_banner).isShown)
                    assertEquals("99.0.0", owner.updates.release?.version)
                }
            }
            launch().use { scene ->
                scene.onActivity { owner ->
                    assertFalse(owner.updates.automatic)
                    assertEquals("99.0.0", owner.updates.release?.version)
                    owner.updates.setAutomatic(true)
                    assertFalse(owner.findViewById<View>(R.id.update_banner).isShown)
                }
                assertEquals(2, calls.get())
            }
        } finally {
            AppUpdateCheck.testRelease = null
            resetUpdateHistory()
            AppPreferences(app).languageCode = oldLanguage
            if (previouslyAccepted) consent.acceptCurrentPolicy() else consent.clear()
        }
    }
}
