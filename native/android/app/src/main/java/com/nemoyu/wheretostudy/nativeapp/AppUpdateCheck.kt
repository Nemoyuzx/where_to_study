package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.util.concurrent.Executor
import java.util.concurrent.Executors

internal data class UpdateRelease(val version: String, val notes: String) {
    val url: String get() = "https://github.com/Nemoyuzx/where_to_study/releases/tag/v$version"

    companion object {
        const val ENDPOINT = "https://where-to-study.cn/api/releases/latest"
        private val versionPattern = Regex("""(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}""")
        private val heading = Regex("""^#{1,6}\s+(.+)""")
        private val android = Regex("""\bAndroid\b""", RegexOption.IGNORE_CASE)
        private val markdownLink = Regex("""!?\[([^\]\n]{0,256})\]\([^()\n]{0,1024}\)""")

        private fun numbers(value: String) = value.takeIf(versionPattern::matches)?.split('.')?.map(String::toInt)

        fun newer(version: String, current: String): Boolean {
            val a = numbers(version) ?: return false
            val b = numbers(current) ?: return false
            val index = a.indices.firstOrNull { a[it] != b[it] } ?: return false
            return a[index] > b[index]
        }

        fun parse(payload: JSONObject): UpdateRelease {
            require(payload.opt("status") == "healthy" && payload.opt("repository") == "Nemoyuzx/where_to_study")
            val release = payload.getJSONObject("release")
            for (key in listOf("draft", "prerelease")) {
                require(!release.has(key) || release.opt(key) == false)
            }
            val tag = release.opt("tag_name") as? String ?: error("Missing release tag")
            require(tag.startsWith("v") && versionPattern.matches(tag.drop(1)))
            val version = tag.drop(1)
            val result = UpdateRelease(version, notes(release))
            require(release.opt("html_url") == result.url)
            return result
        }

        private fun notes(release: JSONObject): String {
            val body = (release.opt("body") as? String).orEmpty().take(32768).trim()
            val section = body.lineSequence().map(String::trim)
                .dropWhile { line -> !android.containsMatchIn(heading.matchEntire(line)?.groupValues?.get(1).orEmpty()) }
                .drop(1).takeWhile { !heading.matches(it) }.filter(String::isNotEmpty)
                .take(4).joinToString("\n") { it.removePrefix("- ").removePrefix("* ") }
            val summary = (release.opt("update_summary") as? String).orEmpty().trim().take(1024)
            val raw = section.ifBlank { summary }.ifBlank { body.replace("\r\n", "\n").substringBefore("\n\n") }
            return raw.take(4096).replace(markdownLink, "$1").replace("**", "").replace("`", "")
                .filterNot { (it.isISOControl() && it != '\n') || it in '\u202a'..'\u202e' || it in '\u2066'..'\u2069' }
                .trim().take(500)
        }
    }
}

internal interface UpdateHistory {
    var automatic: Boolean
    var lastAttempt: Long
    var notifiedVersion: String?
    var cached: UpdateRelease?
}

private class DeviceUpdateHistory(context: Context) : UpdateHistory {
    // Cleared together with the other preferences in AppPreferences.clear().
    private val prefs = context.getSharedPreferences(AppPreferences.PREFERENCES_NAME, Context.MODE_PRIVATE)
    override var automatic: Boolean
        get() = prefs.getBoolean("check_updates", true)
        set(value) { prefs.edit().putBoolean("check_updates", value).apply() }
    override var lastAttempt: Long
        get() = prefs.getLong("update_checked_at", 0)
        set(value) { prefs.edit().putLong("update_checked_at", value).apply() }
    override var cached: UpdateRelease?
        get() = prefs.getString("update_version", null)?.let { version ->
            UpdateRelease(version, prefs.getString("update_notes", null).orEmpty().take(500))
        }
        set(value) {
            prefs.edit().putString("update_version", value?.version).putString("update_notes", value?.notes).apply()
        }
    override var notifiedVersion: String?
        get() = prefs.getString("update_notified", null)
        set(value) { prefs.edit().putString("update_notified", value).apply() }
}

internal enum class UpdateStatus { IDLE, CHECKING, CURRENT, AVAILABLE, FAILED }

/** Main-thread state retained across rotations. The worker only fetches public metadata. */
internal class AppUpdateCheck(
    private val installed: String,
    private val history: UpdateHistory,
    private val canRequest: () -> Boolean,
    private val worker: Executor,
    private val main: Executor,
    private val fetch: () -> UpdateRelease,
    private val changed: () -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
    private val shutdown: () -> Unit = {},
) {
    var status = UpdateStatus.IDLE
        private set
    var release: UpdateRelease? = null
        private set
    var banner: UpdateRelease? = null
        private set
    val automatic get() = history.automatic
    @Volatile private var generation = 0L
    private var manualInFlight = false
    private var closed = false

    init {
        if (canRequest() && recent(clock())) {
            release = history.cached?.takeIf { UpdateRelease.newer(it.version, installed) }
            if (release != null) {
                status = UpdateStatus.AVAILABLE
                if (automatic) banner = release?.takeIf(::unseen)
            }
        }
    }

    private fun recent(now: Long): Boolean {
        val previous = history.lastAttempt
        return previous > 0 && now >= previous && now - previous < DAY
    }

    private fun unseen(info: UpdateRelease): Boolean =
        UpdateRelease.newer(info.version, history.notifiedVersion ?: "0.0.0")

    fun check(manual: Boolean = false) {
        if (closed || status == UpdateStatus.CHECKING || !canRequest()) return
        val now = clock()
        if (!manual && (!automatic || recent(now))) return
        manualInFlight = manual
        banner = null
        release = null
        history.cached = null
        history.lastAttempt = now
        val ticket = ++generation
        status = UpdateStatus.CHECKING
        changed()
        worker.execute {
            if (ticket != generation) return@execute
            val info = if (canRequest() && (manual || automatic)) runCatching(fetch).getOrNull() else null
            main.execute deliver@{
                if (closed || ticket != generation) return@deliver
                if (!canRequest() || (!manual && !automatic)) {
                    invalidate()
                    return@deliver
                }
                val available = info?.takeIf { UpdateRelease.newer(it.version, installed) }
                release = available
                history.cached = available
                status = when {
                    available != null -> UpdateStatus.AVAILABLE
                    info != null -> UpdateStatus.CURRENT
                    manual -> UpdateStatus.FAILED
                    else -> UpdateStatus.IDLE
                }
                banner = if (manual) null else available?.takeIf(::unseen)
                changed()
            }
        }
    }

    fun markShown(version: String) {
        if (release?.version == version && history.notifiedVersion != version &&
            UpdateRelease.newer(version, history.notifiedVersion ?: "0.0.0")) {
            history.notifiedVersion = version
        }
    }

    fun dismiss() {
        banner?.let { markShown(it.version) }
        banner = null
        changed()
    }

    fun setAutomatic(enabled: Boolean) {
        if (enabled == automatic) return
        history.automatic = enabled
        if (!enabled) {
            if (status == UpdateStatus.CHECKING && !manualInFlight) invalidate() else dismiss()
        } else {
            changed()
            check()
        }
    }

    fun invalidate() {
        generation++
        status = UpdateStatus.IDLE
        release = null
        banner = null
        changed()
    }

    fun close() {
        closed = true
        generation++
        shutdown()
    }

    companion object {
        private const val DAY = 24L * 60 * 60 * 1000

        // The instrumentation process can supply a release without making a network request.
        internal var testRelease: (() -> UpdateRelease)? = null

        fun create(context: Context, changed: () -> Unit): AppUpdateCheck {
            val fixture = if (BuildConfig.DEBUG && DailyCourseNotificationRuntimeMode.isUiTesting) testRelease else null
            val consent = PrivacyConsentStore(context)
            val queue = Executors.newSingleThreadExecutor()
            val handler = Handler(Looper.getMainLooper())
            return AppUpdateCheck(
                BuildConfig.VERSION_NAME, DeviceUpdateHistory(context),
                canRequest = { consent.hasAcceptedCurrentPolicy && (!DailyCourseNotificationRuntimeMode.isUiTesting || fixture != null) },
                worker = queue, main = Executor { handler.post(it) },
                fetch = fixture ?: { UpdateRelease.parse(getCampusPublicJson(UpdateRelease.ENDPOINT)) },
                changed = changed, shutdown = { queue.shutdownNow() },
            )
        }
    }
}
