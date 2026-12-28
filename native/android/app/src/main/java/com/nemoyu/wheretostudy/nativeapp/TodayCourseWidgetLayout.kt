package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.graphics.Typeface
import android.os.Build
import android.text.StaticLayout
import android.text.TextPaint
import android.util.TypedValue
import kotlin.math.ceil

data class WidgetTextSizes(val compact: Boolean, val short: Boolean) {
    val title = if (compact) 14f else 16f
    val name = if (compact || short) 13f else 14f
    val detail = if (compact || short) 10f else 11f
    val count = if (compact) 11f else 12f
}

data class WidgetLayoutSpec(
    val capacity: Int,
    val paddingDp: Int,
    val headerText: String,
    val count: String,
    val dayText: String,
    val showsMore: Boolean,
    val showsDetails: Boolean,
    val periodEnds: Map<Int, String>,
    val inlineSummary: String?,
    val badge: String,
    val sizes: WidgetTextSizes,
    val separateDate: String,
    val dateSp: Float,
    val daySp: Float,
    val showsEmptyIcon: Boolean,
    val emptyLabel: String,
    val emptySp: Float,
    val rowPadding: Int,
    val textWidthPx: Float,
    val showsEmptyNote: Boolean,
    val emptyLines: Int,
) {
    val showsDate get() = dayText.isNotEmpty()
    val compact get() = sizes.compact
    val titleSp get() = sizes.title
    val nameSp get() = sizes.name
    val detailSp get() = sizes.detail
    val countSp get() = sizes.count
}

internal object TodayCourseWidgetLayout {
    fun textPixels(context: Context, sp: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_SP, sp, context.resources.displayMetrics,
    )

    private fun paint(context: Context, sp: Float, bold: Boolean = false) = TextPaint().apply {
        textSize = textPixels(context, sp)
        typeface = Typeface.create("sans", if (bold) Typeface.BOLD else Typeface.NORMAL)
    }

    // Keep the entire time range. Drop the last optional field before it would be cut in half.
    fun detailLine(context: Context, spec: WidgetLayoutSpec, fields: List<String>): String {
        val paint = paint(context, spec.detailSp)
        return (fields.size downTo 2).asSequence().map { fields.take(it).joinToString(" · ") }
            .firstOrNull { paint.measureText(it) <= spec.textWidthPx } ?: fields.first()
    }

    /** Measure the launcher's real sp scale, including Android 14's nonlinear scaling. */
    fun forSize(context: Context, content: TodayCourseWidgetContent, widthDp: Int, heightDp: Int,
        courseLimit: Int): WidgetLayoutSpec {
        val density = context.resources.displayMetrics.density
        val localized = AppLocale.wrap(context, AppPreferences(context).languageCode)
        fun line(sp: Float, bold: Boolean = false): Int {
            val probe = "课程 Ag"
            val builder = StaticLayout.Builder.obtain(probe, 0, probe.length, paint(context, sp, bold), 10_000)
                .setIncludePad(false).setMaxLines(1)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) builder.setUseLineSpacingFromFallbacks(true)
            return ceil(builder.build().height / density).toInt()
        }
        val height = heightDp.takeIf { it > 0 } ?: 205
        val width = widthDp.takeIf { it > 0 } ?: 250
        val compact = width < 230
        val padding = if (height < 160) 8 else if (compact || height < 200) 10 else 14
        val widthPx = (width - 2 * padding - 2) * density
        val coursePx = widthPx - 11 * density
        val sizes = WidgetTextSizes(compact, height < 180)
        val titleSp = sizes.title
        val nameSp = sizes.name
        val detailSp = sizes.detail
        val countSp = sizes.count
        val titlePaint = paint(context, titleSp, true)
        val headerWidth = widthPx - 27 * density
        val fullTitle = localized.getString(R.string.widget_today_course_title)
        val title = if (titlePaint.measureText(fullTitle) <= headerWidth) fullTitle else localized.uiText("今日")
        val count = if (content.courses.isEmpty()) "" else localized.getString(
            R.string.widget_course_count_format, content.courses.size,
        ).takeIf { titlePaint.measureText(title) + paint(context, countSp, true).measureText(it) +
            4 * density <= headerWidth }.orEmpty()
        val header = maxOf(24, line(titleSp, true), line(countSp, true))
        val available = height - padding * 2 - header
        val nameHeight = maxOf(line(nameSp, true), line(11f, true) + 2)
        val detailHeight = line(detailSp)
        val hintHeight = line(11f)
        val emptyToday = content.courses.isEmpty() || !content.hasSchedule
        val details = available >= maxOf(32, nameHeight + detailHeight) + 4
        val row = maxOf(32, nameHeight + if (details) detailHeight else 0)
        val emptyHeight = maxOf(22, line(13f, true)) + 10
        val status = if (emptyToday) "" else widgetStatus(localized, content)
        val date = if (content.hasSchedule) UiText.widgetContext(localized, content.dateContext) else ""
        val shortDate = if (content.hasSchedule) UiText.widgetContext(localized, content.shortDateContext) else ""
        val combined = listOf(date, status).filter(String::isNotBlank).joinToString(" · ")
        fun fits(text: String, sp: Float) = text.isNotBlank() && paint(context, sp).measureText(text) <= widthPx
        val daySpace = available - (if (emptyToday) emptyHeight else row + 4)
        val dateHeight = detailHeight + 4
        val daySp = if (fits(combined, detailSp)) detailSp else 10f
        val dayText = when {
            daySpace < dateHeight -> ""
            fits(combined, daySp) -> combined
            else -> listOf(status, content.highlightedBoundaryTime.orEmpty(), date, shortDate)
                .firstOrNull { fits(it, daySp) }.orEmpty()
        }
        // Prefer a single date/status line when wrapping would displace a course.
        val heading = line(11f, true) + 8
        val limit = courseLimit.coerceIn(1, 6)
        val requiredToday = if (emptyToday) 0 else minOf(limit, content.courses.size)
        val possibleTomorrow = if (emptyToday) 0 else minOf(limit - requiredToday, content.tomorrowCourses.size)
        val dateSp = if (fits(date, detailSp)) detailSp else 9f
        val extraDateHeight = line(dateSp) + 3
        val singleLineSpace = available - if (dayText.isEmpty()) 0 else dateHeight
        val fitsTomorrow = ((singleLineSpace - 4 - heading - requiredToday * row) / row).coerceIn(0, possibleTomorrow)
        val requiredRows = (requiredToday + fitsTomorrow) * row + if (fitsTomorrow > 0) heading else 0
        val separateDate = if (!emptyToday && status.isNotEmpty() && dayText.isNotEmpty() && dayText != combined &&
            singleLineSpace >= extraDateHeight + 4 + requiredRows) {
            listOf(date, shortDate).firstOrNull { fits(it, dateSp) }.orEmpty()
        } else ""
        val space = singleLineSpace - if (separateDate.isEmpty()) 0 else extraDateHeight
        val emptyNote = emptyToday && content.hasSchedule && !compact &&
            widgetStatus(localized, content).let { it.isNotBlank() && it != localized.uiText(content.emptyMessage) } &&
            space >= emptyHeight + hintHeight
        val empty = if (emptyToday) emptyHeight + (if (emptyNote) hintHeight else 0) else 0
        val rowSpace = space - empty - 4
        val today = minOf(requiredToday, (rowSpace / row).coerceAtLeast(1))
        // Tomorrow requires room for both a heading and a complete first row. Never trade away today.
        val tomorrow = if (today < content.courses.size || !content.hasSchedule || !details) 0 else
            minOf(content.tomorrowCourses.size, limit - today, ((rowSpace - today * row - heading) / row).coerceAtLeast(0))
        val capacity = today + tomorrow
        val rows = TodayCourseWidgetLogic.displayRows(content, capacity, courseLimit)
        var remaining = rowSpace - capacity * row - (if (tomorrow > 0) heading else 0)
        val more = today < content.courses.size && remaining >= hintHeight + 2
        if (more) remaining -= hintHeight + 2

        // As on iPhone, only today's rows have period ends and a phase badge.
        val periodEnds = buildMap {
            if (!details || compact) return@buildMap
            val labelPaint = paint(context, detailSp)
            val order = (0 until today).sortedBy { rows[it].course.id != content.highlightedCourseID }
            for (index in order) {
                val label = widgetPeriodEnds(localized, rows[index].course) ?: continue
                if (remaining >= detailHeight && labelPaint.measureText(label) <= coursePx) {
                    put(index, label)
                    remaining -= detailHeight
                }
            }
        }
        val namePaint = paint(context, nameSp, true)
        val inline = content.highlightedBoundaryTime?.takeIf { dayText.isEmpty() }?.let { time ->
            val course = rows.firstOrNull { TodayCourseWidgetLogic.phase(it, content) != null }?.course
            val shortStatus = when (content.highlightedCoursePhase) {
                WidgetCoursePhase.IN_PROGRESS -> localized.getString(R.string.ui_format_ends_at, time)
                WidgetCoursePhase.BREAK -> "${localized.getString(R.string.widget_break)} $time"
                else -> "${localized.uiText("下一节")} $time"
            }
            listOfNotNull(course?.let { "$shortStatus · ${it.name}" }, shortStatus, "→ $time", time)
                .firstOrNull { namePaint.measureText(it) <= coursePx }
        }
        val badge = when (content.highlightedCoursePhase) {
            WidgetCoursePhase.IN_PROGRESS -> localized.uiText("进行中")
            WidgetCoursePhase.BREAK -> localized.getString(R.string.widget_break)
            WidgetCoursePhase.UPCOMING -> localized.uiText("下一节")
            else -> ""
        }.takeIf { inline == null && (!compact || content.highlightedCoursePhase == WidgetCoursePhase.UPCOMING) &&
            paint(context, 11f, true).measureText(it) + 15 * density < coursePx * 0.55f }.orEmpty()
        val emptyLines = if (emptyToday && !content.hasSchedule && space >= emptyHeight + line(13f, true)) 2 else 1
        var emptyLabel = if (!emptyToday) "" else localized.uiText(content.emptyMessage)
        // Give a narrow empty state the icon's space before shortening its message.
        val showIcon = emptyToday && content.hasSchedule &&
            paint(context, 9f, true).measureText(emptyLabel) <= widthPx - 30 * density
        val emptyWidth = widthPx - (if (showIcon) 30 else 8) * density
        fun emptyFits(sp: Float) = paint(context, sp, true).measureText(emptyLabel) <= emptyWidth
        if (!content.hasSchedule && emptyLines == 1 && !emptyFits(9f)) emptyLabel = localized.uiText("暂无数据")
        val emptySp = if (emptyLines > 1 || emptyFits(13f)) 13f else if (emptyFits(11f)) 11f else 9f
        return WidgetLayoutSpec(
            capacity = capacity, paddingDp = padding, headerText = title, count = count, dayText = dayText,
            showsMore = more, showsDetails = details, periodEnds = periodEnds, inlineSummary = inline,
            badge = badge, sizes = sizes, separateDate = separateDate, dateSp = dateSp, daySp = daySp,
            showsEmptyIcon = showIcon, emptyLabel = emptyLabel, emptySp = emptySp,
            rowPadding = (remaining / (2 * capacity.coerceAtLeast(1))).coerceIn(0, 3),
            textWidthPx = coursePx, showsEmptyNote = emptyNote, emptyLines = emptyLines,
        )
    }
}
