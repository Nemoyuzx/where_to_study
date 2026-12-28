package com.nemoyu.wheretostudy.nativeapp

import android.app.PendingIntent
import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.util.SizeF
import android.util.TypedValue
import androidx.core.graphics.ColorUtils
import androidx.core.os.BundleCompat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.atomic.AtomicLong

enum class WidgetCoursePhase {
    UPCOMING,
    IN_PROGRESS,
    BREAK,
    FINISHED,
}

private val widgetThemeIconIDs = listOf(R.id.widget_theme_calendar_icon, R.id.widget_theme_empty_icon)

private fun widgetThemeColors(context: Context): ThemeColors {
    val selection = ColorThemePreferences(context).load()
    val dark = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    val colors = ColorThemeLogic.palette(selection, dark)
    return if (selection.preset == "default") colors.copy(
        primaryText = context.getColor(R.color.widget_primary),
        accent = context.getColor(R.color.widget_accent),
        surface = context.getColor(R.color.widget_background),
        text = context.getColor(R.color.widget_text_primary),
        muted = context.getColor(R.color.widget_text_secondary),
    ) else colors
}

data class TodayCourseWidgetContent(
    val courses: List<Course>,
    val dateContext: String,
    val statusText: String,
    val highlightedCourseID: String?,
    val highlightedCoursePhase: WidgetCoursePhase?,
    val tomorrowCourses: List<Course> = emptyList(),
    val nextRefreshAt: Long = 0L,
    val highlightedBoundaryTime: String? = null,
    val hasSchedule: Boolean = true,
    val shortDateContext: String = dateContext,
) {
    val emptyMessage: String
        get() = if (hasSchedule) "今日无课" else "尚未获取个人课表"

    val contextText: String
        get() = listOf(dateContext, statusText)
            .filter(String::isNotBlank)
            .joinToString(" · ")
}

data class WidgetDisplayRow(val course: Course, val isTomorrow: Boolean = false)

object TodayCourseWidgetLogic {
    private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")
    private val weekdays = listOf("周日", "周一", "周二", "周三", "周四", "周五", "周六")

    fun content(schedule: ScheduleSnapshot?, nowMillis: Long): TodayCourseWidgetContent {
        val target = Calendar.getInstance(shanghai).apply { timeInMillis = nowMillis }
        val courses = ScheduleLogic.courses(schedule, target)
        val week = ScheduleLogic.weekNumber(schedule, target)
        val currentMinute = target.get(Calendar.HOUR_OF_DAY) * 60 + target.get(Calendar.MINUTE)
        val timings = courses.mapNotNull(::timing)
        val states = timings.map { it.stateAt(currentMinute) }
        val highlighted = states.firstOrNull { it.phase == WidgetCoursePhase.IN_PROGRESS }
            ?: states.firstOrNull { it.phase == WidgetCoursePhase.BREAK }
            ?: states.firstOrNull { it.phase == WidgetCoursePhase.UPCOMING }
        val nextBoundary = timings.asSequence().flatMap { it.windows.asSequence() }
            .flatMap { sequenceOf(it.startMinute, it.endMinute) }.filter { it > currentMinute }.minOrNull()
        val tomorrow = (target.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, 1) }
        return TodayCourseWidgetContent(
            courses = courses,
            dateContext = dateContext(target, week),
            shortDateContext = dateContext(target, week, includeWeeks = false),
            statusText = when {
                highlighted != null -> highlighted.statusText
                schedule == null -> ""
                courses.isEmpty() -> "今天可以自由安排"
                timings.size == courses.size -> "今日课程已结束"
                else -> ""
            },
            highlightedCourseID = highlighted?.courseID,
            highlightedCoursePhase = highlighted?.phase,
            tomorrowCourses = ScheduleLogic.courses(schedule, tomorrow),
            nextRefreshAt = nextBoundary?.let { minute -> atMinute(target, minute) } ?: nextMidnightAt(nowMillis),
            highlightedBoundaryTime = highlighted?.boundaryTime,
            hasSchedule = schedule != null,
        )
    }

    fun previewContent(nowMillis: Long = atMinute(Calendar.getInstance(shanghai), 8 * 60 + 46)): TodayCourseWidgetContent {
        val target = Calendar.getInstance(shanghai).apply { timeInMillis = nowMillis }
        val weekday = ((target.get(Calendar.DAY_OF_WEEK) + 5) % 7) + 1
        val termStart = (target.clone() as Calendar).apply {
            add(Calendar.DAY_OF_MONTH, 1 - weekday - 7 * 7) // Sample teaching week 8, including the Sunday rollover.
        }
        val schedule = ScheduleSnapshot(
            termID = "widget-preview",
            termStartDate = String.format(
                Locale.US,
                "%04d-%02d-%02d",
                termStart.get(Calendar.YEAR),
                termStart.get(Calendar.MONTH) + 1,
                termStart.get(Calendar.DAY_OF_MONTH),
            ),
            fetchedAt = "widget-preview",
            courses = listOf(
                previewCourse(
                    id = "widget-preview-calculus",
                    name = "高等数学",
                    teacher = "示例教师",
                    room = "教2-101",
                    sectionText = "1-2节",
                    timeRange = "08:00-09:35",
                    weekday = weekday,
                    startSlot = 0,
                    endSlot = 1,
                ),
                previewCourse(
                    id = "widget-preview-data-mining",
                    name = "数据挖掘",
                    teacher = "示例教师",
                    room = "教3-335",
                    sectionText = "3-5节",
                    timeRange = "09:50-12:15",
                    weekday = weekday,
                    startSlot = 2,
                    endSlot = 4,
                ),
                previewCourse(
                    id = "widget-preview-network",
                    name = "计算机网络",
                    teacher = "示例教师",
                    room = "教4-201",
                    sectionText = "6-7节",
                    timeRange = "13:00-14:35",
                    weekday = weekday % 7 + 1,
                    startSlot = 5,
                    endSlot = 6,
                ),
                previewCourse(
                    id = "widget-preview-neural-network",
                    name = "神经网络与深度学习",
                    teacher = "示例教师",
                    room = "教3-539",
                    sectionText = "8-9节",
                    timeRange = "14:45-16:25",
                    weekday = weekday % 7 + 1,
                    startSlot = 7,
                    endSlot = 8,
                ),
                previewCourse(
                    id = "widget-preview-sports",
                    name = "体育",
                    teacher = "示例教师",
                    room = "体育馆",
                    sectionText = "10-11节",
                    timeRange = "16:35-18:10",
                    weekday = weekday % 7 + 1,
                    startSlot = 9,
                    endSlot = 10,
                ),
            ),
        )
        return content(schedule, nowMillis)
    }

    private val sectionNumbers = Regex("""(?:第\s*)?(\d+)(?:\s*[-–]\s*(\d+))?\s*节""")

    private fun sectionLabel(section: String, context: Context?): String {
        if (context == null || AppLocale.displayLocale(context).language == "zh") return section
        val match = sectionNumbers.matchEntire(section) ?: return context.uiText(section)
        val (first, last) = match.destructured
        return if (last.isEmpty()) context.getString(R.string.ui_format_period, first)
            else context.getString(R.string.ui_format_periods, first, last)
    }

    fun detailFields(
        course: Course,
        showsLocation: Boolean,
        showsTeacher: Boolean,
        context: Context? = null,
        compact: Boolean = false,
    ): List<String> {
        fun text(label: String) = context?.uiText(label) ?: label
        val exam = course.eventKind == "exam"
        val time = when {
            exam && timing(course) == null -> text("无时间")
            exam -> "${course.startTime}-${course.endTime}"
            else -> course.timeRange.ifBlank { text("无时间") }
        }
        val separator = when (context?.let { AppLocale.displayLocale(it).language }) {
            null, "zh", "ja" -> "："
            else -> ": "
        }
        fun field(label: String, value: String) = if (compact) value else text(label) + separator + value
        return listOfNotNull(
            time,
            course.sectionText.takeIf { !compact && !exam && it.isNotBlank() }?.let { sectionLabel(it, context) },
            course.room.takeIf { showsLocation && it.isNotBlank() }?.let { field("地点", it) },
            course.teacher.takeIf { showsTeacher && it.isNotBlank() }?.let { field("教师", it) },
        )
    }

    fun displayRows(content: TodayCourseWidgetContent, capacity: Int, courseLimit: Int = 6): List<WidgetDisplayRow> {
        if (!content.hasSchedule || capacity <= 0) return emptyList()
        val limit = minOf(capacity, courseLimit.coerceIn(1, 6))
        val highlightedIndex = content.courses.indexOfFirst { it.id == content.highlightedCourseID }
        val visibleToday = if (highlightedIndex >= limit) {
            content.courses.take(limit - 1) + content.courses[highlightedIndex]
        } else content.courses.take(limit)
        val today = visibleToday.map { WidgetDisplayRow(it) }
        return today + content.tomorrowCourses.take(limit - today.size).map { WidgetDisplayRow(it, isTomorrow = true) }
    }

    fun phase(row: WidgetDisplayRow, content: TodayCourseWidgetContent): WidgetCoursePhase? =
        content.highlightedCoursePhase?.takeIf {
            !row.isTomorrow && row.course.id == content.highlightedCourseID && it != WidgetCoursePhase.FINISHED
        }

    fun nextMidnightAt(nowMillis: Long): Long = Calendar.getInstance(shanghai).run {
        timeInMillis = nowMillis
        add(Calendar.DAY_OF_MONTH, 1)
        atMinute(this, 0)
    }

    private fun atMinute(date: Calendar, minute: Int): Long = (date.clone() as Calendar).run {
        set(Calendar.HOUR_OF_DAY, minute / 60)
        set(Calendar.MINUTE, minute % 60)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
        timeInMillis
    }

    private fun dateContext(target: Calendar, week: Int?, includeWeeks: Boolean = true): String {
        val values = mutableListOf(
            "${target.get(Calendar.MONTH) + 1}月${target.get(Calendar.DAY_OF_MONTH)}日",
            weekdays[target.get(Calendar.DAY_OF_WEEK) - 1],
        )
        if (includeWeeks) {
            values += "公历第${TeachingCalendarLogic.calendarWeekNumber(target)}周"
            values += if (week != null) "第${week}教学周" else "非教学周"
        }
        return values.joinToString(" · ")
    }

    internal fun periodEndTimes(course: Course): List<String> = timing(course)?.windows.orEmpty()
        .takeIf { it.size > 1 }.orEmpty().map(CourseWindow::endLabel)

    private data class CourseWindow(val startLabel: String, val endLabel: String, val startMinute: Int, val endMinute: Int)

    private data class CourseState(val courseID: String, val phase: WidgetCoursePhase, val boundaryTime: String?) {
        val statusText: String get() = when (phase) {
            WidgetCoursePhase.IN_PROGRESS -> "进行中 · $boundaryTime 下课"
            WidgetCoursePhase.BREAK -> "课间 · $boundaryTime 继续"
            WidgetCoursePhase.UPCOMING -> "下一节 · $boundaryTime"
            WidgetCoursePhase.FINISHED -> ""
        }
    }

    private data class CourseTiming(val courseID: String, val windows: List<CourseWindow>) {
        fun stateAt(minute: Int): CourseState {
            val next = windows.firstOrNull { minute < it.endMinute }
                ?: return CourseState(courseID, WidgetCoursePhase.FINISHED, null)
            return when {
                minute >= next.startMinute -> CourseState(courseID, WidgetCoursePhase.IN_PROGRESS, next.endLabel)
                next == windows.first() -> CourseState(courseID, WidgetCoursePhase.UPCOMING, next.startLabel)
                else -> CourseState(courseID, WidgetCoursePhase.BREAK, next.startLabel)
            }
        }
    }

    private val timeRangeSeparator = Regex("[-–—−－~～至]")
    private val timePattern = Regex("\\d{1,2}:\\d{2}")

    private fun courseWindow(start: String?, end: String?): CourseWindow? {
        val startLabel = start?.trim()?.takeIf { timePattern.matches(it) }?.padStart(5, '0') ?: return null
        val endLabel = end?.trim()?.takeIf { timePattern.matches(it) }?.padStart(5, '0') ?: return null
        val startMinute = AcademicScheduleLogic.minute(startLabel) ?: return null
        val endMinute = AcademicScheduleLogic.minute(endLabel) ?: return null
        return CourseWindow(startLabel, endLabel, startMinute, endMinute).takeIf { startMinute < endMinute }
    }

    private fun timing(course: Course): CourseTiming? {
        val overall = if (course.eventKind == "exam") {
            courseWindow(AcademicScheduleLogic.start(course), AcademicScheduleLogic.end(course))
        } else {
            val parts = course.timeRange.split(timeRangeSeparator, limit = 2)
            courseWindow(parts.firstOrNull(), parts.getOrNull(1))
        } ?: return null
        val slots = AcademicScheduleLogic.multiPeriodCourseSlots(course)
        val periods = slots.mapNotNull { courseWindow(it.start, it.end) }
        val timedPeriods = periods.takeIf { windows ->
            windows.isNotEmpty() && windows.size == slots.size &&
                windows.first().startMinute == overall.startMinute && windows.last().endMinute == overall.endMinute
        }
        return CourseTiming(course.id, timedPeriods ?: listOf(overall))
    }

    private fun previewCourse(
        id: String,
        name: String,
        teacher: String,
        room: String,
        sectionText: String,
        timeRange: String,
        weekday: Int,
        startSlot: Int,
        endSlot: Int,
    ) = Course(
        id = id,
        name = name,
        teacher = teacher,
        room = room,
        weekText = "8-9周",
        weekNumbers = listOf(8, 9),
        examWeekNumbers = emptyList(),
        weekday = weekday,
        startSlot = startSlot,
        endSlot = endSlot,
        sectionText = sectionText,
        timeRange = timeRange,
    )
}

internal fun widgetStatus(context: Context, content: TodayCourseWidgetContent): String {
    val time = content.highlightedBoundaryTime ?: return UiText.widgetContext(context, content.statusText)
    return when (content.highlightedCoursePhase) {
        WidgetCoursePhase.IN_PROGRESS -> context.getString(R.string.ui_format_ending, time)
        WidgetCoursePhase.BREAK -> context.getString(R.string.widget_break_resume_format, time)
        else -> UiText.widgetContext(context, content.statusText)
    }
}

internal fun widgetPeriodEnds(context: Context, course: Course): String? {
    val ends = TodayCourseWidgetLogic.periodEndTimes(course)
    return ends.takeIf { it.isNotEmpty() }?.joinToString(" · ", prefix = context.uiText("每节下课时间") + " · ")
}

private fun widgetLocalizedContext(context: Context, content: TodayCourseWidgetContent): String =
    listOf(UiText.widgetContext(context, content.dateContext), widgetStatus(context, content))
        .filter(String::isNotBlank).joinToString(" · ")

private data class WidgetRowIDs(
    val container: Int,
    val name: Int,
    val details: Int,
    val periodEnds: Int,
    val stripe: Int,
    val badge: Int,
    val heading: Int,
)

private val widgetRowIDs = listOf(
    WidgetRowIDs(R.id.widget_course_1, R.id.widget_course_name_1, R.id.widget_course_details_1,
        R.id.widget_course_period_ends_1, R.id.widget_theme_accent_1, R.id.widget_phase_1, R.id.widget_tomorrow_1),
    WidgetRowIDs(R.id.widget_course_2, R.id.widget_course_name_2, R.id.widget_course_details_2,
        R.id.widget_course_period_ends_2, R.id.widget_theme_accent_2, R.id.widget_phase_2, R.id.widget_tomorrow_2),
    WidgetRowIDs(R.id.widget_course_3, R.id.widget_course_name_3, R.id.widget_course_details_3,
        R.id.widget_course_period_ends_3, R.id.widget_theme_accent_3, R.id.widget_phase_3, R.id.widget_tomorrow_3),
    WidgetRowIDs(R.id.widget_course_4, R.id.widget_course_name_4, R.id.widget_course_details_4,
        R.id.widget_course_period_ends_4, R.id.widget_theme_accent_4, R.id.widget_phase_4, R.id.widget_tomorrow_4),
    WidgetRowIDs(R.id.widget_course_5, R.id.widget_course_name_5, R.id.widget_course_details_5,
        R.id.widget_course_period_ends_5, R.id.widget_theme_accent_5, R.id.widget_phase_5, R.id.widget_tomorrow_5),
    WidgetRowIDs(R.id.widget_course_6, R.id.widget_course_name_6, R.id.widget_course_details_6,
        R.id.widget_course_period_ends_6, R.id.widget_theme_accent_6, R.id.widget_phase_6, R.id.widget_tomorrow_6),
)

// Bind a single layout for the launcher and preview. Every optional value is reset on reuse.
private fun widgetCard(
    context: Context,
    localized: Context,
    content: TodayCourseWidgetContent,
    spec: WidgetLayoutSpec,
    showsLocation: Boolean,
    showsTeacher: Boolean,
    preview: Boolean,
): RemoteViews {
    val views = RemoteViews(context.packageName, R.layout.widget_today_course)
    val colors = widgetThemeColors(context)
    val density = context.resources.displayMetrics.density
    val rows = TodayCourseWidgetLogic.displayRows(content, spec.capacity)
    val hiddenCount = content.courses.size - rows.count { !it.isTomorrow }
    val tomorrowIndex = rows.indexOfFirst { it.isTomorrow }
    val tomorrowTitle = localized.uiText("明日课程")
    val empty = localized.uiText(content.emptyMessage)
    val more = localized.getString(R.string.widget_more_courses_format, hiddenCount)
    val description = mutableListOf(widgetLocalizedContext(localized, content))
    fun visible(id: Int, show: Boolean) = views.setViewVisibility(id, if (show) View.VISIBLE else View.GONE)
    fun text(id: Int, value: String, sp: Float, color: Int) {
        visible(id, value.isNotEmpty())
        views.setTextViewText(id, value)
        views.setTextViewTextSize(id, TypedValue.COMPLEX_UNIT_PX, TodayCourseWidgetLayout.textPixels(context, sp))
        views.setTextColor(id, color)
    }
    val padding = (spec.paddingDp * density).toInt()
    views.setViewPadding(R.id.widget_root, padding, padding, padding, padding)
    val legacy = ColorThemePreferences(context).load().preset == "default"
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        views.setColorStateList(R.id.widget_root, "setBackgroundTintList",
            if (legacy) null else ColorStateList.valueOf(colors.surface))
    } else if (legacy) {
        views.setInt(R.id.widget_root, "setBackgroundResource", R.drawable.widget_background)
    } else {
        views.setInt(R.id.widget_root, "setBackgroundColor", colors.surface)
    }
    widgetThemeIconIDs.forEach { views.setInt(it, "setColorFilter", colors.primaryText) }
    text(R.id.widget_theme_title, spec.headerText, spec.titleSp, colors.text)
    text(R.id.widget_course_count, spec.count, spec.countSp, colors.muted)
    text(R.id.widget_date, spec.separateDate, spec.dateSp, colors.muted)
    text(R.id.widget_day_context, spec.dayText, spec.daySp, colors.muted)
    visible(R.id.widget_empty_state, spec.emptyLabel.isNotEmpty())
    visible(R.id.widget_theme_empty_icon, spec.showsEmptyIcon)
    views.setInt(R.id.widget_empty_text, "setMaxLines", spec.emptyLines)
    text(R.id.widget_empty_text, spec.emptyLabel, spec.emptySp, colors.text)
    text(R.id.widget_empty_note, if (spec.showsEmptyNote) widgetStatus(localized, content) else "", 11f, colors.muted)
    if (spec.emptyLabel.isNotEmpty()) description.add(empty)
    visible(R.id.widget_courses, rows.isNotEmpty())
    val rowPadding = (spec.rowPadding * density).toInt()
    widgetRowIDs.forEachIndexed { index, ids ->
        val row = rows.getOrNull(index)
        visible(ids.container, row != null)
        text(ids.heading, if (index == tomorrowIndex) tomorrowTitle else "", 11f, colors.muted)
        if (row == null) {
            // RemoteViews can reuse an existing view after a switch to a different account.
            listOf(ids.name, ids.details, ids.periodEnds, ids.badge).forEach { views.setTextViewText(it, "") }
            return@forEachIndexed
        }
        val course = row.course
        val phase = TodayCourseWidgetLogic.phase(row, content)
        val live = phase == WidgetCoursePhase.IN_PROGRESS
        val title = if (course.eventKind == "exam") localized.uiText("考试") + " · " + course.name else course.name
        val fields = TodayCourseWidgetLogic.detailFields(course, showsLocation, showsTeacher, localized, spec.compact)
        val ink = if (phase == null) colors.text else colors.primaryText
        views.setViewPadding(ids.container, 0, rowPadding, 0, rowPadding)
        views.setInt(ids.stripe, "setColorFilter", if (phase == null) colors.accent else colors.primaryText)
        text(ids.name, if (phase != null) spec.inlineSummary ?: title else title, spec.nameSp, ink)
        text(ids.details, if (spec.showsDetails) TodayCourseWidgetLayout.detailLine(context, spec, fields) else "",
            spec.detailSp, colors.muted)
        text(ids.periodEnds, spec.periodEnds[index].orEmpty(), spec.detailSp, colors.muted)
        text(ids.badge, if (phase != null) spec.badge else "", 11f, if (live) colors.primaryText else colors.text)
        if (phase != null && spec.badge.isNotEmpty()) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val tint = if (live) ColorUtils.setAlphaComponent(colors.primaryText, 36)
                    else ColorUtils.setAlphaComponent(colors.accent, 61)
                views.setColorStateList(ids.badge, "setBackgroundTintList", ColorStateList.valueOf(tint))
            } else {
                views.setInt(ids.badge, "setBackgroundResource",
                    if (live) R.drawable.widget_badge_live else R.drawable.widget_badge)
            }
        }
        if (index == tomorrowIndex) description.add(tomorrowTitle)
        description.add(title + ", " + fields.joinToString(" · "))
        spec.periodEnds[index]?.let(description::add)
    }
    text(R.id.widget_more_courses, if (hiddenCount > 0 && spec.showsMore) more else "", 11f, colors.muted)
    if (hiddenCount > 0) description.add(more)
    val summary = description.filter(String::isNotBlank).joinToString("; ")
    views.setContentDescription(R.id.widget_root, if (preview)
        localized.getString(R.string.widget_preview_accessibility_format, summary, rows.size) else summary)
    return views
}

object TodayCourseWidgetPreviewBinder {
    fun bind(
        root: View,
        content: TodayCourseWidgetContent,
        showsLocation: Boolean,
        showsTeacher: Boolean,
        rowLimit: Int,
        layout: WidgetLayoutSpec? = null,
    ) {
        val context = root.context.applicationContext
        val density = context.resources.displayMetrics.density
        val spec = layout ?: TodayCourseWidgetLayout.forSize(context, content,
            ((root.layoutParams?.width?.takeIf { it > 0 } ?: root.width) / density).toInt(),
            root.layoutParams?.height?.takeIf { it > 0 }?.let { (it / density).toInt() } ?: (rowLimit * 40 + 88), rowLimit)
        root.bindTheme("widgetColors") {
            val localized = AppLocale.wrap(context, AppPreferences(context).languageCode)
            widgetCard(context, localized, content, spec, showsLocation, showsTeacher, preview = true)
                .reapply(root.context, root)
        }
    }
}

class TodayCourseWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        refreshBatch(context, appWidgetManager, appWidgetIds)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        refreshBatch(context, appWidgetManager, intArrayOf(appWidgetId))
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action in refreshActions || intent.action in widgetUpdateActions) {
            val appContext = context.applicationContext
            LocalBroadcastWork.submit(goAsync()) { isActive -> refresh(appContext, isActive) }
        } else super.onReceive(context, intent)
    }

    override fun onDisabled(context: Context) {
        synchronized(updateRevision) {
            updateRevision.incrementAndGet()
            context.getSystemService(AlarmManager::class.java).cancel(refreshPendingIntent(context))
        }
    }

    companion object {
        // Keep the original identity so this one-shot alarm replaces a pending midnight refresh after an upgrade.
        private const val SCHEDULED_REFRESH = "com.nemoyu.wheretostudy.nativeapp.WIDGET_MIDNIGHT_REFRESH"
        private val updateRevision = AtomicLong()
        private val widgetUpdateActions = setOf(AppWidgetManager.ACTION_APPWIDGET_UPDATE,
            AppWidgetManager.ACTION_APPWIDGET_OPTIONS_CHANGED, AppWidgetManager.ACTION_APPWIDGET_RESTORED)
        private val refreshActions = setOf(
            SCHEDULED_REFRESH,
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
        )

        fun refresh(context: Context, isActive: () -> Boolean = { !Thread.currentThread().isInterrupted }) {
            refreshTracked(context, isActive)
        }

        fun refreshTracked(context: Context, isActive: () -> Boolean = { !Thread.currentThread().isInterrupted }): Boolean = runCatching {
            val appContext = context.applicationContext
            val manager = AppWidgetManager.getInstance(appContext)
            val provider = ComponentName(appContext, TodayCourseWidgetProvider::class.java)
            refreshBatch(appContext, manager, manager.getAppWidgetIds(provider), isActive)
        }.getOrDefault(false)

        private fun refreshBatch(context: Context, manager: AppWidgetManager, widgetIDs: IntArray,
            isActive: () -> Boolean = { !Thread.currentThread().isInterrupted }): Boolean {
            if (!isActive()) return false
            val revision = updateRevision.incrementAndGet()
            if (widgetIDs.isEmpty()) {
                synchronized(updateRevision) {
                    if (updateRevision.get() == revision) {
                        context.getSystemService(AlarmManager::class.java).cancel(refreshPendingIntent(context))
                    }
                }
                return true
            }
            val generation = LocalDataCoordinator.snapshot()
            val preferences = AppPreferences(context)
            // One read/decode per broadcast, shared by every widget and every size variant.
            val now = System.currentTimeMillis()
            val content = runCatching { LocalDataCoordinator.withCurrent(generation) {
                TodayCourseWidgetLogic.content(loadUsableSchedule(context), now)
            } }.getOrNull() ?: return false
            widgetIDs.forEach { widgetID ->
                if (!isActive() || updateRevision.get() != revision || !LocalDataCoordinator.isCurrent(generation)) return false
                val views = widgetViews(context, manager, widgetID, preferences, content)
                if (!isActive()) return false
                synchronized(updateRevision) {
                    if (!isActive() || updateRevision.get() != revision) return false
                    if (runCatching { LocalDataCoordinator.withCurrent(generation) { manager.updateAppWidget(widgetID, views) } }.isFailure) return false
                }
            }
            synchronized(updateRevision) {
                if (!isActive() || updateRevision.get() != revision || !LocalDataCoordinator.isCurrent(generation)) return false
                scheduleRefresh(context, manager, content.nextRefreshAt, now)
            }
            return isActive() && updateRevision.get() == revision && LocalDataCoordinator.isCurrent(generation)
        }

        private fun refreshPendingIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context, 0,
            Intent(context, TodayCourseWidgetProvider::class.java).setAction(SCHEDULED_REFRESH),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun scheduleRefresh(context: Context, manager: AppWidgetManager, triggerAt: Long, now: Long) {
            if (manager.getAppWidgetIds(ComponentName(context, TodayCourseWidgetProvider::class.java)).isEmpty()) return
            val alarm = context.getSystemService(AlarmManager::class.java)
            val pending = refreshPendingIntent(context)
            // A visible class transition benefits from precise timing when access already exists.
            // RTC does not wake a sleeping device. The midnight rollover can be batched.
            if (triggerAt < TodayCourseWidgetLogic.nextMidnightAt(now) &&
                (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarm.canScheduleExactAlarms())
            ) {
                try {
                    alarm.setExact(AlarmManager.RTC, triggerAt, pending)
                    return
                } catch (_: SecurityException) {
                    // Access can change between the check and the request.
                }
            }
            alarm.set(AlarmManager.RTC, triggerAt, pending)
        }

        private fun widgetViews(
            context: Context,
            manager: AppWidgetManager,
            widgetID: Int,
            preferences: AppPreferences,
            content: TodayCourseWidgetContent,
        ): RemoteViews {
            val options = manager.getAppWidgetOptions(widgetID)
            val views = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val sizes = BundleCompat.getParcelableArrayList(options, AppWidgetManager.OPTION_APPWIDGET_SIZES, SizeF::class.java)
                    ?.filter { it.width > 0 && it.height > 0 }?.distinct()?.take(16)
                if (!sizes.isNullOrEmpty()) RemoteViews(sizes.associateWith { size ->
                    sizedRemoteViews(context, content, preferences, size.width.toInt(), size.height.toInt())
                }) else legacyRemoteViews(context, content, preferences, options)
            } else legacyRemoteViews(context, content, preferences, options)
            return views
        }

        private fun legacyRemoteViews(context: Context, content: TodayCourseWidgetContent, preferences: AppPreferences, options: Bundle): RemoteViews =
            RemoteViews(
                sizedRemoteViews(context, content, preferences, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH), options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)),
                sizedRemoteViews(context, content, preferences, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH), options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)),
            )

        internal fun sizedRemoteViews(context: Context, content: TodayCourseWidgetContent, preferences: AppPreferences,
            widthDp: Int, heightDp: Int): RemoteViews {
            val spec = TodayCourseWidgetLayout.forSize(context, content, widthDp, heightDp, preferences.widgetCourseLimit)
            return createRemoteViews(context, content, preferences, spec.capacity, spec)
        }

        internal fun createRemoteViews(context: Context, content: TodayCourseWidgetContent, preferences: AppPreferences, capacity: Int,
            layout: WidgetLayoutSpec? = null): RemoteViews {
            val localizedContext = AppLocale.wrap(context, preferences.languageCode)
            val spec = layout ?: TodayCourseWidgetLayout.forSize(context, content, 250, capacity * 40 + 88,
                minOf(preferences.widgetCourseLimit, capacity))
            return widgetCard(context, localizedContext, content, spec, preferences.widgetShowsLocation,
                preferences.widgetShowsTeacher, preview = false).apply {
                setOnClickPendingIntent(R.id.widget_root, launchPendingIntent(context))
            }
        }

        private fun launchPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            return PendingIntent.getActivity(
                context,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}
