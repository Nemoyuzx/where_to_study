package com.nemoyu.wheretostudy.nativeapp

import java.util.Calendar
import java.util.Locale

internal enum class CalendarShareKind(val label: String) {
    COURSE("课程"), EXAM("考试"), ASSIGNMENT("作业 DDL"), CUSTOM("自定义日程"), PERSONAL_ACTIVITY("个人活动"),
}

internal data class CalendarShareKey(val kind: CalendarShareKind, val date: String, val identity: List<String>)

/** Contains only the fields displayed in a share preview; internal keys never enter the payload. */
internal data class CalendarShareItem(
    val key: CalendarShareKey,
    val title: String,
    val time: String?,
    val course: SharedTimetableCourse? = null,
)

internal class CalendarEventSelection {
    private data class Scope(val credential: String?, val localGeneration: Long, val qmGeneration: Long,
        val qmEnabled: Boolean, val termID: String?, val termStart: String?)

    private var scope: Scope? = null
    private var schedule: ScheduleSnapshot? = null
    private var termStart: Calendar? = null
    private val selected = linkedMapOf<CalendarShareKey, CalendarShareItem>()
    var active = false
        private set
    val count get() = selected.size

    fun synchronize(snapshot: ScheduleSnapshot?, credential: String?, localGeneration: Long,
        qmGeneration: Long, qmEnabled: Boolean): Boolean {
        val next = Scope(credential, localGeneration, qmGeneration, qmEnabled, snapshot?.termID, snapshot?.termStartDate)
        val changed = next != scope
        if (changed) {
            cancel()
            scope = next
        }
        if (schedule !== snapshot) {
            schedule = snapshot
            termStart = snapshot?.termStartDate?.let(CampusPublicDay::calendar)?.takeIf {
                it.get(Calendar.DAY_OF_WEEK) == Calendar.MONDAY
            }
            revalidate { item ->
                if (item.key.kind == CalendarShareKind.COURSE || item.key.kind == CalendarShareKind.EXAM) {
                    val date = CampusPublicDay.calendar(item.key.date)
                    date?.let { day -> ScheduleLogic.courses(snapshot, day).asSequence()
                        .mapNotNull { course(day, it) }.firstOrNull { it.key == item.key } }
                } else item
            }
        }
        return changed
    }

    fun course(day: Calendar, course: Course): CalendarShareItem? {
        if (schedule == null) return null
        val date = CampusPublicDay.date(day.timeInMillis)
        if (course.eventKind == "exam" && course.eventDate == date) {
            val time = AcademicScheduleLogic.interval(course)?.let { course.timeRange }
            return CalendarShareItem(
                CalendarShareKey(CalendarShareKind.EXAM, date, listOf(course.id, course.name, time.orEmpty(), course.room)),
                course.name, time,
            )
        }
        if (!course.isShareableTimetableCourse()) return null
        val start = termStart ?: return null
        val week = ScheduleLogic.weekNumber(start, day)
        if (week !in 1..53 || week !in course.weekNumbers || ((day.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1) != course.weekday) return null
        val first = AppMetadata.slots.getOrNull(course.startSlot) ?: return null
        val last = AppMetadata.slots.getOrNull(course.endSlot)?.takeIf { it.index >= first.index } ?: return null
        val key = CalendarShareKey(CalendarShareKind.COURSE, date, listOf(
            course.sourceCourseID?.takeIf(String::isNotBlank) ?: course.id,
            course.name, course.teacher, course.room, course.weekday.toString(),
            course.startSlot.toString(), course.endSlot.toString(),
        ))
        return CalendarShareItem(key, course.name, "${first.start}–${last.end}",
            SharedTimetableCourse(course.name, course.teacher, course.room, course.weekday,
                course.startSlot, course.endSlot, listOf(week)))
    }

    fun assignment(item: TimelineDeadline): CalendarShareItem =
        CalendarShareItem(CalendarShareKey(CalendarShareKind.ASSIGNMENT, item.date, listOf(item.id, item.minute.toString())),
            item.title, "%02d:%02d".format(Locale.ROOT, item.minute / 60, item.minute % 60))

    fun assignment(item: AssignmentDeadlineItem): CalendarShareItem? {
        val stamp = CalendarCourseworkProjection.timestamp(item.deadline)
        val id = "ucloud:${item.courseID.orEmpty()}:${item.id}:${item.deadline}"
        if (stamp != null) return assignment(TimelineDeadline(id, item.title, item.courseName, stamp.first, stamp.second, null))
        val date = item.deadline.take(10).takeIf { CampusPublicDay.calendar(it) != null } ?: return null
        return CalendarShareItem(CalendarShareKey(CalendarShareKind.ASSIGNMENT, date, listOf(id, "")),
            item.title, null)
    }

    fun custom(item: PublicDeadlineItem): CalendarShareItem? {
        if (item.source != PublicDeadlineSource.CUSTOM && item.kind != PublicDeadlineKind.CUSTOM) return null
        val stamp = CalendarCourseworkProjection.timestamp(item.deadline)
        val date = stamp?.first ?: item.deadline.take(10).takeIf { CampusPublicDay.calendar(it) != null } ?: return null
        return CalendarShareItem(CalendarShareKey(CalendarShareKind.CUSTOM, date, listOf(item.favoriteID)),
            item.name, stamp?.second?.let { "%02d:%02d".format(Locale.ROOT, it / 60, it % 60) })
    }

    fun personalActivity(item: PersonalActivity): CalendarShareItem =
        CalendarShareItem(CalendarShareKey(CalendarShareKind.PERSONAL_ACTIVITY, item.date, listOf(item.id)),
            item.title, item.timeRange)

    fun contains(item: CalendarShareItem?): Boolean = item != null && item.key in selected

    fun toggle(item: CalendarShareItem) {
        active = true
        if (selected.remove(item.key) == null) selected[item.key] = item
    }

    fun start() { active = true }
    fun cancel() { active = false; selected.clear() }

    fun revalidate(resolve: (CalendarShareItem) -> CalendarShareItem?) {
        val replacements = selected.values.mapNotNull(resolve)
        selected.clear()
        replacements.forEach { selected[it.key] = it }
    }

    fun courseTimetable(): SharedTimetable? {
        val start = schedule?.termStartDate ?: return null
        if (selected.isEmpty() || selected.values.any { it.course == null }) return null
        return SharedTimetable(start, selected.values.map { requireNotNull(it.course) })
    }

    fun text(localize: (String) -> String): String = buildString {
        append(localize("已选日程"))
        selected.values.sortedWith(compareBy({ it.key.date }, { it.time.orEmpty() }, { it.title })).forEach { item ->
            append("\n\n")
            val time = item.time ?: when (item.key.kind) {
                CalendarShareKind.EXAM -> localize("无时间")
                CalendarShareKind.PERSONAL_ACTIVITY -> localize("全天")
                else -> null
            }
            val label = localize(item.key.kind.label).takeUnless { item.key.kind == CalendarShareKind.PERSONAL_ACTIVITY }
            append(listOfNotNull(item.key.date, time, label).joinToString(" · "))
            append("\n")
            append(item.title.replace(Regex("(?i)(?:[a-z][a-z0-9+.-]*://|www\\.|mailto:|tel:)\\S+"), "")
                .replace(Regex("[\\p{Cc}\\u2028-\\u202e\\u2066-\\u2069]+"), " ").trim())
        }
    }
}
