package com.nemoyu.wheretostudy.nativeapp

import android.os.SystemClock
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONArray
import org.json.JSONObject

internal data class TeachingCloudCourse(val id: String, val name: String?, val teacher: String?,
    val teacherNames: List<String> = listOfNotNull(teacher))

internal class UCloudAssignmentClient internal constructor(
    private val loadCredentials: () -> Credentials?,
    private val fetchAllOverride: ((Credentials) -> List<AssignmentDeadlineItem>)? = null,
    private val elapsedRealtime: () -> Long = SystemClock::elapsedRealtime,
    private val flightSelectionObserver: ((isLeader: Boolean) -> Unit)? = null,
    private val sleep: (Long) -> Unit = { millis -> Thread.sleep(millis) },
    private val authenticateOverride: ((Credentials) -> AuthenticatedSession)? = null,
    private val fetchAuthenticatedOverride: ((AuthenticatedSession) -> List<AssignmentDeadlineItem>)? = null,
    private val apiRequestOverride: ((String, AuthenticatedSession) -> JSONObject)? = null,
    private val scopeProvider: (() -> String?)? = null,
    private val dtoCache: CourseDTOCacheStore? = null,
    private val assignmentPublication: ((String, List<AssignmentDeadlineItem>, Boolean) -> Unit)? = null,
    private val assignmentsCleared: (() -> Unit)? = null,
) {
    private data class CachedAssignments(
        val credentialKey: String,
        val fetchedAtElapsed: Long,
        val items: List<AssignmentDeadlineItem>,
        val fetchedAtMillis: Long = System.currentTimeMillis(),
    )
    private data class AssignmentFetch(val items: List<AssignmentDeadlineItem>, val failedCourses: List<TeachingCloudCourse> = emptyList(),
        val missingHome: Boolean = false) {
        val complete: Boolean get() = failedCourses.isEmpty() && !missingHome
    }
    private data class PartialAssignments(val credentialKey: String, val fetchedAtElapsed: Long, val fetched: AssignmentFetch)
    private data class CachedCourses(val credentialKey: String, val fetchedAtElapsed: Long, val courses: List<TeachingCloudCourse>,
        val fetchedAtMillis: Long = System.currentTimeMillis())
    private data class CourseFlight(val credentialKey: String, val revision: Long, val result: CompletableFuture<List<TeachingCloudCourse>>)

    internal data class AuthenticatedSession(
        val accessToken: String,
        val userID: String,
        val expiresAtElapsed: Long? = null,
    )

    private data class HTTPResult(
        val status: Int,
        val headers: Map<String, List<String>>,
        val body: String,
    )

    private data class InFlightFetch(
        val credentialKey: String,
        val revision: Long,
        val result: CompletableFuture<List<AssignmentDeadlineItem>>,
        val startedAtElapsed: Long,
    )

    constructor(credentialStore: SecureCredentialStore,
        publication: ((String, List<AssignmentDeadlineItem>, Boolean) -> Unit)? = null,
        cleared: (() -> Unit)? = null) : this(
        loadCredentials = credentialStore::load,
        scopeProvider = credentialStore::cachedScope,
        dtoCache = credentialStore.courseDTOCache,
        assignmentPublication = publication,
        assignmentsCleared = cleared,
    )

    private val stateLock = Any()
    private val hydrationLock = Any()
    private val persistenceLock = Any()
    @Volatile private var hydratedScope: String? = null
    @Volatile private var hydratedCredentialKey: String? = null
    @Volatile var cachePersistenceWarning: String? = null
        private set
    private var cachedAssignments: CachedAssignments? = null
    private var partialAssignments: PartialAssignments? = null
    private var cachedCourseRecords: CachedCourses? = null
    private var courseFlight: CourseFlight? = null
    private val inFlightFetches = mutableMapOf<String, InFlightFetch>()
    private val revision = AtomicLong(0)
    private val sessions = AuthenticatedSessionCache<AuthenticatedSession>(
        expiresAtMillis = { session -> session.expiresAtElapsed ?: SessionExpiryMessage.jwtExpiresAtMillis(session.accessToken)
            ?.let { elapsedRealtime() + (it - System.currentTimeMillis()).coerceAtLeast(0) } },
        clockMillis = elapsedRealtime,
    )

    fun fetch(date: String): List<AssignmentDeadlineItem> {
        requireUCloudDate(date)
        return fetchAll().filter { it.deadline.startsWith(date) }
    }

    fun cached(): List<AssignmentDeadlineItem>? = synchronized(stateLock) {
        val key = cachedCredentialKey()
        partialAssignments?.takeIf { it.credentialKey == key }?.fetched?.items
            ?: cachedAssignments?.takeIf { it.credentialKey == key }?.items
    }

    fun partialCourseNames(): List<String>? = synchronized(stateLock) {
        partialAssignments?.takeIf { it.credentialKey == cachedCredentialKey() }?.fetched?.failedCourses
            ?.map { it.name ?: it.id }?.distinct()
    }

    fun cachedCourses(): List<TeachingCloudCourse>? = synchronized(stateLock) {
        val key = cachedCredentialKey()
        cachedCourseRecords?.takeIf { it.credentialKey == key }?.courses
    }

    fun fetchCurrentCourses(force: Boolean = false): List<TeachingCloudCourse> {
        val startedAtElapsed = elapsedRealtime()
        val requestRevision = revision.get()
        val credentials = normalizedCredentials()
        synchronized(stateLock) {
            cachedCourseRecords?.takeIf { !force && it.credentialKey == credentialKey(credentials) &&
                elapsedRealtime() - it.fetchedAtElapsed in 0 until CACHE_LIFETIME_MS }?.let { return it.courses }
        }
        return sessions.perform(credentialKey(credentials),
            login = { authenticateOverride?.invoke(credentials) ?: authenticate(credentials) },
            expiresSession = ::isSessionExpiry) { authenticated -> fetchCoursesSingleFlight(credentials, authenticated, force, requestRevision, startedAtElapsed) }
    }

    private fun normalizedCredentials(): Credentials {
        val saved = loadCredentials()?.takeIf {
            it.account.trim().isNotEmpty() && it.effectiveTeachingCloudPassword.isNotEmpty()
        } ?: throw DailyInfoClientException("请先在设置中保存教务账号和密码。")
        val normalized = Credentials(saved.account.trim(), saved.effectiveTeachingCloudPassword, cacheScope = saved.cacheScope)
        hydrate(normalized)
        return normalized
    }

    private fun cachedCredentialKey(): String? = if (scopeProvider == null) loadCredentials()?.let(::credentialKey)
        else hydratedCredentialKey.takeIf { hydratedScope != null && hydratedScope == scopeProvider.invoke() }

    fun restoreBusinessCache(): Boolean = runCatching { normalizedCredentials(); true }.getOrDefault(false)

    private fun hydrate(credentials: Credentials) = synchronized(hydrationLock) hydration@{
        val scope = credentials.cacheScope ?: return@hydration
        if (dtoCache == null || hydratedScope == scope) return@hydration
        val requestRevision = revision.get()
        val cached = dtoCache.load(scope)
        if (scopeProvider?.invoke() != scope || requestRevision != revision.get()) return@hydration
        val key = credentialKey(credentials)
        synchronized(stateLock) publication@{
            if (requestRevision != revision.get() || scopeProvider?.invoke() != scope) return@publication
            hydratedScope = scope; hydratedCredentialKey = key
            cached?.courses?.let { courses -> if (cachedCourseRecords == null && courseFlight == null) {
                cachedCourseRecords = CachedCourses(key, elapsedRealtime() - (System.currentTimeMillis() - cached.coursesFetchedAt).coerceAtLeast(0),
                    courses, cached.coursesFetchedAt)
            } }
            cached?.assignments?.let { items -> if (cachedAssignments == null && inFlightFetches.isEmpty()) {
                cachedAssignments = CachedAssignments(key, elapsedRealtime() - (System.currentTimeMillis() - cached.assignmentsFetchedAt).coerceAtLeast(0),
                    items, cached.assignmentsFetchedAt)
                assignmentPublication?.invoke(scope, items, true)
            } }
        }
    }

    private fun persistBusinessCache(credentials: Credentials, requestRevision: Long) = synchronized(persistenceLock) {
        val store = dtoCache ?: return
        val scope = credentials.cacheScope ?: run {
            if (revision.get() == requestRevision) cachePersistenceWarning =
                "本次课程数据已读取，但本地缓存未更新。重启后可能显示此前缓存。"
            return
        }
        fun current() = revision.get() == requestRevision && scopeProvider?.invoke() == scope
        if (!current()) return
        val snapshot = synchronized(stateLock) { CourseDTOCache(scope, cachedCourseRecords?.courses, cachedAssignments?.items,
            cachedCourseRecords?.fetchedAtMillis ?: 0, cachedAssignments?.fetchedAtMillis ?: 0) }
        val saved = runCatching { store.save(snapshot, ::current) }.getOrDefault(false)
        if (current()) cachePersistenceWarning = if (saved) null else
            "本次课程数据已读取，但本地缓存未更新。重启后可能显示此前缓存。"
    }

    fun fetchAll(force: Boolean = false): List<AssignmentDeadlineItem> {
        val normalizedCredentials = normalizedCredentials()
        val credentialKey = credentialKey(normalizedCredentials)
        val now = elapsedRealtime()
        val cached = synchronized(stateLock) {
            if (force) null else {
                val partial = partialAssignments?.takeIf { it.credentialKey == credentialKey }
                if (partial != null) partial.fetched.items.takeIf { now - partial.fetchedAtElapsed in 0 until PARTIAL_LIFETIME_MS }
                else cachedAssignments?.takeIf {
                    it.credentialKey == credentialKey && now - it.fetchedAtElapsed in 0 until CACHE_LIFETIME_MS
                }?.items
            }
        }
        return cached ?: fetchAllSingleFlight(normalizedCredentials, force)
    }

    fun reset(clearHistory: Boolean = false) {
        sessions.clear()
        val invalidated = synchronized(stateLock) {
            revision.incrementAndGet()
            cachedAssignments = null
            partialAssignments = null
            if (clearHistory) assignmentsCleared?.invoke()
            cachedCourseRecords = null
            hydratedScope = null; hydratedCredentialKey = null; cachePersistenceWarning = null
            courseFlight?.result?.completeExceptionally(DailyInfoClientException("课程请求已失效。"))
            courseFlight = null
            inFlightFetches.values.toList().also { inFlightFetches.clear() }
        }
        invalidated.forEach {
            it.result.completeExceptionally(DailyInfoClientException("作业请求已失效。"))
        }
    }

    private fun fetchAllSingleFlight(
        credentials: Credentials,
        force: Boolean,
    ): List<AssignmentDeadlineItem> {
        val credentialKey = credentialKey(credentials)
        val selection = synchronized(stateLock) {
            val currentRevision = revision.get()
            val existing = inFlightFetches[credentialKey]
            if (existing != null &&
                existing.credentialKey == credentialKey &&
                existing.revision == currentRevision
            ) {
                existing to false
            } else {
                InFlightFetch(
                    credentialKey = credentialKey,
                    revision = currentRevision,
                    result = CompletableFuture(),
                    startedAtElapsed = elapsedRealtime(),
                ).also { inFlightFetches[credentialKey] = it } to true
            }
        }
        val flight = selection.first
        flightSelectionObserver?.invoke(selection.second)
        if (selection.second) {
            try {
                val fetched = fetchAllOverride?.invoke(credentials)?.let { AssignmentFetch(it) }
                    ?: fetchAll(credentials, force, flight.revision, flight.startedAtElapsed)
                val publishedItems = synchronized(stateLock) {
                    val current = revision.get() == flight.revision &&
                        inFlightFetches[credentialKey]?.result === flight.result &&
                        (scopeProvider == null || scopeProvider.invoke() == credentials.cacheScope) &&
                        loadCredentials()?.let(::credentialKey) == credentialKey
                    val items = if (!current) null else if (fetched.complete) {
                        partialAssignments = null
                        cachedAssignments = CachedAssignments(credentialKey, elapsedRealtime(), fetched.items)
                        credentials.cacheScope?.let { assignmentPublication?.invoke(it, fetched.items, false) }
                        fetched.items
                    } else {
                        val failedIDs = fetched.failedCourses.mapTo(hashSetOf(), TeachingCloudCourse::id)
                        val old = partialAssignments?.takeIf { it.credentialKey == credentialKey }?.fetched?.items
                            ?: cachedAssignments?.takeIf { it.credentialKey == credentialKey }?.items.orEmpty()
                        val freshIDs = fetched.items.mapTo(hashSetOf()) { it.courseID to it.id }
                        val retained = old.filter {
                            (it.courseID in failedIDs || (it.courseID == null && fetched.missingHome)) &&
                                (it.courseID to it.id) !in freshIDs
                        }.map { it.copy(status = null) }
                        val partial = fetched.copy(items = merge(fetched.items + retained, matchUnscoped = failedIDs.isEmpty()))
                        partialAssignments = PartialAssignments(credentialKey, elapsedRealtime(), partial)
                        partial.items
                    }
                    if (inFlightFetches[credentialKey]?.result === flight.result) {
                        inFlightFetches.remove(credentialKey)
                    }
                    items
                }
                if (publishedItems != null) {
                    if (fetched.complete) persistBusinessCache(credentials, flight.revision)
                    flight.result.complete(publishedItems)
                } else {
                    flight.result.completeExceptionally(
                        DailyInfoClientException("作业请求已失效。"),
                    )
                }
            } catch (error: Exception) {
                synchronized(stateLock) {
                    if (inFlightFetches[credentialKey]?.result === flight.result) {
                        inFlightFetches.remove(credentialKey)
                    }
                }
                flight.result.completeExceptionally(error)
            }
        }
        return try {
            flight.result.get()
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            throw DailyInfoClientException("作业请求已中断。", error)
        } catch (error: ExecutionException) {
            throw (error.cause as? Exception)
                ?: DailyInfoClientException("作业请求失败。", error)
        }
    }

    // Cache identity follows the effective cloud credential, including same-account
    // password edits. Keep only a digest as the map key and never persist it.
    private fun credentialKey(credentials: Credentials): String {
        val account = credentials.account.trim()
        val payload = "${account.length}:$account${credentials.effectiveTeachingCloudPassword}"
            .toByteArray(StandardCharsets.UTF_8)
        return try {
            MessageDigest.getInstance("SHA-256").digest(payload)
                .joinToString("") { "%02x".format(it.toInt() and 0xff) }
        } finally {
            payload.fill(0)
        }
    }

    private fun fetchAll(credentials: Credentials, force: Boolean, requestRevision: Long, startedAtElapsed: Long): AssignmentFetch = sessions.perform(
        credentialKey(credentials),
        login = { authenticateOverride?.invoke(credentials) ?: authenticate(credentials) },
        expiresSession = ::isSessionExpiry,
    ) { authenticated ->
        fetchAuthenticatedOverride?.invoke(authenticated)?.let { AssignmentFetch(it) }
            ?: fetchAllOnce(authenticated, credentials, force, requestRevision, startedAtElapsed)
    }

    private fun fetchAllOnce(authenticated: AuthenticatedSession, credentials: Credentials, force: Boolean,
        requestRevision: Long, startedAtElapsed: Long): AssignmentFetch {
        val courses = fetchCoursesSingleFlight(credentials, authenticated, force, requestRevision, startedAtElapsed)
        val allItems = mutableListOf<AssignmentDeadlineItem>()
        val failedCourses = mutableListOf<TeachingCloudCourse>()
        var successfulCourseRequests = 0
        var firstCourseError: Exception? = null
        courses.forEach { course ->
            if (allItems.size >= MAXIMUM_ASSIGNMENTS) {
                failedCourses += course
                return@forEach
            }
            val body = JSONObject()
                .put("siteId", course.id)
                .put("userId", authenticated.userID)
                .put("keyword", "")
                .put("chapterId", "")
                .put("nodeId", "")
                .put("current", 1)
                .put("size", 9999)
                .put("studentAssignmentStatus", "")
                .put("status", "")
                .put("sortColumn", "")
                .put("sortType", "")
            try {
                val root = apiPost(
                    "/ykt-site/work/student/list",
                    body,
                    authenticated,
                )
                val items = AssignmentDeadlineResponseParser.parseAll(root, course.name, course.id, requireRecords = true)
                if (allItems.size + items.size > MAXIMUM_ASSIGNMENTS) failedCourses += course
                allItems += items.take(MAXIMUM_ASSIGNMENTS - allItems.size)
                successfulCourseRequests += 1
            } catch (error: Exception) {
                if (isSessionExpiry(error)) throw error
                failedCourses += course
                if (firstCourseError == null) firstCourseError = error
            }
        }
        if (courses.isNotEmpty() && successfulCourseRequests == 0) {
            throw firstCourseError
                ?: DailyInfoClientException("教学云平台课程作业接口暂时不可用。")
        }

        val home = try {
            val root =
            apiGet(
                "/ykt-site/site/student/undone",
                mapOf("userId" to authenticated.userID),
                authenticated,
            )
            AssignmentDeadlineResponseParser.parseAll(root, null, requireRecords = true)
        } catch (error: Exception) {
            if (isSessionExpiry(error)) throw error
            null
        }
        val merged = merge(allItems + home.orEmpty(), matchUnscoped = failedCourses.isEmpty())
        return AssignmentFetch(merged.take(MAXIMUM_ASSIGNMENTS), failedCourses, home == null || merged.size > MAXIMUM_ASSIGNMENTS)
    }

    private fun fetchCoursesSingleFlight(credentials: Credentials, authenticated: AuthenticatedSession,
        force: Boolean, requestRevision: Long, startedAtElapsed: Long): List<TeachingCloudCourse> {
        val key = credentialKey(credentials)
        val selection = synchronized(stateLock) {
            check(revision.get() == requestRevision) { "课程请求已失效。" }
            cachedCourseRecords?.takeIf { (!force || it.fetchedAtElapsed >= startedAtElapsed) && it.credentialKey == key &&
                elapsedRealtime() - it.fetchedAtElapsed in 0 until CACHE_LIFETIME_MS }?.let { return it.courses }
            val existing = courseFlight?.takeIf { it.credentialKey == key && it.revision == revision.get() }
            if (existing != null) existing to false else CourseFlight(key, revision.get(), CompletableFuture())
                .also { courseFlight = it } to true
        }
        val flight = selection.first
        if (selection.second) {
            try {
                val courses = courseRecords(apiGet("/ykt-site/site/list/student/current",
                    mapOf("size" to "9999", "current" to "1", "userId" to authenticated.userID, "siteRoleCode" to "2"),
                    authenticated)).take(MAXIMUM_COURSES)
                synchronized(stateLock) {
                    check(flight.revision == revision.get() && courseFlight === flight &&
                        (scopeProvider == null || scopeProvider.invoke() == credentials.cacheScope) &&
                        loadCredentials()?.let(::credentialKey) == key) { "课程请求已失效。" }
                    cachedCourseRecords = CachedCourses(key, elapsedRealtime(), courses)
                }
                persistBusinessCache(credentials, flight.revision)
                flight.result.complete(courses)
            } catch (error: Exception) { flight.result.completeExceptionally(error) }
            finally { synchronized(stateLock) { if (courseFlight === flight) courseFlight = null } }
        }
        return try { flight.result.get() }
        catch (error: InterruptedException) {
            Thread.currentThread().interrupt(); throw DailyInfoClientException("课程请求已中断。", error)
        } catch (error: ExecutionException) {
            throw (error.cause as? Exception) ?: DailyInfoClientException("课程请求失败。", error)
        }
    }

    private fun authenticate(credentials: Credentials): AuthenticatedSession {
        val loginPage = execute(
            URI.create(CAS_LOGIN_URL),
            method = "GET",
            headers = mapOf("Accept" to "text/html"),
            body = null,
            maximumBytes = MAXIMUM_LOGIN_BYTES,
            expectedHost = "auth.bupt.edu.cn",
            acceptedStatus = 200..299,
        )
        val execution = parseExecution(loginPage.body)
            ?: throw DailyInfoClientException("统一认证登录页缺少 execution 参数。")
        val cookies = loginPage.headers.entries
            .filter { it.key.equals("Set-Cookie", ignoreCase = true) }
            .flatMap { it.value }
            .map { it.substringBefore(';').trim() }
            .filter(String::isNotEmpty)
            .joinToString("; ")
        if (cookies.isEmpty() || cookies.toByteArray(StandardCharsets.UTF_8).size > MAXIMUM_COOKIE_BYTES) {
            throw DailyInfoClientException("统一认证未返回有效会话 Cookie。")
        }

        val loginResult = execute(
            URI.create(CAS_LOGIN_URL),
            method = "POST",
            headers = mapOf(
                "Content-Type" to "application/x-www-form-urlencoded",
                "Cookie" to cookies,
                "Referer" to CAS_LOGIN_URL,
            ),
            body = formBody(
                "username" to credentials.account,
                "password" to credentials.password,
                "type" to "username_password",
                "execution" to execution,
                "_eventId" to "submit",
            ),
            maximumBytes = MAXIMUM_LOGIN_BYTES,
            expectedHost = "auth.bupt.edu.cn",
            acceptedStatus = 200..399,
        )
        val location = loginResult.headers.entries
            .firstOrNull { it.key.equals("Location", ignoreCase = true) }
            ?.value?.firstOrNull()
            .orEmpty()
        val ticket = ticketFrom(location)
            ?: throw DailyInfoClientException(
                "统一认证未返回有效票据；请检查账号密码，若官方页面要求验证码请先完成验证。",
            )

        val tokenResult = execute(
            trustedAPIURI("/ykt-basics/oauth/token"),
            method = "POST",
            headers = apiHeaders(null) +
                ("Content-Type" to "application/x-www-form-urlencoded"),
            body = formBody("ticket" to ticket, "grant_type" to "third"),
            maximumBytes = MAXIMUM_TOKEN_BYTES,
            expectedHost = API_HOST,
            acceptedStatus = 200..299,
        )
        val tokenRoot = runCatching { JSONObject(tokenResult.body) }
            .getOrElse { throw DailyInfoClientException("教学云平台令牌接口数据格式不正确。", it) }
        val accessToken = stringValue(tokenRoot.opt("access_token"))
            ?: throw DailyInfoClientException("教学云平台令牌接口未返回访问令牌。")
        val userID = stringValue(tokenRoot.opt("user_id") ?: tokenRoot.opt("userId"))
            ?: throw DailyInfoClientException("教学云平台令牌接口未返回用户标识。")
        val lifetime = SessionExpiryMessage.expirationMillis(tokenRoot.opt("expires_in"))
        return AuthenticatedSession(accessToken, userID,
            lifetime?.let { elapsedRealtime() + it })
    }

    private fun apiGet(
        path: String,
        query: Map<String, String>,
        authenticated: AuthenticatedSession,
    ): JSONObject {
        val queryText = query.entries.joinToString("&") {
            "${encode(it.key)}=${encode(it.value)}"
        }
        return withFetchRetry(sleep, retryUnauthorized = false) {
            apiRequestOverride?.invoke(path, authenticated) ?: apiRoot(
            execute(
                trustedAPIURI("$path?$queryText"),
                method = "GET",
                headers = apiHeaders(authenticated.accessToken),
                body = null,
                maximumBytes = MAXIMUM_API_BYTES,
                expectedHost = API_HOST,
                acceptedStatus = 200..299,
            ),
        )
        }
    }

    private fun apiPost(
        path: String,
        body: JSONObject,
        authenticated: AuthenticatedSession,
    ): JSONObject = withFetchRetry(sleep, retryUnauthorized = false) {
        apiRequestOverride?.invoke(path, authenticated) ?: apiRoot(
        execute(
            trustedAPIURI(path),
            method = "POST",
            headers = apiHeaders(authenticated.accessToken) +
                ("Content-Type" to "application/json"),
            body = body.toString(),
            maximumBytes = MAXIMUM_API_BYTES,
            expectedHost = API_HOST,
            acceptedStatus = 200..299,
        ),
    )
    }

    private fun apiRoot(result: HTTPResult): JSONObject {
        val root = runCatching { JSONObject(result.body) }
            .getOrElse { throw DailyInfoClientException("教学云平台数据接口没有返回有效 JSON。", it) }
        if (root.has("code") && stringValue(root.opt("code")) != "200") {
            throw DailyInfoClientException(
                "教学云平台数据接口返回业务状态 ${stringValue(root.opt("code")) ?: "unknown"}。",
                sessionExpired = stringValue(root.opt("code")) == "401" ||
                    listOf("msg", "message", "error_description").any { SessionExpiryMessage.matches(root.optString(it)) },
            )
        }
        return root
    }

    private fun execute(
        uri: URI,
        method: String,
        headers: Map<String, String>,
        body: String?,
        maximumBytes: Int,
        expectedHost: String,
        acceptedStatus: IntRange,
    ): HTTPResult {
        return CellularAssist.readOnly(method) {
            executeOnRoute(uri, method, headers, body, maximumBytes, expectedHost, acceptedStatus)
        }
    }

    private fun executeOnRoute(uri: URI, method: String, headers: Map<String, String>, body: String?,
        maximumBytes: Int, expectedHost: String, acceptedStatus: IntRange): HTTPResult {
        requireTrustedHTTPS(uri, expectedHost)
        val connection = CellularAssist.openConnection(uri.toURL())
        try {
            connection.requestMethod = method
            connection.connectTimeout = 8_000
            connection.readTimeout = 20_000
            connection.instanceFollowRedirects = false
            connection.setRequestProperty(
                "User-Agent",
                "WhereToStudyNative/${BuildConfig.VERSION_NAME}",
            )
            headers.forEach(connection::setRequestProperty)
            if (body != null) {
                connection.doOutput = true
                val bytes = body.toByteArray(StandardCharsets.UTF_8)
                try {
                    connection.setFixedLengthStreamingMode(bytes.size)
                    connection.outputStream.use { it.write(bytes) }
                } finally {
                    bytes.fill(0)
                }
            }
            val status = connection.responseCode
            if (status in 300..399 && status !in acceptedStatus) {
                throw DailyInfoClientException("教学云平台接口返回了不受信任的重定向。")
            }
            if (status !in acceptedStatus) {
                throw DailyInfoClientException(
                    "教学云平台接口返回 HTTP $status。",
                    httpStatus = status,
                )
            }
            if (connection.contentLengthLong > maximumBytes) {
                throw DailyInfoClientException("教学云平台接口响应过大。")
            }
            val source = when {
                status in 300..399 -> null
                status >= 400 -> connection.errorStream
                else -> connection.inputStream
            }
            val output = ByteArrayOutputStream()
            if (source != null) {
                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                source.use { input ->
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (count == 0) continue
                        if (output.size() + count > maximumBytes) {
                            throw DailyInfoClientException("教学云平台接口响应过大。")
                        }
                        output.write(buffer, 0, count)
                    }
                }
            }
            val headerFields = connection.headerFields.entries
                .filter { it.key != null }
                .associate { it.key to (it.value ?: emptyList()) }
            return HTTPResult(
                status,
                headerFields,
                output.toString(StandardCharsets.UTF_8.name()),
            )
        } finally {
            connection.disconnect()
        }
    }

    private fun apiHeaders(accessToken: String?): Map<String, String> = buildMap {
        put("Accept", "application/json, text/plain, */*")
        put("Authorization", PORTAL_AUTHORIZATION)
        put("Tenant-Id", "000000")
        put("Referer", "$SERVICE_ORIGIN/")
        if (accessToken != null) put("Blade-Auth", accessToken)
    }

    private fun trustedAPIURI(path: String): URI {
        val uri = URI.create(API_ORIGIN).resolve(path)
        requireTrustedHTTPS(uri, API_HOST)
        return uri
    }

    private fun requireTrustedHTTPS(uri: URI, expectedHost: String) {
        val effectivePort = if (uri.port == -1) 443 else uri.port
        if (!uri.scheme.equals("https", ignoreCase = true) ||
            !uri.host.equals(expectedHost, ignoreCase = true) ||
            effectivePort != 443 || uri.userInfo != null
        ) {
            throw DailyInfoClientException("教学云平台接口地址不受信任。")
        }
    }

    private fun courseRecords(root: JSONObject): List<TeachingCloudCourse> {
        val firstData = root.optJSONObject("data") ?: root
        val secondData = firstData.optJSONObject("data") ?: firstData
        val records = secondData.optJSONArray("records")
            ?: throw DailyInfoClientException("教学云平台当前课程接口格式不正确。")
        return (0 until records.length()).mapNotNull { index ->
            val record = records.optJSONObject(index) ?: return@mapNotNull null
            val id = firstValue(record, "id", "siteId", "courseId")
                ?: return@mapNotNull null
            val teachers = record.optJSONArray("teachers")?.let { rows -> (0 until rows.length()).mapNotNull { index ->
                rows.optJSONObject(index)?.let { firstValue(it, "name") }
            }.distinct().take(20) }
            val legacyTeacher = firstValue(record, "teacherName", "teacherNames")
            TeachingCloudCourse(id, firstValue(record, "siteName", "courseName", "siteTitle", "name"),
                teachers?.firstOrNull() ?: legacyTeacher, teachers ?: listOfNotNull(legacyTeacher))
        }.distinctBy(TeachingCloudCourse::id)
    }

    private fun merge(items: List<AssignmentDeadlineItem>, matchUnscoped: Boolean): List<AssignmentDeadlineItem> {
        val coursesByAssignment = if (matchUnscoped) {
            items.filter { it.courseID != null }.groupBy { it.id to it.deadline }
        } else emptyMap()
        val merged = linkedMapOf<Triple<String?, String, String>, AssignmentDeadlineItem>()
        items.forEach { row ->
            val onlyCourseID = if (row.courseID == null)
                coursesByAssignment[row.id to row.deadline]?.mapNotNull { it.courseID }?.distinct()?.singleOrNull()
            else null
            val item = if (onlyCourseID == null) row else row.copy(courseID = onlyCourseID)
            val existing = merged[item.identity]
            merged[item.identity] = if (existing == null) item else existing.copy(
                courseName = existing.courseName ?: item.courseName,
                status = existing.status ?: item.status,
            )
        }
        return merged.values.sortedWith(
            compareBy(
                AssignmentDeadlineItem::deadline,
                { it.courseName.orEmpty() },
                AssignmentDeadlineItem::title,
                AssignmentDeadlineItem::id,
            ),
        )
    }

    private fun firstValue(source: JSONObject, vararg keys: String): String? =
        keys.firstNotNullOfOrNull { stringValue(source.opt(it)) }

    companion object {
        private const val CAS_LOGIN_URL =
            "https://auth.bupt.edu.cn/authserver/login?service=https%3A%2F%2Fucloud.bupt.edu.cn"
        private const val SERVICE_ORIGIN = "https://ucloud.bupt.edu.cn"
        private const val API_ORIGIN = "https://apiucloud.bupt.edu.cn"
        private const val API_HOST = "apiucloud.bupt.edu.cn"
        private const val PORTAL_AUTHORIZATION =
            "Basic  cG9ydGFsOnBvcnRhbF9zZWNyZXQ="
        private const val MAXIMUM_LOGIN_BYTES = 1 * 1024 * 1024
        private const val MAXIMUM_TOKEN_BYTES = 512 * 1024
        private const val MAXIMUM_API_BYTES = 8 * 1024 * 1024
        private const val MAXIMUM_COOKIE_BYTES = 16 * 1024
        private const val MAXIMUM_COURSES = 100
        private const val MAXIMUM_ASSIGNMENTS = 5_000
        private const val PARTIAL_LIFETIME_MS = 30_000L
        private const val CACHE_LIFETIME_MS = 10 * 60 * 1_000L
        private const val MAX_FETCH_ATTEMPTS = 3
        private val RETRY_BACKOFF_MS = longArrayOf(800L, 2_400L)

        // Preserve bounded firewall retries independently of token refresh.
        internal fun <T> withFetchRetry(sleep: (Long) -> Unit, retryUnauthorized: Boolean = true, block: () -> T): T {
            var lastError: Exception? = null
            for (attempt in 0 until MAX_FETCH_ATTEMPTS) {
                if (attempt > 0) {
                    try {
                        sleep(RETRY_BACKOFF_MS[(attempt - 1).coerceAtMost(RETRY_BACKOFF_MS.lastIndex)])
                    } catch (interrupted: InterruptedException) {
                        Thread.currentThread().interrupt()
                        throw DailyInfoClientException("作业请求已中断。", interrupted)
                    }
                }
                try {
                    return block()
                } catch (error: Exception) {
                    lastError = error
                    if (!isTransientFailure(error) || (!retryUnauthorized && isSessionExpiry(error))) {
                        throw if (isSessionExpiry(error)) finalFetchError(error) else error
                    }
                }
            }
            throw finalFetchError(
                lastError ?: DailyInfoClientException("教学云平台课程作业接口暂时不可用。"),
            )
        }

        internal fun isTransientFailure(error: Exception): Boolean {
            if (error is java.io.IOException) return true
            val status = (error as? DailyInfoClientException)?.httpStatus ?: return false
            return status == 401 || status == 408 || status == 423 || status == 429 || status >= 500
        }

        internal fun isSessionExpiry(error: Exception): Boolean =
            (error as? DailyInfoClientException)?.let { it.httpStatus == 401 || it.sessionExpired } == true

        internal fun finalFetchError(error: Exception): Exception {
            val status = (error as? DailyInfoClientException)?.httpStatus
            return when (status) {
                423 -> DailyInfoClientException(
                    "教学云平台接口连续返回 HTTP 423（学校防火墙限流拦截）。请过几分钟再刷新，或切换网络（如移动数据与 Wi-Fi 互换）后重试。",
                    error,
                    status,
                )
                401 -> DailyInfoClientException(
                    "教学云平台接口连续返回 HTTP 401（登录状态未被接受）。请在设置中核对教务账号与教学云平台密码；若统一认证要求验证码，请先在浏览器登录一次后再试。",
                    error,
                    status,
                )
                else -> error
            }
        }

        internal fun parseExecution(html: String): String? {
            val inputRegex = Regex("""<input\b[^>]*>""", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
            val attributeRegex = Regex(
                """\b(name|value)\s*=\s*(?:\"([^\"]*)\"|'([^']*)'|([^\s>]+))""",
                setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL),
            )
            for (inputMatch in inputRegex.findAll(html)) {
                var name: String? = null
                var value: String? = null
                for (attribute in attributeRegex.findAll(inputMatch.value)) {
                    val rawValue = attribute.groupValues.drop(2).firstOrNull(String::isNotEmpty)
                        ?: continue
                    when (attribute.groupValues[1].lowercase()) {
                        "name" -> name = decodeHTMLEntities(rawValue)
                        "value" -> value = decodeHTMLEntities(rawValue)
                    }
                }
                if (name == "execution" && !value.isNullOrEmpty()) return value
            }
            return null
        }

        internal fun ticketFrom(location: String): String? = runCatching {
            val uri = URI.create(SERVICE_ORIGIN).resolve(location)
            val effectivePort = if (uri.port == -1) 443 else uri.port
            if (!uri.scheme.equals("https", ignoreCase = true) ||
                !uri.host.equals("ucloud.bupt.edu.cn", ignoreCase = true) ||
                effectivePort != 443 || uri.userInfo != null
            ) {
                return null
            }
            uri.rawQuery.orEmpty().split('&').firstNotNullOfOrNull { field ->
                val name = URLDecoder.decode(field.substringBefore('='), StandardCharsets.UTF_8.name())
                if (name != "ticket" || !field.contains('=')) return@firstNotNullOfOrNull null
                URLDecoder.decode(field.substringAfter('='), StandardCharsets.UTF_8.name())
                    .takeIf(String::isNotEmpty)
            }
        }.getOrNull()

        private fun formBody(vararg fields: Pair<String, String>): String = fields.joinToString("&") {
            "${encode(it.first)}=${encode(it.second)}"
        }

        private fun encode(value: String): String =
            URLEncoder.encode(value, StandardCharsets.UTF_8.name())

        private fun decodeHTMLEntities(value: String): String = value
            .replace("&quot;", "\"")
            .replace("&#39;", "'")
            .replace("&apos;", "'")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&amp;", "&")

        private fun stringValue(value: Any?): String? = when (value) {
            null, JSONObject.NULL -> null
            is String -> value.trim().takeIf(String::isNotEmpty)
            is Number -> value.toString()
            else -> null
        }

        private fun requireUCloudDate(value: String) {
            if (!Regex("\\d{4}-\\d{2}-\\d{2}").matches(value)) {
                throw DailyInfoClientException("作业日期格式不正确。")
            }
            runCatching {
                val parts = value.split('-').map(String::toInt)
                java.util.GregorianCalendar().apply {
                    isLenient = false
                    clear()
                    set(parts[0], parts[1] - 1, parts[2])
                    timeInMillis
                }
            }.getOrElse { throw DailyInfoClientException("作业日期格式不正确。", it) }
        }
    }
}
