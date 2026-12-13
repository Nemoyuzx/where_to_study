package com.nemoyu.wheretostudy.nativeapp

import android.os.Handler
import android.os.Looper
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.nio.charset.StandardCharsets
import java.text.ParsePosition
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONArray
import org.json.JSONObject

data class AlmanacInfo(
    val date: String,
    val weekday: String,
    val lunarDate: String,
    val ganzhiYear: String,
    val ganzhiMonth: String,
    val ganzhiDay: String,
    val zodiac: String,
    val solarTerm: String?,
    val lunarFestival: String?,
    val solarFestival: String?,
    val yi: String?,
    val ji: String?,
)

enum class PublicDeadlineKind(val wireValue: String, val title: String) {
    COMPETITION("competition", "学科竞赛"),
    CONFERENCE("conference", "学术会议"),
    JOURNAL_SPECIAL_ISSUE("journal_special_issue", "期刊专题"),
    SUMMER_CAMP("summer_camp", "夏令营"),
    HACKATHON("hackathon", "黑客松"),
    PRE_ADMISSION("pre_admission", "预推免"),
    CUSTOM("custom", "自定义日程");

    companion object {
        fun fromWireValue(value: String): PublicDeadlineKind? =
            entries.firstOrNull { it.wireValue == value }
    }
}

enum class PublicDeadlineSource(val wireValue: String, val title: String) {
    CONTEST_DDL("contest_ddl", "Contest DDL"),
    SCHOOL_NOTICE("school_notice", "校内竞赛通知"),
    CUSTOM("custom", "自定义日程");

    companion object {
        fun fromWireValue(value: String): PublicDeadlineSource? =
            entries.firstOrNull { it.wireValue == value }
    }
}

data class PublicDeadlineItem(
    val id: String,
    val name: String,
    val kind: PublicDeadlineKind,
    val source: PublicDeadlineSource,
    val deadline: String,
    val organizer: String?,
    val officialURL: String?,
    val sourceName: String? = null,
    val sourceHomepage: String? = null,
    val categories: List<String> = emptyList(),
    val tags: List<String> = emptyList(),
    val level: String? = null,
    val location: String? = null,
    val description: String? = null,
    val eligibility: String? = null,
    val notes: String? = null,
    val metadataSource: PublicDeadlineMetadataSource? = null,
    val status: String? = null,
    val region: String? = null,
    val mode: String? = null,
    val archived: Boolean = false,
) {
    val favoriteID: String
        get() = listOf(source.wireValue, sourceName.orEmpty(), id, deadline)
            .joinToString("\u001f")
}

data class PublicDeadlineMetadataSource(
    val name: String,
    val url: String?,
    val sourceType: String?,
    val authority: Int?,
)

data class PublicDeadlineSnapshot(
    val date: String,
    val items: List<PublicDeadlineItem>,
    val source: String,
    val usedBackup: Boolean,
)

data class AssignmentDeadlineItem(
    val id: String,
    val title: String,
    val courseName: String?,
    val deadline: String,
    val status: String?,
    val courseID: String? = null,
) {
    internal val identity: Triple<String?, String, String> get() = Triple(courseID, id, deadline)
}

internal fun android.content.Context.partialAssignmentWarning(courses: List<String>): String =
    uiText("部分作业未能刷新，已保留可用结果。") + if (courses.isEmpty()) "" else
        "\n" + uiText("未刷新的教学班") + " · " + courses.joinToString("、")

internal object CalendarDailyInfoSources {
    const val uapiOrigin = "https://uapis.cn"
    const val timelessOrigin = "https://api.timelessq.com"
    const val deadlinePrimary =
        "https://nemoyuzx.github.io/contest-ddl/data/competitions.json"
    const val deadlinePrimaryPage = "https://nemoyuzx.github.io/contest-ddl/"
    const val deadlineMirror = "https://where-to-study.cn/contest-ddl/data/competitions.json"
    const val deadlineBackup = "https://where-to-study.cn/api/contest-events"
    const val schoolContestNotices = "https://where-to-study.cn/api/contest-notices"
    const val shuttleBus = "https://where-to-study.cn/api/shuttle-bus"
    const val assignments =
        "https://ucloud.bupt.edu.cn/uclass/course.html#/student/studentAssignmentListPage?ind=3"
    const val smallPayloadLimit = 128 * 1024
    const val deadlinePayloadLimit = 2 * 1024 * 1024
    const val contestPayloadLimit = 4 * 1024 * 1024
    const val shuttlePayloadLimit = 8 * 1024 * 1024
}

internal object AlmanacResponseParser {
    fun parseBase(payload: String, requestedDate: String): AlmanacInfo {
        requireContractDate(requestedDate, "黄历")
        val source = try {
            JSONObject(payload)
        } catch (error: Exception) {
            throw DailyInfoClientException("黄历数据格式不正确。", error)
        }
        val datetime = requiredString(source, "datetime", "黄历数据格式不正确。")
        if (!datetime.startsWith(requestedDate)) {
            throw DailyInfoClientException("黄历数据日期不一致。")
        }
        return AlmanacInfo(
            date = requestedDate,
            weekday = requiredString(source, "weekday_cn", "黄历数据格式不正确。"),
            lunarDate = requiredString(source, "lunar_month_cn", "黄历数据格式不正确。") +
                requiredString(source, "lunar_day_cn", "黄历数据格式不正确。"),
            ganzhiYear = requiredString(source, "ganzhi_year", "黄历数据格式不正确。"),
            ganzhiMonth = requiredString(source, "ganzhi_month", "黄历数据格式不正确。"),
            ganzhiDay = requiredString(source, "ganzhi_day", "黄历数据格式不正确。"),
            zodiac = requiredString(source, "zodiac", "黄历数据格式不正确。"),
            solarTerm = optionalString(source, "solar_term"),
            lunarFestival = optionalString(source, "lunar_festival"),
            solarFestival = optionalString(source, "solar_festival"),
            yi = null,
            ji = null,
        )
    }

    fun parseAdvice(payload: String, requestedDate: String): Pair<String, String> {
        val requested = requireContractDate(requestedDate, "宜忌")
        val source = try {
            JSONObject(payload)
        } catch (error: Exception) {
            throw DailyInfoClientException("宜忌数据格式不正确。", error)
        }
        if (source.optInt("errno", -1) != 0) {
            throw DailyInfoClientException(
                optionalString(source, "errmsg") ?: "宜忌接口返回错误。",
            )
        }
        val data = source.optJSONObject("data")
            ?: throw DailyInfoClientException("宜忌数据格式不正确。")
        if (data.optInt("year") != requested.get(Calendar.YEAR) ||
            data.optInt("month") != requested.get(Calendar.MONTH) + 1 ||
            data.optInt("day") != requested.get(Calendar.DAY_OF_MONTH)
        ) {
            throw DailyInfoClientException("宜忌数据日期不一致。")
        }
        val almanac = data.optJSONObject("almanac")
            ?: throw DailyInfoClientException("宜忌数据格式不正确。")
        return requiredString(almanac, "yi", "宜忌数据格式不正确。") to
            requiredString(almanac, "ji", "宜忌数据格式不正确。")
    }
}

internal object PublicDeadlineResponseParser {
    private val rfc3339 = Regex(
        "^\\d{4}-\\d{2}-\\d{2}T(?:[01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d" +
            "(?:\\.\\d+)?(?:Z|[+-](?:[01]\\d|2[0-3]):[0-5]\\d)$",
    )

    fun parse(payload: String, requestedDate: String): List<PublicDeadlineItem> {
        requireContractDate(requestedDate, "DDL")
        return parseIndex(payload)[requestedDate].orEmpty()
    }

    fun parseIndex(payload: String): Map<String, List<PublicDeadlineItem>> {
        val root: Any = try {
            val trimmed = payload.trimStart()
            if (trimmed.startsWith("[")) JSONArray(payload) else JSONObject(payload)
        } catch (error: Exception) {
            throw DailyInfoClientException("DDL 数据格式不正确。", error)
        }
        val records = extractRecords(root)
        val indexed = linkedMapOf<String, MutableList<PublicDeadlineItem>>()
        for (index in 0 until records.length()) {
            val record = records.optJSONObject(index) ?: continue
            val kind = PublicDeadlineKind.fromWireValue(
                firstString(record, "event_type", "eventType", "type")
                    ?: continue,
            ) ?: continue
            val id = firstString(record, "id", "event_id", "eventId")
                ?: continue
            val name = firstString(record, "name", "title", "event_name")
                ?: continue
            val deadline = firstString(
                record,
                "primary_deadline",
                "primaryDeadline",
                "deadline",
                "end_time",
            ) ?: continue
            if (!rfc3339.matches(deadline)) continue
            val date = deadline.take(10)
            if (runCatching { requireContractDate(date, "DDL") }.isFailure) continue
            val items = indexed.getOrPut(date) { mutableListOf() }
            if (items.size >= 100) continue
            val officialURL = firstString(record, "official_url", "officialUrl", "url")
                ?.takeIf(::isTrustedOfficialURL)
            items += PublicDeadlineItem(
                id = id,
                name = name,
                kind = kind,
                source = PublicDeadlineSource.CONTEST_DDL,
                deadline = deadline,
                organizer = firstString(record, "organizer", "host"),
                officialURL = officialURL,
                categories = stringArray(record, "categories"),
                tags = stringArray(record, "tags"),
                level = boundedString(record, "level", 120),
                location = boundedString(record, "location", 240),
                description = boundedString(record, "description", 4_000),
                eligibility = boundedString(record, "eligibility", 500),
                notes = boundedString(record, "notes", 4_000),
                metadataSource = metadataSource(record.opt("source")),
                status = boundedString(record, "status", 80),
                region = boundedString(record, "region", 80),
                mode = boundedString(record, "mode", 80),
                archived = record.opt("archived") as? Boolean ?: false,
            )
        }
        return indexed.mapValues { (_, items) ->
            items.sortedWith(compareBy(PublicDeadlineItem::deadline, PublicDeadlineItem::name))
        }
    }

    fun parseSchoolNotices(payload: String, requestedDate: String): List<PublicDeadlineItem> {
        requireContractDate(requestedDate, "DDL")
        return parseSchoolNoticesIndex(payload)[requestedDate].orEmpty()
    }

    fun parseSchoolNoticesIndex(payload: String): Map<String, List<PublicDeadlineItem>> {
        val source = try {
            JSONObject(payload)
        } catch (error: Exception) {
            throw DailyInfoClientException("校内竞赛通知格式不正确。", error)
        }
        val records = source.optJSONArray("items") ?: JSONArray()
        val indexed = linkedMapOf<String, MutableList<PublicDeadlineItem>>()
        for (recordIndex in 0 until records.length()) {
            val record = records.optJSONObject(recordIndex) ?: continue
            val id = firstString(record, "id", "source_id") ?: continue
            val name = firstString(record, "name", "title") ?: continue
            val sourceName = firstString(record, "source")
                ?: "北京邮电大学教学云平台"
            val officialURL = firstString(record, "source_url")
                ?.takeIf(::isTrustedOfficialURL)
            val sourceDeadlines = record.optJSONArray("deadlines")
            val deadlines = if (sourceDeadlines == null || sourceDeadlines.length() == 0) {
                val primary = firstString(record, "primary_deadline") ?: continue
                JSONArray().put(JSONObject().apply {
                    put("date", primary)
                    put(
                        "label",
                        firstString(record, "primary_deadline_label") ?: "截止时间",
                    )
                })
            } else sourceDeadlines
            for (deadlineIndex in 0 until deadlines.length()) {
                val deadlineRecord = deadlines.optJSONObject(deadlineIndex) ?: continue
                val deadline = firstString(deadlineRecord, "date") ?: continue
                if (!rfc3339.matches(deadline)) continue
                val date = deadline.take(10)
                if (runCatching { requireContractDate(date, "DDL") }.isFailure) continue
                val items = indexed.getOrPut(date) { mutableListOf() }
                if (items.size >= 100) continue
                val label = firstString(deadlineRecord, "label") ?: "截止时间"
                items += PublicDeadlineItem(
                    id = "school:$id:$deadlineIndex",
                    name = name,
                    kind = PublicDeadlineKind.COMPETITION,
                    source = PublicDeadlineSource.SCHOOL_NOTICE,
                    deadline = deadline,
                    organizer = "$sourceName · $label",
                    officialURL = officialURL,
                    sourceName = sourceName,
                    sourceHomepage = officialURL,
                    categories = listOf("校内竞赛通知"),
                )
            }
        }
        return indexed.mapValues { (_, items) ->
            items.sortedWith(compareBy(PublicDeadlineItem::deadline, PublicDeadlineItem::name))
        }
    }

    fun merge(vararg groups: List<PublicDeadlineItem>): List<PublicDeadlineItem> {
        val unique = linkedMapOf<String, PublicDeadlineItem>()
        groups.forEach { group ->
            group.forEach { item ->
                unique.putIfAbsent(item.favoriteID, item)
            }
        }
        return unique.values
            .sortedWith(compareBy(PublicDeadlineItem::deadline, PublicDeadlineItem::name))
            .take(100)
    }

    fun mergeAll(vararg groups: List<PublicDeadlineItem>): List<PublicDeadlineItem> {
        val unique = linkedMapOf<String, PublicDeadlineItem>()
        groups.forEach { group ->
            group.forEach { item -> unique.putIfAbsent(item.favoriteID, item) }
        }
        return unique.values
            .sortedWith(compareBy(PublicDeadlineItem::deadline, PublicDeadlineItem::name))
            .take(5_000)
    }

    private fun extractRecords(root: Any): JSONArray {
        if (root is JSONArray) return root
        val source = root as? JSONObject ?: return JSONArray()
        listOf("items", "records", "data").forEach { key ->
            when (val value = source.opt(key)) {
                is JSONArray -> return value
                is JSONObject -> {
                    value.optJSONArray("items")?.let { return it }
                    value.optJSONArray("records")?.let { return it }
                }
            }
        }
        return JSONArray()
    }

    private fun isTrustedOfficialURL(value: String): Boolean = runCatching {
        val uri = URI.create(value)
        uri.scheme.equals("https", ignoreCase = true) &&
            !uri.host.isNullOrBlank() && uri.userInfo == null
    }.getOrDefault(false)

    private fun stringArray(source: JSONObject, key: String, maximum: Int = 40): List<String> {
        val values = source.optJSONArray(key) ?: return emptyList()
        return buildList {
            for (index in 0 until minOf(values.length(), maximum)) {
                val value = values.optString(index).trim()
                if (value.isNotEmpty() && value.length <= 120 && value !in this) add(value)
            }
        }
    }

    private fun boundedString(source: JSONObject, key: String, maximum: Int): String? =
        (source.opt(key) as? String)?.trim()
            ?.takeIf { it.isNotEmpty() && it.length <= maximum }

    private fun metadataSource(value: Any?): PublicDeadlineMetadataSource? {
        if (value is String) {
            return value.trim().takeIf { it.isNotEmpty() && it.length <= 120 }
                ?.let { PublicDeadlineMetadataSource(it, null, null, null) }
        }
        val source = value as? JSONObject ?: return null
        val name = boundedString(source, "name", 120) ?: return null
        val rawURL = boundedString(source, "url", 500)
            ?: boundedString(source, "homepage", 500)
        val authority = (source.opt("authority") as? Number)?.toInt()
            ?.takeIf { it in 0..100 }
        return PublicDeadlineMetadataSource(
            name = name,
            url = rawURL?.takeIf(::isTrustedOfficialURL),
            sourceType = boundedString(source, "source_type", 80)
                ?: boundedString(source, "sourceType", 80),
            authority = authority,
        )
    }
}

internal object ContestFeedMetadata {
    private val timestamp = Regex(
        "^(\\d{4}-\\d{2}-\\d{2}T(?:[01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d)" +
            "(?:\\.(\\d+))?(Z|[+-](?:[01]\\d|2[0-3]):[0-5]\\d)$",
    )

    fun generatedAtMillis(payload: String): Long {
        val root = try {
            JSONObject(payload)
        } catch (error: Exception) {
            throw DailyInfoClientException("Contest DDL 数据格式不正确。", error)
        }
        val records = root.optJSONArray("items")
        if (root.optString("schema_version") != "1.4" ||
            root.optString("timezone") != "Asia/Shanghai" ||
            records == null || records.length() > 5_000
        ) {
            throw DailyInfoClientException("Contest DDL 数据结构不正确。")
        }
        val parts = timestamp.matchEntire(root.optString("generated_at"))
            ?: throw DailyInfoClientException("Contest DDL 更新时间格式不正确。")
        val wholeSecond = parts.groupValues[1] + parts.groupValues[3]
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).apply {
            isLenient = false
        }
        val position = ParsePosition(0)
        val date = format.parse(wholeSecond, position)
            ?: throw DailyInfoClientException("Contest DDL 更新时间格式不正确。")
        if (position.index != wholeSecond.length) {
            throw DailyInfoClientException("Contest DDL 更新时间格式不正确。")
        }
        val milliseconds = parts.groupValues[2].padEnd(3, '0').take(3)
            .toLongOrNull() ?: 0L
        return date.time + milliseconds
    }
}

internal object AssignmentDeadlineResponseParser {
    fun parse(payload: String, requestedDate: String): List<AssignmentDeadlineItem> {
        requireContractDate(requestedDate, "作业")
        val source = try {
            JSONObject(payload)
        } catch (error: Exception) {
            throw DailyInfoClientException("作业数据格式不正确。", error)
        }
        return parseAll(source, null)
            .filter { it.deadline.startsWith(requestedDate) }
            .sortedWith(compareBy(AssignmentDeadlineItem::deadline, AssignmentDeadlineItem::title))
    }

    fun parseAll(
        source: JSONObject,
        courseNameOverride: String?,
        courseIDOverride: String? = null,
        requireRecords: Boolean = false,
    ): List<AssignmentDeadlineItem> {
        val firstData = source.optJSONObject("data") ?: source
        val secondData = firstData.optJSONObject("data") ?: firstData
        val records = secondData.optJSONArray("records")
            ?: secondData.optJSONArray("undoneList")
            ?: if (requireRecords) throw DailyInfoClientException("作业数据格式不正确。") else JSONArray()
        return (0 until records.length()).mapNotNull { index ->
            val item = records.optJSONObject(index) ?: return@mapNotNull null
            if (item.has("type") && item.optInt("type", -1) !in listOf(3, 5)) {
                return@mapNotNull null
            }
            val deadline = firstString(item, "assignmentEndTime", "endTime")
                ?.let(CalendarCourseworkProjection::normalizedTimestamp) ?: return@mapNotNull null
            val id = firstString(item, "id", "assignmentId", "activityId")
                ?: return@mapNotNull null
            val title = firstString(item, "assignmentTitle", "activityName", "title")
                ?: return@mapNotNull null
            AssignmentDeadlineItem(
                id = id,
                title = title,
                courseName = firstString(item, "siteName", "courseName", "siteTitle")
                    ?: courseNameOverride?.trim()?.takeIf(String::isNotEmpty),
                deadline = deadline,
                status = when (item.optInt("assignmentStatus", Int.MIN_VALUE)) {
                    99 -> "未提交"
                    0 -> "已提交"
                    1 -> "已批改"
                    2 -> "已驳回"
                    else -> optionalString(item, "assignmentStatus")
                },
                courseID = courseIDOverride ?: firstString(item, "siteId", "courseId"),
            )
        }
    }

}

class CalendarDailyInfoClient internal constructor(
    private val fetchPublicJson: (URI, String, String, Int) -> String =
        { uri, scheme, host, maximumBytes ->
            FixedPublicJsonTransport.fetch(uri, scheme, host, maximumBytes)
        },
    private val elapsedRealtimeMillis: () -> Long = { System.nanoTime() / 1_000_000L },
    private val parseContestIndex: (String) -> Map<String, List<PublicDeadlineItem>> =
        PublicDeadlineResponseParser::parseIndex,
    private val parseSchoolIndex: (String) -> Map<String, List<PublicDeadlineItem>> =
        PublicDeadlineResponseParser::parseSchoolNoticesIndex,
    private val fetchCustomJson: (URI, Int) -> String = CustomDeadlineFeedTransport::fetch,
    private val parseCustomFeed: (String, String) -> ParsedCustomDeadlineFeed =
        CustomDeadlineFeedParser::parse,
) {
    private data class ContestIndexSelection(
        val itemsByDate: Map<String, List<PublicDeadlineItem>>,
        val source: String,
        val usedBackup: Boolean,
        val generatedAtMillis: Long,
    )

    private data class DeadlineFeed(
        val contestItemsByDate: Map<String, List<PublicDeadlineItem>>?,
        val contestSource: String,
        val contestUsedBackup: Boolean,
        val contestError: Throwable?,
        val schoolItemsByDate: Map<String, List<PublicDeadlineItem>>?,
        val schoolError: Throwable?,
        val fetchedAtMillis: Long,
    )

    private data class CustomFeedCacheEntry(
        val sourceURL: String,
        val feed: ParsedCustomDeadlineFeed,
        val fetchedAtMillis: Long,
    )

    @Volatile
    private var cachedDeadlineFeed: DeadlineFeed? = null
    @Volatile
    private var cachedCustomFeed: CustomFeedCacheEntry? = null

    fun fetchAlmanac(date: String): AlmanacInfo {
        val target = requireContractDate(date, "黄历")
        target.set(Calendar.HOUR_OF_DAY, 12)
        val timestamp = target.timeInMillis / 1_000L
        val basePayload = fetchPublicJson(
            URI.create(
                "${CalendarDailyInfoSources.uapiOrigin}/api/v1/misc/lunartime" +
                    "?ts=$timestamp&timezone=Asia/Shanghai",
            ),
            "https",
            "uapis.cn",
            CalendarDailyInfoSources.smallPayloadLimit,
        )
        val base = AlmanacResponseParser.parseBase(basePayload, date)
        return runCatching {
            val advicePayload = fetchPublicJson(
                URI.create("${CalendarDailyInfoSources.timelessOrigin}/time?datetime=$date"),
                "https",
                "api.timelessq.com",
                CalendarDailyInfoSources.smallPayloadLimit,
            )
            val advice = AlmanacResponseParser.parseAdvice(advicePayload, date)
            base.copy(yi = advice.first, ji = advice.second)
        }.getOrDefault(base)
    }

    fun fetchDeadlines(
        date: String,
        forceRemote: Boolean = false,
        includeBuiltIn: Boolean = true,
        customSourceURL: String? = null,
    ): PublicDeadlineSnapshot {
        requireContractDate(date, "DDL")
        return combinedDeadlineSnapshot(
            date = date,
            forceRemote = forceRemote,
            refreshStaleBuiltInCache = false,
            includeBuiltIn = includeBuiltIn,
            customSourceURL = customSourceURL,
        )
    }

    /**
     * Refreshes the shared full-feed at most once per five minutes. Calendar
     * page changes keep using [fetchDeadlines], which filters an existing feed
     * locally even after that window has elapsed; only an explicit warm-up (or
     * retry) is allowed to refresh the network payload.
     */
    fun prewarmDeadlines(
        date: String,
        forceRemote: Boolean = false,
        includeBuiltIn: Boolean = true,
        customSourceURL: String? = null,
    ): PublicDeadlineSnapshot {
        requireContractDate(date, "DDL")
        return combinedDeadlineSnapshot(
            date = date,
            forceRemote = forceRemote,
            refreshStaleBuiltInCache = true,
            includeBuiltIn = includeBuiltIn,
            customSourceURL = customSourceURL,
        )
    }

    fun validateCustomFeed(sourceURL: String): CustomDeadlineFeedMetadata =
        customDeadlineFeed(
            sourceURL,
            forceRemote = false,
            refreshStaleCache = true,
        ).metadata

    fun fetchCustomDeadlines(
        dates: List<String>,
        sourceURL: String,
        forceRemote: Boolean = false,
    ): Map<String, PublicDeadlineSnapshot> {
        val normalizedDates = dates.distinct().sorted()
        if (normalizedDates.size > CustomDeadlineFeedParser.maximumCalendarRangeDays ||
            normalizedDates.any { date ->
                runCatching { requireContractDate(date, "自定义日程") }.isFailure
            }
        ) {
            throw DailyInfoClientException("自定义日程查询范围不正确或超过 370 天。")
        }
        val feed = customDeadlineFeed(
            sourceURL,
            forceRemote,
            refreshStaleCache = true,
        )
        return normalizedDates.associateWith { date ->
            PublicDeadlineSnapshot(
                date = date,
                items = feed.itemsByDate[date].orEmpty(),
                source = feed.sourceURL,
                usedBackup = false,
            )
        }
    }

    /**
     * Returns the complete built-in public-event and campus-notice feed. The
     * result deliberately excludes UCloud assignments and custom feeds. It
     * shares [deadlineFeed] with the teaching calendar, so opening or filtering
     * the query page never starts a second network request.
     */
    fun fetchImportantEvents(
        forceRemote: Boolean = false,
        refreshStaleCache: Boolean = true,
    ): List<PublicDeadlineItem> {
        val feed = deadlineFeed(forceRemote, refreshStaleCache)
        if (feed.contestItemsByDate == null && feed.schoolItemsByDate == null) {
            throw DailyInfoClientException("重要事件数据暂时不可用。")
        }
        return PublicDeadlineResponseParser.mergeAll(
            feed.contestItemsByDate?.values?.flatten().orEmpty(),
            feed.schoolItemsByDate?.values?.flatten().orEmpty(),
        )
    }

    private fun combinedDeadlineSnapshot(
        date: String,
        forceRemote: Boolean,
        refreshStaleBuiltInCache: Boolean,
        includeBuiltIn: Boolean,
        customSourceURL: String?,
    ): PublicDeadlineSnapshot {
        val normalizedCustomURL = customSourceURL?.trim()?.takeIf(String::isNotEmpty)
        val builtInResult: Result<PublicDeadlineSnapshot?> = if (includeBuiltIn) {
            runCatching {
                snapshotFromFeed(
                    date,
                    deadlineFeed(forceRemote, refreshStaleBuiltInCache),
                )
            }
        } else {
            Result.success(null)
        }
        val customResult: Result<ParsedCustomDeadlineFeed?> = if (normalizedCustomURL != null) {
            runCatching {
                customDeadlineFeed(
                    normalizedCustomURL,
                    forceRemote,
                    refreshStaleCache = refreshStaleBuiltInCache,
                )
            }
        } else {
            Result.success(null)
        }
        if (includeBuiltIn && builtInResult.isFailure &&
            normalizedCustomURL != null && customResult.isFailure
        ) {
            throw DailyInfoClientException(
                "内置 DDL 不可用（${builtInResult.exceptionOrNull()?.message}）；" +
                    "自定义日程也不可用（${customResult.exceptionOrNull()?.message}）。",
                customResult.exceptionOrNull(),
            )
        }
        if (includeBuiltIn && builtInResult.isFailure && normalizedCustomURL == null) {
            throw builtInResult.exceptionOrNull() ?: DailyInfoClientException("DDL 获取失败。")
        }
        if (!includeBuiltIn && normalizedCustomURL != null && customResult.isFailure) {
            throw customResult.exceptionOrNull() ?: DailyInfoClientException("自定义日程获取失败。")
        }
        val builtIn = builtInResult.getOrNull()
        val custom = customResult.getOrNull()
        return PublicDeadlineSnapshot(
            date = date,
            items = PublicDeadlineResponseParser.merge(
                builtIn?.items.orEmpty(),
                custom?.itemsByDate?.get(date).orEmpty(),
            ),
            source = builtIn?.source ?: custom?.sourceURL.orEmpty(),
            usedBackup = builtIn?.usedBackup == true,
        )
    }

    @Synchronized
    private fun customDeadlineFeed(
        sourceURL: String,
        forceRemote: Boolean,
        refreshStaleCache: Boolean,
    ): ParsedCustomDeadlineFeed {
        val uri = CustomDeadlineFeedURLValidator.validatedURI(sourceURL)
        val normalizedURL = uri.toString()
        val nowMillis = elapsedRealtimeMillis()
        cachedCustomFeed?.takeIf { entry ->
            !forceRemote && entry.sourceURL == normalizedURL &&
                (!refreshStaleCache ||
                    nowMillis - entry.fetchedAtMillis in 0 until CUSTOM_FEED_CACHE_MILLIS)
        }?.let { return it.feed }
        val payload = fetchCustomJson(uri, CalendarDailyInfoSources.deadlinePayloadLimit)
        val feed = parseCustomFeed(payload, normalizedURL)
        cachedCustomFeed = CustomFeedCacheEntry(normalizedURL, feed, nowMillis)
        return feed
    }

    private fun snapshotFromFeed(
        date: String,
        feed: DeadlineFeed,
    ): PublicDeadlineSnapshot {
        val contest = feed.contestItemsByDate?.let { itemsByDate ->
            PublicDeadlineSnapshot(
                date,
                itemsByDate[date].orEmpty(),
                feed.contestSource,
                feed.contestUsedBackup,
            )
        }
        val schoolItemsByDate = feed.schoolItemsByDate
        val schoolItems = schoolItemsByDate?.get(date).orEmpty()
        if (contest == null && schoolItemsByDate == null) {
            throw DailyInfoClientException(
                "公开活动 DDL 不可用（${feed.contestError?.message}）；" +
                    "校内竞赛通知也不可用（${feed.schoolError?.message}）。",
                feed.schoolError,
            )
        }
        if (contest == null) {
            return PublicDeadlineSnapshot(
                date = date,
                items = schoolItems,
                source = CalendarDailyInfoSources.schoolContestNotices,
                usedBackup = false,
            )
        }
        if (schoolItemsByDate == null) return contest
        return PublicDeadlineSnapshot(
            date = date,
            items = PublicDeadlineResponseParser.merge(contest.items, schoolItems),
            source = contest.source,
            usedBackup = contest.usedBackup,
        )
    }

    @Synchronized
    private fun deadlineFeed(
        forceRemote: Boolean,
        refreshStaleCache: Boolean,
    ): DeadlineFeed {
        val nowMillis = elapsedRealtimeMillis()
        cachedDeadlineFeed?.takeIf {
            !forceRemote && (!refreshStaleCache ||
                nowMillis - it.fetchedAtMillis in 0 until DEADLINE_FEED_CACHE_MILLIS)
        }?.let { return it }
        val primaryResult = runCatching {
            fetchVersionedContest(CalendarDailyInfoSources.deadlinePrimary, "nemoyuzx.github.io", false)
        }
        val mirrorResult = runCatching {
            fetchVersionedContest(CalendarDailyInfoSources.deadlineMirror, "where-to-study.cn", true)
        }
        val contestResult: Result<ContestIndexSelection> = when {
            primaryResult.isSuccess -> {
                val primary = primaryResult.getOrThrow()
                val mirror = mirrorResult.getOrNull()
                Result.success(
                    if (mirror != null && mirror.generatedAtMillis > primary.generatedAtMillis) mirror
                    else primary,
                )
            }
            mirrorResult.isSuccess -> mirrorResult
            else -> runCatching {
                val payload = fetchPublicJson(
                    URI.create(CalendarDailyInfoSources.deadlineBackup),
                    "https",
                    "where-to-study.cn",
                    CalendarDailyInfoSources.contestPayloadLimit,
                )
                val generatedAtMillis = ContestFeedMetadata.generatedAtMillis(payload)
                ContestIndexSelection(
                    parseContestIndex(payload), CalendarDailyInfoSources.deadlineBackup, true,
                    generatedAtMillis,
                )
            }.recoverCatching { backupError ->
                throw DailyInfoClientException(
                    "主 DDL 数据源不可用（${primaryResult.exceptionOrNull()?.message}）；" +
                        "镜像数据源不可用（${mirrorResult.exceptionOrNull()?.message}）；" +
                        "备用数据源也不可用（${backupError.message}）。",
                    backupError,
                )
            }
        }
        val schoolResult = runCatching {
            val payload = fetchPublicJson(
                URI.create(CalendarDailyInfoSources.schoolContestNotices),
                "https",
                "where-to-study.cn",
                CalendarDailyInfoSources.deadlinePayloadLimit,
            )
            parseSchoolIndex(payload)
        }
        if (contestResult.isFailure && schoolResult.isFailure) {
            throw DailyInfoClientException(
                "公开活动 DDL 不可用（${contestResult.exceptionOrNull()?.message}）；" +
                    "校内竞赛通知也不可用（${schoolResult.exceptionOrNull()?.message}）。",
                schoolResult.exceptionOrNull(),
            )
        }
        val contest = contestResult.getOrNull()
        return DeadlineFeed(
            contestItemsByDate = contest?.itemsByDate,
            contestSource = contest?.source ?: CalendarDailyInfoSources.deadlinePrimary,
            contestUsedBackup = contest?.usedBackup ?: false,
            contestError = contestResult.exceptionOrNull(),
            schoolItemsByDate = schoolResult.getOrNull(),
            schoolError = schoolResult.exceptionOrNull(),
            fetchedAtMillis = nowMillis,
        ).also { cachedDeadlineFeed = it }
    }

    private fun fetchVersionedContest(
        source: String,
        host: String,
        usedBackup: Boolean,
    ): ContestIndexSelection {
        val payload = fetchPublicJson(
            URI.create(source), "https", host, CalendarDailyInfoSources.contestPayloadLimit,
        )
        val generatedAtMillis = ContestFeedMetadata.generatedAtMillis(payload)
        return ContestIndexSelection(parseContestIndex(payload), source, usedBackup, generatedAtMillis)
    }

    private companion object {
        const val DEADLINE_FEED_CACHE_MILLIS = 5 * 60 * 1_000L
        const val CUSTOM_FEED_CACHE_MILLIS = 5 * 60 * 1_000L
    }
}

internal object FixedPublicJsonTransport {
    fun fetch(uri: URI, scheme: String, host: String, maximumBytes: Int): String {
        return CellularAssist.readOnly { fetchOnRoute(uri, scheme, host, maximumBytes) }
    }

    private fun fetchOnRoute(uri: URI, scheme: String, host: String, maximumBytes: Int): String {
        val defaultPort = if (scheme == "https") 443 else 80
        val effectivePort = if (uri.port == -1) defaultPort else uri.port
        if (!uri.scheme.equals(scheme, ignoreCase = true) ||
            !uri.host.equals(host, ignoreCase = true) ||
            effectivePort != defaultPort || uri.userInfo != null
        ) {
            throw DailyInfoClientException("公开数据源地址不受信任。")
        }
        val connection = CellularAssist.openConnection(uri.toURL())
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = 10_000
            connection.readTimeout = 15_000
            connection.instanceFollowRedirects = false
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty(
                "User-Agent",
                "WhereToStudyNative/${BuildConfig.VERSION_NAME}",
            )
            val status = connection.responseCode
            if (status in 300..399) {
                throw DailyInfoClientException("公开数据源返回了不受信任的重定向。")
            }
            if (status !in 200..299) {
                throw DailyInfoClientException("公开数据源返回错误，HTTP $status。")
            }
            if (connection.contentLengthLong > maximumBytes) {
                throw DailyInfoClientException("公开数据响应过大。")
            }
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            connection.inputStream.use { input ->
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    if (count == 0) continue
                    if (output.size() + count > maximumBytes) {
                        throw DailyInfoClientException("公开数据响应过大。")
                    }
                    output.write(buffer, 0, count)
                }
            }
            return output.toString(StandardCharsets.UTF_8.name())
        } finally {
            connection.disconnect()
        }
    }
}

internal const val IMPORTANT_EVENTS_CHANGE_KEY = "__important_events__"
internal const val ASSIGNMENTS_CHANGE_KEY = "__assignments__"
internal const val COURSES_CHANGE_KEY = "__courses__"

internal class CalendarDailyInfoRepository(
    private val client: CalendarDailyInfoClient = CalendarDailyInfoClient(),
    private val assignmentClient: UCloudAssignmentClient? = null,
    private val preferences: AppPreferences? = null,
    private val usesSampleData: Boolean = DailyCourseNotificationRuntimeMode.isUiTesting,
    private val beforeAssignmentPublication: (() -> Unit)? = null,
    private val afterAssignmentPublication: (() -> Unit)? = null,
) {
    private val worker = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val almanacByDate = ConcurrentHashMap<String, AlmanacInfo>()
    private val almanacErrors = ConcurrentHashMap<String, String>()
    private val loadingAlmanac = ConcurrentHashMap.newKeySet<String>()
    private val deadlinesByDate = ConcurrentHashMap<String, PublicDeadlineSnapshot>()
    private val deadlineErrors = ConcurrentHashMap<String, String>()
    private val loadingDeadlines = ConcurrentHashMap.newKeySet<String>()
    private val prewarmingDeadlines = AtomicBoolean(false)
    @Volatile
    private var importantEventItems: List<PublicDeadlineItem>? = null
    @Volatile
    private var importantEventFailure: String? = null
    @Volatile
    private var importantEventsFetchedAtMillis: Long = Long.MIN_VALUE
    private val loadingImportantEventItems = AtomicBoolean(false)
    private val assignmentsByDate = ConcurrentHashMap<String, List<AssignmentDeadlineItem>>()
    private val assignmentErrors = ConcurrentHashMap<String, String>()
    private val loadingAssignments = ConcurrentHashMap.newKeySet<String>()
    private val assignmentRevision = AtomicLong(0)
    private val assignmentStateLock = Any()
    @Volatile private var queryAssignmentItems: List<AssignmentDeadlineItem>? = null
    @Volatile private var queryAssignmentError: String? = null
    private val loadingAllAssignments = AtomicBoolean(false)
    @Volatile private var queryCourseItems: List<TeachingCloudCourse>? = null
    @Volatile private var queryCourseError: String? = null
    private val loadingCurrentCourses = AtomicBoolean(false)
    private val observers = ConcurrentHashMap<Any, (String) -> Unit>()
    private val closed = AtomicBoolean(false)

    init {
        // Hydration is IO-only; all pages and the warm refresh still share the
        // same assignment client, its authenticated session and single-flights.
        val warmRevision = assignmentRevision.get()
        if (!usesSampleData && assignmentClient != null) worker.execute {
            if (assignmentClient.restoreBusinessCache()) publishAssignments(warmRevision) {
                assignmentClient.cached()?.let { items ->
                    queryAssignmentItems = items
                    assignmentsByDate.putAll(items.groupBy { it.deadline.take(10) })
                }
                postCompletion(COURSES_CHANGE_KEY) {}
                postCompletion(ASSIGNMENTS_CHANGE_KEY) {}
                loadCurrentCourses(true)
                loadAllAssignments(true)
            }
        }
    }

    fun almanac(date: String): AlmanacInfo? = almanacByDate[date]
    fun almanacError(date: String): String? = almanacErrors[date]
    fun isLoadingAlmanac(date: String): Boolean = date in loadingAlmanac
    fun deadlines(date: String): PublicDeadlineSnapshot? {
        val live = deadlinesByDate[date]
        val favorites = preferences?.favoriteDeadlineItems(date).orEmpty()
        if (live == null && favorites.isEmpty()) return null
        val unique = linkedMapOf<String, PublicDeadlineItem>()
        live?.items.orEmpty().forEach { unique[it.favoriteID] = it }
        favorites.forEach { unique[it.favoriteID] = it }
        return PublicDeadlineSnapshot(
            date = date,
            items = unique.values.sortedWith(
                compareBy(PublicDeadlineItem::deadline, PublicDeadlineItem::name),
            ),
            source = live?.source.orEmpty(),
            usedBackup = live?.usedBackup == true,
        )
    }
    fun deadlineError(date: String): String? = deadlineErrors[date]
    fun isLoadingDeadlines(date: String): Boolean = date in loadingDeadlines
    fun importantEvents(): List<PublicDeadlineItem>? = importantEventItems
    fun importantEventsError(): String? = importantEventFailure
    fun isLoadingImportantEvents(): Boolean = loadingImportantEventItems.get()
    fun assignments(date: String): List<AssignmentDeadlineItem>? = assignmentsByDate[date]
    fun assignmentError(date: String): String? = assignmentErrors[date]
    fun isLoadingAssignments(date: String): Boolean = date in loadingAssignments
    fun allAssignments(): List<AssignmentDeadlineItem>? = assignmentClient?.cached() ?: queryAssignmentItems
    fun currentTeachingCloudCourses(): List<TeachingCloudCourse>? = assignmentClient?.cachedCourses() ?: queryCourseItems
    fun currentCoursesError(): String? = queryCourseError ?: assignmentClient?.cachePersistenceWarning
    fun isLoadingCurrentCourses(): Boolean = loadingCurrentCourses.get()

    fun loadCurrentCourses(force: Boolean = false) {
        val requestRevision = synchronized(assignmentStateLock) {
            if (closed.get() || (!force && currentTeachingCloudCourses() != null) ||
                !loadingCurrentCourses.compareAndSet(false, true)) return
            queryCourseError = null
            assignmentRevision.get()
        }
        postCompletion(COURSES_CHANGE_KEY) {}
        try {
            worker.execute {
                val result = runCatching {
                    when {
                        usesSampleData -> listOf(TeachingCloudCourse("demo-current", "Demo current course", "Demo teacher"))
                        assignmentClient != null -> assignmentClient.fetchCurrentCourses(force)
                        else -> throw DailyInfoClientException("请先在设置中保存教务账号和密码。")
                    }
                }
                publishAssignments(requestRevision) {
                    result.onSuccess { queryCourseItems = it }.onFailure { queryCourseError = it.message ?: "课程获取失败。" }
                    loadingCurrentCourses.set(false)
                    postCompletion(COURSES_CHANGE_KEY) {}
                }
            }
        } catch (_: RejectedExecutionException) { publishAssignments(requestRevision) { loadingCurrentCourses.set(false) } }
    }
    fun allAssignmentsError(): String? = queryAssignmentError ?: assignmentClient?.cachePersistenceWarning
    fun partialAssignmentCourseNames(): List<String>? = assignmentClient?.partialCourseNames()
    fun isLoadingAllAssignments(): Boolean = loadingAllAssignments.get()

    fun loadAllAssignments(force: Boolean = false) {
        val requestRevision = synchronized(assignmentStateLock) {
            if (closed.get() || (!force && allAssignments() != null) ||
                !loadingAllAssignments.compareAndSet(false, true)) return
            queryAssignmentError = null
            assignmentRevision.get()
        }
        postCompletion(ASSIGNMENTS_CHANGE_KEY) {}
        try {
            worker.execute {
                val result = runCatching {
                    when {
                        usesSampleData -> sampleAssignments(AcademicScheduleLogic.dateText(Calendar.getInstance()))
                        assignmentClient != null -> assignmentClient.fetchAll(force)
                        else -> throw DailyInfoClientException("请先在设置中保存教务账号和密码。")
                    }
                }
                beforeAssignmentPublication?.invoke()
                publishAssignments(requestRevision) {
                    result.onSuccess { items ->
                        queryAssignmentItems = items
                        assignmentsByDate.clear()
                        assignmentsByDate.putAll(items.groupBy { it.deadline.take(10) })
                        assignmentErrors.clear()
                    }.onFailure { queryAssignmentError = it.message ?: "课程作业获取失败。" }
                    loadingAllAssignments.set(false)
                    postCompletion(ASSIGNMENTS_CHANGE_KEY) {}
                }
                afterAssignmentPublication?.invoke()
            }
        } catch (_: RejectedExecutionException) { publishAssignments(requestRevision) { loadingAllAssignments.set(false) } }
    }

    fun addObserver(owner: Any, observer: (String) -> Unit) {
        if (!closed.get()) observers[owner] = observer
    }

    fun removeObserver(owner: Any) {
        observers.remove(owner)
    }

    internal fun clearUiObservers() { observers.clear() }

    fun loadAlmanac(date: String, force: Boolean = false, onComplete: () -> Unit) {
        if (closed.get() || (!force && almanacByDate[date] != null) || !loadingAlmanac.add(date)) {
            return
        }
        almanacErrors.remove(date)
        try {
            worker.execute {
                runCatching {
                    if (usesSampleData) sampleAlmanac(date) else client.fetchAlmanac(date)
                }.onSuccess { almanacByDate[date] = it }
                    .onFailure { almanacErrors[date] = it.message ?: "黄历获取失败。" }
                loadingAlmanac.remove(date)
                postCompletion(date, onComplete)
            }
        } catch (_: RejectedExecutionException) {
            loadingAlmanac.remove(date)
        }
    }

    fun loadDeadlines(date: String, force: Boolean = false, onComplete: () -> Unit) {
        if (closed.get() || (!force && deadlinesByDate[date] != null) ||
            !loadingDeadlines.add(date)
        ) {
            return
        }
        deadlineErrors.remove(date)
        try {
            worker.execute {
                runCatching {
                    if (usesSampleData) {
                        sampleDeadlines(date)
                    } else {
                        client.fetchDeadlines(
                            date = date,
                            forceRemote = force,
                            includeBuiltIn = preferences?.hasEnabledBuiltInPublicDeadlines != false,
                            customSourceURL = preferences?.enabledCustomDeadlineURL,
                        )
                    }
                }.onSuccess { deadlinesByDate[date] = it }
                    .onFailure { deadlineErrors[date] = it.message ?: "DDL 获取失败。" }
                loadingDeadlines.remove(date)
                postCompletion(date, onComplete)
            }
        } catch (_: RejectedExecutionException) {
            loadingDeadlines.remove(date)
        }
    }

    fun prewarmDeadlines(
        date: String = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).run {
            timeZone = TimeZone.getTimeZone("Asia/Shanghai")
            format(Calendar.getInstance(timeZone).time)
        },
        force: Boolean = false,
        onComplete: () -> Unit = {},
    ) {
        if (closed.get() || !prewarmingDeadlines.compareAndSet(false, true)) return
        try {
            worker.execute {
                runCatching {
                    if (usesSampleData) {
                        sampleDeadlines(date)
                    } else {
                        val includeBuiltIn = preferences?.hasEnabledBuiltInPublicDeadlines != false
                        val customSourceURL = preferences?.enabledCustomDeadlineURL
                        val selectedSnapshot = client.prewarmDeadlines(
                            date = date,
                            forceRemote = force,
                            includeBuiltIn = includeBuiltIn,
                            customSourceURL = customSourceURL,
                        )
                        deadlinesByDate[date] = selectedSnapshot
                        calendarYearDateKeys(date).forEach { yearDate ->
                            if (yearDate != date && !closed.get()) {
                                deadlinesByDate[yearDate] = client.fetchDeadlines(
                                    date = yearDate,
                                    includeBuiltIn = includeBuiltIn,
                                    customSourceURL = customSourceURL,
                                )
                            }
                        }
                        selectedSnapshot
                    }
                }.onSuccess {
                    deadlinesByDate[date] = it
                    deadlineErrors.remove(date)
                }.onFailure {
                    deadlineErrors[date] = it.message ?: "DDL 获取失败。"
                }
                prewarmingDeadlines.set(false)
                postCompletion(date, onComplete)
            }
        } catch (_: RejectedExecutionException) {
            prewarmingDeadlines.set(false)
        }
    }

    fun loadImportantEvents(force: Boolean = false, onComplete: () -> Unit = {}) {
        val nowMillis = System.nanoTime() / 1_000_000L
        val hasFreshItems = importantEventItems != null &&
            nowMillis - importantEventsFetchedAtMillis in 0 until IMPORTANT_EVENT_CACHE_MILLIS
        if (closed.get() || (!force && hasFreshItems) ||
            !loadingImportantEventItems.compareAndSet(false, true)
        ) {
            return
        }
        importantEventFailure = null
        try {
            worker.execute {
                runCatching {
                    if (usesSampleData) {
                        sampleImportantEvents()
                    } else {
                        client.fetchImportantEvents(forceRemote = force)
                    }
                }.onSuccess {
                    importantEventItems = it
                    importantEventsFetchedAtMillis = System.nanoTime() / 1_000_000L
                }
                    .onFailure {
                        importantEventFailure = it.message ?: "重要事件获取失败。"
                    }
                loadingImportantEventItems.set(false)
                postCompletion(IMPORTANT_EVENTS_CHANGE_KEY, onComplete)
            }
        } catch (_: RejectedExecutionException) {
            loadingImportantEventItems.set(false)
        }
    }

    fun loadAssignments(date: String, force: Boolean = false, onComplete: () -> Unit) {
        if (closed.get() || (!force && assignmentsByDate[date] != null) ||
            !loadingAssignments.add(date)
        ) {
            return
        }
        assignmentErrors.remove(date)
        val requestRevision = assignmentRevision.get()
        try {
            worker.execute {
                val result = runCatching {
                    when {
                        usesSampleData -> sampleAssignments(date)
                        assignmentClient != null -> assignmentClient.fetchAll(force).filter { it.deadline.startsWith(date) }
                        else -> throw DailyInfoClientException("请先在设置中保存教务账号和密码。")
                    }
                }
                publishAssignments(requestRevision) {
                    result.onSuccess { assignmentsByDate[date] = it }
                        .onFailure { assignmentErrors[date] = it.message ?: "课程作业获取失败。" }
                    loadingAssignments.remove(date)
                    postCompletion(date, onComplete)
                }
            }
        } catch (_: RejectedExecutionException) {
            publishAssignments(requestRevision) { loadingAssignments.remove(date) }
        }
    }

    /**
     * Materializes a calendar range from the account-wide assignment cache and
     * the shared public-deadline feed in two independent source jobs. This is
     * used by the year view so entering it never queues hundreds of per-date
     * jobs, and a slow UCloud login cannot delay already-cached public DDL.
     * Each source asks the UI to repaint as soon as its own date index lands.
     */
    fun loadCalendarMarkers(
        dates: List<String>,
        includeDeadlines: Boolean,
        onComplete: () -> Unit,
    ) {
        if (closed.get()) return
        val normalizedDates = dates.distinct()
        val assignmentDates = normalizedDates.filter { date ->
            assignmentMarkerNeedsLoad(date) && loadingAssignments.add(date)
        }
        val deadlineDates = if (includeDeadlines) {
            normalizedDates.filter { date ->
                deadlinesByDate[date] == null && loadingDeadlines.add(date)
            }
        } else {
            emptyList()
        }
        if (assignmentDates.isEmpty() && deadlineDates.isEmpty()) {
            mainHandler.post { if (!closed.get()) onComplete() }
            return
        }
        assignmentDates.forEach(assignmentErrors::remove)
        deadlineDates.forEach(deadlineErrors::remove)
        val requestRevision = assignmentRevision.get()
        fun postSourceCompletion() {
            if (!closed.get()) mainHandler.post {
                if (!closed.get()) onComplete()
            }
        }
        if (assignmentDates.isNotEmpty()) {
            try {
                worker.execute {
                    loadAssignmentMarkerBatch(assignmentDates, requestRevision)
                    publishAssignments(requestRevision) {
                        assignmentDates.forEach(loadingAssignments::remove)
                        postSourceCompletion()
                    }
                }
            } catch (_: RejectedExecutionException) {
                publishAssignments(requestRevision) { assignmentDates.forEach(loadingAssignments::remove) }
            }
        }
        if (deadlineDates.isNotEmpty()) {
            try {
                worker.execute {
                    loadDeadlineMarkerBatch(deadlineDates)
                    deadlineDates.forEach(loadingDeadlines::remove)
                    postSourceCompletion()
                }
            } catch (_: RejectedExecutionException) {
                deadlineDates.forEach(loadingDeadlines::remove)
            }
        }
    }

    private fun assignmentMarkerNeedsLoad(date: String): Boolean =
        assignmentsByDate[date] == null && assignmentErrors[date] == null

    private fun loadAssignmentMarkerBatch(dates: List<String>, requestRevision: Long) {
        val firstDate = dates.firstOrNull() ?: return
        val firstResult = runCatching { assignmentItemsForMarkerDate(firstDate) }
        if (firstResult.isFailure) {
            publishAssignments(requestRevision) {
                val message = firstResult.exceptionOrNull()?.message ?: "课程作业获取失败。"
                dates.forEach { date -> assignmentErrors[date] = message }
            }
            return
        }
        if (!publishAssignments(requestRevision) { assignmentsByDate[firstDate] = firstResult.getOrThrow() }) return
        dates.drop(1).forEach { date ->
            if (assignmentRevision.get() != requestRevision) return
            val result = runCatching { assignmentItemsForMarkerDate(date) }
            publishAssignments(requestRevision) {
                result.onSuccess { items -> assignmentsByDate[date] = items }
                    .onFailure { error -> assignmentErrors[date] = error.message ?: "课程作业获取失败。" }
            }
        }
    }

    private fun assignmentItemsForMarkerDate(date: String): List<AssignmentDeadlineItem> = when {
        usesSampleData -> sampleAssignments(date)
        assignmentClient != null -> assignmentClient.fetch(date)
        else -> throw DailyInfoClientException("请先在设置中保存教务账号和密码。")
    }

    private fun loadDeadlineMarkerBatch(dates: List<String>) {
        val firstDate = dates.firstOrNull() ?: return
        val firstResult = runCatching { deadlineSnapshotForMarkerDate(firstDate) }
        if (firstResult.isFailure) {
            val message = firstResult.exceptionOrNull()?.message ?: "DDL 获取失败。"
            dates.forEach { date -> deadlineErrors[date] = message }
            return
        }
        deadlinesByDate[firstDate] = firstResult.getOrThrow()
        dates.drop(1).forEach { date ->
            runCatching { deadlineSnapshotForMarkerDate(date) }
                .onSuccess { snapshot -> deadlinesByDate[date] = snapshot }
                .onFailure { error -> deadlineErrors[date] = error.message ?: "DDL 获取失败。" }
        }
    }

    private fun deadlineSnapshotForMarkerDate(date: String): PublicDeadlineSnapshot =
        if (usesSampleData) {
            sampleDeadlines(date)
        } else {
            client.fetchDeadlines(
                date = date,
                includeBuiltIn = preferences?.hasEnabledBuiltInPublicDeadlines != false,
                customSourceURL = preferences?.enabledCustomDeadlineURL,
            )
        }

    private fun calendarYearDateKeys(date: String): List<String> {
        val selected = requireContractDate(date, "DDL")
        val year = selected.get(Calendar.YEAR)
        val cursor = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            set(year, Calendar.JANUARY, 1, 12, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val formatter = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
            timeZone = cursor.timeZone
        }
        return buildList {
            while (cursor.get(Calendar.YEAR) == year) {
                add(formatter.format(cursor.time))
                cursor.add(Calendar.DAY_OF_MONTH, 1)
            }
        }
    }

    fun validateCustomFeed(
        sourceURL: String,
        onComplete: (Result<CustomDeadlineFeedMetadata>) -> Unit,
    ) {
        if (closed.get()) return
        try {
            worker.execute {
                val result = runCatching { client.validateCustomFeed(sourceURL) }
                if (!closed.get()) mainHandler.post {
                    if (!closed.get()) onComplete(result)
                }
            }
        } catch (_: RejectedExecutionException) {
            mainHandler.post {
                if (!closed.get()) {
                    onComplete(Result.failure(DailyInfoClientException("自定义日程校验已中断。")))
                }
            }
        }
    }

    fun reloadDeadlineSettings(onComplete: () -> Unit = {}) {
        deadlinesByDate.clear()
        deadlineErrors.clear()
        loadingDeadlines.clear()
        prewarmDeadlines(force = true, onComplete = onComplete)
    }

    private fun publishAssignments(revision: Long, publication: () -> Unit): Boolean = synchronized(assignmentStateLock) {
        if (closed.get() || assignmentRevision.get() != revision) return false
        publication()
        true
    }

    fun clearAssignments(clearHistory: Boolean = true) = synchronized(assignmentStateLock) {
        assignmentRevision.incrementAndGet()
        assignmentsByDate.clear()
        assignmentErrors.clear()
        loadingAssignments.clear()
        queryAssignmentItems = null
        queryAssignmentError = null
        queryCourseItems = null
        queryCourseError = null
        loadingCurrentCourses.set(false)
        loadingAllAssignments.set(false)
        assignmentClient?.reset(clearHistory)
    }

    private fun postCompletion(date: String, onComplete: () -> Unit) {
        if (!closed.get()) mainHandler.post {
            if (closed.get()) return@post
            onComplete()
            observers.values.toList().forEach { observer -> observer(date) }
        }
    }

    fun close() {
        if (!closed.compareAndSet(false, true)) return
        clearAssignments(clearHistory = false)
        observers.clear()
        mainHandler.removeCallbacksAndMessages(null)
        worker.shutdownNow()
    }

    private fun sampleAlmanac(date: String) = AlmanacInfo(
        date,
        "星期六",
        "七月初十",
        "丙午",
        "丙申",
        "戊辰",
        "马",
        null,
        null,
        null,
        "学习、交流、制定计划",
        "拖延、熬夜",
    )

    private fun sampleDeadlines(date: String) = PublicDeadlineSnapshot(
        date,
        listOf(
            PublicDeadlineItem(
                "sample-competition",
                "全国大学生示例竞赛",
                PublicDeadlineKind.COMPETITION,
                PublicDeadlineSource.CONTEST_DDL,
                "${date}T23:59:00+08:00",
                "示例组委会",
                null,
            ),
            PublicDeadlineItem(
                "sample-summer-camp",
                "示例高校夏令营",
                PublicDeadlineKind.SUMMER_CAMP,
                PublicDeadlineSource.CONTEST_DDL,
                "${date}T20:00:00+08:00",
                "示例高校",
                null,
            ),
            PublicDeadlineItem(
                "sample-hackathon",
                "示例大学生黑客松",
                PublicDeadlineKind.HACKATHON,
                PublicDeadlineSource.CONTEST_DDL,
                "${date}T21:00:00+08:00",
                "示例社区",
                null,
            ),
            PublicDeadlineItem(
                "sample-school-notice",
                "北邮校内创新竞赛通知",
                PublicDeadlineKind.COMPETITION,
                PublicDeadlineSource.SCHOOL_NOTICE,
                "${date}T18:00:00+08:00",
                "北京邮电大学 · 报名截止",
                null,
            ),
        ),
        CalendarDailyInfoSources.deadlinePrimary,
        false,
    )

    private fun sampleImportantEvents(): List<PublicDeadlineItem> {
        val sampleDate = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            add(Calendar.DAY_OF_MONTH, 1)
        }
        val date = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
            timeZone = TimeZone.getTimeZone("Asia/Shanghai")
        }.format(sampleDate.time)
        return sampleDeadlines(date).items + PublicDeadlineItem(
            id = "sample-conference",
            name = "示例学术会议",
            kind = PublicDeadlineKind.CONFERENCE,
            source = PublicDeadlineSource.CONTEST_DDL,
            deadline = "${date}T22:00:00+08:00",
            organizer = "示例学会",
            officialURL = null,
            categories = listOf("计算机"),
        )
    }

    private fun sampleAssignments(date: String) = listOf(AssignmentDeadlineItem(
        "sample-assignment",
        "示例课程作业",
        "示例课程",
        "$date 23:59:00",
        "未提交",
    ))

    private companion object {
        const val IMPORTANT_EVENT_CACHE_MILLIS = 5 * 60 * 1_000L
    }
}

private fun requireContractDate(value: String, label: String): Calendar {
    if (!Regex("\\d{4}-\\d{2}-\\d{2}").matches(value)) {
        throw DailyInfoClientException("$label 日期格式不正确。")
    }
    return runCatching {
        Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            isLenient = false
            val parts = value.split('-').map(String::toInt)
            set(parts[0], parts[1] - 1, parts[2], 0, 0, 0)
            set(Calendar.MILLISECOND, 0)
            timeInMillis
        }
    }.getOrElse { throw DailyInfoClientException("$label 日期格式不正确。", it) }
}

private fun requiredString(source: JSONObject, key: String, message: String): String =
    optionalString(source, key) ?: throw DailyInfoClientException(message)

private fun optionalString(source: JSONObject, key: String): String? = when (val value = source.opt(key)) {
    null, JSONObject.NULL -> null
    is String -> value.trim().takeIf(String::isNotEmpty)
    is Number -> value.toString()
    else -> null
}

private fun firstString(source: JSONObject, vararg keys: String): String? =
    keys.firstNotNullOfOrNull { optionalString(source, it) }
