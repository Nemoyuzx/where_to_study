package com.nemoyu.wheretostudy.nativeapp

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.io.ByteArrayOutputStream
import java.io.InterruptedIOException
import java.net.CookieHandler
import java.net.URLEncoder
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.FutureTask
import javax.net.ssl.HttpsURLConnection
import org.json.JSONArray
import org.json.JSONObject

internal object CampusPublicDay {
    private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")
    private val datePattern = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}")

    private fun format() = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
        timeZone = shanghai
        isLenient = false
    }

    fun date(now: Long = System.currentTimeMillis()): String = format().format(Date(now))
    fun calendar(date: String): Calendar? {
        if (!datePattern.matches(date)) return null
        return runCatching {
            val value = requireNotNull(format().parse(date))
            Calendar.getInstance(shanghai, Locale.ROOT).apply { time = value }
        }.getOrNull()
    }

    fun nextDays(today: String, days: Int): List<String> {
        val start = calendar(today) ?: return emptyList()
        val format = format()
        return List(days) {
            start.add(Calendar.DATE, 1)
            format.format(start.time)
        }
    }

    fun untilNextDay(now: Long): Long {
        val tomorrow = requireNotNull(calendar(date(now))).apply { add(Calendar.DATE, 1) }
        return (tomorrow.timeInMillis - now).coerceAtLeast(1L)
    }

    fun weekdayLabel(day: String): String {
        val weekday = requireNotNull(calendar(day)).get(Calendar.DAY_OF_WEEK)
        return weekdayLabels[weekday - Calendar.SUNDAY]
    }

    private val weekdayLabels = listOf("周日", "周一", "周二", "周三", "周四", "周五", "周六")

    fun clockMinutes(now: Long): Int = Calendar.getInstance(shanghai, Locale.ROOT).run {
        timeInMillis = now
        get(Calendar.HOUR_OF_DAY) * 60 + get(Calendar.MINUTE)
    }

    fun clock(minute: Int): String = String.format(Locale.ROOT, "%02d:%02d", minute / 60, minute % 60)
}

internal object ClassroomForecastCalendar {
    // BUPT's 2026–2027 academic calendar. These shared classroom windows
    // exclude the cohort-specific start, examination weeks and practical weeks.
    private val teachingWindows = listOf("2026-09-21".."2027-01-03", "2027-03-01".."2027-06-20")
    private val publishedHolidays = listOf(
        "2026-09-25".."2026-09-27",
        "2026-10-01".."2026-10-07",
        "2027-01-01".."2027-01-03",
        "2027-04-03".."2027-04-05",
        "2027-05-01".."2027-05-05",
        "2027-06-09".."2027-06-09",
    )

    fun isTeachingDate(day: String): Boolean = teachingWindows.any { day in it }

    fun forecastDays(today: String, isAdditionalHoliday: (String) -> Boolean = { false }): List<String> {
        val window = teachingWindows.firstOrNull { today in it } ?: return emptyList()
        fun holiday(day: String) = publishedHolidays.any { day in it } || isAdditionalHoliday(day)
        if (holiday(today)) return emptyList()
        return CampusPublicDay.nextDays(today, 7).filter { it in window && !holiday(it) }
    }
}

internal data class ClassroomForecastRequest private constructor(val campus: CampusMetadata, val date: String, val today: String) {
    val url: String get() = "https://where-to-study.cn/api/classrooms/forecast?campus=" +
        URLEncoder.encode(campus.name, "UTF-8") + "&date=" + URLEncoder.encode(date, "UTF-8")

    companion object {
        fun create(campusID: String, date: String, today: String, isHoliday: (String) -> Boolean = { false }): ClassroomForecastRequest? {
            val campus = AppMetadata.campuses.firstOrNull { it.id == campusID } ?: return null
            return if (date in ClassroomForecastCalendar.forecastDays(today, isHoliday)) ClassroomForecastRequest(campus, date, today) else null
        }
    }
}

internal data class ClassroomForecast(
    val holiday: Boolean,
    val hasData: Boolean,
    val rooms: List<Classroom>,
) {
    companion object {
        fun parse(root: JSONObject, request: ClassroomForecastRequest): ClassroomForecast {
            require(root.getString("today") == request.today && root.getString("date") == request.date &&
                root.getString("campus_name") == request.campus.name)
            if (root.getBoolean("is_holiday")) return ClassroomForecast(holiday = true, hasData = false, rooms = emptyList())
            require(root.isNull("observed_at") && root.getJSONArray("observed_slots").length() == 0)
            val sampleCount = root.getJSONArray("sample_dates").mapEntries { rows, index ->
                rows.getString(index).also { require(CampusPublicDay.calendar(it) != null && it <= request.today) }
            }.toSet().size
            var hasData = false
            val rooms = root.getJSONArray("rooms").mapEntries { rows, index ->
                val room = rows.getJSONObject(index)
                val building = room.getString("building").trim().also { require(it.isNotEmpty() && it.length <= 128) }
                val name = room.getString("room").trim().also { require(it.isNotEmpty() && it.length <= 128) }
                val size = room.optInt("size", -1).takeIf { it >= 0 }
                val samples = room.getJSONArray("sample_count_by_slot").slotCounts(sampleCount)
                val free = room.getJSONArray("free_count_by_slot").slotCounts(sampleCount)
                require(free.indices.all { free[it] <= samples[it] })
                val predicted = room.getJSONArray("predicted_slots").slots()
                hasData = hasData || predicted.any { samples[it] > 0 }
                val available = room.getJSONArray("available_slots").slots().filter {
                    it in predicted && free[it] > samples[it] - free[it]
                }
                val title = if (name.startsWith(building)) name else "$building $name"
                Classroom("$building/$name", building, name, title, size, "", available, "forecast")
            }.distinctBy(Classroom::id)
            return ClassroomForecast(holiday = false, hasData, rooms)
        }

        private fun JSONArray.slots(): Set<Int> = mapEntries { rows, index ->
            rows.getInt(index).also { require(it in AppMetadata.slots.indices) }
        }.toSet()

        private fun JSONArray.slotCounts(maximum: Int): List<Int> {
            require(length() == AppMetadata.slots.size)
            return mapEntries { rows, index -> rows.getInt(index).also { require(it in 0..maximum) } }
        }
    }
}

internal fun <T> JSONArray.mapEntries(transform: (JSONArray, Int) -> T): List<T> =
    List(length()) { index -> transform(this, index) }

internal fun JSONObject.publicText(key: String): String? =
    (opt(key) as? String)?.trim()?.takeIf(String::isNotEmpty)

internal class CampusPublicQueries(
    private val get: (String) -> JSONObject = ::getCampusPublicJson,
) {
    fun services(): CampusServiceSnapshot = CampusServiceSnapshot.parse(get(SERVICES_URL))

    fun currentClassrooms(day: String, now: () -> Date = ::Date): ClassroomsCache {
        return try {
            PublicClassrooms.parse(get(PublicClassrooms.URL), day, now())
        } catch (error: Exception) {
            if (Thread.currentThread().isInterrupted) throw error
            throw ClassroomClientException("当天空教室获取失败", retryable = true)
        }
    }

    fun forecast(request: ClassroomForecastRequest): ClassroomForecast = ClassroomForecast.parse(get(request.url), request)

    companion object {
        const val SERVICES_URL = "https://where-to-study.cn/api/dining-hours"
        const val SERVICES_PAGE = "https://where-to-study.cn/dining"
    }
}

internal fun getCampusPublicJson(url: String): JSONObject {
    // These public requests must never inherit an application-wide cookie jar.
    check(CookieHandler.getDefault() == null)
    val started = System.nanoTime()
    val connection = URL(url).openConnection() as HttpsURLConnection
    connection.requestMethod = "GET"
    connection.connectTimeout = 8_000
    connection.readTimeout = 8_000
    connection.instanceFollowRedirects = false
    connection.useCaches = false
    connection.setRequestProperty("Accept", "application/json")
    try {
        check(connection.responseCode == HttpsURLConnection.HTTP_OK)
        val json = connection.inputStream.use { input ->
            val bytes = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                if (Thread.currentThread().isInterrupted || System.nanoTime() - started >= 16_000_000_000L) {
                    throw InterruptedIOException()
                }
                val count = input.read(buffer)
                if (count < 0) break
                check(bytes.size() + count <= 2 * 1024 * 1024)
                bytes.write(buffer, 0, count)
            }
            bytes.toString("UTF-8")
        }
        return JSONObject(json)
    } finally {
        connection.disconnect()
    }
}

internal data class CampusQueryResult<T>(val data: T? = null, val loading: Boolean = false, val failed: Boolean = false,
    val receivedAtElapsed: Long = 0L) {
    fun canLoad(force: Boolean, elapsed: Long): Boolean =
        !loading && (force || data == null || failed || elapsed - receivedAtElapsed >= 5 * 60_000L)

    fun complete(result: Result<T>, elapsed: Long): CampusQueryResult<T> =
        result.fold({ CampusQueryResult(data = it, receivedAtElapsed = elapsed) }, { copy(loading = false, failed = true) })
}

internal data class CampusServiceClock(val serverTime: Long, val receivedAtElapsed: Long) {
    fun time(elapsed: Long): Long = serverTime + (elapsed - receivedAtElapsed).coerceAtLeast(0L)

    fun update(serverTime: Long, elapsed: Long): CampusServiceClock =
        CampusServiceClock(maxOf(serverTime, time(elapsed)), elapsed)
}

private fun campusMainDispatcher(): (() -> Unit) -> Unit {
    val main = Handler(Looper.getMainLooper())
    return { publish -> main.post { publish() } }
}

/** Public query state belongs to the retained UI session and has no on-disk data. */
internal class CampusPublicQueryRepository(
    private val client: CampusPublicQueries = CampusPublicQueries(),
    private val elapsedRealtime: () -> Long = SystemClock::elapsedRealtime,
    private val date: () -> String = { CampusPublicDay.date() },
    private val dispatch: (() -> Unit) -> Unit = campusMainDispatcher(),
    private val serviceWorker: ExecutorService = Executors.newSingleThreadExecutor(),
    private val forecastWorker: ExecutorService = Executors.newFixedThreadPool(2),
) {
    private data class ForecastFlight(val revision: Long, val task: FutureTask<Unit>)
    private var closed = false
    private val observers = mutableMapOf<Any, () -> Unit>()
    private val forecasts = mutableMapOf<ClassroomForecastRequest, CampusQueryResult<ClassroomForecast>>()
    // A teaching day permits at most seven dates per campus. Keep matching requests and their
    // successful results for that day, independent of the currently displayed date.
    private val forecastFlights = mutableMapOf<ClassroomForecastRequest, ForecastFlight>()
    private var forecastRevision = 0L
    private var serviceClock: CampusServiceClock? = null

    var services = CampusQueryResult<CampusServiceSnapshot>()
        private set

    fun forecast(request: ClassroomForecastRequest): CampusQueryResult<ClassroomForecast> =
        forecasts[request]?.takeIf { request.today == date() } ?: CampusQueryResult()

    fun forecastReportedHoliday(today: String, target: String): Boolean =
        forecasts.any { (request, result) -> request.today == today && request.date == target && result.data?.holiday == true }

    fun serviceTime(): Long = serviceClock?.time(elapsedRealtime()) ?: System.currentTimeMillis()

    fun serviceSnapshotForEstimation(): CampusServiceSnapshot? = services.data?.let {
        if (services.failed && it.healthy) it.copy(healthy = false) else it
    }

    fun addObserver(owner: Any, observer: () -> Unit) { observers[owner] = observer }
    fun removeObserver(owner: Any) { observers.remove(owner) }

    fun loadServices(force: Boolean = false) {
        val previous = services
        if (closed || !previous.canLoad(force, elapsedRealtime())) return
        services = previous.copy(loading = true)
        serviceWorker.execute {
            val result = runCatching(client::services)
            dispatch {
                if (!closed) {
                    val elapsed = elapsedRealtime()
                    result.getOrNull()?.let {
                        serviceClock = serviceClock?.update(it.serverTime, elapsed) ?: CampusServiceClock(it.serverTime, elapsed)
                    }
                    services = previous.complete(result, elapsed)
                    notifyObservers()
                }
            }
        }
    }

    fun loadForecast(request: ClassroomForecastRequest?, force: Boolean = false) {
        if (closed) return
        val today = date()
        forecastFlights.keys.filter { it.today != today }.forEach(::discardForecast)
        forecasts.keys.removeAll { it.today != today }
        if (request != null && request.today != today) return
        if (request == null || forecastReportedHoliday(today, request.date)) return
        val previous = forecast(request)
        if (!previous.canLoad(force, elapsedRealtime())) return
        val revision = ++forecastRevision
        val task = FutureTask<Unit> {
            val result = runCatching { client.forecast(request) }
            dispatch {
                if (!closed && forecastFlights[request]?.revision == revision) {
                    forecastFlights.remove(request)
                    if (request.today == date()) {
                        forecasts[request] = previous.complete(result, elapsedRealtime())
                        if (result.getOrNull()?.holiday == true) {
                            (forecasts.keys + forecastFlights.keys).filter {
                                it != request && it.today == request.today && it.date == request.date
                            }.distinct().forEach(::discardForecast)
                        }
                    } else forecasts.remove(request)
                    notifyObservers()
                }
            }
        }
        forecasts[request] = previous.copy(loading = true, failed = false)
        forecastFlights[request] = ForecastFlight(revision, task)
        forecastWorker.execute(task)
    }

    private fun discardForecast(request: ClassroomForecastRequest) {
        forecastFlights.remove(request)?.task?.cancel(true)
        forecasts.remove(request)
    }

    private fun notifyObservers() {
        observers.values.toList().forEach { it() }
    }

    fun close() {
        closed = true
        observers.clear()
        forecastFlights.values.forEach { it.task.cancel(true) }
        forecastFlights.clear()
        forecasts.clear()
        serviceWorker.shutdownNow()
        forecastWorker.shutdownNow()
    }
}
