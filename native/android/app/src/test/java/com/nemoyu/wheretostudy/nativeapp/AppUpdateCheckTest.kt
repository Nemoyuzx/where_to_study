package com.nemoyu.wheretostudy.nativeapp

import java.util.concurrent.Executor
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AppUpdateCheckTest {
    private val day = 86_400_000L
    private var now = 2 * day
    private var consent = true
    private var calls = 0
    private var next: UpdateRelease? = UpdateRelease("0.4.10", "New timeline")
    private val queue = ArrayDeque<Runnable>()
    private val history = object : UpdateHistory {
        override var automatic = true
        override var lastAttempt = 0L
        override var notifiedVersion: String? = null
        override var cached: UpdateRelease? = null
    }

    private fun session(installed: String = "0.4.4") = AppUpdateCheck(
        installed, history, { consent }, Executor { queue.addLast(it) }, Executor { it.run() },
        fetch = { calls++; next ?: error("offline") }, changed = {}, clock = { now },
    )

    private fun flush() { while (queue.isNotEmpty()) queue.removeFirst().run() }

    private fun payload(tag: String = "v0.4.10") = JSONObject()
        .put("repository", "Nemoyuzx/where_to_study").put("status", "healthy")
        .put("release", JSONObject().put("tag_name", tag)
            .put("html_url", "https://github.com/Nemoyuzx/where_to_study/releases/tag/$tag"))

    @Test fun requiresAnOfficialStableTagAndExactRepository() {
        assertEquals("0.4.10", UpdateRelease.parse(payload()).version)
        val invalid = listOf("0.4.5", "v0.5", "v0.4.4.1", "v00.4.4", "v0.4.5-beta", "v1.0.0\n", "v1.0000000000.0")
        invalid.forEach { tag -> assertThrows(IllegalArgumentException::class.java) { UpdateRelease.parse(payload(tag)) } }
        for (key in listOf("draft", "prerelease")) {
            for (value in listOf(true, "false", 0, JSONObject.NULL)) {
                val root = payload()
                root.getJSONObject("release").put(key, value)
                assertThrows(IllegalArgumentException::class.java) { UpdateRelease.parse(root) }
            }
        }
        val root = payload()
        root.getJSONObject("release").put("html_url", "https://github.com.example.org/where_to_study")
        for (item in listOf(root, payload().put("status","stale"), payload().put("repository","someone/where_to_study"))) {
            assertThrows(IllegalArgumentException::class.java) { UpdateRelease.parse(item) }
        }
    }

    @Test fun comparesAllComponentsNumericallyAndIgnoresOldReleases() {
        assertTrue(UpdateRelease.newer("1.0.0", "0.12.42"))
        assertTrue(UpdateRelease.newer("0.10.0", "0.9.8"))
        assertTrue(UpdateRelease.newer("0.4.10", "0.4.9"))
        assertFalse(UpdateRelease.newer("0.4.10", "0.4.10"))
        assertFalse(UpdateRelease.newer("0.4.3", "0.4.4"))
        val s = session("0.5.0")
        s.check(manual = true); flush()
        assertEquals(UpdateStatus.CURRENT, s.status)
        assertNull(s.release)
        assertNull(s.banner)
    }

    @Test fun rendersOnlyAndroidNotesAndBoundsPlainText() {
        val root = payload()
        val data = root.getJSONObject("release")
        data.put("body", "Intro\n\n## iOS\nOld\n## Android\n\n- [Read](https://example.org) **more**\n- New\n## Linux\nOther")
        assertEquals("Read more\nNew", UpdateRelease.parse(root).notes)
        data.put("body", "Intro\r\n\r\n## iOS\nOld")
        assertEquals("Intro", UpdateRelease.parse(root).notes)
        data.put("update_summary", "Test".repeat(900))
        assertEquals(500, UpdateRelease.parse(root).notes.length)
    }

    @Test fun consentAndReentryThrottleSurviveRestartAndClockRollback() {
        consent = false
        val s = session()
        s.check(); s.check(manual = true); flush()
        assertEquals(0, calls)
        consent = true
        s.check(); s.check(); s.check(manual = true); flush()
        assertEquals(1, calls)
        now += day - 1
        session().check(); flush()
        assertEquals(1, calls)
        now++
        session().check(); flush()
        assertEquals(2, calls)
        now -= day
        session().check(); flush()
        assertEquals(3, calls)
    }

    @Test fun cacheAndBannerHaveSeparateLifetimes() {
        val first = session()
        first.check(); flush()
        assertEquals(next, first.banner)
        first.close()
        val second = session()
        assertEquals(next, second.banner)
        second.markShown("0.4.10")
        val third = session()
        assertEquals(UpdateStatus.AVAILABLE, third.status)
        assertEquals(next, third.release)
        assertNull(third.banner)
        assertNull(session("0.4.10").release)
        now += day
        assertNull(session().release)
        third.check(); flush()
        assertEquals(next, third.release)
        assertNull(third.banner)
        next = UpdateRelease("0.4.11","next")
        now += day
        third.check(); flush()
        assertEquals(next, third.banner)
        third.dismiss()
        assertNull(third.banner)
        assertEquals("0.4.11",history.notifiedVersion)
    }

    @Test fun manualRetryReplacesBannerAndOldNotesEvenOnFailure() {
        val s = session()
        s.check(); flush()
        next = null
        s.check(manual = true)
        assertNull(s.release)
        assertNull(s.banner)
        flush()
        assertEquals(UpdateStatus.FAILED,s.status)
        assertNull(history.cached)
        now += day
        s.check(); flush()
        assertEquals(UpdateStatus.IDLE, s.status)
        s.check(); flush()
        assertEquals(3,calls)
    }

    @Test fun canceledOrClearedChecksCannotRequestOrPublish() {
        val s = session()
        s.check()
        s.setAutomatic(false)
        s.check(manual = true)
        history.lastAttempt = 0
        s.invalidate()
        flush()
        assertEquals(0, calls)
        assertNull(s.release)
        assertNull(history.cached)
        s.check(manual = true)
        consent = false
        flush()
        assertEquals(0, calls)
        consent = true
        s.check(manual = true)
        s.close()
        flush()
        assertEquals(0, calls)
    }

    @Test fun disabledAutomationDoesNotBlockOrCancelManualRequests() {
        val s = session()
        s.check(manual = true)
        s.setAutomatic(false)
        flush()
        assertEquals(next, s.release)
        assertNull(s.banner)
        now += day
        s.check(); flush()
        assertEquals(1, calls)
        s.check(manual = true); flush()
        assertEquals(2, calls)
        assertNull(s.banner)
    }
}
