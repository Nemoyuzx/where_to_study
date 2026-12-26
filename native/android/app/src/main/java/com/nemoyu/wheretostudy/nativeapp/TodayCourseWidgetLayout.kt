package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.graphics.Typeface
import android.os.Build
import android.text.StaticLayout
import android.text.TextPaint
import android.util.TypedValue
import kotlin.math.ceil

data class WidgetLayoutSpec(
    val capacity: Int,
    val paddingDp: Int,
    val showsDate: Boolean,
    val showsCount: Boolean,
    val showsDetails: Boolean,
    val showsMore: Boolean,
    val dayText: String = "",
    val periodEnds: Map<Int, String> = emptyMap(),
    val headerText: String = "",
    val inlineSummary: String? = null,
)

/** Measure the same sp text used by the launcher; Android 14's non-linear scaling is respected. */
internal object TodayCourseWidgetLayout {
    fun textPixels(context: Context, sp: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_SP, sp, context.resources.displayMetrics,
    )

    fun forSize(context: Context, content: TodayCourseWidgetContent, widthDp: Int, heightDp: Int,
        courseLimit: Int): WidgetLayoutSpec {
        val density = context.resources.displayMetrics.density
        val localized = AppLocale.wrap(context, AppPreferences(context).languageCode)
        fun paint(sp: Float, bold: Boolean = false) = TextPaint().apply {
            textSize = textPixels(context, sp)
            typeface = Typeface.create("sans", if (bold) Typeface.BOLD else Typeface.NORMAL)
        }
        fun line(sp: Float, bold: Boolean = false): Int {
            // CJK course/location names can use a taller fallback font than the Latin base face.
            val probe = "课程 Ag"
            val builder = StaticLayout.Builder.obtain(probe, 0, probe.length, paint(sp, bold), 10_000)
                .setIncludePad(false).setMaxLines(1)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) builder.setUseLineSpacingFromFallbacks(true)
            return ceil(builder.build().height / density).toInt()
        }
        val height = heightDp.takeIf { it > 0 } ?: 205
        val width = widthDp.takeIf { it > 0 } ?: 250
        val padding = if (height < 160) 8 else 12
        val header = maxOf(24, line(14f, true), line(11f, true))
        val available = height - padding * 2 - header - 4
        val nameHeight = line(13f, true)
        val detailHeight = line(10f)
        val fullRow = maxOf(40, nameHeight + detailHeight + 2)
        val details = fullRow <= available
        val row = if (details) fullRow else maxOf(40, nameHeight + 2)
        val detailPaint = paint(10f)
        val textWidth = (width - padding * 2 - 2) * density
        val status = widgetStatus(localized, content)
        val dateText = UiText.widgetContext(localized, content.dateContext)
        val dateAndStatus = listOf(status, dateText).filter(String::isNotBlank).joinToString(" · ")
        val dayText = listOf(dateAndStatus, status, content.highlightedBoundaryTime.orEmpty(), dateText)
            .firstOrNull { it.isNotBlank() && detailPaint.measureText(it) <= textWidth }.orEmpty()
        val date = dayText.isNotEmpty() && available - detailHeight - 2 >= row
        val rowSpace = available - if (date) detailHeight + 2 else 0
        val capacity = (rowSpace / row).coerceIn(1, courseLimit.coerceIn(1, 6))
        val rows = TodayCourseWidgetLogic.displayRows(content, capacity, courseLimit)
        val courseTextWidth = textWidth - 11 * density
        val more = content.courses.size > rows.count { !it.isTomorrow } &&
            rowSpace >= rows.size * row + detailHeight + 2
        val periodEnds = buildMap {
            if (!details || width < 240 || height < 160) return@buildMap
            val extraRowHeight = maxOf(40, nameHeight + detailHeight * 2 + 2) - row
            var availableHeight = rowSpace - rows.size * row - if (more) detailHeight + 2 else 0
            val prioritized = rows.indices.sortedBy { index ->
                val displayRow = rows[index]
                displayRow.isTomorrow || displayRow.course.id != content.highlightedCourseID
            }
            prioritized.forEach { index ->
                val displayRow = rows[index]
                val label = widgetPeriodEnds(localized, displayRow.course) ?: return@forEach
                if (availableHeight >= extraRowHeight && detailPaint.measureText(label) <= courseTextWidth) {
                    put(index, label)
                    availableHeight -= extraRowHeight
                }
            }
        }
        val fullTitle = localized.getString(R.string.widget_today_course_title)
        val titleWidth = paint(14f, true).measureText(fullTitle) / density
        val headerWidth = width - padding * 2 - 27
        val headerText = if (titleWidth <= headerWidth) fullTitle else localized.uiText("今日")
        val count = localized.getString(R.string.widget_today_tomorrow_count_format,
            content.courses.size, content.tomorrowCourses.size)
        val countWidth = paint(11f, true).measureText(count) / density
        val inlineSummary = content.highlightedBoundaryTime?.takeUnless { date }?.let { time ->
            val course = rows.firstOrNull { !it.isTomorrow && it.course.id == content.highlightedCourseID }?.course
            val shortStatus = when (content.highlightedCoursePhase) {
                WidgetCoursePhase.IN_PROGRESS -> localized.getString(R.string.ui_format_ends_at, time)
                WidgetCoursePhase.BREAK -> "${localized.getString(R.string.widget_break)} $time"
                else -> "${localized.uiText("下一节")} $time"
            }
            val namePaint = paint(13f, true)
            listOfNotNull(course?.let { "$shortStatus · ${it.name}" }, shortStatus, "→ $time", time)
                .firstOrNull { namePaint.measureText(it) <= courseTextWidth }
        }
        return WidgetLayoutSpec(capacity, padding, date,
            headerWidth >= titleWidth + countWidth + 8, details, more, dayText, periodEnds, headerText, inlineSummary)
    }
}
