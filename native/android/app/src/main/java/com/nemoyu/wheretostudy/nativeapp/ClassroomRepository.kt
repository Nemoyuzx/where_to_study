package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.os.Handler
import android.os.Looper
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.CancellationException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

class ClassroomRepository(
    context: Context,
    private val credentialStore: SecureCredentialStore,
    private val client: SjdClassroomClient = SjdClassroomClient(),
    private val store: ClassroomStore = ClassroomStore(context.applicationContext),
    loadCachedData: Boolean = true,
    private val requiresSavedCredentials: Boolean = false,
    private val beforeCacheRead: (() -> Unit)? = null,
) {
    private val publicQueries = CampusPublicQueries()
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    // Only show progress for requests this screen subscribed to. Another
    // repository (e.g. JobService) may be refreshing without a UI callback.
    private val pending = mutableMapOf<String, Int>()
    private val ownedRefreshTokens = ConcurrentHashMap<String, Long>()
    private val closed = AtomicBoolean(false)
    private var cacheRestored = !loadCachedData
    private val cacheRestoreCallbacks = mutableListOf<() -> Unit>()

    @Volatile
    var cache: ClassroomsCache? = null
        private set

    init {
        if (loadCachedData) {
            val generation = LocalDataCoordinator.snapshot()
            worker.execute {
                runCatching {
                    beforeCacheRead?.invoke()
                    LocalDataCoordinator.withCurrent(generation) {
                        if (!closed.get()) cache = store.load()?.takeIf { it.targetDate == today() }
                    }
                }
                mainHandler.post {
                    if (closed.get()) return@post
                    cacheRestored = true
                    cacheRestoreCallbacks.toList().also { cacheRestoreCallbacks.clear() }.forEach { it() }
                }
            }
        }
    }

    internal fun whenCacheRestored(onComplete: () -> Unit) {
        if (closed.get()) return
        if (cacheRestored) onComplete() else cacheRestoreCallbacks += onComplete
    }

    val isRefreshing: Boolean
        get() = synchronized(pending) { pending.isNotEmpty() }

    fun isRefreshing(campusID: String?): Boolean =
        if (campusID == null) isRefreshing else synchronized(pending) { campusID in pending }

    fun campus(campusID: String): CampusClassrooms? {
        val day = today()
        return cache?.takeIf { it.targetDate == day }?.campuses
            ?.firstOrNull { it.campusID == campusID && it.targetDate == day }
    }

    fun refresh(
        force: Boolean,
        campusID: String? = null,
        onComplete: (Result<ClassroomsCache>) -> Unit,
    ) {
        val generation = LocalDataCoordinator.snapshot()
        if (!cacheRestored && !closed.get()) {
            whenCacheRestored {
                if (LocalDataCoordinator.isCurrent(generation)) refresh(force, campusID, onComplete)
                else onComplete(Result.failure(LocalDataInvalidatedException()))
            }
            return
        }
        if (closed.get() || (campusID != null && AppMetadata.campuses.none { it.id == campusID })) {
            val message = if (closed.get()) "空教室获取服务已关闭。" else "未找到指定的校区信息。"
            mainHandler.post { onComplete(Result.failure(ClassroomClientException(message))) }
            return
        }
        val day = today()
        val current = cache
        if (!force && current != null && ClassroomCacheMergeLogic.hasCachedCoverage(current, day, campusID)) {
            mainHandler.post {
                if (!closed.get()) onComplete(if (LocalDataCoordinator.isCurrent(generation) && day == today())
                    Result.success(current) else Result.failure(LocalDataInvalidatedException()))
            }
            return
        }
        val targets = AppMetadata.campuses.filter {
            (campusID == null || campusID == it.id) &&
                (force || !ClassroomCacheMergeLogic.hasCachedCoverage(current, day, it.id))
        }
        var remaining = targets.size
        var failure: Throwable? = null
        // All completions are delivered on the main looper. One failed campus
        // must not discard the other campus's successful cache update.
        for (target in targets) {
            refreshCampus(target.id, generation, day, force) { result ->
                if (failure == null) failure = result.exceptionOrNull()
                if (--remaining == 0) {
                    val latest = cache
                    val error = failure
                    onComplete(when {
                        !LocalDataCoordinator.isCurrent(generation) || today() != day ->
                            Result.failure(LocalDataInvalidatedException())
                        error != null -> Result.failure(error)
                        latest != null && ClassroomCacheMergeLogic.hasCachedCoverage(latest, day, campusID) ->
                            Result.success(latest)
                        else -> Result.failure(ClassroomClientException("当天空教室获取失败", retryable = true))
                    })
                }
            }
        }
    }

    private fun refreshCampus(
        campusID: String,
        generation: Long,
        day: String,
        force: Boolean,
        onComplete: (Result<ClassroomsCache>) -> Unit,
    ) {
        val flight = flights.forCampus(campusID)
        synchronized(pending) { pending[campusID] = (pending[campusID] ?: 0) + 1 }
        val registration = flight.join(generation) { result ->
            mainHandler.post {
                if (closed.get()) return@post
                synchronized(pending) {
                    val count = pending[campusID] ?: return@post
                    if (count == 1) pending.remove(campusID) else pending[campusID] = count - 1
                }
                if (!LocalDataCoordinator.isCurrent(generation) || day != today()) {
                    onComplete(Result.failure(LocalDataInvalidatedException()))
                } else if (result.exceptionOrNull() is DayChanged || result.getOrNull()?.needsFetch(day, force) == true) {
                    // The joined work did not satisfy the current day or refresh mode.
                    refreshCampus(campusID, generation, day, force, onComplete)
                } else {
                    val published = result.mapCatching { fetched ->
                        synchronized(this) {
                            if (!LocalDataCoordinator.isCurrent(generation)) throw LocalDataInvalidatedException()
                            ClassroomCacheMergeLogic.merge(cache, fetched.snapshot).also { cache = it }
                        }
                    }
                    onComplete(published)
                }
            }
        }
        if (!registration.shouldStart) return
        ownedRefreshTokens[campusID] = registration.token
        fun complete(result: Result<CampusRefreshResult>) {
            if (ownedRefreshTokens.remove(campusID, registration.token)) {
                flight.complete(registration.token, result)
            }
        }
        try {
            worker.execute {
                val result = runCatching { fetchCampus(campusID, generation, day, force) }
                complete(if (day != today()) Result.failure(DayChanged()) else result)
            }
        } catch (_: RejectedExecutionException) {
            complete(Result.failure(ClassroomClientException("空教室获取服务已关闭。")))
        }
    }

    private fun fetchCampus(campusID: String, generation: Long, day: String, force: Boolean): CampusRefreshResult {
        fun ensureActive() {
            if (closed.get() || Thread.currentThread().isInterrupted) throw CancellationException()
            if (day != today()) throw DayChanged()
        }
        // Recheck disk before login. A queued request may already be covered
        // by a completed refresh, including one from the daily job.
        val current = if (force) null else LocalDataCoordinator.withCurrent(generation) {
            ensureActive()
            runCatching(store::load).getOrNull()
        }
        if (current != null && ClassroomCacheMergeLogic.hasCachedCoverage(current, day, campusID)) {
            return CampusRefreshResult(current, fromDisk = true)
        }
        val credentials = LocalDataCoordinator.withCurrent(generation) {
            ensureActive()
            readClassroomCredentials { credentialStore.load() }
        }
        fun ensureCurrent() = LocalDataCoordinator.withCurrent(generation) {
            ensureActive()
            if (credentials != null && readClassroomCredentials { credentialStore.load() } != credentials) throw CancellationException()
            ensureActive()
        }
        val now = Date()
        val fetched = fetchClassrooms(
            credentials = credentials,
            ensureCurrent = ::ensureCurrent,
            fetchSchool = { client.fetchAt(it, day, now, listOf(campusID)) },
            fetchPublic = { publicQueries.currentClassrooms(day) },
            requiresSavedCredentials = requiresSavedCredentials,
        )
        return LocalDataCoordinator.withCurrent(generation) {
            ensureCurrent()
            val existing = runCatching(store::load).getOrNull()
            val merged = ClassroomCacheMergeLogic.merge(existing ?: cache, fetched)
            ensureActive()
            if (merged.targetDate != day) throw DayChanged()
            store.save(merged)
            CampusRefreshResult(merged, fromDisk = false)
        }
    }

    fun clearLocalData() {
        LocalDataCoordinator.clear(::clearLocalDataCoordinated)
    }

    internal fun clearLocalDataCoordinated() {
        flights.invalidate()
        ownedRefreshTokens.clear()
        synchronized(this) { cache = null }
        store.clear()
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        mainHandler.removeCallbacksAndMessages(null)
        cacheRestoreCallbacks.clear()
        synchronized(pending) { pending.clear() }
        ownedRefreshTokens.forEach { (campusID, token) ->
            flights.forCampus(campusID).cancel(token, ClassroomClientException("空教室获取服务已关闭。"))
        }
        ownedRefreshTokens.clear()
        worker.shutdownNow()
    }

    private class DayChanged : CancellationException()

    companion object {
        private val flights = ClassroomFlights()
        private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")

        fun today(date: Date = Date()): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = shanghai
        }.format(date)
    }
}
