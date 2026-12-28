package com.nemoyu.wheretostudy.nativeapp

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.util.TypedValue
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewConfiguration
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

data class TimelineDay(
    val date: Calendar,
    val courses: List<Course>,
    val holidays: List<HolidayItem>,
    val deadlines: List<TimelineDeadline> = emptyList(),
    val personalActivities: List<PersonalActivity> = emptyList(),
)

enum class CalendarTimelineGridLayer {
    SELECTED_DATE_BACKGROUND,
    HOUR_LINES,
    COURSE_SLOT_LINES,
}

internal data class TimelineCourseTextSpan(val top: Float, val bottom: Float, val right: Float)

object CalendarTimelineLogic {
    const val startMinute = 8 * 60
    const val endMinute = 22 * 60
    const val selectedColumnOpacity = 0.10f
    const val courseSlotLineAlpha = 0.44f
    const val courseAccentWidthDp = 3
    const val courseMinimumHeightDp = 38
    const val activityMinimumHeightDp = 28
    private const val currentTimeSp = 10f
    private const val expandedSlotsDp = 96
    private const val clockPaddingDp = 3
    private const val clockMarginDp = 3

    fun minuteOfDay(value: String): Int? {
        val parts = value.split(':')
        if (parts.size != 2) return null
        val hour = parts[0].toIntOrNull() ?: return null
        val minute = parts[1].toIntOrNull() ?: return null
        if (hour !in 0..23 || minute !in 0..59) return null
        return hour * 60 + minute
    }

    fun position(minute: Int): Float =
        ((minute - startMinute).toFloat() / (endMinute - startMinute))
            .coerceIn(0f, 1f)

    fun hourLabelIsObscured(
        hourCenterY: Float,
        clockCenterY: Float,
        hourHalfHeight: Float,
        clockHalfHeight: Float,
    ): Boolean = abs(hourCenterY - clockCenterY) < hourHalfHeight + clockHalfHeight

    internal fun courseBreakMinutes(course: Course): List<Int> =
        AcademicScheduleLogic.multiPeriodCourseSlots(course).dropLast(1)
            .mapNotNull { minuteOfDay(it.end) }

    internal fun axisBreakMinutes(days: List<TimelineDay>): List<Int> =
        days.flatMap { day -> day.courses.flatMap(::courseBreakMinutes) }.distinct().sorted()

    // The live clock stays on its line. Move only a conflicting break label, keeping
    // its tick at the actual minute. An exact match uses the clock's own digits.
    internal fun breakLabelCenter(
        minute: Int,
        y: Float,
        currentMinute: Int?,
        clockY: Float?,
        clearance: Float,
    ): Float? = when {
        currentMinute == null || clockY == null -> y
        minute == currentMinute -> null
        minute < currentMinute -> min(y, clockY - clearance)
        else -> max(y, clockY + clearance)
    }

    fun dayColumnBounds(
        dayIndex: Int,
        dayWidth: Float,
        contentWidth: Float,
    ): Pair<Float, Float> {
        val left = dayWidth * dayIndex.coerceAtLeast(0)
        return left to min(left + dayWidth, contentWidth)
    }

    /**
     * Lines for a course time label. The label is kept on one line when it fits.
     * Otherwise it breaks after the range separator so the first line ends with the
     * hyphen and the second line holds the end time. The optional exam prefix is
     * kept when it still leaves the start time on the first line; if the prefix is
     * what makes that line overflow, it is dropped so the time range itself can use
     * both lines. The result never has more than two lines and is never ellipsized:
     * a line that still overflows is clipped by the caller.
     */
    fun timeRangeLines(
        timeRange: String,
        prefix: String,
        availableWidth: Float,
        measure: (String) -> Float,
    ): List<String> {
        val range = timeRange.trim()
        if (range.isEmpty()) return emptyList()
        val prefixed = if (prefix.isEmpty()) range else prefix + range
        if (availableWidth <= 0f || measure(prefixed) <= availableWidth) return listOf(prefixed)
        val separator = range.indexOfFirst { it in timeRangeSeparators }
        if (separator !in 1 until range.lastIndex) return listOf(prefixed)
        val first = range.substring(0, separator + 1).trimEnd()
        val second = range.substring(separator + 1).trimStart()
        if (second.isEmpty()) return listOf(prefixed)
        val prefixedFirst = prefix + first
        return if (prefix.isNotEmpty() && measure(prefixedFirst) <= availableWidth) {
            listOf(prefixedFirst, second)
        } else {
            listOf(first, second)
        }
    }

    internal fun courseTitleLineLimit(
        baselineSpan: Float,
        titleLineStep: Float,
        timeLineStep: Float,
        timeLineCount: Int,
    ): Int {
        // The first time baseline follows the last visible title baseline by a title step.
        val timeSpan = (timeLineCount - 1).coerceAtLeast(0) * timeLineStep
        val titleSteps = floor((baselineSpan - timeSpan) / titleLineStep).toInt()
        return (titleSteps + if (timeLineCount == 0) 1 else 0).coerceIn(0, 3)
    }

    internal fun courseTextRight(
        spans: List<TimelineCourseTextSpan>,
        left: Float,
        top: Float,
        bottom: Float,
    ): Float = spans.fold(left) { right, span ->
        if (top < span.bottom && bottom > span.top) max(right, span.right) else right
    }

    private val timeRangeSeparators = charArrayOf('-', '–', '—', '−', '~', '～', '－')

    // Reserve the same space for today and other dates, including when the minute changes.
    fun hourColumnPx(compact: Boolean, density: Float, clockWidthPx: Float): Int {
        val minimum = if (compact) 36 else 48
        val inset = (clockPaddingDp + clockMarginDp) * density
        return ceil(max(minimum * density, clockWidthPx + 2 * inset)).toInt()
    }

    fun clockTextSizePx(context: Context): Float =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, currentTimeSp, context.resources.displayMetrics)

    fun slotColumnPx(context: Context, compact: Boolean): Int =
        if (compact) 0 else context.dp(expandedSlotsDp)

    fun axisWidthPx(context: Context, compact: Boolean): Int {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = Typeface.DEFAULT
            textSize = clockTextSizePx(context)
            fontFeatureSettings = "tnum"
        }
        val widestDigit = (0..9).maxOf { paint.measureText("%d".format(it)) }
        val clockWidth = 4 * widestDigit + paint.measureText(":")
        return hourColumnPx(compact, context.resources.displayMetrics.density, clockWidth) +
            slotColumnPx(context, compact)
    }

    fun clockMarginPx(context: Context): Int = context.dp(clockMarginDp)

    fun dayWidthDp(compact: Boolean): Int = if (compact) 132 else 156

    fun hourHeightDp(compact: Boolean): Int = if (compact) 72 else 68

    fun totalHeightDp(compact: Boolean, showDayHeader: Boolean): Int =
        (if (showDayHeader) 72 else 0) + hourHeightDp(compact) * 14 + 2

    fun hourBounds(
        courses: List<Course>,
        deadlineMinutes: List<Int> = emptyList(),
        activityMinutes: List<Int> = emptyList(),
    ): IntRange {
        val intervals = courses.mapNotNull(AcademicScheduleLogic::interval)
        val otherMinutes = deadlineMinutes + activityMinutes
        return minOf(8, (intervals.minOfOrNull { it.first } ?: startMinute) / 60,
            (otherMinutes.minOrNull() ?: startMinute) / 60)..
            maxOf(22, ((intervals.maxOfOrNull { it.second } ?: endMinute) + 59) / 60,
                ((otherMinutes.maxOrNull() ?: endMinute) + 59) / 60)
    }

    fun courseSlotBoundaryMinutes(): List<Int> = AppMetadata.slots
        .flatMap { slot -> listOfNotNull(minuteOfDay(slot.start), minuteOfDay(slot.end)) }
        .distinct()
        .sorted()

    fun nonHourlyCourseSlotBoundaryMinutes(): List<Int> =
        courseSlotBoundaryMinutes().filter { minute -> minute % 60 != 0 }

    fun courseSlotLineColor(mutedColor: Int): Int =
        (mutedColor and 0x00FFFFFF) or
            ((255 * courseSlotLineAlpha).roundToInt().coerceIn(0, 255) shl 24)

    fun gridLayerOrder(): List<CalendarTimelineGridLayer> = listOf(
        CalendarTimelineGridLayer.SELECTED_DATE_BACKGROUND,
        CalendarTimelineGridLayer.HOUR_LINES,
        CalendarTimelineGridLayer.COURSE_SLOT_LINES,
    )

    fun dayHeaderBackgroundColor(
        selected: Boolean,
        selectedDateColor: Int,
        surfaceColor: Int,
    ): Int = if (selected) selectedDateColor else surfaceColor

    fun dayHeaderTextColor(
        selected: Boolean,
        onPrimaryColor: Int,
        defaultColor: Int,
    ): Int = if (selected) onPrimaryColor else defaultColor
}

@SuppressLint("ViewConstructor")
class CalendarTimelineView(
    context: Context,
    days: List<TimelineDay>,
    private val selectedDate: Calendar,
    private val onDaySelected: ((Calendar) -> Unit)? = null,
    private val onCourseSelected: ((Calendar, Course) -> Unit)? = null,
    private val compact: Boolean = false,
    private val showDayHeader: Boolean = true,
    private val onDeadlinesSelected: ((Calendar, List<TimelineDeadline>) -> Unit)? = null,
    private val onCourseLongPressed: ((Calendar, Course) -> Boolean)? = null,
    private val onDeadlinesLongPressed: ((Calendar, List<TimelineDeadline>) -> Boolean)? = null,
    private val isCourseShareSelected: ((Calendar, Course) -> Boolean)? = null,
    private val isDeadlineShareSelected: ((TimelineDeadline) -> Boolean)? = null,
    private val onActivitySelected: ((PersonalActivity) -> Unit)? = null,
    private val onActivityLongPressed: ((PersonalActivity) -> Boolean)? = null,
    private val isActivityShareSelected: ((PersonalActivity) -> Boolean)? = null,
) : LinearLayout(context) {
    init {
        layoutDirection = View.LAYOUT_DIRECTION_LTR
        orientation = HORIZONTAL
        isBaselineAligned = false
        setThemeBackgroundColor { Palette.surface }
        tag = "calendar.timeline.grid"
        populate(days)
    }

    fun updateDays(days: List<TimelineDay>) { removeAllViews(); populate(days) }
    fun refreshShareSelection() {
        uiDescendants(this).filterIsInstance<CalendarTimelineCanvas>().forEach { it.refreshShareSelection() }
    }

    private fun populate(days: List<TimelineDay>) {

        val deadlines = days.flatMap(TimelineDay::deadlines)
        val activityMinutes = activityMinutes(days)
        val hours = CalendarTimelineLogic.hourBounds(days.flatMap(TimelineDay::courses), deadlines.map { it.minute }, activityMinutes)
        val totalHeight = context.dp(CalendarTimelineLogic.totalHeightDp(compact, showDayHeader) +
            (hours.last - hours.first - 14) * CalendarTimelineLogic.hourHeightDp(compact) +
            (if (deadlines.isEmpty()) 0 else 24) +
            (if (activityMinutes.isEmpty()) 0 else CalendarTimelineLogic.activityMinimumHeightDp))
        val axisWidth = CalendarTimelineLogic.axisWidthPx(context, compact)
        addView(
            CalendarTimelineCanvas(
                context = context,
                layer = TimelineLayer.AXIS,
                days = days,
                selectedDate = selectedDate,
                compact = compact,
                showDayHeader = showDayHeader,
                showCourseSlots = !compact,
            ),
            LayoutParams(axisWidth, totalHeight),
        )

        val dayCanvas = CalendarTimelineCanvas(
            context = context,
            layer = TimelineLayer.DAYS,
            days = days,
            selectedDate = selectedDate,
            onDaySelected = onDaySelected,
            onCourseSelected = onCourseSelected,
            onDeadlinesSelected = onDeadlinesSelected,
            onCourseLongPressed = onCourseLongPressed,
            onDeadlinesLongPressed = onDeadlinesLongPressed,
            isCourseShareSelected = isCourseShareSelected,
            isDeadlineShareSelected = isDeadlineShareSelected,
            onActivitySelected = onActivitySelected,
            onActivityLongPressed = onActivityLongPressed,
            isActivityShareSelected = isActivityShareSelected,
            compact = compact,
            showDayHeader = showDayHeader,
            showCourseSlots = true,
        )
        if (compact) {
            addView(dayCanvas, LayoutParams(0, totalHeight, 1f))
        } else {
            val preferredDayWidth = context.dp(
                days.size.coerceAtLeast(1) * CalendarTimelineLogic.dayWidthDp(compact),
            )
            addView(
                HorizontalScrollView(context).apply {
                    id = R.id.calendar_timeline_day_scroll
                    isFillViewport = true
                    isHorizontalScrollBarEnabled = false
                    scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
                    overScrollMode = OVER_SCROLL_IF_CONTENT_SCROLLS
                    addView(
                        dayCanvas,
                        ViewGroup.LayoutParams(preferredDayWidth, totalHeight),
                    )
                },
                LayoutParams(0, totalHeight, 1f),
            )
        }
    }
}

private fun activityMinutes(days: List<TimelineDay>): List<Int> =
    days.flatMap { day -> day.personalActivities.flatMap { listOfNotNull(it.startMinute, it.endMinute) } }

private enum class TimelineLayer {
    AXIS,
    DAYS,
}

@SuppressLint("ViewConstructor")
private class CalendarTimelineCanvas(
    context: Context,
    private val layer: TimelineLayer,
    private val days: List<TimelineDay>,
    private val selectedDate: Calendar,
    private val onDaySelected: ((Calendar) -> Unit)? = null,
    private val onCourseSelected: ((Calendar, Course) -> Unit)? = null,
    private val onDeadlinesSelected: ((Calendar, List<TimelineDeadline>) -> Unit)? = null,
    private val onCourseLongPressed: ((Calendar, Course) -> Boolean)? = null,
    private val onDeadlinesLongPressed: ((Calendar, List<TimelineDeadline>) -> Boolean)? = null,
    private val isCourseShareSelected: ((Calendar, Course) -> Boolean)? = null,
    private val isDeadlineShareSelected: ((TimelineDeadline) -> Boolean)? = null,
    private val onActivitySelected: ((PersonalActivity) -> Unit)? = null,
    private val onActivityLongPressed: ((PersonalActivity) -> Boolean)? = null,
    private val isActivityShareSelected: ((PersonalActivity) -> Boolean)? = null,
    private val compact: Boolean,
    private val showDayHeader: Boolean,
    private val showCourseSlots: Boolean,
) : View(context) {
    private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")
    private val linePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Palette.border
        strokeWidth = (resources.displayMetrics.density * 0.5f).coerceAtLeast(1f)
    }
    private val slotLinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = CalendarTimelineLogic.courseSlotLineColor(Palette.muted)
        strokeWidth = (resources.displayMetrics.density * 0.75f).coerceAtLeast(1f)
        pathEffect = DashPathEffect(
            floatArrayOf(
                resources.displayMetrics.density * 4f,
                resources.displayMetrics.density * 4f,
            ),
            0f,
        )
    }
    private val coursePeriodLinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeWidth = (resources.displayMetrics.density * 0.6f).coerceAtLeast(1f)
        pathEffect = DashPathEffect(floatArrayOf(dp(3).toFloat(), dp(2).toFloat()), 0f)
    }
    private val breakMinutes = if (layer == TimelineLayer.AXIS) CalendarTimelineLogic.axisBreakMinutes(days) else emptyList()
    private val breakTickPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeWidth = resources.displayMetrics.density
        strokeCap = Paint.Cap.ROUND
    }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Palette.muted
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.NORMAL)
    }
    private val boldPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Palette.text
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
    }
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val slotLabelStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Palette.border
        style = Paint.Style.STROKE
        strokeWidth = resources.displayMetrics.density * 0.75f
    }
    private val slotAxisWidth = CalendarTimelineLogic.slotColumnPx(context, compact).toFloat()
    private val hourAxisWidth: Float get() = width - slotAxisWidth
    private val headerHeight = dp(if (showDayHeader) 72 else 0).toFloat()
    private val hourHeight = dp(CalendarTimelineLogic.hourHeightDp(compact)).toFloat()
    private val deadlineMinutes = days.flatMap(TimelineDay::deadlines).map { it.minute }
    private val activityMinutes = activityMinutes(days)
    private val pointInset = if (deadlineMinutes.isEmpty()) 0f else dp(12).toFloat()
    private val hourBounds = CalendarTimelineLogic.hourBounds(days.flatMap(TimelineDay::courses), deadlineMinutes, activityMinutes)
    private val timelineHeight = hourHeight * (hourBounds.last - hourBounds.first)
    private val activityInset = if (activityMinutes.isEmpty()) 0 else dp(CalendarTimelineLogic.activityMinimumHeightDp)
    private val totalHeight = headerHeight + timelineHeight + pointInset * 2 + dp(2) + activityInset
    private val placementsByDay by lazy { days.map(::placeBlocks) }
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
    private var touchDownX = 0f
    private var touchDownY = 0f
    private var touchMoved = false
    private var longPressConsumed = false
    private val longPress = Runnable {
        if (!touchMoved) {
            val deadlines = deadlineAt(touchDownX, touchDownY)
            val hit = if (deadlines == null) blockAt(touchDownX, touchDownY) else null
            longPressConsumed = when {
                deadlines != null -> onDeadlinesLongPressed?.invoke(deadlines.first.date.clone() as Calendar, deadlines.second) == true
                else -> when (val block = hit?.block) {
                    is CourseBlock -> onCourseLongPressed?.invoke(hit.date.clone() as Calendar, block.course) == true
                    is ActivityBlock -> onActivityLongPressed?.invoke(block.item) == true
                    null -> false
                }
            }
        }
    }
    private val shareOutline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(2).toFloat()
    }
    private val minuteInvalidation = object : Runnable {
        override fun run() {
            invalidate()
            postDelayed(this, 60_000L)
        }
    }

    init {
        isFocusable = true
        isClickable = layer == TimelineLayer.DAYS &&
            (onDaySelected != null || onCourseSelected != null || onDeadlinesSelected != null || onActivitySelected != null)
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_YES
        contentDescription = if (layer == TimelineLayer.AXIS) {
            buildAxisContentDescription()
        } else {
            buildDayContentDescription()
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val preferredWidth = when (layer) {
            TimelineLayer.AXIS -> MeasureSpec.getSize(widthMeasureSpec)
            TimelineLayer.DAYS -> if (days.size > 1) {
                dp(days.size * CalendarTimelineLogic.dayWidthDp(compact))
            } else {
                dp(160)
            }
        }
        setMeasuredDimension(
            resolveSize(preferredWidth, widthMeasureSpec),
            resolveSize(totalHeight.toInt(), heightMeasureSpec),
        )
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        removeCallbacks(minuteInvalidation)
        postDelayed(minuteInvalidation, 60_000L)
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(minuteInvalidation)
        removeCallbacks(longPress)
        super.onDetachedFromWindow()
    }

    fun refreshShareSelection() {
        if (layer == TimelineLayer.DAYS) {
            contentDescription = buildDayContentDescription()
            invalidate()
        }
    }

    private fun drawShareOutline(canvas: Canvas, bounds: RectF, radius: Float) {
        shareOutline.color = Palette.onPrimary
        val inset = dp(2).toFloat()
        val outline = RectF(bounds).apply { inset(inset, inset) }
        if (outline.width() > 0 && outline.height() > 0) canvas.drawRoundRect(outline, radius, radius, shareOutline)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        // Paint instances are cached across draws; resolve their theme colors every frame.
        linePaint.color = Palette.border
        slotLinePaint.color = CalendarTimelineLogic.courseSlotLineColor(Palette.muted)
        coursePeriodLinePaint.color = CalendarTimelineLogic.courseSlotLineColor(Palette.onPrimary)
        breakTickPaint.color = Palette.primaryText
        slotLabelStrokePaint.color = Palette.border
        textPaint.color = Palette.muted
        boldPaint.color = Palette.text
        canvas.drawColor(Palette.surface)
        when (layer) {
            TimelineLayer.AXIS -> drawAxis(canvas)
            TimelineLayer.DAYS -> drawDays(canvas)
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (layer != TimelineLayer.DAYS || days.isEmpty() || !isClickable) return false
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                touchDownX = event.x
                touchDownY = event.y
                touchMoved = false
                longPressConsumed = false
                if (onCourseLongPressed != null || onDeadlinesLongPressed != null || onActivityLongPressed != null) {
                    removeCallbacks(longPress)
                    postDelayed(longPress, ViewConfiguration.getLongPressTimeout().toLong())
                }
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (abs(event.x - touchDownX) > touchSlop || abs(event.y - touchDownY) > touchSlop) {
                    touchMoved = true
                    removeCallbacks(longPress)
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                removeCallbacks(longPress)
                if (!touchMoved && !longPressConsumed) {
                    val deadlineHit = deadlineAt(event.x, event.y)
                    if (deadlineHit != null) {
                        onDeadlinesSelected?.invoke(deadlineHit.first.date.clone() as Calendar, deadlineHit.second)
                        performClick()
                        return true
                    }
                    val hit = blockAt(event.x, event.y)
                    if (hit != null) {
                        when (val block = hit.block) {
                            is CourseBlock -> onCourseSelected?.invoke(hit.date.clone() as Calendar, block.course)
                            is ActivityBlock -> onActivitySelected?.invoke(block.item)
                        }
                        performClick()
                    } else if (showDayHeader && event.y <= headerHeight && onDaySelected != null) {
                        val dayWidth = width.toFloat() / days.size
                        val index = (event.x / dayWidth).toInt().coerceIn(days.indices)
                        onDaySelected.invoke(days[index].date.clone() as Calendar)
                        performClick()
                    }
                }
                return true
            }
            MotionEvent.ACTION_CANCEL -> {
                touchMoved = true
                removeCallbacks(longPress)
                return false
            }
        }
        return true
    }

    override fun performClick(): Boolean {
        super.performClick()
        return true
    }

    private fun drawAxis(canvas: Canvas) {
        val hourLineStart = hourAxisWidth - dp(4)
        if (showDayHeader) {
            fillPaint.color = Palette.surface
            canvas.drawRect(0f, 0f, width.toFloat(), headerHeight, fillPaint)
            boldPaint.color = Palette.text
            boldPaint.textAlign = Paint.Align.CENTER
            boldPaint.textSize = sp(12f)
            drawCenteredText(
                canvas,
                context.uiText("整点"),
                hourAxisWidth / 2f,
                headerHeight / 2f,
                boldPaint,
            )
            if (showCourseSlots) {
                drawCenteredText(
                    canvas,
                    context.uiText("课程节次"),
                    hourAxisWidth + slotAxisWidth / 2f,
                    headerHeight / 2f,
                    boldPaint,
                )
            }
        }

        canvas.drawLine(hourLineStart, headerHeight, width.toFloat(), headerHeight, linePaint)
        if (showCourseSlots) {
            canvas.drawLine(hourAxisWidth, 0f, hourAxisWidth, totalHeight, linePaint)
        }
        canvas.drawLine(width.toFloat(), 0f, width.toFloat(), totalHeight, linePaint)

        val currentMinute = currentMinuteIfVisible()
        textPaint.color = Palette.muted
        textPaint.textAlign = Paint.Align.CENTER
        textPaint.fontFeatureSettings = "tnum"
        textPaint.textSize = CalendarTimelineLogic.clockTextSizePx(context)
        val clockHalfHeight = max(dp(9).toFloat(), (textPaint.descent() - textPaint.ascent()) / 2f + dp(2))
        val clockY = currentMinute?.let {
            yForMinute(it).coerceIn(headerHeight + clockHalfHeight, totalHeight - clockHalfHeight)
        }
        textPaint.textSize = sp(if (compact) 9f else 11f)
        val labelHalfHeight = (textPaint.descent() - textPaint.ascent()) / 2f
        val labelBoundsTop = headerHeight + labelHalfHeight
        val labelBoundsBottom = totalHeight - labelHalfHeight
        val breakLabels = breakMinutes.mapNotNull { minute ->
            val y = yForMinute(minute)
            val center = CalendarTimelineLogic.breakLabelCenter(
                minute, y, currentMinute, clockY, labelHalfHeight + clockHalfHeight + dp(1),
            )
            val tickX = hourAxisWidth - dp(2)
            canvas.drawLine(tickX, y, hourAxisWidth, y, breakTickPaint)
            if (center == null) return@mapNotNull null
            if (center != y) canvas.drawLine(tickX, y, tickX, center, breakTickPaint)
            minute to center
        }
        for (hour in hourBounds) {
            val hourMinute = hour * 60
            val y = yForMinute(hourMinute)
            canvas.drawLine(hourLineStart, y, width.toFloat(), y, linePaint)
            // Center the hour label on its line; only the first/last rows are clamped
            // so the glyphs never clip against the timeline edges.
            val labelY = y.coerceIn(labelBoundsTop, labelBoundsBottom)
            if (clockY != null && CalendarTimelineLogic.hourLabelIsObscured(
                    labelY, clockY, labelHalfHeight, clockHalfHeight,
                )) continue
            if (breakLabels.any { (_, center) -> abs(center - labelY) < 2 * labelHalfHeight + dp(1) }) continue
            drawCenteredText(canvas, "%02d:00".format(hour), hourAxisWidth / 2f, labelY, textPaint)
        }
        boldPaint.color = Palette.primaryText
        boldPaint.textAlign = Paint.Align.CENTER
        boldPaint.textSize = textPaint.textSize
        boldPaint.fontFeatureSettings = "tnum"
        for ((minute, center) in breakLabels) {
            drawCenteredText(canvas, clockText(minute), hourAxisWidth / 2f, center, boldPaint)
        }

        if (showCourseSlots) {
            CalendarTimelineLogic.nonHourlyCourseSlotBoundaryMinutes().forEach { minute ->
                val y = yForMinute(minute)
                canvas.drawLine(hourAxisWidth, y, width.toFloat(), y, slotLinePaint)
            }
            AppMetadata.slots.forEach { slot ->
                val start = CalendarTimelineLogic.minuteOfDay(slot.start) ?: return@forEach
                val end = CalendarTimelineLogic.minuteOfDay(slot.end) ?: return@forEach
                val centerY = (yForMinute(start) + yForMinute(end)) / 2f
                boldPaint.color = Palette.muted
                boldPaint.textAlign = Paint.Align.CENTER
                boldPaint.textSize = sp(if (compact) 8.5f else 11f)
                textPaint.color = Palette.muted
                textPaint.textSize = sp(if (compact) 7f else 9f)
                drawCenteredText(
                    canvas,
                    context.uiText("第 ${slot.label} 节"),
                    hourAxisWidth + slotAxisWidth / 2f,
                    centerY - dp(7),
                    boldPaint,
                )
                drawCenteredText(
                    canvas,
                    "${slot.start}-${slot.end}",
                    hourAxisWidth + slotAxisWidth / 2f,
                    centerY + dp(8),
                    textPaint,
                )
            }
        }

        if (currentMinute != null && clockY != null) {
            drawCurrentTimeAxisLabel(canvas, currentMinute, clockY, clockHalfHeight)
        }
    }

    private fun drawDays(canvas: Canvas) {
        val dayWidth = width.toFloat() / days.size.coerceAtLeast(1)
        drawDayGridAndHeaders(canvas, dayWidth)
        if (compact && days.size == 1 && showCourseSlots) {
            drawCompactCourseSlotLabels(canvas)
        }
        drawTimedBlocks(canvas, dayWidth)
        drawDeadlinePoints(canvas, dayWidth)
        drawCurrentTimeLine(canvas, dayWidth)
    }

    private fun drawCompactCourseSlotLabels(canvas: Canvas) {
        boldPaint.color = Palette.muted
        boldPaint.textAlign = Paint.Align.CENTER
        boldPaint.textSize = sp(9f)
        AppMetadata.slots.forEach { slot ->
            val start = CalendarTimelineLogic.minuteOfDay(slot.start) ?: return@forEach
            val end = CalendarTimelineLogic.minuteOfDay(slot.end) ?: return@forEach
            val centerY = (yForMinute(start) + yForMinute(end)) / 2f
            val label = context.uiText("第${slot.label}节") + "  ${slot.start}-${slot.end}"
            val labelWidth = (boldPaint.measureText(label) + dp(12))
                .coerceAtMost(width - dp(16).toFloat())
            val left = dp(5).toFloat()
            val bounds = RectF(
                left,
                centerY - dp(12),
                left + labelWidth,
                centerY + dp(12),
            )
            fillPaint.color = Palette.surface
            canvas.drawRoundRect(bounds, dp(12).toFloat(), dp(12).toFloat(), fillPaint)
            canvas.drawRoundRect(bounds, dp(12).toFloat(), dp(12).toFloat(), slotLabelStrokePaint)
            drawCenteredText(canvas, label, bounds.centerX(), bounds.centerY(), boldPaint)
        }
    }

    private fun drawDayGridAndHeaders(canvas: Canvas, dayWidth: Float) {
        if (showDayHeader) {
            fillPaint.color = Palette.surface
            canvas.drawRect(0f, 0f, width.toFloat(), headerHeight, fillPaint)
        }

        CalendarTimelineLogic.gridLayerOrder().forEach { layer ->
            when (layer) {
                CalendarTimelineGridLayer.SELECTED_DATE_BACKGROUND -> if (days.size > 1) {
                    val selectedIndex = days.indexOfFirst { sameDay(it.date, selectedDate) }
                    if (selectedIndex >= 0) {
                        fillPaint.color = blend(
                            Palette.selectedDate,
                            Palette.surface,
                            CalendarTimelineLogic.selectedColumnOpacity,
                        )
                        val left = dayWidth * selectedIndex
                        canvas.drawRect(left, 0f, left + dayWidth, totalHeight, fillPaint)
                    }
                }
                CalendarTimelineGridLayer.HOUR_LINES -> for (hour in hourBounds) {
                    val y = yForMinute(hour * 60)
                    canvas.drawLine(0f, y, width.toFloat(), y, linePaint)
                }
                CalendarTimelineGridLayer.COURSE_SLOT_LINES -> if (showCourseSlots) {
                    CalendarTimelineLogic.nonHourlyCourseSlotBoundaryMinutes().forEach { minute ->
                        val y = yForMinute(minute)
                        canvas.drawLine(0f, y, width.toFloat(), y, slotLinePaint)
                    }
                }
            }
        }
        for (index in 0..days.size) {
            val x = dayWidth * index
            canvas.drawLine(x, 0f, x, totalHeight, linePaint)
        }
        canvas.drawLine(0f, headerHeight, width.toFloat(), headerHeight, linePaint)

        if (showDayHeader) {
            val formatter = SimpleDateFormat("M/d E", Locale.CHINA).apply { timeZone = shanghai }
            days.forEachIndexed { index, day ->
                val left = dayWidth * index
                val right = left + dayWidth
                val selected = sameDay(day.date, selectedDate)
                fillPaint.color = CalendarTimelineLogic.dayHeaderBackgroundColor(
                    selected = selected,
                    selectedDateColor = Palette.selectedDate,
                    surfaceColor = Palette.surface,
                )
                canvas.drawRect(left, 0f, right, headerHeight, fillPaint)
                linePaint.color = if (selected && Palette.selection.preset != "default")
                    Palette.selectedDateOutline else Palette.border
                canvas.drawLine(left, 0f, left, headerHeight, linePaint)
                canvas.drawLine(right, 0f, right, headerHeight, linePaint)
                canvas.drawLine(left, headerHeight, right, headerHeight, linePaint)
                boldPaint.color = CalendarTimelineLogic.dayHeaderTextColor(
                    selected = selected,
                    onPrimaryColor = Palette.onPrimary,
                    defaultColor = Palette.text,
                )
                boldPaint.textAlign = Paint.Align.CENTER
                boldPaint.textSize = sp(13f)
                drawCenteredText(
                    canvas,
                    formatter.format(day.date.time),
                    (left + right) / 2f,
                    dp(24).toFloat(),
                    boldPaint,
                )

                textPaint.color = if (selected) {
                    Palette.onPrimary
                } else if (day.courses.isEmpty()) {
                    Palette.muted
                } else {
                    Palette.primaryText
                }
                textPaint.textAlign = Paint.Align.CENTER
                textPaint.textSize = sp(10f)
                val detail = context.uiText(
                    if (day.courses.isEmpty()) "无课" else "${day.courses.size} 门课",
                )
                drawCenteredText(
                    canvas,
                    ellipsize(detail, dayWidth - dp(8), textPaint),
                    (left + right) / 2f,
                    dp(49).toFloat(),
                    textPaint,
                )
                if (sameDay(day.date, Calendar.getInstance(shanghai))) {
                    fillPaint.color = Palette.nowIndicator
                    canvas.drawRect(left + dp(6), headerHeight - dp(3), right - dp(6), headerHeight, fillPaint)
                }
            }
        }
    }

    private fun drawTimedBlocks(canvas: Canvas, dayWidth: Float) {
        days.forEachIndexed { dayIndex, day ->
            val placements = placementsByDay[dayIndex]
            val tracks = placements.maxOfOrNull { it.track + 1 } ?: 1
            placements.forEach { placement ->
                val blockBounds = blockBounds(placement, dayIndex, dayWidth, tracks)
                if (blockBounds.width() <= 0) return@forEach
                val block = placement.block
                if (block is ActivityBlock) {
                    drawActivityBlock(canvas, block.item, blockBounds)
                    return@forEach
                }
                val course = (block as CourseBlock).course
                val contentInset = dp(if (days.size == 1) 6 else 5)
                val left = blockBounds.left
                val right = blockBounds.right
                val top = blockBounds.top
                val bottom = blockBounds.bottom
                val cornerRadius = dp(6).toFloat()
                fillPaint.color = Palette.primaryFill
                canvas.drawRoundRect(blockBounds, cornerRadius, cornerRadius, fillPaint)

                canvas.save()
                canvas.clipPath(Path().apply {
                    addRoundRect(blockBounds, cornerRadius, cornerRadius, Path.Direction.CW)
                })
                fillPaint.color = Palette.accent
                canvas.drawRect(left, top, left + dp(CalendarTimelineLogic.courseAccentWidthDp), bottom, fillPaint)
                boldPaint.color = Palette.onPrimary
                boldPaint.textAlign = Paint.Align.LEFT
                val singleDay = days.size == 1
                boldPaint.textSize = sp(if (singleDay) 12f else 10f)
                textPaint.color = Palette.onPrimary
                textPaint.textAlign = Paint.Align.LEFT
                textPaint.textSize = sp(if (singleDay) 10f else 8f)
                val contentLeft = left + contentInset
                val availableWidth = right - contentLeft - contentInset
                val maximumBaseline = bottom - max(dp(2).toFloat(), boldPaint.descent())
                // Keep large glyphs below the clipped top edge, including the first course under all-day events.
                val topInset = dp(if (singleDay) 17 else 12).toFloat()
                var baseline = top + max(topInset, dp(2) - boldPaint.ascent())
                val textSpans = if (block.breakMinutes.isEmpty()) null else mutableListOf<TimelineCourseTextSpan>()
                fun drawCourseText(line: String, paint: Paint) {
                    canvas.drawText(line, contentLeft, baseline, paint)
                    textSpans?.add(TimelineCourseTextSpan(
                        top = baseline + paint.ascent(),
                        bottom = baseline + paint.descent(),
                        right = contentLeft + paint.measureText(line),
                    ))
                }
                fun drawWrapped(value: String, paint: Paint, maximumLines: Int, lineStep: Float) {
                    if (value.isEmpty()) return
                    wrapText(value, availableWidth, paint, maximumLines).forEach { line ->
                        if (baseline <= maximumBaseline) {
                            drawCourseText(line, paint)
                            baseline += lineStep
                        }
                    }
                }
                val titleStep = boldPaint.textSize * 1.15f
                val minimumStep = dp(if (singleDay) 16 else 11).toFloat()
                val timeStep = max(minimumStep, textPaint.textSize * 1.2f)
                val timeLines = CalendarTimelineLogic.timeRangeLines(
                    timeRange = course.timeRange,
                    prefix = if (course.eventKind == "exam") context.uiText("考试") + " · " else "",
                    availableWidth = availableWidth,
                    measure = { value -> textPaint.measureText(value) },
                )
                val titleLineLimit = CalendarTimelineLogic.courseTitleLineLimit(
                    baselineSpan = maximumBaseline - baseline,
                    titleLineStep = titleStep,
                    timeLineStep = timeStep,
                    timeLineCount = timeLines.size,
                )
                drawWrapped(course.name, boldPaint, titleLineLimit, titleStep)
                timeLines.forEach { line ->
                    drawCourseText(line, textPaint)
                    baseline += timeStep
                }
                textPaint.textSize = sp(10f)
                val placeStep = max(minimumStep, textPaint.textSize * 1.15f)
                if (timeLines.isNotEmpty()) baseline += (placeStep - timeStep).coerceAtLeast(0f)
                if (singleDay) {
                    if (course.room.isNotEmpty()) {
                        drawWrapped(course.room, textPaint, 3, placeStep)
                    }
                    if (course.teacher.isNotEmpty()) {
                        drawWrapped(context.uiText("教师：") + course.teacher, textPaint, 3, placeStep)
                    }
                } else {
                    drawWrapped(
                        course.room.ifEmpty { context.uiText("地点未标注") },
                        textPaint,
                        3,
                        placeStep,
                    )
                    drawWrapped(
                        course.teacher.takeIf(String::isNotEmpty)
                            ?.let { context.uiText("教师：") + it }
                            ?: context.uiText("教师未标注"),
                        textPaint,
                        3,
                        placeStep,
                    )
                }
                if (textSpans != null) {
                    drawCourseBreakLines(canvas, block.breakMinutes, blockBounds, contentInset, textSpans)
                }
                canvas.restore()
                if (isCourseShareSelected?.invoke(day.date, course) == true) {
                    drawShareOutline(canvas, blockBounds, cornerRadius)
                }
            }
        }
    }

    private fun drawCourseBreakLines(
        canvas: Canvas,
        minutes: List<Int>,
        bounds: RectF,
        contentInset: Int,
        textSpans: List<TimelineCourseTextSpan>,
    ) {
        val left = bounds.left + contentInset
        val right = bounds.right - contentInset
        val gap = dp(2).toFloat()
        minutes.forEach { minute ->
            val y = yForMinute(minute)
            if (y <= bounds.top || y >= bounds.bottom) return@forEach
            val lineStart = CalendarTimelineLogic.courseTextRight(textSpans, left - gap, y - gap, y + gap) + gap
            if (right - lineStart >= dp(3)) {
                canvas.drawLine(lineStart, y, right, y, coursePeriodLinePaint)
            } else {
                val accentEnd = bounds.left + dp(CalendarTimelineLogic.courseAccentWidthDp)
                canvas.drawLine(accentEnd + dp(1), y, left, y, coursePeriodLinePaint)
            }
        }
    }

    private fun drawActivityBlock(canvas: Canvas, item: PersonalActivity, bounds: RectF) {
        val radius = dp(6).toFloat()
        val accent = Palette.conferenceDeadline
        val selected = isActivityShareSelected?.invoke(item) == true
        fillPaint.color = if (selected) Palette.selectionSurface else blend(accent, Palette.surface, 0.15f)
        canvas.drawRoundRect(bounds, radius, radius, fillPaint)
        slotLabelStrokePaint.color = if (selected) Palette.primary else accent
        canvas.drawRoundRect(bounds, radius, radius, slotLabelStrokePaint)
        slotLabelStrokePaint.color = Palette.border
        val inset = dp(if (days.size == 1) 8 else 3)
        val availableWidth = bounds.width() - inset * 2
        if (availableWidth <= dp(5)) return

        canvas.save()
        canvas.clipRect(bounds)
        boldPaint.color = Palette.text
        boldPaint.textAlign = Paint.Align.LEFT
        boldPaint.textSize = sp(if (days.size == 1) 12f else 9.5f)
        val line = if (days.size == 1) 14 else 11
        val maximum = ((bounds.height() - dp(4)) / dp(line)).toInt().coerceIn(1, 2)
        val titleLines = wrapText(item.title, availableWidth, boldPaint, maximum)
        titleLines.forEachIndexed { index, title ->
            canvas.drawText(title, bounds.left + inset, bounds.top + dp(line * (index + 1)), boldPaint)
        }
        if (bounds.height() >= dp(line * (titleLines.size + 1) + 3)) {
            textPaint.color = Palette.muted
            textPaint.textAlign = Paint.Align.LEFT
            textPaint.textSize = sp(if (days.size == 1) 11f else 8.5f)
            canvas.drawText(ellipsize(item.timeRange.orEmpty(), availableWidth, textPaint),
                bounds.left + inset, bounds.top + dp(line * (titleLines.size + 1)), textPaint)
        }
        canvas.restore()
    }

    private fun drawDeadlinePoints(canvas: Canvas, dayWidth: Float) {
        days.forEachIndexed { index, day ->
            val groups = deadlineBadges(day)
            val (localLeft, localRight) = CalendarCourseworkProjection.markerHorizontalBounds(dayWidth, dp(4).toFloat())
            val left = dayWidth * index + localLeft
            val right = dayWidth * index + localRight
            groups.forEach { items ->
                val anchor = yForMinute(items.first().minute)
                val height = dp(18).toFloat()
                val bounds = RectF(left, anchor - height / 2, right, anchor + height / 2)
                fillPaint.color = Palette.primaryFill
                canvas.drawRoundRect(bounds, dp(5).toFloat(), dp(5).toFloat(), fillPaint)
                canvas.drawRoundRect(bounds, dp(5).toFloat(), dp(5).toFloat(), slotLabelStrokePaint)
                canvas.drawCircle(left, anchor, dp(3).toFloat(), fillPaint)
                // The line's Y is the true deadline. The pill has no duration.
                items.map { it.minute }.distinct().forEach { minute ->
                    val realAnchor = yForMinute(minute)
                    val halfLine = resources.displayMetrics.density / 2
                    canvas.drawRect(left, realAnchor - halfLine, right, realAnchor + halfLine, fillPaint)
                }
                if (height >= dp(12)) {
                    boldPaint.color = Palette.onPrimary
                    boldPaint.textAlign = Paint.Align.CENTER
                    boldPaint.textSize = sp(if (days.size == 1) 10f else 8f)
                    val item = items.first()
                    val label = "%02d:%02d".format(Locale.ROOT, item.minute / 60, item.minute % 60) + " · ${item.title}" +
                        if (items.size > 1) " +${items.size - 1}" else ""
                    boldPaint.textAlign = Paint.Align.LEFT
                    val baseline = anchor - (boldPaint.ascent() + boldPaint.descent()) / 2
                    canvas.drawText(ellipsize(label, right - left - dp(6), boldPaint), left + dp(3), baseline, boldPaint)
                }
                if (items.any { it.clearlyPending }) {
                    fillPaint.color = Palette.nowIndicator
                    canvas.drawCircle(left + dp(3), bounds.top, dp(3).toFloat(), fillPaint)
                    val border = slotLabelStrokePaint.color
                    slotLabelStrokePaint.color = Palette.onPrimary
                    canvas.drawCircle(left + dp(3), bounds.top, dp(3).toFloat(), slotLabelStrokePaint)
                    slotLabelStrokePaint.color = border
                }
                if (items.any { isDeadlineShareSelected?.invoke(it) == true }) {
                    drawShareOutline(canvas, bounds, dp(5).toFloat())
                }
            }
        }
    }

    private fun deadlineBadges(day: TimelineDay): List<List<TimelineDeadline>> = CalendarCourseworkProjection.badges(day.deadlines,
        kotlin.math.ceil(24.0 * 60 / CalendarTimelineLogic.hourHeightDp(compact)).toInt())

    private fun deadlineAt(x: Float, y: Float): Pair<TimelineDay, List<TimelineDeadline>>? {
        if (y < headerHeight || days.isEmpty()) return null
        val dayWidth = width.toFloat() / days.size
        val index = (x / dayWidth).toInt().takeIf { it in days.indices } ?: return null
        val day = days[index]
        val (left, right) = CalendarCourseworkProjection.markerHorizontalBounds(dayWidth, dp(4).toFloat())
        val localX = x - dayWidth * index
        val group = deadlineBadges(day).firstOrNull { items ->
            CalendarCourseworkProjection.markerHit(localX, y, left, right, yForMinute(items.first().minute), dp(18).toFloat())
        } ?: return null
        return day to group
    }

    private fun blockAt(x: Float, y: Float): BlockHit? {
        if (y < headerHeight || x < 0 || width == 0 || days.isEmpty()) return null
        val dayWidth = width.toFloat() / days.size
        val dayIndex = (x / dayWidth).toInt().takeIf { it in days.indices } ?: return null
        val placements = placementsByDay[dayIndex]
        val tracks = placements.maxOfOrNull { it.track + 1 } ?: return null
        val match = placements.firstOrNull { blockBounds(it, dayIndex, dayWidth, tracks).contains(x, y) } ?: return null
        return BlockHit(days[dayIndex].date, match.block)
    }

    private fun blockBounds(placement: BlockPlacement, dayIndex: Int, dayWidth: Float, tracks: Int): RectF {
        val block = placement.block
        val top = yForMinute(block.start) + dp(2)
        val bottom = max(top + dp(block.minimumHeight), yForMinute(block.end) - dp(2))
        val trackWidth = dayWidth / tracks
        val outerInset = dp(if (days.size == 1) 3 else 1)
        val left = dayIndex * dayWidth + placement.track * trackWidth + outerInset
        return RectF(left, top, left + trackWidth - outerInset * 2, bottom)
    }

    private fun drawCurrentTimeLine(canvas: Canvas, dayWidth: Float) {
        val now = Calendar.getInstance(shanghai)
        val todayIndex = days.indexOfFirst { sameDay(it.date, now) }
        if (todayIndex < 0) return
        val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        if (minute !in hourBounds.first * 60..hourBounds.last * 60) return
        val y = yForMinute(minute)
        val (left, right) = CalendarTimelineLogic.dayColumnBounds(
            dayIndex = todayIndex,
            dayWidth = dayWidth,
            contentWidth = width.toFloat(),
        )
        fillPaint.color = Palette.nowIndicator
        canvas.drawRect(left, y - dp(1), right, y + dp(1), fillPaint)
        canvas.drawCircle(left, y, dp(4).toFloat(), fillPaint)
    }

    private fun clockText(minute: Int): String = "%02d:%02d".format(minute / 60, minute % 60)

    private fun drawCurrentTimeAxisLabel(canvas: Canvas, minute: Int, y: Float, halfHeight: Float) {
        val label = clockText(minute)
        textPaint.textAlign = Paint.Align.CENTER
        textPaint.textSize = CalendarTimelineLogic.clockTextSizePx(context)
        val margin = CalendarTimelineLogic.clockMarginPx(context).toFloat()
        fillPaint.color = Palette.nowIndicator
        canvas.drawRoundRect(
            RectF(
                margin,
                y - halfHeight,
                hourAxisWidth - margin,
                y + halfHeight,
            ),
            halfHeight,
            halfHeight,
            fillPaint,
        )
        textPaint.color = Palette.onPrimary
        drawCenteredText(canvas, label, hourAxisWidth / 2f, y, textPaint)
    }

    private fun currentMinuteIfVisible(): Int? {
        val now = Calendar.getInstance(shanghai)
        if (days.none { sameDay(it.date, now) }) return null
        val minute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        return minute.takeIf { it in hourBounds.first * 60..hourBounds.last * 60 }
    }

    private fun yForMinute(minute: Int): Float =
        headerHeight + pointInset + timelineHeight * ((minute - hourBounds.first * 60).toFloat() /
            ((hourBounds.last - hourBounds.first) * 60)).coerceIn(0f, 1f)

    private fun holidayBadge(items: List<HolidayItem>): String = items.joinToString(" · ") {
        "${context.uiText(if (it.type == "holiday") "休" else "班")} ${it.name}"
    }

    private fun wrapText(text: String, maxWidth: Float, paint: Paint, maximumLines: Int): List<String> {
        if (text.isEmpty() || maximumLines <= 0 || maxWidth <= 0f) return emptyList()
        val tokenStarts = lineBreakPositions(text)
        val lines = mutableListOf<String>()
        var start = 0
        while (start < text.length && lines.size < maximumLines) {
            while (start < text.length && text[start].isWhitespace()) start++
            if (start >= text.length) break
            var end = text.offsetByCodePoints(start, 1)
            var fittingEnd = end
            while (paint.measureText(text, start, end) <= maxWidth) {
                fittingEnd = end
                if (end == text.length) break
                end = text.offsetByCodePoints(end, 1)
            }
            if (fittingEnd >= text.length) {
                lines += text.substring(start).trimEnd()
                break
            }
            if (lines.size == maximumLines - 1 && fittingEnd < text.length) {
                lines += ellipsize(text.substring(start), maxWidth, paint)
                break
            }
            // Prefer a token boundary (CJK character, word, time range) over
            // splitting a number or a time in the middle.
            val breakAt = tokenStarts.lastOrNull { it > start && it <= fittingEnd } ?: fittingEnd
            var lineEnd = breakAt
            while (lineEnd > start && text[lineEnd - 1].isWhitespace()) lineEnd--
            lines += text.substring(start, lineEnd)
            start = breakAt
        }
        return lines
    }

    /**
     * Start and end offsets of breakable units. CJK characters are their own units, while
     * Latin/digit runs stay together so dates, times and room numbers do not get
     * split between two digits. Closing CJK punctuation stays with the previous
     * unit so it never starts a line by itself.
     */
    private fun lineBreakPositions(text: String): List<Int> {
        val positions = mutableListOf<Int>()
        var index = 0
        while (index < text.length) {
            if (text[index].isWhitespace()) {
                index += 1
                continue
            }
            positions += index
            if (isCjkCharacter(text[index])) {
                index += 1
                while (index < text.length && isCjkPunctuation(text[index])) index += 1
            } else {
                index = text.offsetByCodePoints(index, 1)
                while (index < text.length &&
                    !text[index].isWhitespace() &&
                    !isCjkCharacter(text[index])
                ) {
                    index = text.offsetByCodePoints(index, 1)
                }
                while (index < text.length && isCjkPunctuation(text[index])) index += 1
            }
            positions += index
        }
        return positions
    }

    private fun isCjkCharacter(value: Char): Boolean = value.code in 0x2E80..0x9FFF ||
        value.code in 0xAC00..0xD7AF || value.code in 0xF900..0xFAFF

    private fun isCjkPunctuation(value: Char): Boolean = value.code in 0x3000..0x303F ||
        value.code in 0xFF00..0xFFEF

    private fun buildAxisContentDescription(): String = buildString {
        append(context.uiText("整点"))
        if (breakMinutes.isNotEmpty()) {
            append("; ${context.uiText("课间")} ")
            append(breakMinutes.joinToString(", ", transform = ::clockText))
        }
        if (showCourseSlots) {
            append("; ${context.uiText("课程节次")}; ")
            append(AppMetadata.slots.joinToString("; ") {
                context.uiText("第 ${it.label} 节") + " ${it.start}-${it.end}"
            })
        }
    }

    private fun buildDayContentDescription(): String = days.joinToString("；") { day ->
        val date = SimpleDateFormat("yyyy年M月d日", Locale.CHINA).apply { timeZone = shanghai }.format(day.date.time)
        val holidays = holidayBadge(day.holidays)
        val courses = day.courses.joinToString("，") {
            "${if (isCourseShareSelected?.invoke(day.date, it) == true) context.uiText("已选择") + " · " else ""}" +
                "${if (it.eventKind == "exam") context.uiText("考试") + " · " else ""}${context.uiText(it.timeRange)} ${it.name} ${it.room}"
        }
        listOf(
            context.uiText(date),
            holidays,
            courses.ifEmpty { context.uiText("无课") },
            day.deadlines.joinToString("，") { (if (isDeadlineShareSelected?.invoke(it) == true) context.uiText("已选择") + " · " else "") +
                "%02d:%02d".format(Locale.ROOT, it.minute / 60, it.minute % 60) + " ${it.title}" +
                if (it.clearlyPending) " · " + context.uiText("未提交") else "" },
            day.personalActivities.joinToString("，") {
                val selected = if (isActivityShareSelected?.invoke(it) == true) context.uiText("已选择") + " · " else ""
                "$selected${it.timeRange} ${it.title}"
            },
            if (day.deadlines.isNotEmpty() || day.personalActivities.isNotEmpty()) context.uiText("（北京时间）") else "",
        ).filter(String::isNotEmpty).joinToString(if (AppLocale.isEnglish(context)) ", " else "，")
    }

    private fun placeBlocks(day: TimelineDay): List<BlockPlacement> {
        val blocks: List<TimelineBlock> = day.courses.mapNotNull { course ->
            AcademicScheduleLogic.interval(course)?.let { CourseBlock(course, it.first, it.second) }
        } + day.personalActivities.mapNotNull { item ->
            val start = item.startMinute ?: return@mapNotNull null
            val end = item.endMinute ?: return@mapNotNull null
            ActivityBlock(item, start, end)
        }
        val trackEnds = mutableListOf<Int>()
        return blocks.sortedWith(compareBy<TimelineBlock> { it.start }.thenBy { it.title }).map { block ->
            val track = trackEnds.indexOfFirst { it <= block.start }.takeIf { it >= 0 } ?: trackEnds.size
            val visualEnd = block.start + kotlin.math.ceil(dp(block.minimumHeight) * 60.0 / hourHeight).toInt()
            val end = if (day.personalActivities.isEmpty()) block.end else max(block.end, visualEnd)
            if (track == trackEnds.size) trackEnds += end else trackEnds[track] = end
            BlockPlacement(block, track)
        }
    }

    private fun sameDay(left: Calendar, right: Calendar): Boolean =
        left.get(Calendar.ERA) == right.get(Calendar.ERA) &&
            left.get(Calendar.YEAR) == right.get(Calendar.YEAR) &&
            left.get(Calendar.DAY_OF_YEAR) == right.get(Calendar.DAY_OF_YEAR)

    private fun drawCenteredText(canvas: Canvas, value: String, x: Float, y: Float, paint: Paint) {
        val centeredY = y - (paint.ascent() + paint.descent()) / 2f
        canvas.drawText(value, x, centeredY, paint)
    }

    private fun ellipsize(value: String, maxWidth: Float, paint: Paint): String {
        if (paint.measureText(value) <= maxWidth) return value
        val suffix = "…"
        var end = value.length
        while (end > 0 && paint.measureText(value.substring(0, end) + suffix) > maxWidth) {
            end = value.offsetByCodePoints(end, -1)
        }
        return value.substring(0, end) + suffix
    }

    private fun blend(foreground: Int, background: Int, amount: Float): Int = Color.rgb(
        (Color.red(background) + (Color.red(foreground) - Color.red(background)) * amount).toInt(),
        (Color.green(background) + (Color.green(foreground) - Color.green(background)) * amount).toInt(),
        (Color.blue(background) + (Color.blue(foreground) - Color.blue(background)) * amount).toInt(),
    )

    private fun dp(value: Int): Int = context.dp(value)

    private fun sp(value: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_SP,
        value,
        resources.displayMetrics,
    )

    private sealed interface TimelineBlock {
        val title: String
        val start: Int
        val end: Int
        val minimumHeight: Int
    }
    private data class CourseBlock(val course: Course, override val start: Int, override val end: Int) : TimelineBlock {
        override val title get() = course.name
        override val minimumHeight = CalendarTimelineLogic.courseMinimumHeightDp
        val breakMinutes = CalendarTimelineLogic.courseBreakMinutes(course)
    }
    private data class ActivityBlock(val item: PersonalActivity, override val start: Int, override val end: Int) : TimelineBlock {
        override val title get() = item.title
        override val minimumHeight = CalendarTimelineLogic.activityMinimumHeightDp
    }
    private data class BlockPlacement(val block: TimelineBlock, val track: Int)
    private data class BlockHit(val date: Calendar, val block: TimelineBlock)
}
