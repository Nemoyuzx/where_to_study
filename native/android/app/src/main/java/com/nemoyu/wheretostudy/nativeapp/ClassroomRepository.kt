package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.os.Handler
import android.os.Looper
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

private object ClassroomRefreshProcessState {
    private const val ALL_CAMPUSES_KEY = "*"
    private val registries = ConcurrentHashMap<String, GenerationSingleFlight<ClassroomsCache>>()

    private fun keyFor(campusID: String?): String = campusID ?: ALL_CAMPUSES_KEY

    private fun registryFor(key: String): GenerationSingleFlight<ClassroomsCache> =
        registries.computeIfAbsent(key) {
            GenerationSingleFlight { LocalDataInvalidatedException() }
        }

    fun isRefreshing(campusID: String? = null): Boolean = if (campusID == null) {
        registries.values.any { it.isRunning() }
    } else {
        registries[campusID]?.isRunning() == true ||
            registries[ALL_CAMPUSES_KEY]?.isRunning() == true
    }

    fun join(
        campusID: String?,
        generation: Long,
        completion: (Result<ClassroomsCache>) -> Unit,
    ): GenerationSingleFlightRegistration = registryFor(keyFor(campusID)).join(generation, completion)

    fun complete(campusID: String?, token: Long, result: Result<ClassroomsCache>) {
        registries[keyFor(campusID)]?.complete(token, result)
    }

    fun cancel(campusID: String?, token: Long, error: Throwable) {
        registries[keyFor(campusID)]?.cancel(token, error)
    }

    fun invalidate() {
        registries.values.forEach { it.invalidate() }
    }
}

internal object ClassroomCacheMergeLogic {
    fun merge(existing: ClassroomsCache?, fetched: ClassroomsCache): ClassroomsCache {
        if (existing == null || existing.targetDate != fetched.targetDate) {
            return fetched
        }
        val byCampusID = LinkedHashMap<String, CampusClassrooms>()
        existing.campuses.forEach { byCampusID[it.campusID] = it }
        fetched.campuses.forEach { byCampusID[it.campusID] = it }
        val knownOrder = AppMetadata.campuses.map(CampusMetadata::id)
        val ordered = knownOrder.mapNotNull(byCampusID::get) +
            byCampusID.values.filter { it.campusID !in knownOrder }
        return fetched.copy(campuses = ordered)
    }

    fun hasCachedCoverage(cache: ClassroomsCache?, today: String, campusID: String?): Boolean {
        if (cache == null || cache.targetDate != today) return false
        return if (campusID != null) {
            cache.campuses.any { it.campusID == campusID }
        } else {
            AppMetadata.campuses.all { expected ->
                cache.campuses.any { it.campusID == expected.id }
            }
        }
    }
}

class ClassroomRepository(
    context: Context,
    private val credentialStore: SecureCredentialStore,
    private val client: SjdClassroomClient = SjdClassroomClient(),
    private val store: ClassroomStore = ClassroomStore(context.applicationContext),
    loadCachedData: Boolean = true,
    private val beforeCacheRead: (() -> Unit)? = null,
) {
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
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
        get() = ClassroomRefreshProcessState.isRefreshing()

    fun isRefreshing(campusID: String?): Boolean =
        ClassroomRefreshProcessState.isRefreshing(campusID)

    fun campus(campusID: String): CampusClassrooms? = cache?.campuses
        ?.firstOrNull { it.campusID == campusID }

    fun refresh(
        force: Boolean,
        campusID: String? = null,
        onComplete: (Result<ClassroomsCache>) -> Unit,
    ) {
        val refreshGeneration = LocalDataCoordinator.snapshot()
        if (!cacheRestored && !closed.get()) {
            whenCacheRestored {
                if (LocalDataCoordinator.isCurrent(refreshGeneration)) refresh(force, campusID, onComplete)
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
        val current = cache
        if (!force && ClassroomCacheMergeLogic.hasCachedCoverage(current, today(), campusID)) {
            val cached = checkNotNull(current)
            mainHandler.post {
                if (!closed.get()) onComplete(if (LocalDataCoordinator.isCurrent(refreshGeneration)) Result.success(cached)
                    else Result.failure(LocalDataInvalidatedException()))
            }
            return
        }
        val joinedCompletion: (Result<ClassroomsCache>) -> Unit = { result ->
            if (!closed.get()) {
                // Completion runs on the fetch worker. Only the UI callback is
                // posted to main; it must never wait for another repository's IO lock.
                val publication = result.fold(
                    onSuccess = { fetched -> runCatching {
                        LocalDataCoordinator.withCurrent(refreshGeneration) {
                            check(!closed.get()) { "空教室获取服务已关闭。" }
                            val merged = ClassroomCacheMergeLogic.merge(cache, fetched)
                            cache = merged
                            merged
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
            campusID,
            refreshGeneration,
            joinedCompletion,
        )
        if (!registration.shouldStart) {
            return
        }
        val scopeKey = campusID ?: ALL_CAMPUSES_SCOPE_KEY
        ownedRefreshTokens[scopeKey] = registration.token
        try {
            worker.execute {
                val result = runCatching {
                    if (closed.get()) {
                        throw ClassroomClientException("空教室获取服务已关闭。")
                    }
                    val credentials = LocalDataCoordinator.withCurrent(refreshGeneration) {
                        credentialStore.load()
                    }
                    if (DailyClassroomRefreshLogic.refreshDecision(
                            credentials?.account,
                            credentials?.password,
                    ) == ClassroomRefreshDecision.SKIP_MISSING_CREDENTIALS
                    ) {
                        throw ClassroomClientException(
                            "请先在设置中保存教务账号和密码。",
                            retryable = false,
                        )
                    }
                    val now = Date()
                    val fetched = client.fetchAt(
                        credentials = checkNotNull(credentials),
                        targetDate = today(now),
                        now = now,
                        campusIDs = campusID?.let(::listOf),
                    )
                    if (closed.get()) {
                        throw ClassroomClientException("空教室获取服务已关闭。")
                    }
                    LocalDataCoordinator.withCurrent(refreshGeneration) {
                        check(credentialStore.load() == credentials) { "账号凭据已更新，请重新刷新空教室。" }
                        val existingOnDisk = runCatching { store.load() }.getOrNull()
                        val merged = ClassroomCacheMergeLogic.merge(existingOnDisk ?: cache, fetched)
                        store.save(merged)
                        merged
                    }
                }
                val delivered = if (LocalDataCoordinator.isCurrent(refreshGeneration)) {
                    result
                } else {
                    Result.failure(LocalDataInvalidatedException())
                }
                completeRefresh(campusID, registration.token, delivered)
            }
        } catch (_: RejectedExecutionException) {
            completeRefresh(
                campusID,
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
        ownedRefreshTokens.clear()
        store.clear()
        cache = null
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        mainHandler.removeCallbacksAndMessages(null)
        cacheRestoreCallbacks.clear()
        val pending = ownedRefreshTokens.entries.toList()
        ownedRefreshTokens.clear()
        pending.forEach { (scopeKey, token) ->
            val campusScope = scopeKey.takeUnless { it == ALL_CAMPUSES_SCOPE_KEY }
            ClassroomRefreshProcessState.cancel(
                campusScope,
                token,
                ClassroomClientException("空教室获取服务已关闭。"),
            )
        }
        worker.shutdownNow()
    }

    private fun completeRefresh(campusID: String?, token: Long, result: Result<ClassroomsCache>) {
        val scopeKey = campusID ?: ALL_CAMPUSES_SCOPE_KEY
        if (ownedRefreshTokens.remove(scopeKey, token)) {
            ClassroomRefreshProcessState.complete(campusID, token, result)
        }
    }

    companion object {
        private const val ALL_CAMPUSES_SCOPE_KEY = "*"
        private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")

        fun today(date: Date = Date()): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = shanghai
        }.format(date)
    }
}
