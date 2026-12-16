package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.os.Handler
import android.os.Looper
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

private data class ClassroomRefreshAttempt(val day: String, val result: Result<ClassroomsCache>)

private object ClassroomRefreshProcessState {
    private val registry = GenerationSingleFlight<ClassroomRefreshAttempt> { LocalDataInvalidatedException() }

    fun isRefreshing(): Boolean = registry.isRunning()

    fun join(
        generation: Long,
        completion: (Result<ClassroomRefreshAttempt>) -> Unit,
    ): GenerationSingleFlightRegistration = registry.join(generation, completion)

    fun complete(token: Long, result: Result<ClassroomRefreshAttempt>) {
        registry.complete(token, result)
    }

    fun cancel(token: Long, error: Throwable) {
        registry.cancel(token, error)
    }

    fun invalidate() {
        registry.invalidate()
    }
}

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
    private val ownedRefreshToken = AtomicLong(NO_REFRESH_TOKEN)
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
        get() = ClassroomRefreshProcessState.isRefreshing()

    fun campus(campusID: String): CampusClassrooms? = cache?.campuses
        ?.firstOrNull { it.campusID == campusID }

    fun refresh(
        force: Boolean,
        onComplete: (Result<ClassroomsCache>) -> Unit,
    ) {
        val refreshGeneration = LocalDataCoordinator.snapshot()
        if (!cacheRestored && !closed.get()) {
            whenCacheRestored {
                if (LocalDataCoordinator.isCurrent(refreshGeneration)) refresh(force, onComplete)
                else onComplete(Result.failure(LocalDataInvalidatedException()))
            }
            return
        }
        if (closed.get()) {
            mainHandler.post {
                onComplete(Result.failure(ClassroomClientException("空教室获取服务已关闭。")))
            }
            return
        }
        val requestedDay = today()
        val current = cache
        if (!force && current?.targetDate == requestedDay) {
            mainHandler.post {
                if (!closed.get()) onComplete(if (LocalDataCoordinator.isCurrent(refreshGeneration)) Result.success(current)
                    else Result.failure(LocalDataInvalidatedException()))
            }
            return
        }
        val joinedCompletion: (Result<ClassroomRefreshAttempt>) -> Unit = completion@{ completed ->
            if (!closed.get()) {
                val attempt = completed.getOrNull()
                if (attempt != null && attempt.day < requestedDay) {
                    mainHandler.post {
                        if (!closed.get()) {
                            if (LocalDataCoordinator.isCurrent(refreshGeneration)) refresh(force, onComplete)
                            else onComplete(Result.failure(LocalDataInvalidatedException()))
                        }
                    }
                    return@completion
                }
                val result = attempt?.result ?: Result.failure(checkNotNull(completed.exceptionOrNull()))
                // Completion runs on the fetch worker. Only the UI callback is
                // posted to main; it must never wait for another repository's IO lock.
                val publication = result.fold(
                    onSuccess = { fetched -> runCatching {
                        LocalDataCoordinator.withCurrent(refreshGeneration) {
                            check(!closed.get()) { "空教室获取服务已关闭。" }
                            if (fetched.targetDate == today()) cache = fetched
                            fetched
                        }
                    } },
                    onFailure = { Result.failure(it) },
                )
                mainHandler.post {
                    if (!closed.get()) {
                        val delivered = if (LocalDataCoordinator.isCurrent(refreshGeneration)) publication
                            else Result.failure(LocalDataInvalidatedException())
                        onComplete(delivered)
                    }
                }
            }
        }
        val registration = ClassroomRefreshProcessState.join(
            refreshGeneration,
            joinedCompletion,
        )
        if (!registration.shouldStart) {
            return
        }
        ownedRefreshToken.set(registration.token)
        try {
            worker.execute {
                val now = Date()
                val day = today(now)
                val result = runCatching {
                    if (closed.get()) {
                        throw ClassroomClientException("空教室获取服务已关闭。")
                    }
                    val cachedForDay = if (force) null else LocalDataCoordinator.withCurrent(refreshGeneration) {
                        runCatching(store::load).getOrNull()?.takeIf { it.targetDate == day }
                    }
                    if (cachedForDay != null) return@runCatching cachedForDay
                    fun ensureActive() {
                        if (closed.get() || Thread.currentThread().isInterrupted || today() != day) {
                            throw CancellationException()
                        }
                    }
                    val credentials = LocalDataCoordinator.withCurrent(refreshGeneration) {
                        ensureActive()
                        readClassroomCredentials { credentialStore.load() }.also { ensureActive() }
                    }
                    fun ensureCurrent() {
                        LocalDataCoordinator.withCurrent(refreshGeneration) {
                            ensureActive()
                            if (credentials != null && readClassroomCredentials { credentialStore.load() } != credentials) {
                                throw CancellationException()
                            }
                            ensureActive()
                        }
                    }
                    fetchClassrooms(
                        credentials = credentials,
                        ensureCurrent = ::ensureCurrent,
                        fetchSchool = { client.fetchAt(it, day, now) },
                        fetchPublic = { publicQueries.currentClassrooms(day) },
                        requiresSavedCredentials = requiresSavedCredentials,
                    ).also { fetched ->
                        LocalDataCoordinator.withCurrent(refreshGeneration) {
                            ensureCurrent()
                            store.save(fetched)
                        }
                    }
                }
                val delivered = if (LocalDataCoordinator.isCurrent(refreshGeneration)) {
                    Result.success(ClassroomRefreshAttempt(day, result))
                } else {
                    Result.failure(LocalDataInvalidatedException())
                }
                completeRefresh(registration.token, delivered)
            }
        } catch (_: RejectedExecutionException) {
            completeRefresh(
                registration.token,
                Result.failure(ClassroomClientException("空教室获取服务已关闭。")),
            )
        }
    }

    fun clearLocalData() {
        LocalDataCoordinator.clear(::clearLocalDataCoordinated)
    }

    internal fun clearLocalDataCoordinated() {
        ClassroomRefreshProcessState.invalidate()
        ownedRefreshToken.set(NO_REFRESH_TOKEN)
        store.clear()
        cache = null
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        mainHandler.removeCallbacksAndMessages(null)
        cacheRestoreCallbacks.clear()
        val token = ownedRefreshToken.getAndSet(NO_REFRESH_TOKEN)
        if (token != NO_REFRESH_TOKEN) {
            ClassroomRefreshProcessState.cancel(
                token,
                ClassroomClientException("空教室获取服务已关闭。"),
            )
        }
        worker.shutdownNow()
    }

    private fun completeRefresh(token: Long, result: Result<ClassroomRefreshAttempt>) {
        if (ownedRefreshToken.compareAndSet(token, NO_REFRESH_TOKEN)) {
            ClassroomRefreshProcessState.complete(token, result)
        }
    }

    companion object {
        private const val NO_REFRESH_TOKEN = 0L
        private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")

        fun today(date: Date = Date()): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = shanghai
        }.format(date)
    }
}
