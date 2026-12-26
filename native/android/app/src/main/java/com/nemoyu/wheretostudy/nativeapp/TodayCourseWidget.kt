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
import android.widget.TextView
import android.widget.ImageView
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.util.SizeF
import android.util.TypedValue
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

private val widgetThemeAccentIDs = listOf(
    R.id.widget_theme_accent_1, R.id.widget_theme_accent_2, R.id.widget_theme_accent_3,
    R.id.widget_theme_accent_4, R.id.widget_theme_accent_5, R.id.widget_theme_accent_6,
)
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

    fun previewContent(nowMillis: Long = atMinute(Calendar.getInstance(shanghai), 8 * 60 + 47)): TodayCourseWidgetContent {
        val target = Calendar.getInstance(shanghai).apply { timeInMillis = nowMillis }
        val weekday = ((target.get(Calendar.DAY_OF_WEEK) + 5) % 7) + 1
        val termStart = (target.clone() as Calendar).apply {
            add(Calendar.DAY_OF_MONTH, 1 - weekday)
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
                    weekday = weekday,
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
                previewCourse(
                    id = "widget-preview-english",
                    name = "学术英语",
                    teacher = "示例教师",
                    room = "主楼-201",
                    sectionText = "12-13节",
                    timeRange = "18:30-20:05",
                    weekday = weekday % 7 + 1,
                    startSlot = 11,
                    endSlot = 12,
                ),
            ),
        )
        return content(schedule, nowMillis)
    }

    fun details(
        course: Course,
        showsLocation: Boolean = true,
        showsTeacher: Boolean = true,
        context: Context? = null,
    ): String = listOfNotNull(
        if (course.eventKind == "exam") context?.uiText(course.timeRange) ?: course.timeRange else course.timeRange,
        course.sectionText.takeIf(String::isNotBlank)?.let {
            if (course.eventKind == "exam") context?.uiText(it) ?: it else it
        },
        course.room.takeIf { showsLocation && it.isNotBlank() },
        course.teacher.takeIf { showsTeacher && it.isNotBlank() },
    ).joinToString(" · ")

    fun title(course: Course, content: TodayCourseWidgetContent): String = when {
        course.id != content.highlightedCourseID -> course.name
        content.highlightedCoursePhase == WidgetCoursePhase.IN_PROGRESS -> "进行中 · ${course.name}"
        content.highlightedCoursePhase == WidgetCoursePhase.BREAK -> "课间 · ${course.name}"
        content.highlightedCoursePhase == WidgetCoursePhase.UPCOMING -> "下一节 · ${course.name}"
        else -> course.name
    }

    fun displayRows(content: TodayCourseWidgetContent, capacity: Int, courseLimit: Int = 6): List<WidgetDisplayRow> {
        val limit = minOf(capacity.coerceIn(1, 6), courseLimit.coerceIn(1, 6))
        val highlightedIndex = content.courses.indexOfFirst { it.id == content.highlightedCourseID }
        val visibleToday = if (highlightedIndex >= limit) {
            content.courses.take(limit - 1) + content.courses[highlightedIndex]
        } else content.courses.take(limit)
        val today = visibleToday.map { WidgetDisplayRow(it) }
        return today + content.tomorrowCourses.take(limit - today.size).map { WidgetDisplayRow(it, isTomorrow = true) }
    }

    fun title(row: WidgetDisplayRow, content: TodayCourseWidgetContent): String =
        if (row.isTomorrow) "明日 · ${row.course.name}" else title(row.course, content)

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

    internal fun rowLimit(minimumHeightDp: Int): Int {
        if (minimumHeightDp <= 0) return 3
        // Header, date/status line, padding and the hidden-course hint need about 80dp.
        // Every course row is 40dp high, so deriving the capacity from the real layout
        // keeps partially resized widgets from clipping their last visible row.
        return ((minimumHeightDp - 80) / 40).coerceIn(1, 6)
    }

    private fun dateContext(target: Calendar, week: Int?): String {
        val values = mutableListOf(
            "${target.get(Calendar.MONTH) + 1}月${target.get(Calendar.DAY_OF_MONTH)}日",
            weekdays[target.get(Calendar.DAY_OF_WEEK) - 1],
            "公历第${TeachingCalendarLogic.calendarWeekNumber(target)}周",
        )
        if (week != null) values += "教学第${week}周"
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
        weekText = "1周",
        weekNumbers = listOf(1, 2),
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
    return ends.takeIf { it.isNotEmpty() }?.joinToString(" · ", prefix = context.uiText("每节下课时间") + "  ")
}

private fun widgetLocalizedContext(context: Context, content: TodayCourseWidgetContent): String =
    listOf(UiText.widgetContext(context, content.dateContext), widgetStatus(context, content))
        .filter(String::isNotBlank).joinToString(" · ")

private fun widgetTitle(context: Context, row: WidgetDisplayRow, content: TodayCourseWidgetContent, inlineSummary: String? = null): String {
    val highlighted = !row.isTomorrow && row.course.id == content.highlightedCourseID
    if (highlighted && inlineSummary != null) return inlineSummary
    return if (highlighted && content.highlightedCoursePhase == WidgetCoursePhase.BREAK) {
        "${context.getString(R.string.widget_break)} · ${row.course.name}"
    } else UiText.widgetCourseTitle(context, TodayCourseWidgetLogic.title(row, content))
}

private data class WidgetRowIDs(
    val container: Int,
    val name: Int,
    val details: Int,
    val periodEnds: Int,
)

private val widgetRowIDs = listOf(
    WidgetRowIDs(R.id.widget_course_1, R.id.widget_course_name_1, R.id.widget_course_details_1, R.id.widget_course_period_ends_1),
    WidgetRowIDs(R.id.widget_course_2, R.id.widget_course_name_2, R.id.widget_course_details_2, R.id.widget_course_period_ends_2),
    WidgetRowIDs(R.id.widget_course_3, R.id.widget_course_name_3, R.id.widget_course_details_3, R.id.widget_course_period_ends_3),
    WidgetRowIDs(R.id.widget_course_4, R.id.widget_course_name_4, R.id.widget_course_details_4, R.id.widget_course_period_ends_4),
    WidgetRowIDs(R.id.widget_course_5, R.id.widget_course_name_5, R.id.widget_course_details_5, R.id.widget_course_period_ends_5),
    WidgetRowIDs(R.id.widget_course_6, R.id.widget_course_name_6, R.id.widget_course_details_6, R.id.widget_course_period_ends_6),
)

private val widgetThemeTextIDs = listOf(R.id.widget_theme_title) + widgetRowIDs.map { it.name }
private val widgetThemeMutedIDs = listOf(
    R.id.widget_course_count, R.id.widget_day_context, R.id.widget_empty_text, R.id.widget_more_courses,
) + widgetRowIDs.flatMap { listOf(it.details, it.periodEnds) }

private fun widgetCountText(context: Context, content: TodayCourseWidgetContent, rows: List<WidgetDisplayRow>): String =
    if (rows.any { it.isTomorrow }) context.getString(
        R.string.widget_today_tomorrow_count_format, content.courses.size, content.tomorrowCourses.size,
    ) else if (content.courses.isEmpty()) "" else context.getString(R.string.widget_course_count_format, content.courses.size)

object TodayCourseWidgetPreviewBinder {
    fun bind(
        root: View,
        content: TodayCourseWidgetContent,
        showsLocation: Boolean,
        showsTeacher: Boolean,
        rowLimit: Int,
        layout: WidgetLayoutSpec? = null,
    ) {
        val context = root.context
        val systemContext = context.applicationContext
        val density = context.resources.displayMetrics.density
        val spec = layout ?: TodayCourseWidgetLayout.forSize(systemContext, content,
            (root.width / density).toInt(),
            root.layoutParams?.height?.takeIf { it > 0 }?.let { (it / density).toInt() } ?: (rowLimit * 40 + 88), rowLimit)
        val padding = (spec.paddingDp * density).toInt()
        root.setPadding(padding, padding, padding, padding)
        val dateView = root.findViewById<TextView>(R.id.widget_day_context)
        val countView = root.findViewById<TextView>(R.id.widget_course_count)
        dateView.visibility = if (spec.showsDate) View.VISIBLE else View.GONE
        countView.visibility = if (spec.showsCount) View.VISIBLE else View.GONE
        // MainActivity uses a typography adjustment; widget previews must use the launcher's scale.
        listOf(R.id.widget_theme_title to 14f, R.id.widget_course_count to 11f,
            R.id.widget_day_context to 10f, R.id.widget_more_courses to 10f,
            R.id.widget_empty_text to 13f).plus(widgetRowIDs.flatMap { listOf(it.name to 13f, it.details to 10f, it.periodEnds to 10f) })
            .forEach { (id, sp) -> root.findViewById<TextView>(id).setTextSize(TypedValue.COMPLEX_UNIT_PX,
                TodayCourseWidgetLayout.textPixels(systemContext, sp)) }
        root.bindTheme("widgetColors") {
            val colors = widgetThemeColors(context)
            root.backgroundTintList = if (ColorThemePreferences(context).load().preset == "default") null
                else ColorStateList.valueOf(colors.surface)
            widgetThemeIconIDs.forEach { id -> root.findViewById<ImageView>(id).imageTintList = ColorStateList.valueOf(colors.primaryText) }
            widgetThemeAccentIDs.forEach { id -> root.findViewById<View>(id).setBackgroundColor(colors.accent) }
            widgetThemeTextIDs.forEach { id -> root.findViewById<TextView>(id).setTextColor(colors.text) }
            widgetThemeMutedIDs.forEach { id -> root.findViewById<TextView>(id).setTextColor(colors.muted) }
        }
        val rows = TodayCourseWidgetLogic.displayRows(content, spec.capacity, rowLimit)
        root.findViewById<TextView>(R.id.widget_theme_title).text = spec.headerText
        countView.text = widgetCountText(context, content, rows)
        dateView.text = spec.dayText
        root.findViewById<TextView>(R.id.widget_empty_text).text = context.uiText(content.emptyMessage)
        root.findViewById<View>(R.id.widget_empty_state).visibility =
            if (rows.isEmpty()) View.VISIBLE else View.GONE
        root.findViewById<View>(R.id.widget_courses).visibility =
            if (rows.isEmpty()) View.GONE else View.VISIBLE

        widgetRowIDs.forEachIndexed { index, ids ->
            val row = rows.getOrNull(index)
            val course = row?.course
            root.findViewById<View>(ids.container).visibility =
                if (course == null) View.GONE else View.VISIBLE
            val periodEnds = spec.periodEnds[index]
            root.findViewById<TextView>(ids.periodEnds).apply {
                visibility = if (periodEnds == null) View.GONE else View.VISIBLE
                text = periodEnds.orEmpty()
            }
            if (course != null) {
                root.findViewById<View>(ids.details).visibility = if (spec.showsDetails) View.VISIBLE else View.GONE
                root.findViewById<TextView>(ids.name).text =
                    widgetTitle(context, row, content, spec.inlineSummary)
                root.findViewById<TextView>(ids.details).text = TodayCourseWidgetLogic.details(
                    course,
                    showsLocation,
                    showsTeacher,
                    context,
                )
            }
        }

        val hiddenCount = (content.courses.size - rows.count { !it.isTomorrow }).coerceAtLeast(0)
        root.findViewById<TextView>(R.id.widget_more_courses).apply {
            visibility = if (hiddenCount > 0 && spec.showsMore) View.VISIBLE else View.GONE
            if (hiddenCount > 0) {
                text = context.getString(R.string.widget_more_courses_format, hiddenCount)
            }
        }
        root.contentDescription = context.getString(
            R.string.widget_preview_accessibility_format,
            widgetLocalizedContext(context, content) + "; " + rows.joinToString("; ") {
                widgetTitle(context, it, content) + ", " +
                    TodayCourseWidgetLogic.details(it.course, showsLocation, showsTeacher) +
                    (widgetPeriodEnds(context, it.course)?.let { times -> ", $times" } ?: "")
            } + if (hiddenCount > 0) "; " + context.getString(R.string.widget_more_courses_format, hiddenCount) else "",
            rows.size,
        )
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
            val views = RemoteViews(context.packageName, R.layout.widget_today_course)
            val spec = layout ?: TodayCourseWidgetLayout.forSize(context, content, 250, capacity * 40 + 88, capacity)
            val padding = (spec.paddingDp * context.resources.displayMetrics.density).toInt()
            views.setViewPadding(R.id.widget_root, padding, padding, padding, padding)
            views.setViewVisibility(R.id.widget_day_context, if (spec.showsDate) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.widget_course_count, if (spec.showsCount) View.VISIBLE else View.GONE)
            views.setTextViewText(R.id.widget_theme_title, spec.headerText)
            val colors = widgetThemeColors(context)
            val legacyTheme = ColorThemePreferences(context).load().preset == "default"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                views.setColorStateList(R.id.widget_root, "setBackgroundTintList",
                    if (legacyTheme) null else ColorStateList.valueOf(colors.surface))
            } else if (legacyTheme) {
                views.setInt(R.id.widget_root, "setBackgroundResource", R.drawable.widget_background)
            } else {
                views.setInt(R.id.widget_root, "setBackgroundColor", colors.surface)
            }
            widgetThemeIconIDs.forEach { id -> views.setInt(id, "setColorFilter", colors.primaryText) }
            widgetThemeAccentIDs.forEach { id -> views.setInt(id, "setBackgroundColor", colors.accent) }
            widgetThemeTextIDs.forEach { id -> views.setTextColor(id, colors.text) }
            widgetThemeMutedIDs.forEach { id -> views.setTextColor(id, colors.muted) }
            val rows = TodayCourseWidgetLogic.displayRows(content, spec.capacity, preferences.widgetCourseLimit)

            views.setOnClickPendingIntent(R.id.widget_root, launchPendingIntent(context))
            views.setTextViewText(
                R.id.widget_course_count,
                widgetCountText(localizedContext, content, rows),
            )
            views.setTextViewText(
                R.id.widget_day_context,
                spec.dayText,
            )
            views.setViewVisibility(
                R.id.widget_empty_state,
                if (rows.isEmpty()) View.VISIBLE else View.GONE,
            )
            views.setViewVisibility(
                R.id.widget_courses,
                if (rows.isEmpty()) View.GONE else View.VISIBLE,
            )
            views.setTextViewText(
                R.id.widget_empty_text,
                localizedContext.uiText(content.emptyMessage),
            )

            widgetRowIDs.forEachIndexed { index, ids ->
                val row = rows.getOrNull(index)
                val course = row?.course
                views.setViewVisibility(ids.container, if (course == null) View.GONE else View.VISIBLE)
                val periodEnds = spec.periodEnds[index]
                views.setViewVisibility(ids.periodEnds, if (periodEnds == null) View.GONE else View.VISIBLE)
                views.setTextViewText(ids.periodEnds, periodEnds.orEmpty())
                if (course != null) {
                    views.setViewVisibility(ids.details, if (spec.showsDetails) View.VISIBLE else View.GONE)
                    views.setTextViewText(
                        ids.name,
                        widgetTitle(localizedContext, row, content, spec.inlineSummary),
                    )
                    views.setTextViewText(
                        ids.details,
                        TodayCourseWidgetLogic.details(
                            course,
                            preferences.widgetShowsLocation,
                            preferences.widgetShowsTeacher,
                            localizedContext,
                        ),
                    )
                }
            }

            val hiddenCount = (content.courses.size - rows.count { !it.isTomorrow }).coerceAtLeast(0)
            views.setViewVisibility(
                R.id.widget_more_courses,
                if (hiddenCount > 0 && spec.showsMore) View.VISIBLE else View.GONE,
            )
            if (hiddenCount > 0) {
                views.setTextViewText(
                    R.id.widget_more_courses,
                    localizedContext.getString(R.string.widget_more_courses_format, hiddenCount),
                )
            }
            views.setContentDescription(R.id.widget_root, widgetLocalizedContext(localizedContext, content) + "; " +
                rows.joinToString("; ") { widgetTitle(localizedContext, it, content) + ", " +
                    TodayCourseWidgetLogic.details(it.course, preferences.widgetShowsLocation, preferences.widgetShowsTeacher) +
                    (widgetPeriodEnds(localizedContext, it.course)?.let { times -> ", $times" } ?: "") } +
                    if (hiddenCount > 0) "; " + localizedContext.getString(R.string.widget_more_courses_format, hiddenCount) else "")
            return views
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
