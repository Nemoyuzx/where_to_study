package com.nemoyu.wheretostudy.nativeapp

import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.text.ParsePosition
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone

data class CalendarEventDraft(
    val marker: String,
    val title: String,
    val location: String,
    val description: String,
    val startsAtMillis: Long,
    val endsAtMillis: Long,
    val timeZoneID: String,
    val allDay: Boolean = false,
)

data class ManagedCalendarEvent(
    val id: Long,
    val marker: String,
    val startsAtMillis: Long,
)

data class CalendarEventUpdate(
    val eventID: Long,
    val draft: CalendarEventDraft,
)

data class CalendarTermWindow(
    val startsAtMillis: Long,
    val endsAtMillis: Long,
) {
    fun contains(value: Long): Boolean = value >= startsAtMillis && value < endsAtMillis
}

data class CalendarSyncPlan(
    val inserts: List<CalendarEventDraft>,
    val updates: List<CalendarEventUpdate>,
    val duplicateEventIDs: List<Long>,
    val staleEventIDs: List<Long>,
)

class ScheduleCalendarExpansionException(message: String) : IllegalArgumentException(message)

object ScheduleCalendarLogic {
    const val timeZoneID = "Asia/Shanghai"
    const val markerPrefix = "wheretostudy://calendar/v1/"

    private val shanghai = TimeZone.getTimeZone(timeZoneID)
    private val contractDatePattern = Regex("\\d{4}-\\d{2}-\\d{2}")

    fun expand(schedule: ScheduleSnapshot): List<CalendarEventDraft> {
        val termStart = parseContractDate(schedule.termStartDate)
            ?: throw ScheduleCalendarExpansionException("课表的学期开始日期无效。")

        val regular = buildList {
            schedule.courses.forEach { course ->
                validateCourse(course)
                course.weekNumbers.distinct().sorted().forEach occurrence@{ week ->
                    if (week <= 0) {
                        throw ScheduleCalendarExpansionException("课表包含无效的教学周。")
                    }
                    val dayOffset = runCatching {
                        Math.addExact(Math.multiplyExact(week - 1, 7), course.weekday - 1)
                    }.getOrElse {
                        throw ScheduleCalendarExpansionException("课表包含超出范围的教学周。")
                    }
                    val eventDate = (termStart.clone() as Calendar).apply {
                        add(Calendar.DAY_OF_MONTH, dayOffset)
                    }
                    if (ScheduleLogic.courses(schedule, eventDate).none { it.id == course.id }) return@occurrence
                    val startsAt = withTime(eventDate, AppMetadata.slots[course.startSlot].start)
                    val endsAt = withTime(eventDate, AppMetadata.slots[course.endSlot].end)
                    if (endsAt.timeInMillis <= startsAt.timeInMillis) {
                        throw ScheduleCalendarExpansionException("课表包含无效的课程时间。")
                    }

                    add(
                        CalendarEventDraft(
                            marker = stableMarker(schedule.termID, course.id, week),
                            title = course.name,
                            location = course.room,
                            description = listOf(course.teacher, course.sectionText)
                                .filter(String::isNotBlank)
                                .joinToString(" · "),
                            startsAtMillis = startsAt.timeInMillis,
                            endsAtMillis = endsAt.timeInMillis,
                            timeZoneID = timeZoneID,
                        ),
                    )
                }
            }
        }
        val exams = schedule.examSchedule?.takeIf { it.termID == schedule.termID && it.status != "failed" }
            ?.items.orEmpty().mapNotNull { exam ->
                val date = AcademicScheduleLogic.parseDate(exam.date) ?: return@mapNotNull null
                val course = ScheduleLogic.courses(schedule, date).firstOrNull { it.id == "exam:${exam.id}" }
                    ?: return@mapNotNull null
                val interval = AcademicScheduleLogic.interval(course)
                val allDay = interval == null
                // Android Calendar requires all-day timestamps at UTC midnight.
                val starts = if (allDay) (date.clone() as Calendar).apply {
                    timeZone = TimeZone.getTimeZone("UTC")
                    set(date.get(Calendar.YEAR), date.get(Calendar.MONTH), date.get(Calendar.DAY_OF_MONTH), 0, 0, 0)
                } else withTime(date, exam.startTime)
                val ends = if (allDay) (starts.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, 1) }
                    else withTime(date, exam.endTime)
                CalendarEventDraft(stableMarker(schedule.termID, "exam:${exam.id}", 1),
                    "考试 · ${exam.name}" + if (allDay) " · 无时间" else "", exam.room,
                    AcademicScheduleLogic.examTimeNote(exam), starts.timeInMillis, ends.timeInMillis,
                    if (allDay) "UTC" else timeZoneID, allDay)
            }
        return (regular + exams)
            .distinctBy(CalendarEventDraft::marker)
            .sortedWith(compareBy(CalendarEventDraft::startsAtMillis, CalendarEventDraft::marker))
    }

    fun stableMarker(termID: String, courseID: String, week: Int): String {
        if (termID.isBlank() || courseID.isBlank() || week <= 0) {
            throw ScheduleCalendarExpansionException("无法为课程生成稳定的日历标识。")
        }
        val identity = listOf(termID, courseID, week.toString()).joinToString("\u001f")
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(identity.toByteArray(StandardCharsets.UTF_8))
        return markerPrefix + digest.joinToString("") { byte ->
            HEX_DIGITS[(byte.toInt() ushr 4) and 0x0f].toString() +
                HEX_DIGITS[byte.toInt() and 0x0f]
        }
    }

    fun termWindow(schedule: ScheduleSnapshot): CalendarTermWindow {
        val termStart = parseContractDate(schedule.termStartDate)
            ?: throw ScheduleCalendarExpansionException("课表的学期开始日期无效。")
        val maximumWeek = schedule.courses
            .flatMap(Course::weekNumbers)
            .filter { it > 0 }
            .maxOrNull()
            ?: MINIMUM_TERM_SCOPE_WEEKS
        if (maximumWeek > MAXIMUM_TERM_SCOPE_WEEKS) {
            throw ScheduleCalendarExpansionException("课表包含超出范围的教学周。")
        }
        val scopeWeeks = maxOf(MINIMUM_TERM_SCOPE_WEEKS, maximumWeek)
        val termEnd = (termStart.clone() as Calendar).apply {
            add(Calendar.DAY_OF_MONTH, scopeWeeks * 7)
        }
        val examDates = schedule.examSchedule?.items.orEmpty().mapNotNull { AcademicScheduleLogic.parseDate(it.date) }
        val first = minOf(termStart.timeInMillis, examDates.minOfOrNull { it.timeInMillis } ?: termStart.timeInMillis)
        val last = maxOf(termEnd.timeInMillis,
            examDates.maxOfOrNull { it.timeInMillis + 86_400_000L } ?: termEnd.timeInMillis)
        return CalendarTermWindow(first, last)
    }

    private fun validateCourse(course: Course) {
        if (course.id.isBlank() || course.name.isBlank()) {
            throw ScheduleCalendarExpansionException("课表包含缺少标识或名称的课程。")
        }
        if (course.weekday !in 1..7) {
            throw ScheduleCalendarExpansionException("课表包含无效的上课星期。")
        }
        if (course.startSlot !in AppMetadata.slots.indices ||
            course.endSlot !in AppMetadata.slots.indices ||
            course.startSlot > course.endSlot
        ) {
            throw ScheduleCalendarExpansionException("课表包含无效的课程节次。")
        }
    }

    private fun parseContractDate(value: String): Calendar? {
        if (!contractDatePattern.matches(value)) return null
        val formatter = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = shanghai
            isLenient = false
        }
        val parsed = runCatching { formatter.parse(value) }.getOrNull() ?: return null
        if (formatter.format(parsed) != value) return null
        return Calendar.getInstance(shanghai).apply {
            time = parsed
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
    }

    private fun withTime(date: Calendar, value: String): Calendar {
        val parts = value.split(':').mapNotNull(String::toIntOrNull)
        if (parts.size != 2 || parts[0] !in 0..23 || parts[1] !in 0..59) {
            throw ScheduleCalendarExpansionException("课程节次包含无效时间。")
        }
        return (date.clone() as Calendar).apply {
            isLenient = false
            set(Calendar.HOUR_OF_DAY, parts[0])
            set(Calendar.MINUTE, parts[1])
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            timeInMillis
        }
    }

    private const val HEX_DIGITS = "0123456789abcdef"
    private const val MINIMUM_TERM_SCOPE_WEEKS = 18
    private const val MAXIMUM_TERM_SCOPE_WEEKS = 53
}

object CalendarSyncPlanner {
    fun plan(
        schedule: ScheduleSnapshot,
        drafts: List<CalendarEventDraft>,
        existingEvents: List<ManagedCalendarEvent>,
    ): CalendarSyncPlan {
        val termWindow = ScheduleCalendarLogic.termWindow(schedule)
        val scopedEvents = existingEvents.filter { termWindow.contains(it.startsAtMillis) }
        val existingByMarker = existingEvents.groupBy(ManagedCalendarEvent::marker)
        val expectedMarkers = drafts.mapTo(mutableSetOf(), CalendarEventDraft::marker)
        val inserts = mutableListOf<CalendarEventDraft>()
        val updates = mutableListOf<CalendarEventUpdate>()
        val duplicates = mutableListOf<Long>()

        drafts.forEach { draft ->
            val matches = existingByMarker[draft.marker].orEmpty().sortedBy(ManagedCalendarEvent::id)
            val primary = matches.firstOrNull()
            if (primary == null) {
                inserts += draft
            } else {
                updates += CalendarEventUpdate(primary.id, draft)
                duplicates += matches.drop(1).map(ManagedCalendarEvent::id)
            }
        }
        val stale = scopedEvents
            .filterNot { it.marker in expectedMarkers }
            .map(ManagedCalendarEvent::id)
            .distinct()
            .sorted()

        return CalendarSyncPlan(
            inserts = inserts,
            updates = updates,
            duplicateEventIDs = duplicates.distinct().sorted(),
            staleEventIDs = stale,
        )
    }

    fun planFavorites(
        drafts: List<CalendarEventDraft>,
        existingEvents: List<ManagedCalendarEvent>,
    ): CalendarSyncPlan = planManaged(
        drafts = drafts,
        existingEvents = existingEvents,
        staleCandidates = existingEvents,
    )

    private fun planManaged(
        drafts: List<CalendarEventDraft>,
        existingEvents: List<ManagedCalendarEvent>,
        staleCandidates: List<ManagedCalendarEvent>,
    ): CalendarSyncPlan {
        val existingByMarker = existingEvents.groupBy(ManagedCalendarEvent::marker)
        val expectedMarkers = drafts.mapTo(mutableSetOf(), CalendarEventDraft::marker)
        val inserts = mutableListOf<CalendarEventDraft>()
        val updates = mutableListOf<CalendarEventUpdate>()
        val duplicates = mutableListOf<Long>()

        drafts.forEach { draft ->
            val matches = existingByMarker[draft.marker].orEmpty().sortedBy(ManagedCalendarEvent::id)
            val primary = matches.firstOrNull()
            if (primary == null) {
                inserts += draft
            } else {
                updates += CalendarEventUpdate(primary.id, draft)
                duplicates += matches.drop(1).map(ManagedCalendarEvent::id)
            }
        }
        val stale = staleCandidates
            .filterNot { it.marker in expectedMarkers }
            .map(ManagedCalendarEvent::id)
            .distinct()
            .sorted()
        return CalendarSyncPlan(
            inserts = inserts,
            updates = updates,
            duplicateEventIDs = duplicates.distinct().sorted(),
            staleEventIDs = stale,
        )
    }
}

object FavoriteCalendarLogic {
    const val markerPrefix = "wheretostudy://favorite/v1/"
    private const val eventDurationMillis = 30L * 60L * 1_000L
    private val timestampPattern = Regex(
        "^(\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2})(?:\\.\\d+)?(Z|[+-]\\d{2}:\\d{2})$",
    )

    fun expand(items: List<PublicDeadlineItem>): List<CalendarEventDraft> = items
        .distinctBy(PublicDeadlineItem::favoriteID)
        .map { item ->
            val deadline = parseDeadline(item.deadline)
                ?: throw ScheduleCalendarExpansionException("收藏日程“${item.name}”的截止时间无效。")
            CalendarEventDraft(
                marker = stableMarker(item.favoriteID),
                title = "${item.kind.title} DDL · ${item.name}",
                location = "",
                description = buildList {
                    item.organizer?.takeIf(String::isNotBlank)?.let { add("主办方：$it") }
                    add("来源：${item.sourceName ?: item.source.title}")
                    item.officialURL?.takeIf(String::isNotBlank)?.let { add(it) }
                    add("由 Where To Study 导入")
                }.joinToString("\n"),
                startsAtMillis = deadline,
                endsAtMillis = deadline + eventDurationMillis,
                timeZoneID = ScheduleCalendarLogic.timeZoneID,
            )
        }
        .sortedWith(compareBy(CalendarEventDraft::startsAtMillis, CalendarEventDraft::marker))

    fun stableMarker(favoriteID: String): String {
        require(favoriteID.isNotBlank()) { "无法为收藏日程生成稳定标识。" }
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(favoriteID.toByteArray(StandardCharsets.UTF_8))
        return markerPrefix + digest.joinToString("") { byte ->
            "0123456789abcdef"[(byte.toInt() ushr 4) and 0x0f].toString() +
                "0123456789abcdef"[byte.toInt() and 0x0f]
        }
    }

    private fun parseDeadline(value: String): Long? {
        val match = timestampPattern.matchEntire(value) ?: return null
        val normalized = match.groupValues[1] +
            if (match.groupValues[2] == "Z") "+00:00" else match.groupValues[2]
        val formatter = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).apply {
            isLenient = false
        }
        val position = ParsePosition(0)
        val parsed = formatter.parse(normalized, position) ?: return null
        return parsed.time.takeIf { position.index == normalized.length }
    }
}
