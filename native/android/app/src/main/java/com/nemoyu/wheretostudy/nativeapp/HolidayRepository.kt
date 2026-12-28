package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

internal class HolidayFailureCooldown(
    private val cooldownMillis: Long = DEFAULT_COOLDOWN_MILLIS,
    private val store: SharedPreferences? = null,
    private val nowMillis: () -> Long = System::currentTimeMillis,
) {
    private data class Failure(val time: Long, val unpublished: Boolean)
    private val failures = mutableMapOf<Int, Failure>()

    init {
        require(cooldownMillis >= 0) { "cooldownMillis must not be negative" }
    }

    @Synchronized
    fun shouldAttempt(year: Int, force: Boolean): Boolean {
        val failure = failures[year] ?: read(year) ?: return true
        if (force && !failure.unpublished) return true
        val elapsed = nowMillis() - failure.time
        val delay = if (failure.unpublished) UNPUBLISHED_COOLDOWN_MILLIS else cooldownMillis
        if (elapsed in 0 until delay) return false
        recordSuccess(year)
        return true
    }

    @Synchronized
    fun recordFailure(year: Int, unpublished: Boolean = false) {
        val time = nowMillis()
        failures[year] = Failure(time, unpublished)
        store?.edit()?.putLong("time_$year", time)?.putBoolean("unpublished_$year", unpublished)?.apply()
    }

    @Synchronized
    fun recordSuccess(year: Int) {
        failures.remove(year)
        store?.edit()?.remove("time_$year")?.remove("unpublished_$year")?.apply()
    }

    @Synchronized
    fun clear() {
        failures.clear()
        store?.edit()?.clear()?.apply()
    }

    private fun read(year: Int): Failure? = runCatching {
        store?.getLong("time_$year", -1)?.takeIf { it >= 0 }?.let {
            Failure(it, store?.getBoolean("unpublished_$year", false) ?: false)
        }
    }.getOrNull()

    companion object {
        const val DEFAULT_COOLDOWN_MILLIS = 60L * 60L * 1_000L
        const val UNPUBLISHED_COOLDOWN_MILLIS = 24L * DEFAULT_COOLDOWN_MILLIS
    }
}

internal object HolidayRefreshClock {
    private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")

    fun activeYears(nowMillis: Long): List<Int> {
        val year = Calendar.getInstance(shanghai).apply { timeInMillis = nowMillis }.get(Calendar.YEAR)
        return listOf(year, year + 1).filter { it in HolidayMetadata.minimumYear..HolidayMetadata.maximumYear }
    }

    fun nextForegroundRefreshDelay(nowMillis: Long): Long {
        val midnight = Calendar.getInstance(shanghai).apply {
            timeInMillis = nowMillis
            add(Calendar.DAY_OF_MONTH, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        return minOf(midnight - nowMillis, HolidayFailureCooldown.DEFAULT_COOLDOWN_MILLIS)
    }
}

internal class HolidayObserverRegistry {
    private val observers = ConcurrentHashMap<Any, () -> Unit>()

    fun add(owner: Any, observer: () -> Unit) {
        observers[owner] = observer
    }

    fun remove(owner: Any) {
        observers.remove(owner)
    }

    fun snapshot(): List<() -> Unit> = observers.values.toList()

    fun clear() {
        observers.clear()
    }
}

internal object HolidayOfflineFallback {
    private val loadedAt by lazy { timestamp() }

    fun snapshot(
        year: Int,
        fetchedAt: String = loadedAt,
    ): HolidaysSnapshot? {
        val source = HolidayMetadata.fallbackSourceFor(year) ?: return null
        val items = embeddedItems.getValue(year)
        return HolidaysSnapshot(year, source, fetchedAt, items)
    }

    fun items(year: Int): List<HolidayItem>? = embeddedItems[year]

    private val embeddedItems by lazy {
        mapOf(2026 to buildList {
            addRange("元旦", "2026-01-01", "2026-01-03", "holiday")
            addRange("元旦补班", "2026-01-04", "2026-01-04", "workday")
            addRange("春节补班", "2026-02-14", "2026-02-14", "workday")
            addRange("春节", "2026-02-15", "2026-02-23", "holiday")
            addRange("春节补班", "2026-02-28", "2026-02-28", "workday")
            addRange("清明节", "2026-04-04", "2026-04-06", "holiday")
            addRange("劳动节", "2026-05-01", "2026-05-05", "holiday")
            addRange("劳动节补班", "2026-05-09", "2026-05-09", "workday")
            addRange("端午节", "2026-06-19", "2026-06-21", "holiday")
            addRange("中秋节", "2026-09-25", "2026-09-27", "holiday")
            addRange("国庆节补班", "2026-09-20", "2026-09-20", "workday")
            addRange("国庆节", "2026-10-01", "2026-10-07", "holiday")
            addRange("国庆节补班", "2026-10-10", "2026-10-10", "workday")
        }, 2027 to buildList {
            addRange("元旦", "2027-01-01", "2027-01-03", "holiday")
            addRange("春节补班", "2027-01-31", "2027-01-31", "workday")
            addRange("春节", "2027-02-05", "2027-02-13", "holiday")
            addRange("春节补班", "2027-02-14", "2027-02-14", "workday")
            addRange("清明节", "2027-04-03", "2027-04-05", "holiday")
            addRange("劳动节", "2027-05-01", "2027-05-05", "holiday")
            addRange("劳动节补班", "2027-05-08", "2027-05-08", "workday")
            addRange("端午节", "2027-06-09", "2027-06-09", "holiday")
            addRange("中秋节", "2027-09-15", "2027-09-15", "holiday")
            addRange("国庆节补班", "2027-09-26", "2027-09-26", "workday")
            addRange("国庆节", "2027-10-01", "2027-10-07", "holiday")
            addRange("国庆节补班", "2027-10-09", "2027-10-09", "workday")
        })
    }

    private fun MutableList<HolidayItem>.addRange(
        name: String,
        start: String,
        end: String,
        type: String,
    ) {
        val formatter = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = SHANGHAI
            isLenient = false
        }
        val startDate = checkNotNull(formatter.parse(start))
        val endDate = checkNotNull(formatter.parse(end))
        val calendar = java.util.Calendar.getInstance(SHANGHAI).apply { time = startDate }
        while (!calendar.time.after(endDate)) {
            add(HolidayItem(formatter.format(calendar.time), name, type))
            calendar.add(java.util.Calendar.DAY_OF_MONTH, 1)
        }
    }

    private fun timestamp(date: Date = Date()): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).apply {
            timeZone = SHANGHAI
        }.format(date)

    private val SHANGHAI = TimeZone.getTimeZone("Asia/Shanghai")
}

internal object HolidayCoverage {
    fun acceptsRemote(snapshot: HolidaysSnapshot, year: Int): Boolean {
        if (snapshot.year != year || !HolidayMetadata.isRemoteSource(year, snapshot.source)) return false
        if (snapshot.items.isEmpty()) return false
        if (year < 2026) return true
        val types = snapshot.items.associate { it.date to it.type }
        if (types.size != snapshot.items.size) return false
        HolidayOfflineFallback.items(year)?.let { expected ->
            return types.size == expected.size && expected.all { types[it.date] == it.type }
        }
        return types.values.count { it == "holiday" } >= 11 &&
            listOf("01-01", "05-01", "10-01").all { types["$year-$it"] == "holiday" }
    }
}

internal enum class HolidayDayStatus {
    HOLIDAY, WORKDAY, REGULAR, UNKNOWN;

    val permitsRegularService: Boolean get() = this == WORKDAY || this == REGULAR
}

internal object HolidayDayLogic {
    fun status(date: String, snapshot: HolidaysSnapshot? = null): HolidayDayStatus {
        val year = date.take(4).toIntOrNull() ?: return HolidayDayStatus.UNKNOWN
        if (!StrictContractDate.isValid(date)) return HolidayDayStatus.UNKNOWN
        val records = snapshot?.takeIf {
            it.year == year && it.items.isNotEmpty() &&
                (HolidayMetadata.isRemoteSource(year, it.source) || it.source == HolidayMetadata.fallbackSourceFor(year))
        }?.items ?: HolidayOfflineFallback.items(year) ?: return HolidayDayStatus.UNKNOWN
        val items = records.filter { it.date == date }
        return when {
            items.any { it.type == "workday" } -> HolidayDayStatus.WORKDAY
            items.any { it.type == "holiday" } -> HolidayDayStatus.HOLIDAY
            else -> HolidayDayStatus.REGULAR
        }
    }
}

class HolidayRepository(
    context: Context,
    private val client: HolidayClient = HolidayClient(),
    private val store: HolidayStore = HolidayStore(context.applicationContext),
    private val authoritativeStore: HolidayStore = HolidayStore(
        context.applicationContext, "authoritative_holidays",
    ),
    private val fetchAuthoritative: (Int) -> HolidaysSnapshot = client::fetch,
) {
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val snapshots = ConcurrentHashMap<Int, HolidaysSnapshot>()
    private val loadedYears = ConcurrentHashMap.newKeySet<Int>()
    private val inFlightYears = ConcurrentHashMap<Int, Long>()
    private val statusByYear = ConcurrentHashMap<Int, String>()
    private val failureCooldown = HolidayFailureCooldown(
        store = context.applicationContext.getSharedPreferences("holiday_retry_v1", Context.MODE_PRIVATE),
    )
    private val observers = HolidayObserverRegistry()
    private val closed = AtomicBoolean(false)
    private val deviceHolidays = DeviceHolidayOverlay(context.applicationContext) { notifyObservers() }

    fun snapshot(year: Int): HolidaysSnapshot? =
        cachedRemote(year, LocalDataCoordinator.snapshot()) ?: HolidayOfflineFallback.snapshot(year)

    fun items(year: Int): List<HolidayItem> {
        val annualItems = snapshot(year)?.items.orEmpty()
        val deviceItems = deviceHolidays.items(year)
        if (deviceItems.isEmpty()) return annualItems
        return (annualItems.filterNot { it.date in deviceItems } + deviceItems.values).sortedBy(HolidayItem::date)
    }

    internal fun dayStatus(date: String): HolidayDayStatus {
        val year = date.take(4).toIntOrNull() ?: return HolidayDayStatus.UNKNOWN
        return when (deviceHolidays.items(year)[date]?.type) {
            "holiday" -> HolidayDayStatus.HOLIDAY
            "workday" -> HolidayDayStatus.WORKDAY
            else -> HolidayDayLogic.status(date, authoritativeSnapshot(year))
        }
    }

    fun authoritativeSnapshot(year: Int): HolidaysSnapshot? = snapshot(year)

    fun ensureAuthoritative(year: Int) = ensure(year)

    fun ensureCurrentAndNextYears(nowMillis: Long) = HolidayRefreshClock.activeYears(nowMillis).forEach { ensure(it) }

    fun refreshDeviceHolidays() = deviceHolidays.refreshRequested()

    private fun cachedRemote(year: Int, generation: Long): HolidaysSnapshot? = runCatching {
        LocalDataCoordinator.withCurrent(generation) {
            snapshots[year] ?: if (!loadedYears.add(year)) snapshots[year] else {
                // The legacy display cache can contain device-calendar events. Only migrate vetted remote data.
                listOf(authoritativeStore, store).mapNotNull { candidate ->
                    runCatching { candidate.load(year) }.getOrNull()?.takeIf { HolidayCoverage.acceptsRemote(it, year) }
                }.maxByOrNull { fetchedAt(it) ?: Long.MIN_VALUE }?.also { snapshots[year] = it }
            }
        }
    }.getOrNull()

    fun status(year: Int): String = statusByYear[year].orEmpty()

    fun addObserver(owner: Any, observer: () -> Unit) {
        if (!closed.get()) observers.add(owner, observer)
    }

    fun removeObserver(owner: Any) = observers.remove(owner)

    internal fun clearUiObservers() = observers.clear()

    private fun notifyObservers() {
        if (!closed.get()) observers.snapshot().forEach { it() }
    }

    fun ensure(year: Int, force: Boolean = false) {
        val generation = LocalDataCoordinator.snapshot()
        if (closed.get() || year !in HolidayMetadata.minimumYear..HolidayMetadata.maximumYear) return
        deviceHolidays.request(year, force, generation)
        val cached = cachedRemote(year, generation)
        if (!LocalDataCoordinator.isCurrent(generation)) return
        if (!force && cached != null && isFresh(cached)) return
        if (!failureCooldown.shouldAttempt(year, force)) {
            statusByYear.putIfAbsent(year, failureStatus(year, cached))
            return
        }
        if (inFlightYears.putIfAbsent(year, generation) != null) return
        try {
            worker.execute {
                runCatching { fetchAuthoritative(year) }.onSuccess { fetched ->
                    runCatching {
                        if (!HolidayCoverage.acceptsRemote(fetched, year)) {
                            if (year > HolidayMetadata.lastPinnedYear) throw HolidayYearUnpublishedException(year)
                            throw HolidayClientException("节假日年度数据未覆盖已公布日期。")
                        }
                        LocalDataCoordinator.withCurrent(generation) {
                            authoritativeStore.save(fetched)
                            snapshots[year] = fetched
                            loadedYears.add(year)
                            statusByYear.remove(year)
                            failureCooldown.recordSuccess(year)
                        }
                    }.onFailure { recordFailure(year, generation, cached, it) }
                }.onFailure { recordFailure(year, generation, cached, it) }
                if (closed.get() || !LocalDataCoordinator.isCurrent(generation)) {
                    inFlightYears.remove(year, generation)
                    return@execute
                }
                mainHandler.post {
                    inFlightYears.remove(year, generation)
                    if (LocalDataCoordinator.isCurrent(generation)) notifyObservers()
                }
            }
        } catch (_: RejectedExecutionException) {
            inFlightYears.remove(year, generation)
        }
    }

    private fun recordFailure(year: Int, generation: Long, cached: HolidaysSnapshot?, error: Throwable) {
        if (error is LocalDataInvalidatedException) return
        runCatching {
            LocalDataCoordinator.withCurrent(generation) {
                failureCooldown.recordFailure(year, unpublished = error is HolidayYearUnpublishedException)
                statusByYear[year] = failureStatus(year, cached)
            }
        }
    }

    private fun failureStatus(year: Int, cached: HolidaysSnapshot?): String = when {
        cached != null -> "节假日更新失败，正在使用本地缓存"
        HolidayMetadata.fallbackSourceFor(year) != null -> "节假日更新失败，正在使用内置数据"
        else -> "节假日数据暂不可用"
    }

    fun clearLocalData() = LocalDataCoordinator.clear(::clearLocalDataCoordinated)

    internal fun clearLocalDataCoordinated() {
        deviceHolidays.clear()
        store.clear()
        authoritativeStore.clear()
        snapshots.clear()
        loadedYears.clear()
        statusByYear.clear()
        failureCooldown.clear()
        inFlightYears.clear()
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        deviceHolidays.close()
        mainHandler.removeCallbacksAndMessages(null)
        observers.clear()
        inFlightYears.clear()
        worker.shutdownNow()
    }

    private fun isFresh(snapshot: HolidaysSnapshot): Boolean {
        if (snapshot.source != HolidayMetadata.sourceFor(snapshot.year)) return false
        val fetched = fetchedAt(snapshot) ?: return false
        return (System.currentTimeMillis() - fetched) in 0..HolidayMetadata.refreshIntervalMillis
    }

    private fun fetchedAt(snapshot: HolidaysSnapshot): Long? =
        runCatching { timestampParser().parse(snapshot.fetchedAt)?.time }.getOrNull()

    private fun timestampParser(): SimpleDateFormat =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("Asia/Shanghai")
            isLenient = false
        }
}
