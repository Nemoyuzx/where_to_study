package com.nemoyu.wheretostudy.nativeapp

import java.text.Normalizer
import java.util.Calendar
import java.util.Locale
import org.json.JSONObject

internal data class ServicePeriod(val start: Int, val end: Int, val label: String? = null, val days: Set<Int>? = null)

internal data class CampusService(
    val category: String,
    val name: String,
    val place: String,
    val location: String?,
    val aliases: String?,
    val note: String?,
    val periods: List<ServicePeriod>,
    val weekdaysOnly: Boolean = false,
    val selfService: Boolean = false,
    val reference: Boolean = false,
    val sourceLabel: String? = null,
    val sourceUrl: String? = null,
)

internal data class ServiceNotice(val title: String, val url: String?, val campus: String?, val start: String, val end: String?) {
    fun applies(date: String, campus: String): Boolean =
        (this.campus == null || this.campus == campus) && date >= start && (end == null || date <= end)
}

internal data class CampusServiceSnapshot(
    val serverTime: Long,
    val checkedAt: Long?,
    val published: String,
    val healthy: Boolean,
    val campuses: Map<String, List<CampusService>>,
    val source: String?,
    val noticesUrl: String?,
    val notices: List<ServiceNotice>?,
) {
    companion object {
        fun parse(root: JSONObject): CampusServiceSnapshot {
            require(root.getString("schema_version") == "1.0" && root.getString("timeZone") == "Asia/Shanghai")
            val now = requireNotNull(root.publicText("serverTime")?.let(QmplusSnapshotCodec::parseUTCDate)).time
            val checked = root.publicText("checkedAt")?.let(QmplusSnapshotCodec::parseUTCDate)?.time
            val published = root.getString("published").also { require(CampusPublicDay.calendar(it) != null) }
            val campuses = root.getJSONArray("campuses").mapEntries { rows, index ->
                val campus = rows.getJSONObject(index)
                val name = campus.getString("campus")
                val rooms = campus.getJSONArray("rows").mapEntries { entries, row ->
                    val room = entries.getJSONObject(row)
                    CampusService("食堂", room.getString("room"), room.getString("hall"), null, null, null,
                        room.getJSONArray("periods").mapEntries { periods, period -> period(periods.getJSONObject(period)) },
                        weekdaysOnly = room.optBoolean("weekdaysOnly"),
                        sourceUrl = root.publicText("source"))
                }
                val services = campus.optJSONArray("services")?.mapEntries { entries, row ->
                    val service = entries.getJSONObject(row)
                    val place = service.getString("place")
                    val source = service.optJSONObject("source")
                    CampusService(service.getString("category"), service.publicText("name") ?: place, place,
                        service.publicText("location"), service.publicText("aliases"), service.publicText("note"),
                        service.getJSONArray("hours").mapEntries { periods, index -> period(periods.getJSONObject(index)) },
                        selfService = service.optBoolean("selfService"), reference = service.optBoolean("reference"),
                        sourceLabel = source?.publicText("label"), sourceUrl = source?.publicText("url"))
                }.orEmpty()
                name to (rooms + services)
            }.toMap()
            require(campuses.keys == AppMetadata.campuses.mapTo(mutableSetOf(), CampusMetadata::name))
            val notices = root.optJSONObject("noticeReview")?.optJSONArray("candidates")?.mapEntries { rows, index ->
                val notice = rows.getJSONObject(index)
                val start = notice.publicText("start") ?: notice.getString("published")
                val end = notice.publicText("end")
                require(CampusPublicDay.calendar(start) != null && (end == null || CampusPublicDay.calendar(end) != null))
                ServiceNotice(notice.getString("title"), notice.publicText("url"), notice.publicText("campus"), start, end)
            }
            return CampusServiceSnapshot(now, checked, published, root.getString("status") == "healthy", campuses,
                root.publicText("source"), root.publicText("notices"), notices)
        }

        private fun period(value: JSONObject): ServicePeriod {
            val start = minute(value.getString("start")) ?: error("CAMPUS_SERVICE_PERIOD")
            val end = minute(value.getString("end"), allowEndOfDay = true) ?: error("CAMPUS_SERVICE_PERIOD")
            require(start < end)
            val days = value.optJSONArray("days")?.mapEntries { rows, index ->
                rows.getInt(index).also { require(it in 0..6) }
            }?.toSet()
            return ServicePeriod(start, end, value.publicText("meal") ?: value.publicText("label"), days)
        }

        private fun minute(value: String, allowEndOfDay: Boolean = false): Int? {
            if (allowEndOfDay && value == "24:00") return 1440
            if (!Regex("(?:[01][0-9]|2[0-3]):[0-5][0-9]").matches(value)) return null
            return value.take(2).toInt() * 60 + value.takeLast(2).toInt()
        }
    }
}

internal enum class ServiceState(val label: String) { OPEN("开放中"), CLOSED("未开放"), UNKNOWN("待确认") }
internal data class ServiceChange(val date: String, val minute: Int, val opens: Boolean)
internal data class ServiceEstimate(val service: CampusService, val periods: List<ServicePeriod>, val state: ServiceState,
    val next: ServiceChange?)

internal object CampusServiceHours {
    // Published BUPT teaching windows used by the public service dashboard.
    private val terms = listOf("2026-09-14".."2027-01-15", "2027-03-01".."2027-07-16")
    private val publishedHolidays = listOf("2026-09-25".."2026-09-27", "2026-10-01".."2026-10-07")
    private val floors = Regex("([一二三四五六七八九0-9])(?:层|楼|F)", RegexOption.IGNORE_CASE)

    fun select(snapshot: CampusServiceSnapshot, campus: String, category: String, search: String, onlyOpen: Boolean,
        date: String, minute: Int, now: Long, isHoliday: (String) -> Boolean = { false }): List<ServiceEstimate> {
        val words = searchKey(search).split(Regex("\\s+")).filter(String::isNotBlank)
        val matches = snapshot.campuses[campus].orEmpty().asSequence()
            .filter { category == "全部" || it.category == category }
            .filter { row ->
                val campusWords = if (campus == "西土城") "西土城 海淀 本部" else campus
                val text = searchKey(listOfNotNull(campusWords, row.category, row.name, row.place, row.location, row.aliases)
                    .joinToString(" "))
                words.all(text::contains)
            }
            .map { estimate(snapshot, campus, it, date, minute, now, isHoliday) }
            .toList()
        return filterOpen(matches, onlyOpen)
    }

    fun canFilterOpen(matches: List<ServiceEstimate>): Boolean = matches.any { it.state != ServiceState.UNKNOWN }

    fun filterOpen(matches: List<ServiceEstimate>, onlyOpen: Boolean): List<ServiceEstimate> =
        if (onlyOpen && canFilterOpen(matches)) matches.filter { it.state == ServiceState.OPEN } else matches

    fun estimate(snapshot: CampusServiceSnapshot, campus: String, service: CampusService, date: String,
        minute: Int, now: Long, isHoliday: (String) -> Boolean): ServiceEstimate {
        val periods = periodsOn(service, date)
        val dining = service.category == "食堂"
        fun confirmed(day: String): Boolean {
            if (terms.none { day in it } || publishedHolidays.any { day in it } ||
                day.endsWith("-01-01") || isHoliday(day)) return false
            if (!dining) return true
            val age = snapshot.checkedAt?.let { now - it } ?: return false
            return day >= snapshot.published && snapshot.healthy && age in -300_000L..(3 * 60 * 60_000L) &&
                snapshot.notices?.none { it.applies(day, campus) } == true
        }
        if (!confirmed(date) || periods.isEmpty() || minute !in 0 until 1440) {
            return ServiceEstimate(service, periods, ServiceState.UNKNOWN, null)
        }
        val inside = periods.firstOrNull { allowed(service, date) && minute in it.start until it.end }
        if (inside != null) {
            return ServiceEstimate(service, periods, ServiceState.OPEN,
                ServiceChange(date, inside.end, opens = false))
        }
        val candidates = listOf(date) + CampusPublicDay.nextDays(date, if (dining) 7 else 1)
        val next = candidates.asSequence().takeWhile(::confirmed).filter { allowed(service, it) }
            .firstNotNullOfOrNull { day ->
                periodsOn(service, day).firstOrNull { day != date || it.start > minute }
                    ?.let { ServiceChange(day, it.start, opens = true) }
            }
        return ServiceEstimate(service, periods, if (service.selfService) ServiceState.OPEN else ServiceState.CLOSED, next)
    }

    private fun periodsOn(service: CampusService, date: String): List<ServicePeriod> {
        val weekday = (CampusPublicDay.calendar(date)?.get(Calendar.DAY_OF_WEEK) ?: 0) - 1
        return service.periods.filter { it.days == null || weekday in it.days }.sortedBy(ServicePeriod::start)
    }

    private fun allowed(service: CampusService, date: String): Boolean =
        !service.weekdaysOnly || (CampusPublicDay.calendar(date)?.get(Calendar.DAY_OF_WEEK) ?: 0) in Calendar.MONDAY..Calendar.FRIDAY

    private fun searchKey(value: String): String = Normalizer.normalize(value, Normalizer.Form.NFKC)
        .replace("浴室", "澡堂")
        .replace(floors) {
            val digit = it.groupValues[1].single()
            (digit.digitToIntOrNull() ?: "〇一二三四五六七八九".indexOf(digit)).toString() + "层"
        }.lowercase(Locale.ROOT)
}
