package com.nemoyu.wheretostudy.nativeapp

import android.app.AlertDialog
import android.app.DatePickerDialog
import android.app.Dialog
import android.animation.ValueAnimator
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.TransitionDrawable
import android.os.Build
import android.os.Bundle
import android.transition.Fade
import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import android.net.Uri
import android.text.TextUtils
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.view.ViewTreeObserver
import android.view.Window
import android.view.WindowManager
import android.view.VelocityTracker
import android.view.accessibility.AccessibilityEvent
import android.view.animation.AccelerateDecelerateInterpolator
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.PopupWindow
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.AccessibilityDelegateCompat
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.atomic.AtomicBoolean
import java.lang.ref.WeakReference
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

internal enum class TeachingCalendarMode(val label: String) {
    DAY("日"),
    WEEK("周"),
    MONTH("月"),
    YEAR("年"),
}

internal class TeachingCalendarSessionState(
    selectedDateMillis: Long = System.currentTimeMillis(),
    selectedModeName: String = TeachingCalendarMode.WEEK.name,
    monthExpanded: Boolean = true,
    initialMonthSheetPosition: Float? = null,
    initialMonthDetailsDateKey: String? = null,
    initialMonthDetailsScrollY: Int = 0,
    initialDayWeekAgendaExpanded: Boolean = true,
) {
    val selectedDate: Calendar = Calendar.getInstance(SHANGHAI).apply {
        timeInMillis = selectedDateMillis
    }
    var selectedMode: TeachingCalendarMode = TeachingCalendarMode.entries
        .firstOrNull { it.name == selectedModeName }
        ?: TeachingCalendarMode.WEEK
    var monthSheetPosition: Float = initialMonthSheetPosition
        ?.coerceIn(0f, 2f)
        ?: if (monthExpanded) 0f else 1f
    var monthExpanded: Boolean
        get() = monthSheetPosition < 0.5f
        set(value) {
            monthSheetPosition = if (value) 0f else 1f
        }
    var monthDetailsDateKey: String? = initialMonthDetailsDateKey
        private set
    var monthDetailsScrollY: Int = initialMonthDetailsScrollY.coerceAtLeast(0)
        private set
    var dayWeekAgendaExpanded: Boolean = initialDayWeekAgendaExpanded
    private var allDayScrollDate: String? = null
    private var allDayScrollX = 0

    fun savedAllDayScrollX(date: String): Int = if (date == allDayScrollDate) allDayScrollX else 0

    fun updateAllDayScrollX(date: String, offset: Int) {
        allDayScrollDate = date
        allDayScrollX = offset.coerceAtLeast(0)
    }

    var preferredDayOfMonth: Int = selectedDate.get(Calendar.DAY_OF_MONTH)
    val shareSelection = CalendarEventSelection()

    fun savedMonthDetailsScrollY(dateKey: String): Int {
        if (monthDetailsDateKey != dateKey) resetMonthDetailsScroll(dateKey)
        return monthDetailsScrollY
    }

    fun updateMonthDetailsScroll(dateKey: String, scrollY: Int) {
        if (monthDetailsDateKey != dateKey) resetMonthDetailsScroll(dateKey)
        monthDetailsScrollY = scrollY.coerceAtLeast(0)
    }

    fun resetMonthDetailsScroll(dateKey: String) {
        monthDetailsDateKey = dateKey
        monthDetailsScrollY = 0
    }

    private companion object {
        val SHANGHAI: TimeZone = TimeZone.getTimeZone("Asia/Shanghai")
    }
}

private typealias Mode = TeachingCalendarMode

private enum class CalendarSupplementaryKind {
    HOLIDAY,
    ASSIGNMENT,
    SCHOOL_NOTICE,
    COMPETITION,
    CONFERENCE_OR_JOURNAL,
    SUMMER_CAMP_OR_PRE_ADMISSION,
    HACKATHON,
    CUSTOM,
    PERSONAL_ACTIVITY,
}

private data class CalendarSupplementaryItem(
    val kind: CalendarSupplementaryKind,
    val title: String,
    val subtitle: String?,
    val deadlineItem: PublicDeadlineItem? = null,
    val courseDetailKey: String? = null,
    val selectionItem: CalendarShareItem? = null,
    val personalActivity: PersonalActivity? = null,
    val category: String? = null,
) {
    val detail: String? get() = listOfNotNull(category, subtitle).joinToString(" · ").ifEmpty { null }
}

private enum class MonthCalendarEntryKind {
    HOLIDAY,
    COURSE,
    ASSIGNMENT,
    SCHOOL_NOTICE,
    COMPETITION,
    CONFERENCE_OR_JOURNAL,
    SUMMER_CAMP_OR_PRE_ADMISSION,
    HACKATHON,
    CUSTOM,
    PERSONAL_ACTIVITY,
    OVERFLOW,
}

private data class MonthCalendarEntry(
    val title: String,
    val kind: MonthCalendarEntryKind,
    val deadlineItem: PublicDeadlineItem? = null,
)

private data class MonthEntriesRenderState(
    val entries: List<MonthCalendarEntry>,
    val selected: Boolean,
    val dateMillis: Long,
    var slotCapacity: Int = -1,
)

private data class MonthDayCellState(
    val dateMillis: Long,
)

private data class CenteredAgendaRow(
    val title: String,
    val subtitle: String?,
    val accent: Int,
    val deadlineItem: PublicDeadlineItem? = null,
    val courseDetailKey: String? = null,
    val selectionItem: CalendarShareItem? = null,
    val personalActivity: PersonalActivity? = null,
)

private class MonthExpansionIndicatorView(context: Context) : View(context) {
    private val indicatorPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeCap = Paint.Cap.ROUND
        strokeWidth = context.dp(4).toFloat()
    }
    private var expansionProgress = 0f

    fun setExpansionProgress(progress: Float) {
        expansionProgress = progress.coerceIn(0f, 1f)
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        indicatorPaint.color = Palette.muted
        indicatorPaint.alpha = 140
        val angle = Math.toRadians((24f * expansionProgress).toDouble())
        val segmentLength = context.dp(20).toFloat()
        val horizontal = (cos(angle) * segmentLength).toFloat()
        val vertical = (sin(angle) * segmentLength).toFloat()
        val centerX = width / 2f
        val centerY = height / 2f - context.dp(1)
        canvas.drawLine(centerX - horizontal, centerY + vertical, centerX, centerY, indicatorPaint)
        canvas.drawLine(centerX, centerY, centerX + horizontal, centerY + vertical, indicatorPaint)
    }
}

private class MonthDetailsScrollView(context: Context) : ScrollView(context) {
    var isDetailsScrollingEnabled: Boolean = false

    override fun onInterceptTouchEvent(event: MotionEvent): Boolean =
        isDetailsScrollingEnabled && super.onInterceptTouchEvent(event)

    override fun onTouchEvent(event: MotionEvent): Boolean =
        isDetailsScrollingEnabled && super.onTouchEvent(event)
}

private class MonthGridViewport(context: Context) : FrameLayout(context) {
    override fun dispatchDraw(canvas: Canvas) {
        val saveCount = canvas.save()
        canvas.clipRect(0f, 0f, width.toFloat(), height.toFloat())
        super.dispatchDraw(canvas)
        canvas.restoreToCount(saveCount)
    }
}

object TeachingCalendarLogic {
    const val swipeThresholdDp = 72
    const val expansionVelocityThresholdDpPerSecond = 640f
    const val monthSheetExpandedPosition = 0f
    const val monthSheetDetailsPosition = 1f
    const val monthSheetWeekPosition = 2f
    const val phoneModeSwitchHeightDp = 38
    const val phoneModeTabHeightDp = 32
    const val phoneNavigationHeightDp = 36
    const val phoneDateStripHeightDp = 56
    const val phoneDateStripGapDp = 6
    const val collapsedMonthDayTopPaddingDp = 5
    const val expandedMonthDayTopPaddingDp = 5
    const val monthWeekdayHeaderHeightDp = 26
    const val monthWeekdayHeaderBottomMarginDp = 8
    const val monthDragHandleHeightDp = 28
    const val preferredMonthDetailsViewportHeightDp = 160
    const val compactCalendarBreakpointDp = 1200
    // The floating phone navigation is 56dp tall with a 10dp bottom margin.
    // Keep a small visual gap without shrinking the fixed month viewport by
    // the former 34dp of unused space.
    const val bottomNavigationContentInsetDp = 78
    const val compactAgendaHeaderHeightDp = 34
    const val expandedAgendaHeaderHeightDp = 36
    const val agendaAnimationDurationMillis = 220L
    const val pageAnimationDurationMillis = 300L
    const val almanacAdviceMinimumTextHeightDp = 36
    const val almanacAdviceLineExtraDp = 2

    fun modeTransitionDirection(fromIndex: Int, toIndex: Int): Int = when {
        toIndex > fromIndex -> 1
        toIndex < fromIndex -> -1
        else -> 0
    }

    internal fun pageTransitionOffsets(
        direction: Int,
        distance: Float,
    ): CalendarPageTransitionOffsets {
        val resolvedDirection = direction.compareTo(0)
        val resolvedDistance = abs(distance)
        return CalendarPageTransitionOffsets(
            incomingStartX = resolvedDirection * resolvedDistance,
            outgoingEndX = -resolvedDirection * resolvedDistance,
        )
    }

    fun calendarWeekNumber(date: Calendar): Int = (date.clone() as Calendar).apply {
        firstDayOfWeek = Calendar.MONDAY
        minimalDaysInFirstWeek = 4
    }.get(Calendar.WEEK_OF_YEAR)

    fun movedMonth(date: Calendar, direction: Int, preferredDayOfMonth: Int): Calendar =
        (date.clone() as Calendar).apply {
            set(Calendar.DAY_OF_MONTH, 1)
            add(Calendar.MONTH, direction)
            set(
                Calendar.DAY_OF_MONTH,
                preferredDayOfMonth.coerceIn(1, getActualMaximum(Calendar.DAY_OF_MONTH)),
            )
        }

    fun movedYear(date: Calendar, direction: Int, preferredDayOfMonth: Int): Calendar =
        (date.clone() as Calendar).apply {
            set(Calendar.DAY_OF_MONTH, 1)
            add(Calendar.YEAR, direction)
            set(
                Calendar.DAY_OF_MONTH,
                preferredDayOfMonth.coerceIn(1, getActualMaximum(Calendar.DAY_OF_MONTH)),
            )
        }

    fun weekAxisLabel(calendarWeek: Int, teachingWeek: Int?, english: Boolean = false): String {
        val teaching = teachingWeek?.takeIf { it > 0 } ?: "—"
        return if (english) {
            "Cal $calendarWeek\nTeach $teaching"
        } else {
            "公历 $calendarWeek\n教学 $teaching"
        }
    }

    fun weekAccessibilityLabel(
        calendarWeek: Int,
        teachingWeek: Int?,
        english: Boolean = false,
    ): String = if (english) {
        "Calendar week $calendarWeek, " +
            (teachingWeek?.let { "teaching week $it" } ?: "teaching week unavailable")
    } else {
        "公历第${calendarWeek}周，" +
            (teachingWeek?.let { "第${it}教学周" } ?: "暂无教学周信息")
    }

    fun monthOverflowDescription(hiddenCount: Int): String =
        "月视图还有 ${hiddenCount.coerceAtLeast(0)} 项日程，请选择日期后在下方查看"

    fun yearCourseOpacity(courseCount: Int): Float {
        if (courseCount <= 0) return 0f
        val count = courseCount.toFloat()
        return 0.12f + 0.72f * count / (count + 3f)
    }

    fun phoneDateCellWidth(screenWidthDp: Int, leadingWidthDp: Int = 0): Int =
        ((screenWidthDp - 24 - leadingWidthDp - 6 * 2) / 7).coerceIn(
            if (leadingWidthDp > 0) 34 else 40,
            64,
        )

    fun swipePageDirection(
        deltaXDp: Float,
        deltaYDp: Float,
        thresholdDp: Int = swipeThresholdDp,
    ): Int {
        val horizontalDistance = abs(deltaXDp)
        val verticalDistance = abs(deltaYDp)
        if (horizontalDistance < thresholdDp || horizontalDistance <= verticalDistance * 1.4f) {
            return 0
        }
        return if (deltaXDp < 0f) 1 else -1
    }

    fun canMoveMonthSheet(
        deltaXDp: Float,
        deltaYDp: Float,
        currentPosition: Float,
        thresholdDp: Int,
        detailsCanScrollBackward: Boolean = false,
    ): Boolean {
        val horizontalDistance = abs(deltaXDp)
        val verticalDistance = abs(deltaYDp)
        if (verticalDistance < thresholdDp || verticalDistance <= horizontalDistance * 1.2f) {
            return false
        }
        if (routesMonthDragToDetails(
                currentPosition,
                deltaYDp,
                detailsCanScrollBackward,
            )
        ) {
            return false
        }
        return when {
            deltaYDp < 0f -> currentPosition < monthSheetWeekPosition
            deltaYDp > 0f -> currentPosition > monthSheetExpandedPosition
            else -> false
        }
    }

    fun routesMonthDragToDetails(
        currentPosition: Float,
        deltaYDp: Float,
        detailsCanScrollBackward: Boolean = false,
    ): Boolean = currentPosition >= monthSheetWeekPosition &&
        (deltaYDp < 0f || detailsCanScrollBackward)

    fun monthCellHeightDp(expanded: Boolean): Int = if (expanded) 82 else 46

    fun expandedMonthCellHeightDp(
        monthViewHeightDp: Int,
        verticalPaddingDp: Int,
        weekdayReservedHeightDp: Int,
        dragHandleReservedHeightDp: Int,
    ): Int =
        (monthViewHeightDp - verticalPaddingDp - weekdayReservedHeightDp -
            dragHandleReservedHeightDp).coerceAtLeast(0) / 6

    fun collapsedMonthRowHeightPx(
        contentWidthPx: Int,
        horizontalCellMarginsPx: Int,
        cellBottomMarginPx: Int,
        availableGridHeightPx: Int,
        rowCount: Int,
        columnCount: Int = 7,
        preferredDetailsHeightPx: Int = 0,
        minimumRowHeightPx: Int = 0,
    ): Int {
        if (rowCount <= 0 || columnCount <= 0) return 0
        val cellWidth = (contentWidthPx - horizontalCellMarginsPx.coerceAtLeast(0))
            .coerceAtLeast(0) / columnCount
        val squareRowHeight = cellWidth + cellBottomMarginPx.coerceAtLeast(0)
        val gridHeight = availableGridHeightPx.coerceAtLeast(0)
        // Wide cells can fill the whole viewport at the details anchor. Leave space
        // for the agenda while keeping the date and markers readable in short windows.
        val readableGridHeight = minOf(minimumRowHeightPx.coerceAtLeast(0), gridHeight / rowCount) * rowCount
        val detailsHeight = preferredDetailsHeightPx.coerceIn(0, gridHeight - readableGridHeight)
        return minOf(squareRowHeight, (gridHeight - detailsHeight) / rowCount)
    }

    fun monthRowHeightPx(position: Float, collapsedHeightPx: Int, expandedHeightPx: Int): Int =
        interpolateMonthMetric(
            collapsedHeightPx.coerceIn(0, expandedHeightPx.coerceAtLeast(0)),
            expandedHeightPx.coerceAtLeast(0),
            monthCellExpansionProgress(position),
        )

    fun monthNavigationBottomInsetPx(
        bodyHeightPx: Int,
        navigationOverlapPx: Int?,
        gapPx: Int,
        fallbackInsetPx: Int,
    ): Int {
        val inset = when {
            navigationOverlapPx == null -> fallbackInsetPx
            navigationOverlapPx <= 0 -> 0
            else -> navigationOverlapPx + gapPx.coerceAtLeast(0)
        }
        return inset.coerceIn(0, bodyHeightPx.coerceAtLeast(0))
    }

    fun monthSheetDragPosition(
        deltaYDp: Float,
        startPosition: Float,
        travelDp: Float = (monthCellHeightDp(true) - monthCellHeightDp(false)) * 6f,
        weekTravelDp: Float = travelDp,
    ): Float {
        val start = if (startPosition.isFinite()) startPosition.coerceIn(0f, 2f) else 0f
        val first = if (travelDp.isFinite()) travelDp.coerceAtLeast(0f) else 0f
        val second = if (weekTravelDp.isFinite()) weekTravelDp.coerceAtLeast(0f) else 0f
        val total = first + second
        if (!deltaYDp.isFinite() || deltaYDp == 0f || total <= 0f || !total.isFinite()) return start
        val distance = (monthSheetPhysicalDistanceDp(start, first, second) - deltaYDp).coerceIn(0f, total)
        return when {
            distance <= 0f -> 0f
            distance >= total -> 2f
            distance < first && first > 0f -> distance / first
            second > 0f -> 1f + (distance - first) / second
            else -> 1f
        }
    }

    private fun monthSheetPhysicalDistanceDp(position: Float, first: Float, second: Float): Float =
        position.coerceIn(0f, 1f) * first + (position - 1f).coerceIn(0f, 1f) * second

    fun monthDetailsDragOverflowDp(
        deltaYDp: Float,
        startPosition: Float,
        travelDp: Float = (monthCellHeightDp(true) - monthCellHeightDp(false)) * 6f,
        weekTravelDp: Float = travelDp,
    ): Float {
        if (!deltaYDp.isFinite() || deltaYDp >= 0f) return 0f
        val start = if (startPosition.isFinite()) startPosition.coerceIn(0f, 2f) else 0f
        val first = if (travelDp.isFinite()) travelDp.coerceAtLeast(0f) else 0f
        val second = if (weekTravelDp.isFinite()) weekTravelDp.coerceAtLeast(0f) else 0f
        val total = first + second
        if (total <= 0f || !total.isFinite()) return 0f
        val distanceToDetails = total - monthSheetPhysicalDistanceDp(start, first, second)
        return (-deltaYDp - distanceToDetails).coerceAtLeast(0f)
    }

    fun settledMonthSheetPosition(
        position: Float,
        velocityYDpPerSecond: Float,
        velocityThresholdDpPerSecond: Float = expansionVelocityThresholdDpPerSecond,
    ): Int {
        val resolved = position.coerceIn(0f, 2f)
        if (abs(velocityYDpPerSecond) >= velocityThresholdDpPerSecond) {
            return if (velocityYDpPerSecond < 0f) {
                (kotlin.math.floor((resolved + 0.001f).toDouble()).toInt() + 1).coerceAtMost(2)
            } else {
                (kotlin.math.ceil((resolved - 0.001f).toDouble()).toInt() - 1).coerceAtLeast(0)
            }
        }
        return resolved.roundToInt().coerceIn(0, 2)
    }

    fun interpolateMonthMetric(collapsed: Int, expanded: Int, progress: Float): Int =
        (collapsed + (expanded - collapsed) * progress.coerceIn(0f, 1f)).roundToInt()

    fun monthCellExpansionProgress(position: Float): Float =
        1f - position.coerceIn(monthSheetExpandedPosition, monthSheetDetailsPosition)

    fun monthSelectedWeekProgress(position: Float): Float =
        (position - monthSheetDetailsPosition).coerceIn(0f, 1f)

    @Suppress("UNUSED_PARAMETER")
    fun monthRowHeightDp(
        position: Float,
        rowIndex: Int,
        selectedWeekIndex: Int,
        expandedHeightDp: Int = monthCellHeightDp(true),
    ): Int {
        // The second transition clips and translates the intact grid, matching
        // iOS. Individual week rows must not be squashed as details move up.
        val expandedProgress = monthCellExpansionProgress(position)
        return interpolateMonthMetric(
            minOf(monthCellHeightDp(false), expandedHeightDp.coerceAtLeast(0)),
            expandedHeightDp.coerceAtLeast(0),
            expandedProgress,
        )
    }

    fun monthGridViewportHeight(
        position: Float,
        rowCount: Int,
        rowHeight: Int,
    ): Int {
        val resolvedRows = rowCount.coerceAtLeast(0)
        val resolvedRowHeight = rowHeight.coerceAtLeast(0)
        if (resolvedRows == 0) return 0
        val fullHeight = resolvedRows * resolvedRowHeight
        return (fullHeight -
            (fullHeight - resolvedRowHeight) * monthSelectedWeekProgress(position))
            .roundToInt()
            .coerceAtLeast(resolvedRowHeight)
    }

    fun monthGridContentHeight(rowCount: Int, rowHeight: Int): Int =
        rowCount.coerceAtLeast(0) * rowHeight.coerceAtLeast(0)

    fun monthGridTranslationY(
        position: Float,
        selectedWeekIndex: Int,
        rowHeight: Int,
    ): Int = -(
        selectedWeekIndex.coerceAtLeast(0) * rowHeight.coerceAtLeast(0) *
            monthSelectedWeekProgress(position)
        ).roundToInt()

    fun monthEntryAvailableHeightDp(
        cellHeightDp: Int,
        expandedProgress: Float,
        labelHeightDp: Int = 24,
    ): Int {
        val resolved = expandedProgress.coerceIn(0f, 1f)
        val bottomPadding = interpolateMonthMetric(5, 2, resolved)
        val markerHeight = interpolateMonthMetric(12, 0, resolved)
        return (cellHeightDp - expandedMonthDayTopPaddingDp - bottomPadding -
            labelHeightDp - markerHeight).coerceAtLeast(0)
    }

    fun monthEntrySlotCapacity(
        availableHeightDp: Int,
        entryHeightDp: Int = 14,
        entrySpacingDp: Int = 1,
    ): Int {
        if (availableHeightDp <= 0 || entryHeightDp <= 0) return 0
        return ((availableHeightDp + entrySpacingDp) / (entryHeightDp + entrySpacingDp))
            .coerceAtLeast(0)
    }

    fun visibleMonthEntryCount(entryCount: Int, slotCapacity: Int): Int {
        val count = entryCount.coerceAtLeast(0)
        val capacity = slotCapacity.coerceAtLeast(0)
        return if (count > capacity) (capacity - 1).coerceAtLeast(0) else count
    }

    fun hiddenMonthEntryCount(entryCount: Int, slotCapacity: Int): Int =
        (entryCount - visibleMonthEntryCount(entryCount, slotCapacity)).coerceAtLeast(0)

    fun agendaVisibleItemCount(itemCount: Int, compactWeek: Boolean): Int =
        if (compactWeek && itemCount > 3) 2 else itemCount.coerceIn(0, 3)

    fun agendaHiddenItemCount(itemCount: Int, compactWeek: Boolean): Int =
        (itemCount - agendaVisibleItemCount(itemCount, compactWeek)).coerceAtLeast(0)

    fun allDayLabelSizePx(preferredPx: Float, textWidthPx: Float, availablePx: Int): Float {
        if (textWidthPx <= 0f) return preferredPx
        return preferredPx * (availablePx / textWidthPx).coerceIn(0.72f, 1f)
    }

    fun dayWeekVisibleCourseCount(courseCount: Int): Int = courseCount.coerceAtLeast(0)

    fun shouldShowDayWeekCourseContent(courseCount: Int, expanded: Boolean): Boolean =
        courseCount > 0 && expanded

    fun monthSelectionTransitionDirection(
        fromYear: Int,
        fromMonth: Int,
        toYear: Int,
        toMonth: Int,
    ): Int = (toYear * 12 + toMonth).compareTo(fromYear * 12 + fromMonth)

    fun monthHorizontalPaddingDp(usesBottomNavigation: Boolean): Int =
        if (usesBottomNavigation) 0 else 16

    fun calendarContentBottomInsetDp(usesBottomNavigation: Boolean): Int =
        if (usesBottomNavigation) bottomNavigationContentInsetDp else 0

    fun monthDaySelectionTargetPosition(): Float = monthSheetDetailsPosition

    fun monthDetailsBorderWidthDp(): Float = 0f

    fun monthCellBorderColor(
        supplementaryKind: DeadlineVisualKind?,
        today: Boolean,
        assignmentColor: Int,
        schoolNoticeColor: Int,
        publicDeadlineColor: Int,
        todayColor: Int,
        conferenceDeadlineColor: Int = publicDeadlineColor,
        summerCampDeadlineColor: Int = publicDeadlineColor,
        hackathonDeadlineColor: Int = publicDeadlineColor,
        customDeadlineColor: Int = publicDeadlineColor,
    ): Int = when (supplementaryKind) {
        DeadlineVisualKind.ASSIGNMENT -> assignmentColor
        DeadlineVisualKind.SCHOOL_NOTICE -> schoolNoticeColor
        DeadlineVisualKind.COMPETITION -> publicDeadlineColor
        DeadlineVisualKind.CONFERENCE_OR_JOURNAL -> conferenceDeadlineColor
        DeadlineVisualKind.SUMMER_CAMP_OR_PRE_ADMISSION -> summerCampDeadlineColor
        DeadlineVisualKind.HACKATHON -> hackathonDeadlineColor
        DeadlineVisualKind.CUSTOM -> customDeadlineColor
        null -> if (today) todayColor else Color.TRANSPARENT
    }

    fun monthCellBorderWidthDp(
        supplementaryKind: DeadlineVisualKind?,
        today: Boolean,
    ): Float = when {
        supplementaryKind != null -> YearCalendarLogic.supplementaryOuterBorderWidthDp()
        today -> YearCalendarLogic.todayBorderWidthDp()
        else -> 0f
    }

    fun monthCellInnerBorderWidthDp(): Float =
        YearCalendarLogic.supplementaryInnerBorderWidthDp()

    fun monthCellInnerBorderInsetDp(): Float =
        YearCalendarLogic.supplementaryInnerBorderInsetDp()

    fun monthEntryTextColor(selected: Boolean, textColor: Int, onPrimaryColor: Int): Int =
        if (selected) onPrimaryColor else textColor

    fun monthEntryBackgroundColor(
        selected: Boolean,
        surfaceVariantColor: Int,
        selectedDateColor: Int,
    ): Int = if (selected) selectedDateColor else surfaceVariantColor

    data class PeriodEndRow(val period: String, val end: String, val breakMinutes: Int?)

    fun coursePeriodEndRows(course: Course): List<PeriodEndRow> {
        val slots = AcademicScheduleLogic.courseSlots(course)
        return slots.mapIndexed { index, period ->
            val end = AcademicScheduleLogic.minute(period.end)
            val next = AcademicScheduleLogic.minute(slots.getOrNull(index + 1)?.start)
            val gap = if (end != null && next != null && next > end) next - end else null
            PeriodEndRow(period.label, period.end, gap)
        }
    }

    fun courseDetailLines(course: Course): List<String> = buildList {
        if (course.eventKind == "exam") add("考试")
        add("时间：${course.timeRange.ifEmpty { "未标注" }}")
        if (course.eventKind != "exam") add("节次：${course.sectionText.ifEmpty { "未标注" }}")
        add("地点：${course.room.ifEmpty { "未标注" }}")
        if (course.eventKind != "exam") {
            add("教师：${course.teacher.ifEmpty { "未标注" }}")
            add("周次：${course.weekText.ifEmpty { course.weekNumbers.joinToString(",") }}")
        }
        val periodEndRows = coursePeriodEndRows(course)
        if (periodEndRows.isNotEmpty()) {
            add("每节下课时间")
            periodEndRows.forEach { (period, time, minutes) ->
                val rest = minutes?.let { " · 课间 $it 分钟" }.orEmpty()
                add("第 $period 节：$time$rest")
            }
        }
    }

}

internal data class CalendarPageTransitionOffsets(
    val incomingStartX: Float,
    val outgoingEndX: Float,
)

private class WeekAgendaLabel(context: Context) : TextView(context) {
    private val preferredSize by lazy { textSize }
    private val naturalWidth by lazy { android.text.Layout.getDesiredWidth(text, paint) }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED) {
            val available = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
            val size = TeachingCalendarLogic.allDayLabelSizePx(preferredSize, naturalWidth, available)
            if (textSize != size) setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, size)
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }
}

private class CalendarSwipeContainer(
    context: MainActivity,
) : FrameLayout(context) {
    var onPageSwipe: ((Int) -> Unit)? = null
    var onMonthSheetSettled: ((Float) -> Unit)? = null
        set(value) {
            field = value
            sendAccessibilityEvent(AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED)
        }
    var onMonthSheetProgress: ((Float) -> Unit)? = null
    var monthSheetTravelDp: (() -> Pair<Float, Float>)? = null
    var monthSheetPosition: Float = TeachingCalendarLogic.monthSheetExpandedPosition
        set(value) {
            field = value.coerceIn(
                TeachingCalendarLogic.monthSheetExpandedPosition,
                TeachingCalendarLogic.monthSheetWeekPosition,
            )
            sendAccessibilityEvent(AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED)
        }
    var swipeEnabled: Boolean = true
    private var downX = 0f
    private var downY = 0f
    private var gestureEligible = false
    private var claimedGesture = 0
    private var childCancelled = false
    private var gestureStartedInMonthDetails = false
    private var monthDetailsCouldScrollBackwardAtGestureStart = false
    private var monthDragStartPosition = TeachingCalendarLogic.monthSheetExpandedPosition
    private var monthDragPosition = TeachingCalendarLogic.monthSheetExpandedPosition
    private var monthExpandedTravelDp = 0f
    private var monthWeekTravelDp = 0f
    private var monthDetailsDragStartScrollY = 0
    private var velocityTracker: VelocityTracker? = null
    private val density = resources.displayMetrics.density
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop / density

    init {
        isFocusable = true
        ViewCompat.setAccessibilityDelegate(this, object : AccessibilityDelegateCompat() {
            override fun onInitializeAccessibilityNodeInfo(
                host: View,
                info: AccessibilityNodeInfoCompat,
            ) {
                super.onInitializeAccessibilityNodeInfo(host, info)
                if (swipeEnabled && onPageSwipe != null) {
                    info.addAction(
                        AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_SCROLL_FORWARD,
                    )
                    info.addAction(
                        AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_SCROLL_BACKWARD,
                    )
                }
                if (onMonthSheetSettled != null) {
                    info.contentDescription = when (monthSheetPosition.roundToInt()) {
                        0 -> "月历，已展开"
                        1 -> "月历与当日日程"
                        else -> "选中周与当日日程"
                    }
                    if (monthSheetPosition < TeachingCalendarLogic.monthSheetWeekPosition) {
                        info.addAction(
                            AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_COLLAPSE,
                        )
                    }
                    if (monthSheetPosition > TeachingCalendarLogic.monthSheetExpandedPosition) {
                        info.addAction(
                            AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_EXPAND,
                        )
                    }
                }
            }

            override fun performAccessibilityAction(host: View, action: Int, args: Bundle?): Boolean {
                if (swipeEnabled && onPageSwipe != null) {
                    val pageDirection = when (action) {
                        AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_SCROLL_FORWARD.id -> 1
                        AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_SCROLL_BACKWARD.id -> -1
                        else -> 0
                    }
                    if (pageDirection != 0) {
                        post { onPageSwipe?.invoke(pageDirection) }
                        return true
                    }
                }
                val target = when (action) {
                    AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_EXPAND.id ->
                        monthSheetPosition.roundToInt() - 1
                    AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_COLLAPSE.id ->
                        monthSheetPosition.roundToInt() + 1
                    else -> return super.performAccessibilityAction(host, action, args)
                }.coerceIn(0, 2)
                if (onMonthSheetSettled == null || target == monthSheetPosition.roundToInt()) return false
                post { onMonthSheetSettled?.invoke(target.toFloat()) }
                return true
            }
        })
    }

    private fun restoreParentInterception() {
        parent?.requestDisallowInterceptTouchEvent(false)
    }

    private fun cancelChild(event: MotionEvent) {
        if (childCancelled) return
        val cancelEvent = MotionEvent.obtain(event).apply { action = MotionEvent.ACTION_CANCEL }
        super.dispatchTouchEvent(cancelEvent)
        cancelEvent.recycle()
        childCancelled = true
    }

    private fun monthDetailsScrollView(): MonthDetailsScrollView? =
        findViewById(R.id.calendar_month_selected_details)

    private fun containsTouch(view: View?, x: Float, y: Float): Boolean {
        if (view == null || view.visibility != View.VISIBLE || view.width <= 0 || view.height <= 0) {
            return false
        }
        val containerLocation = IntArray(2).also(::getLocationOnScreen)
        val viewLocation = IntArray(2).also(view::getLocationOnScreen)
        val left = (viewLocation[0] - containerLocation[0]).toFloat()
        val top = (viewLocation[1] - containerLocation[1]).toFloat()
        return x >= left && x <= left + view.width && y >= top && y <= top + view.height
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        // When the details ScrollView is disabled at the middle detent it may decline
        // ACTION_DOWN. Keep the container as the touch target for the full sequence so
        // the later MOVE can still be claimed by the three-position month sheet.
        val participatesInCalendarGesture = gestureEligible ||
            (event.actionMasked == MotionEvent.ACTION_DOWN && swipeEnabled)
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.x
                downY = event.y
                // A drag that starts on a scrollable all-day row belongs to that row,
                // even at its ends. The page must not steal it and change the date.
                val strip = findViewById<View?>(R.id.calendar_all_day_strip)
                val scrollsAllDay = strip is HorizontalScrollView && containsTouch(strip, downX, downY) &&
                    (strip.canScrollHorizontally(-1) || strip.canScrollHorizontally(1))
                gestureEligible = swipeEnabled && !scrollsAllDay
                claimedGesture = 0
                childCancelled = false
                monthDragStartPosition = monthSheetPosition
                monthDragPosition = monthSheetPosition
                val measuredTravel = monthSheetTravelDp?.invoke()
                monthExpandedTravelDp = measuredTravel?.first ?: 0f
                monthWeekTravelDp = measuredTravel?.second ?: 0f
                val details = monthDetailsScrollView()
                gestureStartedInMonthDetails = containsTouch(details, event.x, event.y)
                monthDetailsCouldScrollBackwardAtGestureStart =
                    gestureStartedInMonthDetails && details?.canScrollVertically(-1) == true
                monthDetailsDragStartScrollY = details?.scrollY ?: 0
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain().also { it.addMovement(event) }
                if (gestureEligible) {
                    parent?.requestDisallowInterceptTouchEvent(true)
                }
            }
            MotionEvent.ACTION_MOVE -> {
                velocityTracker?.addMovement(event)
                if (gestureEligible && claimedGesture == 0) {
                    val deltaX = (event.x - downX) / density
                    val deltaY = (event.y - downY) / density
                    if (abs(deltaX) >= touchSlop || abs(deltaY) >= touchSlop) {
                        claimedGesture = when {
                            abs(deltaX) > abs(deltaY) * 1.12f -> 1
                            onMonthSheetSettled != null && TeachingCalendarLogic.canMoveMonthSheet(
                                deltaXDp = deltaX,
                                deltaYDp = deltaY,
                                currentPosition = monthDragStartPosition,
                                thresholdDp = touchSlop.roundToInt().coerceAtLeast(6),
                                detailsCanScrollBackward =
                                    monthDetailsCouldScrollBackwardAtGestureStart,
                            ) -> 2
                            gestureStartedInMonthDetails &&
                                TeachingCalendarLogic.routesMonthDragToDetails(
                                    currentPosition = monthDragStartPosition,
                                    deltaYDp = deltaY,
                                    detailsCanScrollBackward =
                                        monthDetailsCouldScrollBackwardAtGestureStart,
                                ) -> -2
                            else -> -1
                        }
                        if (claimedGesture > 0) {
                            parent?.requestDisallowInterceptTouchEvent(true)
                            cancelChild(event)
                        } else if (claimedGesture == -1) {
                            restoreParentInterception()
                        }
                    }
                }
                if (claimedGesture == 2) {
                    val deltaY = (event.y - downY) / density
                    monthDragPosition = TeachingCalendarLogic.monthSheetDragPosition(
                        deltaYDp = deltaY,
                        startPosition = monthDragStartPosition,
                        travelDp = monthExpandedTravelDp,
                        weekTravelDp = monthWeekTravelDp,
                    )
                    onMonthSheetProgress?.invoke(monthDragPosition)
                    val overflowDp = TeachingCalendarLogic.monthDetailsDragOverflowDp(
                        deltaYDp = deltaY,
                        startPosition = monthDragStartPosition,
                        travelDp = monthExpandedTravelDp,
                        weekTravelDp = monthWeekTravelDp,
                    )
                    if (overflowDp > 0f) {
                        monthDetailsScrollView()?.scrollTo(
                            0,
                            monthDetailsDragStartScrollY + (overflowDp * density).roundToInt(),
                        )
                    }
                    return true
                }
                if (claimedGesture > 0) return true
            }
            MotionEvent.ACTION_UP -> {
                velocityTracker?.addMovement(event)
                velocityTracker?.computeCurrentVelocity(1000)
                val deltaX = (event.x - downX) / density
                val deltaY = (event.y - downY) / density
                if (gestureEligible && claimedGesture == 1) {
                    val direction = TeachingCalendarLogic.swipePageDirection(deltaX, deltaY)
                    gestureEligible = false
                    restoreParentInterception()
                    if (direction != 0) post { onPageSwipe?.invoke(direction) }
                    return true
                }
                if (gestureEligible && claimedGesture == 2) {
                    val velocityY = (velocityTracker?.yVelocity ?: 0f) / density
                    val target = TeachingCalendarLogic.settledMonthSheetPosition(
                        position = monthDragPosition,
                        velocityYDpPerSecond = velocityY,
                    )
                    gestureEligible = false
                    restoreParentInterception()
                    velocityTracker?.recycle()
                    velocityTracker = null
                    post { onMonthSheetSettled?.invoke(target.toFloat()) }
                    return true
                }
                gestureEligible = false
                claimedGesture = 0
                restoreParentInterception()
                velocityTracker?.recycle()
                velocityTracker = null
            }
            MotionEvent.ACTION_CANCEL -> {
                if (claimedGesture == 2) {
                    monthDetailsScrollView()?.scrollTo(0, monthDetailsDragStartScrollY)
                    post { onMonthSheetSettled?.invoke(monthDragStartPosition.roundToInt().toFloat()) }
                }
                gestureEligible = false
                claimedGesture = 0
                restoreParentInterception()
                velocityTracker?.recycle()
                velocityTracker = null
            }
        }
        return super.dispatchTouchEvent(event) || participatesInCalendarGesture
    }
}

internal fun buildAlmanacAdviceRow(
    context: Context,
    label: String,
    value: String,
    color: Int,
): LinearLayout = object : LinearLayout(context) {
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val labelView = findViewById<TextView>(R.id.calendar_almanac_advice_label)
        val naturalLabelWidth = maxOf(
            context.dp(24),
            ceil(android.text.Layout.getDesiredWidth(labelView.text, labelView.paint)).toInt() +
                labelView.compoundPaddingLeft + labelView.compoundPaddingRight,
        )
        val availableWidth = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
        val gap = context.dp(7)
        val stacked = MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED &&
            AlmanacAdviceLayoutLogic.shouldStack(
                availableWidth, naturalLabelWidth, gap,
                ceil(context.dp(80) * resources.configuration.fontScale).toInt(),
            )
        orientation = if (stacked) VERTICAL else HORIZONTAL
        val maximumLabelLines = if (stacked) Int.MAX_VALUE else 1
        if (labelView.maxLines != maximumLabelLines) labelView.setSingleLine(!stacked)
        (getChildAt(0).layoutParams as LinearLayout.LayoutParams).apply {
            width = if (stacked) ViewGroup.LayoutParams.WRAP_CONTENT else naturalLabelWidth
            height = ViewGroup.LayoutParams.WRAP_CONTENT
            marginEnd = if (stacked) 0 else gap
        }
        (getChildAt(1).layoutParams as LinearLayout.LayoutParams).apply {
            width = if (stacked) ViewGroup.LayoutParams.MATCH_PARENT else 0
            weight = if (stacked) 0f else 1f
            topMargin = if (stacked) gap else 0
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }
}.apply {
    id = R.id.calendar_almanac_advice_row
    orientation = LinearLayout.HORIZONTAL
    gravity = Gravity.TOP
    isBaselineAligned = false
    background = themedRoundedBackground(context, { Palette.background }, { Palette.border }, radius = 7)
    setPadding(context.dp(9), context.dp(8), context.dp(9), context.dp(8))
    layoutParams = LinearLayout.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.WRAP_CONTENT,
    ).apply { topMargin = context.dp(7) }
    val adviceRow = this
    addView(TextView(context).apply {
        id = R.id.calendar_almanac_advice_label
        text = context.uiText(label)
        textSize = 12f
        minWidth = context.dp(24)
        minHeight = context.dp(24)
        gravity = Gravity.CENTER
        setThemeTextColor { color }
        setTypeface(typeface, Typeface.BOLD)
        addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(value: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(value: CharSequence?, start: Int, before: Int, count: Int) {
                // Fixed-width TextView text replacement can otherwise only invalidate its old layout.
                if (before != 0 || count != 0) adviceRow.requestLayout()
            }
            override fun afterTextChanged(value: android.text.Editable?) = Unit
        })
    }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
        marginEnd = context.dp(7)
    })
    addView(TextView(context).apply {
        id = R.id.calendar_almanac_advice_text
        text = value
        textSize = 12f
        setThemeTextColor { Palette.muted }
        includeFontPadding = true
        setLineSpacing(
            context.dp(TeachingCalendarLogic.almanacAdviceLineExtraDp).toFloat(),
            1f,
        )
        setPadding(
            0,
            0,
            0,
            context.dp(TeachingCalendarLogic.almanacAdviceLineExtraDp),
        )
        minHeight = context.dp(TeachingCalendarLogic.almanacAdviceMinimumTextHeightDp)
    }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
}

internal class TeachingCalendarPage(
    private val activity: MainActivity,
    private val scheduleRepository: ScheduleRepository,
    private val holidayRepository: HolidayRepository,
    private val dailyInfoRepository: CalendarDailyInfoRepository,
    private val preferences: AppPreferences,
    private val availableWidthDp: Int,
    private val sessionState: TeachingCalendarSessionState,
    private val usesBottomNavigation: Boolean,
    private val personalActivityStore: PersonalActivityStore,
    sharedTimetables: List<StoredSharedTimetable> = emptyList(),
) {
    private val sharedCourses = SharedTimetableProjection(sharedTimetables)
    private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")
    private val selectedDate = sessionState.selectedDate
    private var selectedMode: Mode
        get() = sessionState.selectedMode
        set(value) {
            sessionState.selectedMode = value
        }
    private var monthSheetPosition: Float
        get() = sessionState.monthSheetPosition
        set(value) {
            sessionState.monthSheetPosition = value.coerceIn(0f, 2f)
        }
    private var renderedMonthSheetPosition = monthSheetPosition
    private var expandedMonthCellHeightDp = TeachingCalendarLogic.monthCellHeightDp(true)
    private var collapsedMonthRowHeightPx: Int? = null
    private var monthExpansionAnimator: ValueAnimator? = null
    private var monthAnimationView: ViewGroup? = null
    private var agendaExpansionMotion: DisclosureMotionController? = null
    private var agendaAnimationSection: View? = null
    private var pendingAgendaRefreshDateKey: String? = null
    private var pendingPageDirection = 0
    private var pendingModeSelectionFrom: Mode? = null
    private var pendingMonthSelectionStartPosition: Float? = null
    private var pendingMonthSelectionTargetPosition: Float? = null
    private var calendarHostRoot: View? = null
    private var calendarRenderAction: (() -> Unit)? = null
    private var activePopupAnchor: YearCalendarView? = null
    private var activePopup: PopupWindow? = null
    private var activePopupDetailsHost: LinearLayout? = null
    private var activePopupDateMillis: Long? = null
    private var activeYearCalendar: YearCalendarView? = null
    private var activeSelectionDialog: Dialog? = null
    private var activeSelectionDialogHost: View? = null
    private val shareSelection get() = sessionState.shareSelection
    private var personalActivities = runCatching(personalActivityStore::snapshot)
    private var personalActivitiesByDay = personalActivities.getOrDefault(emptyList()).groupBy(PersonalActivity::date)
    private val personalActivityUi = PersonalActivityUi(activity, personalActivityStore, ::onPersonalActivityChanged)

    private data class ShareSelectionRow(val item: CalendarShareItem, val originalBackground: Drawable?, val originalDescription: CharSequence?)
    private data class ShareSelectionBar(val count: TextView, val share: View)

    private fun synchronizeShareSelection(): Boolean {
        val qmplus = activity.qmplusState()
        val changed = shareSelection.synchronize(scheduleRepository.schedule, activity.calendarShareCredentialScope(),
            LocalDataCoordinator.snapshot(), qmplus.generation, qmplus.isFeatureEnabled)
        if (!shareSelection.active) return changed
        shareSelection.revalidate { item ->
            when (item.key.kind) {
                CalendarShareKind.COURSE, CalendarShareKind.EXAM -> item
                else -> resolveExternalShareItem(item, keepUnavailable = true)
            }
        }
        return changed
    }

    private fun resolveExternalShareItem(item: CalendarShareItem, keepUnavailable: Boolean): CalendarShareItem? {
        val date = item.key.date
        return when (item.key.kind) {
            CalendarShareKind.ASSIGNMENT -> {
                val projected = timelineDeadlines().asSequence().filter { it.date == date }.map(shareSelection::assignment)
                val cloud = dailyInfoRepository.assignments(date).orEmpty().asSequence().mapNotNull(shareSelection::assignment)
                (projected + cloud).firstOrNull { it.key == item.key } ?: item.takeIf {
                    keepUnavailable && if (it.key.identity.first().startsWith("qmplus:")) activity.qmplusState().snapshot == null
                    else dailyInfoRepository.allAssignments() == null && dailyInfoRepository.assignments(date) == null
                }
            }
            CalendarShareKind.CUSTOM -> {
                val snapshot = dailyInfoRepository.deadlines(date)
                snapshot?.items?.asSequence()?.filter(::deadlineIsEnabled)?.mapNotNull(shareSelection::custom)
                    ?.firstOrNull { it.key == item.key } ?: item.takeIf { keepUnavailable && snapshot == null }
            }
            CalendarShareKind.PERSONAL_ACTIVITY -> personalActivities.getOrDefault(emptyList())
                .firstOrNull { it.id == item.key.identity.singleOrNull() }?.let(shareSelection::personalActivity)
            else -> null
        }
    }

    private fun personalActivitiesOn(date: Calendar): List<PersonalActivity> =
        personalActivitiesByDay[CampusPublicDay.date(date.timeInMillis)].orEmpty()

    private fun onPersonalActivityChanged(date: String?) {
        personalActivities = runCatching(personalActivityStore::snapshot)
        personalActivitiesByDay = personalActivities.getOrDefault(emptyList()).groupBy(PersonalActivity::date)
        date?.let(CampusPublicDay::calendar)?.let { next ->
            if (!sameDay(next, selectedDate)) {
                selectDate(next)
                sessionState.resetMonthDetailsScroll(date)
            }
        }
        calendarRenderAction?.invoke()
    }

    private fun openPersonalActivity(item: PersonalActivity) {
        if (shareSelection.active) {
            toggleShareItem(shareSelection.personalActivity(item))
        } else {
            activeSelectionDialog?.dismiss()
            dismissYearPopover()
            personalActivityUi.details(item)
        }
    }

    private fun cancelShareSelection() {
        shareSelection.cancel()
        updateShareSelectionViews()
    }

    private fun shareSelectedEvents() {
        synchronizeShareSelection()
        shareSelection.revalidate { item ->
            if (item.key.kind == CalendarShareKind.COURSE || item.key.kind == CalendarShareKind.EXAM) item
            else resolveExternalShareItem(item, keepUnavailable = false)
        }
        if (shareSelection.count == 0) {
            updateShareSelectionViews()
            return
        }
        dismissYearPopover()
        activeSelectionDialog?.dismiss()
        val timetable = shareSelection.courseTimetable()
        if (timetable != null) activity.previewSelectedTimetable(timetable)
        else activity.previewSelectedEvents(shareSelection.text(activity::uiText))
    }

    private fun shareSelectionBar(): LinearLayout = LinearLayout(activity).apply {
        id = R.id.calendar_share_selection_bar
        gravity = Gravity.CENTER_VERTICAL
        orientation = LinearLayout.HORIZONTAL
        background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = 8)
        setPadding(activity.dp(10), activity.dp(3), activity.dp(3), activity.dp(3))
        val count = TextView(activity).apply {
            textSize = 12f
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        addView(count, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        addView(fixedTab(activity, activity.uiText("取消多选"), ::cancelShareSelection).apply {
            minimumHeight = activity.dp(40)
            textSize = 13f
            setPadding(activity.dp(8), 0, activity.dp(8), 0)
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, activity.dp(40)))
        val share = fixedTab(activity, activity.uiText("分享所选"), ::shareSelectedEvents).apply {
            minimumHeight = activity.dp(40)
            textSize = 13f
            setPadding(activity.dp(8), 0, activity.dp(8), 0)
            setSelectedStyle(activity, true)
        }
        addView(share, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, activity.dp(40)).apply { marginStart = activity.dp(4) })
        tag = ShareSelectionBar(count, share)
        applyShareSelectionBar(this, tag as ShareSelectionBar)
    }

    private fun applyShareSelectionBar(view: View, binding: ShareSelectionBar) {
        view.visibility = if (shareSelection.active) View.VISIBLE else View.GONE
        binding.count.text = activity.getString(R.string.calendar_share_selected_count).replace("{count}", shareSelection.count.toString())
        binding.share.isEnabled = shareSelection.count > 0
        binding.share.alpha = if (binding.share.isEnabled) 1f else 0.5f
    }

    private fun applyShareSelectionRow(view: View, binding: ShareSelectionRow) {
        val selected = shareSelection.contains(binding.item)
        view.isSelected = selected
        view.background = if (selected) themedRoundedBackground(activity, { Palette.selectionSurface }, { Palette.primary },
            radius = 6, borderWidthDp = 1.5f) else binding.originalBackground
        view.contentDescription = if (shareSelection.active || binding.originalDescription.isNullOrBlank()) {
            listOfNotNull(binding.item.title, binding.item.key.date, binding.item.time).joinToString("，")
        } else binding.originalDescription
        ViewCompat.setStateDescription(view, if (shareSelection.active) activity.uiText(if (selected) "已选择" else "未选择") else null)
    }

    private fun updateShareSelectionViews() {
        listOfNotNull(calendarHostRoot, activePopupDetailsHost, activeSelectionDialogHost).forEach { root ->
            uiDescendants(root).forEach { view ->
                when (val binding = view.tag) {
                    is ShareSelectionBar -> applyShareSelectionBar(view, binding)
                    is ShareSelectionRow -> applyShareSelectionRow(view, binding)
                }
                if (view is CalendarTimelineView) view.refreshShareSelection()
            }
        }
    }

    private fun toggleShareItem(item: CalendarShareItem): Boolean {
        val activeBeforeSync = shareSelection.active
        if (synchronizeShareSelection() && activeBeforeSync) {
            updateShareSelectionViews()
            return false
        }
        val current = if (item.course != null || item.key.kind == CalendarShareKind.EXAM) {
            val date = CampusPublicDay.calendar(item.key.date) ?: return false
            ScheduleLogic.courses(scheduleRepository.schedule, date).asSequence().mapNotNull { shareSelection.course(date, it) }
                .firstOrNull { it.key == item.key }
        } else resolveExternalShareItem(item, keepUnavailable = false)
        if (current == null) return false
        shareSelection.toggle(current)
        performCalendarHaptic()
        updateShareSelectionViews()
        return true
    }

    private fun bindShareSelection(view: View, item: CalendarShareItem?, normalClick: (() -> Unit)? = null) {
        if (item == null) {
            normalClick?.let { click -> view.setOnClickListener { click() } }
            return
        }
        view.isClickable = true
        view.isFocusable = true
        val binding = ShareSelectionRow(item, view.background, view.contentDescription)
        view.tag = binding
        applyShareSelectionRow(view, binding)
        view.setOnClickListener {
            if (shareSelection.active) toggleShareItem(item) else normalClick?.invoke()
        }
        view.setOnLongClickListener { toggleShareItem(item) }
    }

    private fun activateTimelineCourse(day: Calendar, course: Course) {
        val item = shareSelection.course(day, course)
        if (shareSelection.active && item != null) toggleShareItem(item) else showCourseDetails(day, course)
    }

    private fun holdTimelineCourse(day: Calendar, course: Course): Boolean =
        shareSelection.course(day, course)?.let(::toggleShareItem) ?: false

    private fun isTimelineCourseSelected(day: Calendar, course: Course): Boolean = shareSelection.contains(shareSelection.course(day, course))

    private fun activateTimelineDeadlines(day: Calendar, items: List<TimelineDeadline>) {
        val single = items.singleOrNull()
        if (shareSelection.active && single != null) toggleShareItem(shareSelection.assignment(single))
        else showTimelineDeadlineDetails(day, items)
    }

    private fun holdTimelineDeadlines(day: Calendar, items: List<TimelineDeadline>): Boolean {
        val single = items.singleOrNull()
        if (single != null) return toggleShareItem(shareSelection.assignment(single))
        synchronizeShareSelection()
        shareSelection.start()
        updateShareSelectionViews()
        showTimelineDeadlineDetails(day, items)
        return true
    }

    /**
     * Starts data work from calendar state changes and lifecycle events, never
     * from a View-construction function. Repository completions update only the
     * currently mounted month cells/details, so they cannot replace or cut off
     * a month-page transition.
     */
    private fun requestCalendarDataForSelection() {
        visibleYears().forEach(holidayRepository::ensure)
        if (selectedMode == Mode.YEAR) {
            val requestedYear = selectedDate.get(Calendar.YEAR)
            val dates = yearDates(requestedYear)
            dailyInfoRepository.loadCalendarMarkers(
                dates = dates.map { contractDate().format(it.time) },
                includeDeadlines = preferences.hasEnabledPublicDeadlines,
            ) {
                if (selectedMode == Mode.YEAR &&
                    selectedDate.get(Calendar.YEAR) == requestedYear
                ) {
                    activeYearCalendar?.updateDays(yearCalendarDays(requestedYear))
                }
            }
            return
        }
        val dates = when (selectedMode) {
            Mode.DAY -> listOf(selectedDate.clone() as Calendar)
            Mode.WEEK -> weekDates()
            Mode.MONTH -> monthGridDates()
            Mode.YEAR -> emptyList()
        }
        requestDailyInfoForDates(dates, includeAlmanac = selectedMode == Mode.MONTH)
    }

    private fun requestDailyInfoForDates(
        dates: List<Calendar>,
        includeAlmanac: Boolean = false,
    ) {
        if (!activity.allowsAutomaticPageLoads()) return
        val selectedKey = contractDate().format(selectedDate.time)
        val dateKeys = dates
            .map { contractDate().format(it.time) }
            .distinct()
            .sortedBy { if (it == selectedKey) 0 else 1 }
        if (includeAlmanac && preferences.almanacEnabled && selectedKey in dateKeys) {
            dailyInfoRepository.loadAlmanac(selectedKey) {}
        }
        dateKeys.forEach { dateKey ->
            if (preferences.hasEnabledPublicDeadlines) {
                dailyInfoRepository.loadDeadlines(dateKey) {}
            }
            dailyInfoRepository.loadAssignments(dateKey) {}
        }
    }

    private fun activeMonthView(): ViewGroup? {
        val root = calendarHostRoot ?: return null
        if (!root.isAttachedToWindow || selectedMode != Mode.MONTH) return null
        val surface = root.findViewById<FrameLayout?>(R.id.calendar_swipe_surface)
        val activePage = surface?.takeIf { it.childCount > 0 }
            ?.getChildAt(surface.childCount - 1)
            ?: root
        return activePage.findViewById(R.id.calendar_month_view)
    }

    private fun measuredMonthSheetTravelDp(): Pair<Float, Float> {
        val grid = activeMonthView()?.findViewById<ViewGroup>(R.id.calendar_month_grid)
            ?: return 0f to 0f
        if (!grid.isLaidOut || grid.childCount == 0) return 0f to 0f
        val expandedPx = activity.dp(expandedMonthCellHeightDp.coerceAtLeast(0))
        val compactPx = resolvedMonthRowHeightPx(TeachingCalendarLogic.monthSheetDetailsPosition)
        val density = activity.resources.displayMetrics.density
        return (grid.childCount * (expandedPx - compactPx) / density) to
            ((grid.childCount - 1) * compactPx / density)
    }

    private fun resolvedMonthRowHeightPx(position: Float): Int = TeachingCalendarLogic.monthRowHeightPx(
        position = position,
        collapsedHeightPx = collapsedMonthRowHeightPx
            ?: activity.dp(TeachingCalendarLogic.monthCellHeightDp(false)),
        expandedHeightPx = activity.dp(expandedMonthCellHeightDp.coerceAtLeast(0)),
    )

    private fun refreshSelectedMonthDetailsInPlace(expectedDateKey: String) {
        val root = calendarHostRoot ?: return
        root.post {
            if (calendarHostRoot !== root || !root.isAttachedToWindow) return@post
            val currentDateKey = contractDate().format(selectedDate.time)
            if (currentDateKey != expectedDateKey) return@post
            val details = activeMonthView()?.findViewById<MonthDetailsScrollView>(
                R.id.calendar_month_selected_details,
            ) ?: return@post
            if (details.tag != expectedDateKey) return@post
            val retainedScrollY = details.scrollY
            details.removeAllViews()
            details.addView(monthSelectedDetails(selectedDate))
            UiText.localizeTree(details)
            details.post {
                if (details.isAttachedToWindow && details.tag == expectedDateKey) {
                    details.scrollTo(0, retainedScrollY)
                }
            }
        }
    }

    private fun handleDailyInfoChanged(dateKey: String) {
        synchronizeShareSelection()
        updateShareSelectionViews()
        refreshSelectedMonthDetailsInPlace(dateKey)
        refreshMonthCellsInPlace(dateKey)
        refreshDayWeekAgendaInPlace(if (dateKey == ASSIGNMENTS_CHANGE_KEY || dateKey == COURSES_CHANGE_KEY)
            contractDate().format(selectedDate.time) else dateKey)
        refreshYearCalendarInPlace(dateKey)
        refreshYearPopoverInPlace(dateKey)
    }

    private fun refreshYearCalendarInPlace(expectedDateKey: String) {
        if (selectedMode != Mode.YEAR) return
        val yearView = activeYearCalendar ?: return
        if (!yearView.isAttachedToWindow) return
        val day = runCatching {
            contractDate().parse(expectedDateKey)?.let { value ->
                Calendar.getInstance(shanghai).apply { time = value }
            }
        }.getOrNull() ?: return
        if (day.get(Calendar.YEAR) != selectedDate.get(Calendar.YEAR)) return
        yearView.updateDay(yearCalendarDay(day))
    }

    private fun refreshMonthCellsInPlace(expectedDateKey: String? = null) {
        val root = calendarHostRoot ?: return
        root.post {
            if (calendarHostRoot !== root || !root.isAttachedToWindow) return@post
            val monthView = activeMonthView() ?: return@post
            val grid = monthView.findViewById<ViewGroup>(R.id.calendar_month_grid)
            repeat(grid.childCount) { rowIndex ->
                val row = grid.getChildAt(rowIndex) as ViewGroup
                repeat(row.childCount) cellLoop@ { cellIndex ->
                    val cell = row.getChildAt(cellIndex) as? LinearLayout ?: return@cellLoop
                    val state = cell.tag as? MonthDayCellState ?: return@cellLoop
                    val day = Calendar.getInstance(shanghai).apply {
                        timeInMillis = state.dateMillis
                    }
                    if (expectedDateKey != null && contractDate().format(day.time) != expectedDateKey) {
                        return@cellLoop
                    }
                    val cellHeightDp = (row.height / activity.resources.displayMetrics.density)
                        .roundToInt()
                    bindMonthDayCell(
                        cell,
                        day,
                        renderedMonthSheetPosition,
                        cellHeightDp,
                    )
                }
            }
        }
    }

    private fun refreshDayWeekAgendaInPlace(expectedDateKey: String) {
        if (selectedMode !in listOf(Mode.DAY, Mode.WEEK)) return
        val root = calendarHostRoot ?: return
        root.post {
            if (calendarHostRoot !== root || !root.isAttachedToWindow) return@post
            val selectedKey = contractDate().format(selectedDate.time)
            val visibleKeys = if (selectedMode == Mode.DAY) {
                setOf(selectedKey)
            } else {
                weekDates().mapTo(mutableSetOf()) { contractDate().format(it.time) }
            }
            if (expectedDateKey !in visibleKeys) return@post
            val surface = root.findViewById<ViewGroup?>(R.id.calendar_swipe_surface)
            val activePage = surface?.takeIf { it.childCount > 0 }
                ?.getChildAt(surface.childCount - 1) ?: root
            val oldSection = activePage.findViewById<LinearLayout?>(R.id.calendar_day_week_agenda)
                ?: return@post
            // Keep the mounted course viewport intact until its height animation
            // settles. This refresh is UI-only; data fetching stays in repositories.
            if (agendaAnimationSection === oldSection && agendaExpansionMotion?.isRunning == true) {
                pendingAgendaRefreshDateKey = expectedDateKey
                return@post
            }
            val parent = oldSection.parent as? ViewGroup ?: return@post
            val index = parent.indexOfChild(oldSection)
            val layoutParams = oldSection.layoutParams
            val days = if (selectedMode == Mode.DAY) {
                listOf(timelineDay(selectedDate))
            } else {
                weekDates().map(::timelineDay)
            }
            val replacement = dayWeekAgendaSection(
                days = days,
                compact = true,
            )
            UiText.localizeTree(replacement)
            parent.removeViewAt(index)
            parent.addView(replacement, index, layoutParams)
            activePage.findViewWithTag<CalendarTimelineView>("calendar.timeline.grid")?.updateDays(days)
        }
    }

    private fun refreshYearPopoverInPlace(expectedDateKey: String) {
        val host = activePopupDetailsHost ?: return
        val dateMillis = activePopupDateMillis ?: return
        val day = Calendar.getInstance(shanghai).apply { timeInMillis = dateMillis }
        if (contractDate().format(day.time) != expectedDateKey || !host.isAttachedToWindow) return
        host.removeAllViews()
        host.addView(shareSelectionBar())
        host.addView(selectedDayDetails(day, includeSupplementary = true))
        UiText.localizeTree(host)
    }

    private fun refreshHolidayDataInPlace() {
        val root = calendarHostRoot ?: return
        root.post {
            if (calendarHostRoot !== root || !root.isAttachedToWindow) return@post
            refreshMonthCellsInPlace()
            refreshSelectedMonthDetailsInPlace(contractDate().format(selectedDate.time))
            refreshDayWeekAgendaInPlace(contractDate().format(selectedDate.time))
        }
    }

    // Phone, tablet, foldable and desktop-width windows share one calendar
    // header/mode switch and one pager state machine. Width only changes the
    // content density inside day/week/month/year views.
    fun build(): View = phoneBuild()

    private fun expandedBuild(): ScrollView {
        val scrollView = ScrollView(activity).apply {
            isFillViewport = true
            scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
            setThemeBackgroundColor { Palette.background }
        }
        val root = verticalPage(activity)
        scrollView.addView(root)
        val content = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        val tabs = mutableMapOf<Mode, TextView>()

        fun updateMonthSheetProgress(position: Float) {
            cancelMonthExpansion()
            renderedMonthSheetPosition = position.coerceIn(0f, 2f)
            content.findViewById<ViewGroup?>(R.id.calendar_month_view)?.let { monthView ->
                applyMonthSheetPosition(monthView, renderedMonthSheetPosition)
            }
        }

        fun settleMonthSheet(position: Float) {
            val monthView = content.findViewById<ViewGroup?>(R.id.calendar_month_view) ?: return
            val target = position.roundToInt().coerceIn(0, 2).toFloat()
            if (target != monthSheetPosition.roundToInt().toFloat()) performCalendarHaptic()
            if (target < TeachingCalendarLogic.monthSheetWeekPosition) {
                val dateKey = contractDate().format(selectedDate.time)
                sessionState.resetMonthDetailsScroll(dateKey)
                monthView.findViewById<MonthDetailsScrollView?>(
                    R.id.calendar_month_selected_details,
                )?.scrollTo(0, 0)
            }
            monthSheetPosition = target
            content.findViewById<CalendarSwipeContainer?>(R.id.calendar_swipe_surface)
                ?.monthSheetPosition = target
            animateMonthSheetPosition(monthView, target) {
                monthSheetPosition = target
                content.findViewById<CalendarSwipeContainer?>(R.id.calendar_swipe_surface)
                    ?.monthSheetPosition = target
            }
        }

        fun render() {
            cancelMonthExpansion()
            synchronizeShareSelection()
            calendarRenderAction = ::render
            dismissYearPopover()
            tabs.forEach { (mode, view) -> view.setSelectedStyle(activity, mode == selectedMode) }
            content.removeAllViews()
            renderedMonthSheetPosition = monthSheetPosition
            content.addView(dateNavigation(::render))
            content.addView(spacer(activity, 12))
            content.addView(dateSummary())
            content.addView(spacer(activity, 12))
            holidayStatus()?.let { message ->
                content.addView(TextView(activity).apply {
                    text = message
                    textSize = 13f
                    setThemeTextColor { Palette.muted }
                    setPadding(activity.dp(4), 0, activity.dp(4), activity.dp(10))
                })
            }
            val calendarView = when (selectedMode) {
                    Mode.DAY -> dayView()
                    Mode.WEEK -> weekView(::render)
                    Mode.MONTH -> monthView(::render, ::settleMonthSheet)
                    Mode.YEAR -> yearView(::render)
                }
            content.addView(
                if (selectedMode == Mode.YEAR) {
                    calendarView
                } else {
                    swipeContainer(
                        calendarView,
                        ::render,
                        monthSheetPosition = monthSheetPosition,
                        onMonthSheetSettled = if (selectedMode == Mode.MONTH) {
                            ::settleMonthSheet
                        } else {
                            null
                        },
                        onMonthSheetProgress = if (selectedMode == Mode.MONTH) {
                            ::updateMonthSheetProgress
                        } else {
                            null
                        },
                    )
                },
            )
            animateExpandedPageIn(content)
            animatePendingMonthDaySelection(calendarView)
            UiText.localizeTree(content)
            updateShareSelectionViews()
        }

        scrollView.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                calendarHostRoot = scrollView
                holidayRepository.addObserver(scrollView) {
                    refreshHolidayDataInPlace()
                }
                dailyInfoRepository.addObserver(scrollView, ::handleDailyInfoChanged)
                activity.qmplusState().addObserver(scrollView) {
                    if (activity.isCurrentUiOwner() && calendarHostRoot === scrollView && scrollView.isAttachedToWindow) {
                        synchronizeShareSelection()
                        updateShareSelectionViews()
                        refreshDayWeekAgendaInPlace(contractDate().format(selectedDate.time))
                    }
                }
                requestCalendarDataForSelection()
                render()
            }

            override fun onViewDetachedFromWindow(view: View) {
                cancelMonthExpansion()
                scrollView.requestDisallowInterceptTouchEvent(false)
                holidayRepository.removeObserver(scrollView)
                dailyInfoRepository.removeObserver(scrollView)
                activity.qmplusState().removeObserver(scrollView)
                if (calendarHostRoot === scrollView) calendarHostRoot = null
                calendarRenderAction = null
                dismissYearPopover()
            }
        })

        root.addView(pageTitle(activity, "教学日历", "课程、节次与法定节假日"))
        root.addView(calendarImportButton())
        root.addView(spacer(activity, 8))
        root.addView(favoriteCalendarImportButton())
        root.addView(spacer(activity, 8))
        root.addView(fixedTab(activity, activity.timetableShareTitle()) {
            activity.showSharedTimetableMenu()
        }.apply {
            UiText.preserveRawText(this)
            minHeight = activity.dp(48)
            background = themedRoundedBackground(activity, { Palette.selectionSurface }, radius = UiMetrics.controlRadiusDp)
        })
        root.addView(spacer(activity, 12))
        root.addView(LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            Mode.entries.forEach { mode ->
                val tab = fixedTab(activity, mode.label) {
                    pendingPageDirection = TeachingCalendarLogic.modeTransitionDirection(
                        selectedMode.ordinal,
                        mode.ordinal,
                    )
                    selectedMode = mode
                    requestCalendarDataForSelection()
                    render()
                }.apply {
                    id = when (mode) {
                        Mode.DAY -> R.id.calendar_mode_day
                        Mode.WEEK -> R.id.calendar_mode_week
                        Mode.MONTH -> R.id.calendar_mode_month
                        Mode.YEAR -> R.id.calendar_mode_year
                    }
                }
                tab.layoutParams = LinearLayout.LayoutParams(0, activity.dp(44), 1f).apply {
                    marginEnd = activity.dp(6)
                }
                tabs[mode] = tab
                addView(tab)
            }
        })
        root.addView(spacer(activity, 14))
        root.addView(shareSelectionBar())
        root.addView(content)
        render()
        return scrollView
    }

    private fun phoneBuild(): LinearLayout {
        val root = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setThemeBackgroundColor { Palette.background }
        }
        val content = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setThemeBackgroundColor { Palette.background }
        }
        val pageSurface = CalendarSwipeContainer(activity).apply {
            id = R.id.calendar_swipe_surface
            monthSheetTravelDp = ::measuredMonthSheetTravelDp
            setThemeBackgroundColor { Palette.background }
        }
        val tabs = mutableMapOf<Mode, TextView>()
        val periodLabel = TextView(activity).apply {
            id = R.id.calendar_period_label
            textSize = 22f
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
            includeFontPadding = false
            maxLines = 1
            isClickable = true
            isFocusable = true
        }
        fun updateMonthSheetProgress(position: Float) {
            cancelMonthExpansion()
            renderedMonthSheetPosition = position.coerceIn(0f, 2f)
            pageSurface.findViewById<ViewGroup?>(R.id.calendar_month_view)?.let { monthView ->
                applyMonthSheetPosition(monthView, renderedMonthSheetPosition)
            }
        }

        fun settleMonthSheet(position: Float) {
            val monthView = pageSurface.findViewById<ViewGroup?>(R.id.calendar_month_view) ?: return
            val target = position.roundToInt().coerceIn(0, 2).toFloat()
            if (target != monthSheetPosition.roundToInt().toFloat()) performCalendarHaptic()
            if (target < TeachingCalendarLogic.monthSheetWeekPosition) {
                val dateKey = contractDate().format(selectedDate.time)
                sessionState.resetMonthDetailsScroll(dateKey)
                monthView.findViewById<MonthDetailsScrollView?>(
                    R.id.calendar_month_selected_details,
                )?.scrollTo(0, 0)
            }
            monthSheetPosition = target
            pageSurface.monthSheetPosition = target
            animateMonthSheetPosition(monthView, target) {
                monthSheetPosition = target
                pageSurface.monthSheetPosition = target
            }
        }

        fun render() {
            cancelMonthExpansion()
            synchronizeShareSelection()
            calendarRenderAction = ::render
            dismissYearPopover()
            pageSurface.swipeEnabled = true
            pageSurface.monthSheetPosition = monthSheetPosition
            pageSurface.onMonthSheetSettled = if (selectedMode == Mode.MONTH) {
                ::settleMonthSheet
            } else {
                null
            }
            pageSurface.onMonthSheetProgress = if (selectedMode == Mode.MONTH) {
                ::updateMonthSheetProgress
            } else {
                null
            }
            periodLabel.text = periodTitle()
            periodLabel.textSize = 22f
            val pageView: View = if (selectedMode == Mode.DAY || selectedMode == Mode.WEEK) {
                phoneDayWeekContent(::render)
            } else {
                val fixedMonth = selectedMode == Mode.MONTH
                val body = LinearLayout(activity).apply {
                    id = R.id.calendar_page_body
                    orientation = LinearLayout.VERTICAL
                    val horizontalPadding = if (selectedMode == Mode.YEAR) 16 else 0
                    val topPadding = if (selectedMode == Mode.YEAR) 16 else 8
                    setPadding(
                        activity.dp(horizontalPadding),
                        activity.dp(topPadding),
                        activity.dp(horizontalPadding),
                        activity.dp(if (fixedMonth && usesBottomNavigation) {
                            PhoneNavigationLayoutLogic.CONTENT_INSET_DP
                        } else {
                            TeachingCalendarLogic.calendarContentBottomInsetDp(usesBottomNavigation)
                        }),
                    )
                    holidayStatus()?.let { message ->
                        addView(TextView(activity).apply {
                            text = message
                            textSize = 12f
                            setThemeTextColor { Palette.muted }
                            setPadding(activity.dp(4), 0, activity.dp(4), activity.dp(8))
                        })
                    }
                    val calendar = when (selectedMode) {
                        Mode.DAY, Mode.WEEK -> error("Day and week use a fixed phone timeline layout")
                        Mode.MONTH -> monthView(::render, ::settleMonthSheet)
                        Mode.YEAR -> yearView(::render)
                    }
                    addView(calendar, LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        if (fixedMonth) 0 else ViewGroup.LayoutParams.WRAP_CONTENT,
                        if (fixedMonth) 1f else 0f,
                    ))
                    if (fixedMonth && usesBottomNavigation) observeMonthNavigationInset(this)
                }
                if (fixedMonth) {
                    body
                } else {
                    ScrollView(activity).apply {
                        isFillViewport = true
                        clipToPadding = false
                        scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
                        addView(body, ViewGroup.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.WRAP_CONTENT,
                        ))
                    }
                }
            }
            content.removeAllViews()
            if (selectedMode == Mode.DAY || selectedMode == Mode.WEEK) {
                content.addView(spacer(activity, TeachingCalendarLogic.phoneDateStripGapDp))
                content.addView(phoneDateStrip(::render))
            }
            content.addView(
                pageSurface,
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
            )
            // Build the incoming page first, then start the tab and page
            // transitions together. Starting the tab cross-fade before page
            // construction makes the indicator visibly lead heavier views.
            updatePhoneModeTabs(tabs)
            replacePhonePage(
                pageSurface,
                pageView,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                ),
            )
            animatePendingMonthDaySelection(pageView)
            UiText.localizeTree(root)
            updateShareSelectionViews()
        }

        pageSurface.onPageSwipe = { direction ->
            performCalendarHaptic()
            stepDate(direction)
            pendingPageDirection = direction
            render()
        }

        root.addView(LinearLayout(activity).apply {
            id = R.id.calendar_phone_header
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(activity.dp(16), activity.dp(5), activity.dp(12), activity.dp(5))
            addView(periodLabel, LinearLayout.LayoutParams(
                0,
                activity.dp(TeachingCalendarLogic.phoneNavigationHeightDp),
                1f,
            ))
            periodLabel.setOnClickListener { showDatePicker(::render) }
            addView(phoneNavigationButton("今天", 52) {
                performCalendarHaptic()
                selectDate(Calendar.getInstance(shanghai))
                requestCalendarDataForSelection()
                render()
            })
            addView(phoneNavigationButton("‹", 34) {
                performCalendarHaptic()
                stepDate(-1)
                pendingPageDirection = -1
                render()
            })
            addView(phoneNavigationButton("›", 34) {
                performCalendarHaptic()
                stepDate(1)
                pendingPageDirection = 1
                render()
            })
            addView(personalActivityAddButton())
            addView(calendarImportButton(compact = true))
        })
        root.addView(LinearLayout(activity).apply {
            id = R.id.calendar_mode_switch
            orientation = LinearLayout.HORIZONTAL
            setPadding(activity.dp(3), activity.dp(3), activity.dp(3), activity.dp(3))
            background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = 10)
            Mode.entries.forEach { mode ->
                val tab = fixedTab(activity, mode.label) {
                    if (selectedMode == mode) return@fixedTab
                    performCalendarHaptic()
                    pendingModeSelectionFrom = selectedMode
                    pendingPageDirection = TeachingCalendarLogic.modeTransitionDirection(
                        selectedMode.ordinal,
                        mode.ordinal,
                    )
                    selectedMode = mode
                    requestCalendarDataForSelection()
                    render()
                }.apply {
                    id = when (mode) {
                        Mode.DAY -> R.id.calendar_mode_day
                        Mode.WEEK -> R.id.calendar_mode_week
                        Mode.MONTH -> R.id.calendar_mode_month
                        Mode.YEAR -> R.id.calendar_mode_year
                    }
                    minimumHeight = 0
                    layoutParams = LinearLayout.LayoutParams(
                        0,
                        activity.dp(TeachingCalendarLogic.phoneModeTabHeightDp),
                        1f,
                    )
                }
                tabs[mode] = tab
                addView(tab)
            }
        }, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            activity.dp(TeachingCalendarLogic.phoneModeSwitchHeightDp),
        ).apply {
            marginStart = activity.dp(12)
            marginEnd = activity.dp(12)
            topMargin = activity.dp(4)
        })
        root.addView(shareSelectionBar(), LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        ).apply {
            marginStart = activity.dp(12)
            marginEnd = activity.dp(12)
            topMargin = activity.dp(4)
        })
        root.addView(content, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            0,
            1f,
        ))
        root.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                calendarHostRoot = root
                holidayRepository.addObserver(root) {
                    refreshHolidayDataInPlace()
                }
                dailyInfoRepository.addObserver(root, ::handleDailyInfoChanged)
                activity.qmplusState().addObserver(root) {
                    if (activity.isCurrentUiOwner() && calendarHostRoot === root && root.isAttachedToWindow) {
                        synchronizeShareSelection()
                        updateShareSelectionViews()
                        refreshDayWeekAgendaInPlace(contractDate().format(selectedDate.time))
                    }
                }
                requestCalendarDataForSelection()
                render()
            }

            override fun onViewDetachedFromWindow(view: View) {
                cancelMonthExpansion()
                holidayRepository.removeObserver(root)
                dailyInfoRepository.removeObserver(root)
                activity.qmplusState().removeObserver(root)
                if (calendarHostRoot === root) calendarHostRoot = null
                calendarRenderAction = null
                dismissYearPopover()
            }
        })
        render()
        if (personalActivities.isFailure) {
            root.post {
                if (root.isAttachedToWindow) {
                    Toast.makeText(activity, activity.uiText("活动加载失败"), Toast.LENGTH_LONG).show()
                }
            }
        }
        return root
    }

    private fun personalActivityAddButton(): TextView = phoneNavigationButton("+", 44) {
        performCalendarHaptic()
        personalActivityUi.edit(CampusPublicDay.date(selectedDate.timeInMillis))
    }.apply {
        id = R.id.calendar_add_personal_activity
        contentDescription = activity.uiText("添加活动")
        setThemeTextColor { Palette.primaryText }
        background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = UiMetrics.controlRadiusDp)
        setTypeface(typeface, Typeface.BOLD)
        (layoutParams as LinearLayout.LayoutParams).marginEnd = activity.dp(4)
    }

    private fun updatePhoneModeTabs(tabs: Map<Mode, TextView>) {
        val previous = pendingModeSelectionFrom
        pendingModeSelectionFrom = null
        tabs.forEach { (mode, view) ->
            val selected = mode == selectedMode
            if (previous != null && (mode == previous || selected)) {
                val fromSelected = mode == previous
                val transition = TransitionDrawable(arrayOf(
                    themedRoundedBackground(
                        activity, { if (fromSelected) Palette.segmentedSelection else Color.TRANSPARENT },
                        radius = UiMetrics.controlRadiusDp),
                    themedRoundedBackground(
                        activity, { if (selected) Palette.segmentedSelection else Color.TRANSPARENT },
                        radius = UiMetrics.controlRadiusDp),
                )).apply { isCrossFadeEnabled = true }
                view.background = transition
                view.setTypeface(
                    view.typeface,
                    if (selected) Typeface.BOLD else Typeface.NORMAL,
                )
                view.setThemeTextColor { Palette.text }
                transition.startTransition(TeachingCalendarLogic.pageAnimationDurationMillis.toInt())
            } else {
                view.setCompactSelectedStyle(activity, selected)
            }
        }
    }

    private fun replacePhonePage(
        container: FrameLayout,
        page: View,
        layoutParams: FrameLayout.LayoutParams,
    ) {
        val pageDirection = pendingPageDirection
        pendingPageDirection = 0

        // A rapid second selection may arrive before the previous transition
        // finishes. Keep only the newest mounted page as the outgoing surface.
        while (container.childCount > 1) container.removeViewAt(0)
        val oldPage = container.getChildAt(0)

        // Date selection and the vertical month-sheet animation deliberately
        // never share the horizontal month-pager transform. The new content is
        // mounted at x=0 and animatePendingMonthDaySelection() owns the only
        // animation for that interaction.
        if (oldPage == null || pageDirection == 0) {
            container.removeAllViews()
            page.alpha = 1f
            page.translationX = 0f
            page.translationY = 0f
            container.addView(page, layoutParams)
            return
        }

        oldPage.animate().cancel()
        oldPage.alpha = 1f
        // Keep the exact in-flight X when the user reverses direction before
        // the previous transition ends. Resetting to zero causes a visible
        // one-frame jump before the new outgoing animation starts.
        oldPage.translationY = 0f
        page.animate().cancel()
        if (pageDirection != 0) {
            val distance = container.width.takeIf { it > 0 } ?: activity.dp(availableWidthDp)
            page.alpha = 1f
            val offsets = TeachingCalendarLogic.pageTransitionOffsets(
                pageDirection,
                distance.toFloat(),
            )
            page.translationX = offsets.incomingStartX
            page.translationY = 0f
            container.addView(page, layoutParams)
            val interpolator = AccelerateDecelerateInterpolator()
            oldPage.animate()
                .translationX(offsets.outgoingEndX)
                .setDuration(TeachingCalendarLogic.pageAnimationDurationMillis)
                .setInterpolator(interpolator)
                .withEndAction {
                    if (oldPage.parent === container) container.removeView(oldPage)
                }
                .start()
            page.animate()
                .translationX(0f)
                .setDuration(TeachingCalendarLogic.pageAnimationDurationMillis)
                .setInterpolator(interpolator)
                .start()
            return
        }
    }

    private fun animatePendingMonthDaySelection(root: View) {
        val startPosition = pendingMonthSelectionStartPosition ?: return
        val targetPosition = pendingMonthSelectionTargetPosition ?: return
        pendingMonthSelectionStartPosition = null
        pendingMonthSelectionTargetPosition = null
        val monthView = root.findViewById<ViewGroup?>(R.id.calendar_month_view) ?: return

        renderedMonthSheetPosition = startPosition.coerceIn(0f, 2f)
        applyMonthSheetPosition(monthView, renderedMonthSheetPosition)
        monthView.post {
            if (!monthView.isAttachedToWindow || activeMonthView() !== monthView) return@post
            animateMonthSheetPosition(monthView, targetPosition) {
                monthSheetPosition = targetPosition
            }
        }
    }

    private fun animateExpandedPageIn(content: View) {
        val direction = pendingPageDirection
        pendingPageDirection = 0
        if (direction == 0) return
        content.animate().cancel()
        val distance = content.width.takeIf { it > 0 } ?: activity.dp(availableWidthDp)
        val offsets = TeachingCalendarLogic.pageTransitionOffsets(direction, distance.toFloat())
        content.alpha = 1f
        content.translationX = offsets.incomingStartX
        content.translationY = 0f
        content.animate()
            .translationX(0f)
            .setDuration(TeachingCalendarLogic.pageAnimationDurationMillis)
            .setInterpolator(AccelerateDecelerateInterpolator())
            .start()
    }

    private fun phoneDayWeekContent(onDateChanged: () -> Unit): LinearLayout =
        LinearLayout(activity).apply {
            id = R.id.calendar_page_body
            orientation = LinearLayout.VERTICAL
            setThemeBackgroundColor { Palette.surface }
            setPadding(0, activity.dp(6), 0, 0)
            holidayStatus()?.let { message ->
                addView(TextView(activity).apply {
                    text = message
                    textSize = 12f
                    setThemeTextColor { Palette.muted }
                    setPadding(activity.dp(16), activity.dp(4), activity.dp(16), activity.dp(4))
                })
                addView(spacer(activity, 4))
            }
            val timelineDays = if (selectedMode == Mode.DAY) {
                listOf(timelineDay(selectedDate))
            } else {
                weekDates().map(::timelineDay)
            }
            val callback: ((Calendar) -> Unit)? = if (selectedMode == Mode.WEEK) {
                { day ->
                    if (!sameDay(selectedDate, day)) performCalendarHaptic()
                    selectDate(day)
                    requestCalendarDataForSelection()
                    onDateChanged()
                }
            } else {
                null
            }
            addView(dayWeekAgendaSection(
                days = timelineDays,
                compact = true,
            ))
            addView(ScrollView(activity).apply {
                id = R.id.calendar_timeline_scroll
                isFillViewport = false
                clipToPadding = false
                scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
                setPadding(
                    0,
                    0,
                    0,
                    activity.dp(
                        TeachingCalendarLogic.calendarContentBottomInsetDp(
                            usesBottomNavigation,
                        ),
                    ),
                )
                addView(phoneTimelineView(timelineDays, callback))
            }, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            ))
        }

    private fun dayWeekAgendaSection(
        days: List<TimelineDay>,
        compact: Boolean,
    ): LinearLayout {
        val section = LinearLayout(activity).apply {
            id = R.id.calendar_day_week_agenda
            orientation = LinearLayout.VERTICAL
            setThemeBackgroundColor { Palette.surface }
        }
        val selectedDay = days.firstOrNull { sameDay(it.date, selectedDate) }
            ?: days.firstOrNull()
            ?: return section
        val courses = coursesOn(selectedDay.date)
        val content = LinearLayout(activity).apply {
            id = R.id.calendar_day_week_agenda_content
            orientation = LinearLayout.VERTICAL
            if (courses.isNotEmpty()) addView(compactCourseArea(selectedDay.date, compact))
            visibility = if (TeachingCalendarLogic.shouldShowDayWeekCourseContent(
                    courses.size,
                    sessionState.dayWeekAgendaExpanded,
                )
            ) {
                View.VISIBLE
            } else {
                View.GONE
            }
        }
        val indicator = ImageView(activity).apply {
            id = R.id.calendar_day_week_agenda_indicator
            setImageResource(R.drawable.ic_chevron_down)
            bindTheme("imageTintList") { imageTintList = ColorStateList.valueOf(Palette.muted) }
            rotation = if (sessionState.dayWeekAgendaExpanded) 180f else 0f
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            scaleType = ImageView.ScaleType.CENTER
        }
        lateinit var motion: DisclosureMotionController
        val toggle = LinearLayout(activity).apply {
            id = R.id.calendar_day_week_agenda_toggle
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            isClickable = true
            isFocusable = true
            contentDescription = if (sessionState.dayWeekAgendaExpanded) {
                "收起当前日期课程"
            } else {
                "展开当前日期课程"
            }
            setPadding(activity.dp(if (compact) 14 else 12), 0, activity.dp(8), 0)
            addView(TextView(activity).apply {
                text = if (compact) displayMonthDayWithWeekday(selectedDay.date) else "当日课程"
                textSize = if (compact) 12f else 13f
                setThemeTextColor { Palette.text }
                setTypeface(typeface, Typeface.BOLD)
                includeFontPadding = false
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(TextView(activity).apply {
                text = if (courses.isEmpty()) "暂无课程" else "${courses.size} 门课"
                textSize = if (compact) 10f else 11f
                setThemeTextColor { Palette.muted }
                includeFontPadding = false
                gravity = Gravity.END or Gravity.CENTER_VERTICAL
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            })
            addView(
                indicator,
                LinearLayout.LayoutParams(activity.dp(22), ViewGroup.LayoutParams.MATCH_PARENT),
            )
            setOnClickListener {
                performCalendarHaptic()
                sessionState.dayWeekAgendaExpanded = !sessionState.dayWeekAgendaExpanded
                contentDescription = activity.uiText(if (sessionState.dayWeekAgendaExpanded) {
                    "收起当前日期课程"
                } else {
                    "展开当前日期课程"
                })
                if (agendaExpansionMotion !== motion) agendaExpansionMotion?.cancel()
                agendaExpansionMotion = motion
                agendaAnimationSection = section
                motion.animateTo(sessionState.dayWeekAgendaExpanded, courses.isNotEmpty())
            }
        }
        section.addView(toggle, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            activity.dp(
                if (compact) {
                    TeachingCalendarLogic.compactAgendaHeaderHeightDp
                } else {
                    TeachingCalendarLogic.expandedAgendaHeaderHeightDp
                },
            ),
        ))
        section.addView(content)
        motion = DisclosureMotionController(
            section, content, indicator,
            durationMillis = TeachingCalendarLogic.agendaAnimationDurationMillis,
            onSettled = {
                if (agendaExpansionMotion === motion) {
                    agendaExpansionMotion = null
                    agendaAnimationSection = null
                    val pendingKey = pendingAgendaRefreshDateKey
                    pendingAgendaRefreshDateKey = null
                    if (pendingKey != null) refreshDayWeekAgendaInPlace(pendingKey)
                }
            },
            onDetached = {
                if (agendaExpansionMotion === motion) {
                    agendaExpansionMotion = null
                    agendaAnimationSection = null
                    pendingAgendaRefreshDateKey = null
                }
            },
        )
        val allDayItems = days.map { supplementaryItemsOn(it.date) }
        if (days.size == 1 && allDayItems.first().isEmpty()) {
            sessionState.updateAllDayScrollX(contractDate().format(days.first().date.time), 0)
        }
        if (allDayItems.any { it.isNotEmpty() }) {
            section.addView(allDayStrip(days, allDayItems, compact))
            section.addView(View(activity).apply { setThemeBackgroundColor { Palette.border } },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1))
        }
        val timedActivities = personalActivitiesOn(selectedDay.date).filter { it.startMinute != null }
        if (timedActivities.isNotEmpty()) {
            section.addView(TextView(activity).apply {
                text = "${activity.uiText("个人活动")} · ${timedActivities.size} ›"
                UiText.preserveRawText(this)
                contentDescription = activity.uiText("查看活动")
                textSize = 12f
                setThemeTextColor { Palette.primaryText }
                gravity = Gravity.CENTER_VERTICAL or Gravity.START
                minHeight = activity.dp(36)
                setPadding(activity.dp(14), 0, activity.dp(14), 0)
                isFocusable = true
                isClickable = true
                setOnClickListener {
                    showCenteredAgendaDialog(
                        "${activity.uiText("个人活动")} · ${displayMonthDayWithWeekday(selectedDay.date)}",
                        timedActivities.map(::personalActivityAgendaRow),
                        activity.uiText("查看活动"),
                    )
                }
            })
        }
        return section
    }

    private fun personalActivityAgendaRow(item: PersonalActivity) = CenteredAgendaRow(
        title = item.title,
        subtitle = personalActivityUi.timingLabel(item),
        accent = Palette.conferenceDeadline,
        selectionItem = shareSelection.personalActivity(item),
        personalActivity = item,
    )

    private fun compactCourseArea(day: Calendar, compact: Boolean): LinearLayout =
        LinearLayout(activity).apply {
            id = R.id.calendar_day_week_course_area
            orientation = LinearLayout.VERTICAL
            setPadding(
                activity.dp(if (compact) 12 else 4),
                0,
                activity.dp(if (compact) 12 else 4),
                activity.dp(3),
            )
            val courses = coursesOn(day)
            courses.take(TeachingCalendarLogic.dayWeekVisibleCourseCount(courses.size))
                .forEach { course -> addView(dayWeekCourseRow(day, course)) }
        }

    private fun dayWeekCourseRow(day: Calendar, course: Course): LinearLayout =
        LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            isFocusable = true
            contentDescription = listOf(
                course.name,
                activity.uiText(course.timeRange),
                course.room,
                course.teacher,
            ).filter(String::isNotEmpty).joinToString("，")
            setPadding(0, activity.dp(2), 0, activity.dp(2))
            addView(TextView(activity).apply {
                text = course.name
                UiText.preserveRawText(this)
                textSize = 12f
                setThemeTextColor { Palette.text }
                setTypeface(typeface, Typeface.BOLD)
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                includeFontPadding = false
            })
            addView(TextView(activity).apply {
                text = listOf(
                    if (course.eventKind == "exam") activity.uiText("考试") else "",
                    activity.uiText(course.timeRange),
                    course.room,
                    course.teacher.takeIf(String::isNotEmpty)?.let { activity.uiText("教师：") + it }.orEmpty(),
                ).filter(String::isNotEmpty).joinToString(" · ")
                textSize = 10f
                setThemeTextColor { Palette.muted }
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                includeFontPadding = false
                setPadding(0, activity.dp(1), 0, 0)
            })
            bindShareSelection(this, shareSelection.course(day, course)) { showCourseDetails(day, course) }
        }

    private fun calendarImportButton(compact: Boolean = false): TextView = TextView(activity).apply {
        id = R.id.calendar_overflow_button
        val defaultLabel = if (compact) "•••" else activity.uiText("导入手机日历")
        text = defaultLabel
        textSize = if (compact) 12f else 15f
        gravity = Gravity.CENTER
        setThemeTextColor { if (compact) Palette.text else Palette.onPrimary }
        setTypeface(typeface, Typeface.BOLD)
        includeFontPadding = false
        if (compact) letterSpacing = 0.08f
        background = themedRoundedBackground(
            activity, { if (compact) Color.TRANSPARENT else Palette.primaryFill },
            radius = UiMetrics.controlRadiusDp)
        isClickable = true
        isFocusable = true
        contentDescription = if (compact) "更多日历操作" else "导入手机日历"
        layoutParams = if (compact) {
            LinearLayout.LayoutParams(
                activity.dp(36),
                activity.dp(TeachingCalendarLogic.phoneNavigationHeightDp),
            )
        } else {
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, activity.dp(48))
        }
        fun beginImport() {
            text = if (compact) "…" else activity.uiText("正在导入…")
            isEnabled = false
            activity.importCachedScheduleToSystemCalendar { result ->
                if (isAttachedToWindow) {
                    text = defaultLabel
                    isEnabled = true
                }
                result.onSuccess { summary ->
                    val duplicateText = if (summary.removedDuplicates > 0) {
                        "，清理重复 ${summary.removedDuplicates} 条"
                    } else {
                        ""
                    }
                    val staleText = if (summary.removedStaleEvents > 0) {
                        "，清理失效 ${summary.removedStaleEvents} 条"
                    } else {
                        ""
                    }
                    Toast.makeText(
                        activity,
                        activity.uiText("已同步 ${summary.totalEvents} 条课程到「${summary.calendarName}」" +
                            "（新增 ${summary.insertedEvents}，更新 ${summary.updatedEvents}" +
                            "${duplicateText}${staleText}）"),
                        Toast.LENGTH_LONG,
                    ).show()
                }.onFailure { error ->
                    Toast.makeText(
                        activity,
                        activity.uiText(error.message ?: "系统日历导入失败。"),
                        Toast.LENGTH_LONG,
                    ).show()
                }
            }
        }

        fun confirmImport() {
            AlertDialog.Builder(activity)
                .setTitle("导入手机日历")
                .setMessage("将把本地个人课表写入手机系统日历；再次导入会更新已有课程。是否继续？")
                .setNegativeButton("取消", null)
                .setPositiveButton("确认导入") { _, _ -> beginImport() }
                .showLocalized()
        }

        setOnClickListener { anchor ->
            if (compact) {
                PopupMenu(activity, anchor).apply {
                    menu.add(
                        0,
                        R.id.calendar_import_menu_item,
                        0,
                        activity.uiText("导入手机日历"),
                    )
                    menu.add(
                        0,
                        R.id.calendar_import_favorites_menu_item,
                        1,
                        activity.uiText("导入已收藏日程"),
                    )
                    setOnMenuItemClickListener { item ->
                        when (item.itemId) {
                            R.id.calendar_import_menu_item -> {
                                confirmImport()
                                true
                            }
                            R.id.calendar_import_favorites_menu_item -> {
                                confirmFavoriteCalendarImport()
                                true
                            }
                            R.id.calendar_exam_menu_item -> {
                                showAcademicExamSchedule(activity, scheduleRepository.schedule?.examSchedule)
                                true
                            }
                            R.id.calendar_shared_timetable_menu_item -> {
                                activity.showSharedTimetableMenu()
                                true
                            }
                            R.id.calendar_share_select_menu_item -> {
                                synchronizeShareSelection()
                                shareSelection.start()
                                updateShareSelectionViews()
                                true
                            }
                            else -> false
                        }
                    }
                    menu.add(0, R.id.calendar_exam_menu_item, 2, activity.uiText("考试安排"))
                    menu.add(0, R.id.calendar_shared_timetable_menu_item, 3, activity.timetableShareTitle())
                    menu.add(0, R.id.calendar_share_select_menu_item, 4, activity.uiText("多选日程"))
                }.show()
            } else {
                confirmImport()
            }
        }
    }

    private fun favoriteCalendarImportButton(): TextView = TextView(activity).apply {
        text = activity.uiText("导入已收藏日程")
        textSize = 15f
        gravity = Gravity.CENTER
        setThemeTextColor { Palette.text }
        setTypeface(typeface, Typeface.BOLD)
        includeFontPadding = false
        background = themedRoundedBackground(
            activity, { Palette.surface }, { Palette.border },
            radius = UiMetrics.controlRadiusDp)
        isClickable = true
        isFocusable = true
        contentDescription = text
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            activity.dp(48),
        )
        setOnClickListener { confirmFavoriteCalendarImport() }
    }

    private fun confirmFavoriteCalendarImport() {
        AlertDialog.Builder(activity)
            .setTitle(activity.uiText("导入已收藏日程"))
            .setMessage(activity.uiText("将把当前收藏的完整日程快照同步到系统日历；重复导入会更新已有项。是否继续？"))
            .setNegativeButton(activity.uiText("取消"), null)
            .setPositiveButton(activity.uiText("确认导入")) { _, _ ->
                activity.importFavoriteDeadlinesToSystemCalendar { result ->
                    result.onSuccess { summary ->
                        Toast.makeText(
                            activity,
                            activity.uiText("已同步 ${summary.totalEvents} 条收藏日程到「${summary.calendarName}」"),
                            Toast.LENGTH_LONG,
                        ).show()
                    }.onFailure { error ->
                        Toast.makeText(
                            activity,
                            activity.uiText(error.message ?: "收藏日程导入失败。"),
                            Toast.LENGTH_LONG,
                        ).show()
                    }
                }
            }
            .showLocalized()
    }

    private fun phoneNavigationButton(
        label: String,
        width: Int = 40,
        onClick: (() -> Unit)? = null,
    ): TextView = TextView(activity).apply {
        text = label
        textSize = if (label.length == 1) 23f else 13f
        gravity = Gravity.CENTER
        setThemeTextColor { if (label == "今天") Palette.primaryText else Palette.text }
        setTypeface(typeface, if (label == "今天") Typeface.BOLD else Typeface.NORMAL)
        isClickable = true
        isFocusable = true
        background = themedRoundedBackground(activity, { Color.TRANSPARENT }, radius = UiMetrics.controlRadiusDp)
        layoutParams = LinearLayout.LayoutParams(
            activity.dp(width),
            activity.dp(TeachingCalendarLogic.phoneNavigationHeightDp),
        )
        onClick?.let { action -> setOnClickListener { action() } }
    }

    private fun showDatePicker(onChanged: () -> Unit) {
        DatePickerDialog(
            activity,
            { _, year, month, day ->
                performCalendarHaptic()
                selectDate(year, month, day)
                requestCalendarDataForSelection()
                onChanged()
            },
            selectedDate.get(Calendar.YEAR),
            selectedDate.get(Calendar.MONTH),
            selectedDate.get(Calendar.DAY_OF_MONTH),
        ).apply {
            show()
            UiText.localizeDialog(this)
        }
    }

    private fun periodTitle(): String {
        val date = when (selectedMode) {
            Mode.DAY -> SimpleDateFormat("yyyy年M月d日", displayLocale()).apply {
                timeZone = shanghai
            }.format(selectedDate.time)
            Mode.WEEK, Mode.MONTH -> SimpleDateFormat("yyyy年M月", displayLocale()).apply {
                timeZone = shanghai
            }.format(selectedDate.time)
            Mode.YEAR -> SimpleDateFormat("yyyy年", displayLocale()).apply {
                timeZone = shanghai
            }.format(selectedDate.time)
        }
        return date
    }

    // The timeline owns the column width. Longer localized headings must fit inside it.
    private fun TextView.fitAxisHeading(columnPx: Int) {
        val widest = text.lines().maxOf { paint.measureText(it) }
        val available = (columnPx - activity.dp(2)).coerceAtLeast(1)
        if (widest > available) {
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, textSize * available / widest)
        }
    }

    private fun phoneDateStrip(onDateChanged: () -> Unit): LinearLayout =
        LinearLayout(activity).apply {
            id = R.id.calendar_date_strip
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            orientation = LinearLayout.HORIZONTAL
            val today = Calendar.getInstance(shanghai)
            val leadingWidth = if (selectedMode == Mode.WEEK) {
                CalendarTimelineLogic.axisWidthPx(activity, compact = true)
            } else {
                0
            }
            if (leadingWidth > 0) {
                addView(TextView(activity).apply {
                    id = R.id.calendar_week_number
                    val teachingWeek = ScheduleLogic.weekNumber(
                        scheduleRepository.schedule,
                        selectedDate,
                    )
                    val calendarWeek = TeachingCalendarLogic.calendarWeekNumber(selectedDate)
                    text = if (AppLocale.isEnglish(activity)) TeachingCalendarLogic.weekAxisLabel(calendarWeek, teachingWeek, true)
                        else activity.uiText(TeachingCalendarLogic.weekAxisLabel(calendarWeek, teachingWeek, false))
                    textSize = 9.5f
                    fitAxisHeading(leadingWidth)
                    gravity = Gravity.CENTER
                    setThemeTextColor { Palette.muted }
                    includeFontPadding = false
                    maxLines = 2
                    contentDescription = TeachingCalendarLogic.weekAccessibilityLabel(
                        calendarWeek,
                        teachingWeek,
                        false,
                    ).let(activity::uiText)
                }, LinearLayout.LayoutParams(
                    leadingWidth,
                    activity.dp(TeachingCalendarLogic.phoneDateStripHeightDp),
                ))
            }
            val days = weekDates()
            days.forEach { day ->
                val selected = sameDay(day, selectedDate)
                val isToday = sameDay(day, today)
                val holidays = holidaysOn(day)
                addView(TextView(activity).apply {
                    text = buildString {
                        append(SimpleDateFormat("E", displayLocale()).apply { timeZone = shanghai }.format(day.time))
                        append('\n')
                        append(day.get(Calendar.DAY_OF_MONTH))
                    }
                    textSize = 11f
                    gravity = Gravity.CENTER
                    maxLines = 2
                    includeFontPadding = false
                    setPadding(0, activity.dp(2), 0, activity.dp(2))
                    setThemeTextColor { when {
                        selected -> Palette.onPrimary
                        holidays.any { it.type == "holiday" } -> Palette.holiday
                        else -> Palette.text
                    } }
                    setTypeface(typeface, if (selected || isToday) Typeface.BOLD else Typeface.NORMAL)
                    background = themedRoundedBackground(
                        activity, { if (selected) Palette.selectedDate else Color.TRANSPARENT }, { when {
                            isToday -> Palette.nowIndicator
                            selected -> Palette.selectedDateOutline
                            else -> Color.TRANSPARENT
                        } },
                        radius = 10,
                        borderWidthDp = if (isToday) 2f else 1f,
                    )
                    isClickable = true
                    isFocusable = true
                    contentDescription = displayMonthDayWithWeekday(day)
                    setOnClickListener {
                        if (!sameDay(selectedDate, day)) performCalendarHaptic()
                        selectDate(day)
                        requestCalendarDataForSelection()
                        onDateChanged()
                    }
                }, LinearLayout.LayoutParams(
                    0,
                    activity.dp(TeachingCalendarLogic.phoneDateStripHeightDp),
                    1f,
                ).apply {
                    if (!sameDay(day, days.last())) marginEnd = activity.dp(2)
                })
            }
        }

    private fun phoneDateSummary(): LinearLayout = LinearLayout(activity).apply {
        id = R.id.calendar_date_summary
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        setPadding(activity.dp(16), activity.dp(5), activity.dp(16), activity.dp(5))
        val formatter = SimpleDateFormat("yyyy年M月d日 EEEE", displayLocale()).apply { timeZone = shanghai }
        addView(TextView(activity).apply {
            text = formatter.format(selectedDate.time)
            textSize = 14f
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
            includeFontPadding = false
        }, LinearLayout.LayoutParams(0, activity.dp(26), 1f))
        val courses = coursesOn(selectedDate)
        addView(TextView(activity).apply {
            text = if (courses.isEmpty()) "暂无课程" else "${courses.size} 门课"
            textSize = 11f
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            setThemeTextColor { Palette.muted }
            includeFontPadding = false
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, activity.dp(26)))
    }

    private fun phoneTimelineView(
        days: List<TimelineDay>,
        onDaySelected: ((Calendar) -> Unit)?,
    ): LinearLayout = LinearLayout(activity).apply {
        id = R.id.calendar_timeline
        orientation = LinearLayout.VERTICAL
        setThemeBackgroundColor { Palette.surface }
        addView(
            CalendarTimelineView(
                context = activity,
                days = days,
                selectedDate = selectedDate,
                onDaySelected = onDaySelected,
                onCourseSelected = ::activateTimelineCourse,
                onDeadlinesSelected = ::activateTimelineDeadlines,
                onCourseLongPressed = ::holdTimelineCourse,
                onDeadlinesLongPressed = ::holdTimelineDeadlines,
                isCourseShareSelected = ::isTimelineCourseSelected,
                isDeadlineShareSelected = { shareSelection.contains(shareSelection.assignment(it)) },
                onActivitySelected = ::openPersonalActivity,
                onActivityLongPressed = { toggleShareItem(shareSelection.personalActivity(it)) },
                isActivityShareSelected = { shareSelection.contains(shareSelection.personalActivity(it)) },
                compact = true,
                showDayHeader = false,
            ),
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
    }

    private fun dateNavigation(onChanged: () -> Unit): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        addView(navigationButton("‹") {
            stepDate(-1)
            pendingPageDirection = -1
            onChanged()
        })
        addView(TextView(activity).apply {
            id = R.id.calendar_period_label
            text = contractDate().format(selectedDate.time)
            textSize = 16f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.text }
            background = themedRoundedBackground(activity, { Palette.surface }, { Palette.border }, radius = 6)
            isClickable = true
            isFocusable = true
            setOnClickListener {
                DatePickerDialog(
                    activity,
                    { _, year, month, day ->
                        selectDate(year, month, day)
                        requestCalendarDataForSelection()
                        onChanged()
                    },
                    selectedDate.get(Calendar.YEAR),
                    selectedDate.get(Calendar.MONTH),
                    selectedDate.get(Calendar.DAY_OF_MONTH),
                ).apply {
                    show()
                    UiText.localizeDialog(this)
                }
            }
            layoutParams = LinearLayout.LayoutParams(0, activity.dp(44), 1f).apply {
                marginStart = activity.dp(6)
                marginEnd = activity.dp(6)
            }
        })
        addView(navigationButton("今天", width = 66) {
            selectDate(Calendar.getInstance(shanghai))
            requestCalendarDataForSelection()
            onChanged()
        })
        addView(navigationButton("›") {
            stepDate(1)
            pendingPageDirection = 1
            onChanged()
        }.apply {
            (layoutParams as LinearLayout.LayoutParams).marginStart = activity.dp(6)
        })
    }

    private fun navigationButton(label: String, width: Int = 44, onClick: () -> Unit): TextView =
        TextView(activity).apply {
            text = label
            textSize = if (label.length == 1) 24f else 14f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.text }
            background = themedRoundedBackground(activity, { Palette.surface }, { Palette.border }, radius = 6)
            isClickable = true
            isFocusable = true
            setOnClickListener { onClick() }
            layoutParams = LinearLayout.LayoutParams(activity.dp(width), activity.dp(44))
        }

    private fun dateSummary(): LinearLayout = surface(activity).apply {
        val formatter = SimpleDateFormat("yyyy年M月d日 EEEE", displayLocale()).apply { timeZone = shanghai }
        addView(TextView(activity).apply {
            text = formatter.format(selectedDate.time)
            textSize = 20f
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
        })
        val courses = coursesOn(selectedDate)
        val holidays = holidaysOn(selectedDate)
        addView(TextView(activity).apply {
            text = buildList {
                add(if (courses.isEmpty()) "暂无课程" else "${courses.size} 门课")
                holidays.forEach { add("${if (it.type == "holiday") "休" else "班"} ${it.name}") }
            }.joinToString("  ·  ")
            textSize = 14f
            setThemeTextColor { if (holidays.any { it.type == "holiday" }) Palette.holiday else Palette.muted }
            setPadding(0, activity.dp(5), 0, 0)
        })
    }

    private fun dayView(): LinearLayout = surface(activity).apply {
        addView(sectionTitle(activity, "当日时间轴"))
        val days = listOf(timelineDay(selectedDate))
        addView(dayWeekAgendaSection(
            days = days,
            compact = false,
        ))
        val timeline = CalendarTimelineView(
            activity,
            days,
            selectedDate,
            onCourseSelected = ::activateTimelineCourse,
            onDeadlinesSelected = ::activateTimelineDeadlines,
            onCourseLongPressed = ::holdTimelineCourse,
            onDeadlinesLongPressed = ::holdTimelineDeadlines,
            isCourseShareSelected = ::isTimelineCourseSelected,
            isDeadlineShareSelected = { shareSelection.contains(shareSelection.assignment(it)) },
            onActivitySelected = ::openPersonalActivity,
            onActivityLongPressed = { toggleShareItem(shareSelection.personalActivity(it)) },
            isActivityShareSelected = { shareSelection.contains(shareSelection.personalActivity(it)) },
        )
        addView(timeline, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        ))
    }

    private fun weekView(onDateChanged: () -> Unit): LinearLayout = surface(activity).apply {
        addView(sectionTitle(activity, "本周时间轴"))
        val days = weekDates()
        val timelineDays = days.map(::timelineDay)
        val selectDay: (Calendar) -> Unit = { day ->
            selectDate(day)
            requestCalendarDataForSelection()
            onDateChanged()
        }
        addView(dayWeekAgendaSection(
            days = timelineDays,
            compact = false,
        ))
        addView(
            CalendarTimelineView(
                context = activity,
                days = timelineDays,
                selectedDate = selectedDate,
                onDaySelected = selectDay,
                onCourseSelected = ::activateTimelineCourse,
                onDeadlinesSelected = ::activateTimelineDeadlines,
                onCourseLongPressed = ::holdTimelineCourse,
                onDeadlinesLongPressed = ::holdTimelineDeadlines,
                isCourseShareSelected = ::isTimelineCourseSelected,
                isDeadlineShareSelected = { shareSelection.contains(shareSelection.assignment(it)) },
                onActivitySelected = ::openPersonalActivity,
                onActivityLongPressed = { toggleShareItem(shareSelection.personalActivity(it)) },
                isActivityShareSelected = { shareSelection.contains(shareSelection.personalActivity(it)) },
            ),
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
    }

    private fun observeMonthNavigationInset(body: View) {
        val bodyBounds = Rect()
        val navigationBounds = Rect()
        val listener = ViewTreeObserver.OnGlobalLayoutListener {
            if (body.isAttachedToWindow && body.getGlobalVisibleRect(bodyBounds)) {
                val navigation = activity.findViewById<View?>(R.id.phone_navigation)
                // Both bounds already include the root's system-bar fitting.
                // Hidden bars reserve nothing even before their first layout.
                // Null is startup only; visible geometry is already system-bar fitted.
                val overlap = if (navigation != null && navigation.visibility != View.VISIBLE) {
                    0
                } else if (navigation == null || !navigation.isLaidOut) {
                    null
                } else if (navigation.getGlobalVisibleRect(navigationBounds) &&
                    Rect.intersects(bodyBounds, navigationBounds)
                ) {
                    bodyBounds.bottom - navigationBounds.top
                } else {
                    0
                }
                val bottomInset = TeachingCalendarLogic.monthNavigationBottomInsetPx(
                    bodyHeightPx = bodyBounds.height(),
                    navigationOverlapPx = overlap,
                    gapPx = activity.dp(PhoneNavigationLayoutLogic.CONTENT_GAP_DP),
                    fallbackInsetPx = activity.dp(PhoneNavigationLayoutLogic.CONTENT_INSET_DP),
                )
                if (body.paddingBottom != bottomInset) {
                    body.setPadding(body.paddingLeft, body.paddingTop, body.paddingRight, bottomInset)
                }
            }
        }
        var observer: ViewTreeObserver? = null
        body.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                observer = view.viewTreeObserver.also { it.addOnGlobalLayoutListener(listener) }
            }

            override fun onViewDetachedFromWindow(view: View) {
                observer?.takeIf { it.isAlive }?.removeOnGlobalLayoutListener(listener)
                observer = null
            }
        })
    }

    private fun monthView(
        onDateChanged: () -> Unit,
        onPositionChanged: (Float) -> Unit,
    ): LinearLayout = surface(activity).apply {
        id = R.id.calendar_month_view
        clipChildren = false
        clipToPadding = false
        val compactMonth = availableWidthDp < TeachingCalendarLogic.compactCalendarBreakpointDp
        if (compactMonth) {
            setThemeBackgroundColor { Palette.background }
            val horizontalPadding = TeachingCalendarLogic.monthHorizontalPaddingDp(
                usesBottomNavigation,
            )
            setPadding(
                activity.dp(horizontalPadding),
                activity.dp(8),
                activity.dp(horizontalPadding),
                0,
            )
        }
        val monthTitle = SimpleDateFormat("yyyy年M月", displayLocale()).apply { timeZone = shanghai }
        if (!compactMonth) {
            addView(sectionTitle(activity, monthTitle.format(selectedDate.time)))
        }
        addView(weekdayHeader())
        val dates = monthGridDates()
        val selectedWeekIndex = dates.indexOfFirst { sameDay(it, selectedDate) }
            .coerceAtLeast(0) / 7
        val initialRowHeightPx = resolvedMonthRowHeightPx(renderedMonthSheetPosition)
        val grid = LinearLayout(activity).apply {
            id = R.id.calendar_month_grid
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            tag = selectedWeekIndex
            orientation = LinearLayout.VERTICAL
            dates.chunked(7).forEach { week ->
                addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    week.forEach { day ->
                        addView(monthDayCell(
                            day = day,
                            onDateChanged = onDateChanged,
                            sheetPosition = renderedMonthSheetPosition,
                        ))
                    }
                }, LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    initialRowHeightPx,
                ))
            }
        }
        addView(MonthGridViewport(activity).apply {
            id = R.id.calendar_month_grid_viewport
            clipChildren = true
            clipToPadding = true
            addView(grid, FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                TeachingCalendarLogic.monthGridContentHeight(
                    rowCount = grid.childCount,
                    rowHeight = initialRowHeightPx,
                ),
            ))
        }, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            TeachingCalendarLogic.monthGridViewportHeight(
                position = renderedMonthSheetPosition,
                rowCount = grid.childCount,
                rowHeight = initialRowHeightPx,
            ),
        ))
        addView(monthExpansionHandle(onPositionChanged))
        val detailsDateKey = contractDate().format(selectedDate.time)
        addView(MonthDetailsScrollView(activity).apply {
            id = R.id.calendar_month_selected_details
            tag = detailsDateKey
            visibility = if (renderedMonthSheetPosition <= 0.01f) View.GONE else View.VISIBLE
            isDetailsScrollingEnabled =
                renderedMonthSheetPosition >= TeachingCalendarLogic.monthSheetWeekPosition - 0.01f
            isFillViewport = false
            isNestedScrollingEnabled = true
            isVerticalScrollBarEnabled = false
            overScrollMode = View.OVER_SCROLL_NEVER
            background = themedRoundedBackground(
                activity, { Palette.background },
                radius = UiMetrics.surfaceRadiusDp)
            outlineProvider = ViewOutlineProvider.BACKGROUND
            clipToOutline = true
            clipChildren = true
            clipToPadding = true
            scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
            setPadding(0, activity.dp(2), 0, activity.dp(24))
            addView(monthSelectedDetails(selectedDate))
            val restoredScrollY = sessionState.savedMonthDetailsScrollY(detailsDateKey)
            var restoringScroll = true
            setOnScrollChangeListener { _, _, scrollY, _, _ ->
                if (!restoringScroll) {
                    sessionState.updateMonthDetailsScroll(detailsDateKey, scrollY)
                }
            }
            post {
                scrollTo(0, restoredScrollY)
                post { restoringScroll = false }
            }
        }, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            0,
            1f,
        ))
        if (compactMonth) {
            fun updateMeasuredMonthHeight() {
                if (!isAttachedToWindow || activeMonthView() !== this) return
                val density = resources.displayMetrics.density
                val weekday = findViewById<View>(R.id.calendar_month_weekday_header)
                val weekdayMargins = weekday.layoutParams as? ViewGroup.MarginLayoutParams
                val weekdayReservedPx = weekday.height +
                    (weekdayMargins?.topMargin ?: 0) + (weekdayMargins?.bottomMargin ?: 0)
                val dragHandle = findViewById<View>(R.id.calendar_month_drag_handle)
                val measuredHeightDp = TeachingCalendarLogic.expandedMonthCellHeightDp(
                    monthViewHeightDp = (height / density).toInt(),
                    verticalPaddingDp = ceil(
                        (paddingTop + paddingBottom) / density.toDouble(),
                    ).toInt(),
                    weekdayReservedHeightDp = ceil(
                        weekdayReservedPx / density.toDouble(),
                    ).toInt(),
                    dragHandleReservedHeightDp = ceil(
                        dragHandle.height / density.toDouble(),
                    ).toInt(),
                )
                val row = grid.getChildAt(0) as? ViewGroup ?: return
                val horizontalMarginsPx = (0 until row.childCount).sumOf { index ->
                    val margins = row.getChildAt(index).layoutParams as? ViewGroup.MarginLayoutParams
                    (margins?.leftMargin ?: 0) + (margins?.rightMargin ?: 0)
                }
                val cellMargins = row.getChildAt(0)?.layoutParams as? ViewGroup.MarginLayoutParams
                val measuredCollapsedHeightPx = TeachingCalendarLogic.collapsedMonthRowHeightPx(
                    contentWidthPx = row.width - row.paddingLeft - row.paddingRight,
                    horizontalCellMarginsPx = horizontalMarginsPx,
                    cellBottomMarginPx = cellMargins?.bottomMargin ?: 0,
                    // The parent's measured height already excludes the header,
                    // navigation overlap and system insets.
                    availableGridHeightPx = activity.dp(measuredHeightDp) * grid.childCount,
                    rowCount = grid.childCount,
                    columnCount = row.childCount,
                    preferredDetailsHeightPx = activity.dp(
                        TeachingCalendarLogic.preferredMonthDetailsViewportHeightDp,
                    ),
                    minimumRowHeightPx = activity.dp(TeachingCalendarLogic.monthCellHeightDp(false)),
                )
                if (expandedMonthCellHeightDp != measuredHeightDp ||
                    collapsedMonthRowHeightPx != measuredCollapsedHeightPx
                ) {
                    expandedMonthCellHeightDp = measuredHeightDp
                    collapsedMonthRowHeightPx = measuredCollapsedHeightPx
                    applyMonthSheetPosition(this, renderedMonthSheetPosition)
                }
            }
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                updateMeasuredMonthHeight()
            }
            post { updateMeasuredMonthHeight() }
        }
    }

    private fun monthExpansionHandle(onPositionChanged: (Float) -> Unit): FrameLayout =
        FrameLayout(activity).apply {
            id = R.id.calendar_month_drag_handle
            isClickable = true
            isFocusable = true
            clipChildren = false
            clipToPadding = false
            elevation = activity.dp(2).toFloat()
            contentDescription = monthSheetContentDescription(renderedMonthSheetPosition)
            setOnClickListener {
                val target = when (renderedMonthSheetPosition.roundToInt()) {
                    0 -> 1f
                    1 -> 0f
                    else -> 1f
                }
                onPositionChanged(target)
            }
            addView(MonthExpansionIndicatorView(activity).apply {
                id = R.id.calendar_month_drag_indicator
                setExpansionProgress(
                    TeachingCalendarLogic.monthCellExpansionProgress(renderedMonthSheetPosition),
                )
            }, FrameLayout.LayoutParams(activity.dp(44), activity.dp(18), Gravity.CENTER))
        }.also {
            it.layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(TeachingCalendarLogic.monthDragHandleHeightDp),
            )
        }

    private fun weekdayHeader(): LinearLayout = LinearLayout(activity).apply {
        id = R.id.calendar_month_weekday_header
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            activity.dp(TeachingCalendarLogic.monthWeekdayHeaderHeightDp),
        ).apply {
            bottomMargin = activity.dp(TeachingCalendarLogic.monthWeekdayHeaderBottomMarginDp)
        }
        layoutDirection = View.LAYOUT_DIRECTION_LTR
        val labels = AppLocale.weekdayLabels(activity)
        labels.forEach { label ->
            addView(TextView(activity).apply {
                text = label
                textSize = 12f
                gravity = Gravity.CENTER
                setThemeTextColor { Palette.muted }
                setTypeface(typeface, Typeface.BOLD)
                layoutParams = LinearLayout.LayoutParams(0, activity.dp(18), 1f)
            })
        }
    }

    private fun monthDayCell(
        day: Calendar,
        onDateChanged: () -> Unit,
        sheetPosition: Float,
    ): LinearLayout {
        return LinearLayout(activity).apply {
            tag = MonthDayCellState(day.timeInMillis)
            orientation = LinearLayout.VERTICAL
            isClickable = true
            isFocusable = true
            setOnClickListener {
                if (!sameDay(selectedDate, day) ||
                    renderedMonthSheetPosition.roundToInt() !=
                    TeachingCalendarLogic.monthSheetDetailsPosition.roundToInt()
                ) {
                    performCalendarHaptic()
                }
                val previousPosition = renderedMonthSheetPosition
                val monthDirection = TeachingCalendarLogic.monthSelectionTransitionDirection(
                    fromYear = selectedDate.get(Calendar.YEAR),
                    fromMonth = selectedDate.get(Calendar.MONTH),
                    toYear = day.get(Calendar.YEAR),
                    toMonth = day.get(Calendar.MONTH),
                )
                val targetPosition = TeachingCalendarLogic.monthDaySelectionTargetPosition()
                cancelMonthExpansion()
                selectDate(day)
                monthSheetPosition = targetPosition
                renderedMonthSheetPosition = previousPosition
                pendingMonthSelectionStartPosition = previousPosition
                pendingMonthSelectionTargetPosition = targetPosition
                if (monthDirection != 0) pendingPageDirection = monthDirection
                sessionState.resetMonthDetailsScroll(contractDate().format(selectedDate.time))
                requestCalendarDataForSelection()
                onDateChanged()
            }
            addView(TextView(activity).apply {
                id = R.id.calendar_month_day_label
                text = day.get(Calendar.DAY_OF_MONTH).toString()
                gravity = Gravity.CENTER
                maxLines = 1
            })
            addView(LinearLayout(activity).apply {
                id = R.id.calendar_month_expanded_entries
                orientation = LinearLayout.VERTICAL
            })
            addView(TextView(activity).apply {
                id = R.id.calendar_month_compact_marker
                textSize = 9.5f
                gravity = Gravity.CENTER
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            })
            layoutParams = LinearLayout.LayoutParams(
                0,
                ViewGroup.LayoutParams.MATCH_PARENT,
                1f,
            ).apply {
                marginEnd = activity.dp(2)
                bottomMargin = activity.dp(2)
            }
            bindMonthDayCell(this, day, sheetPosition)
        }
    }

    private fun bindMonthDayCell(
        cell: LinearLayout,
        day: Calendar,
        sheetPosition: Float,
        measuredCellHeightDp: Int? = null,
    ) {
        val courses = coursesOn(day)
        val holidays = holidaysOn(day)
        val assignments = assignmentsOn(day)
        val schoolNotices = schoolNoticesOn(day)
        val publicDeadlines = publicDeadlinesOn(day)
        val activities = personalActivitiesOn(day)
        val inMonth = day.get(Calendar.MONTH) == selectedDate.get(Calendar.MONTH) &&
            day.get(Calendar.YEAR) == selectedDate.get(Calendar.YEAR)
        val selected = sameDay(day, selectedDate)
        val today = sameDay(day, Calendar.getInstance(shanghai))
        val supplementaryKinds = YearCalendarLogic.supplementaryKinds(
            assignmentCount = assignments.size,
            deadlineItems = schoolNotices + publicDeadlines,
        )
        cell.background = calendarCellBackground(
            selected = selected,
            today = today,
            courseCount = courses.size,
            muted = !inMonth,
            supplementaryKinds = supplementaryKinds,
        )
        cell.contentDescription = buildList {
            add(displayMonthDay(day))
            holidays.forEach { add(it.name) }
            courses.forEach { add("${it.name} ${activity.uiText(it.timeRange)} ${it.room} ${it.teacher}") }
            activities.forEach { add("${it.title} ${personalActivityUi.timingLabel(it)}") }
            assignments.forEach {
                add("${activity.uiText("作业 DDL")} ${it.title} ${it.deadline}")
            }
            schoolNotices.forEach {
                add("${activity.uiText("校内竞赛通知")} ${it.name} ${it.deadline}")
            }
            publicDeadlines.forEach {
                add("${activity.uiText(deadlineKindTitle(it.kind))} ${it.name} ${it.deadline}")
            }
        }.joinToString(if (AppLocale.isEnglish(activity)) ", " else "，")
        cell.findViewById<TextView>(R.id.calendar_month_day_label).apply {
            val showsTodayBadge = today && supplementaryKinds.isNotEmpty()
            setTypeface(typeface, if (selected || today) Typeface.BOLD else Typeface.NORMAL)
            setThemeTextColor { when {
                showsTodayBadge -> Palette.onPrimary
                selected -> Palette.onPrimary
                !inMonth -> Palette.outOfMonth
                holidays.any { it.type == "holiday" } -> Palette.holiday
                else -> Palette.text
            } }
            background = if (showsTodayBadge) {
                themedRoundedBackground(activity, { Palette.nowIndicator }, radius = 999)
            } else {
                null
            }
            val horizontalPadding = if (showsTodayBadge) activity.dp(5) else 0
            setPadding(horizontalPadding, 0, horizontalPadding, 0)
        }
        val entries = buildList {
            holidays.forEach { item ->
                add(MonthCalendarEntry(
                    title = activity.uiText(if (item.type == "holiday") "休" else "班") +
                        " ${item.name}",
                    kind = MonthCalendarEntryKind.HOLIDAY,
                ))
            }
            courses.forEach { course ->
                add(MonthCalendarEntry(if (course.eventKind == "exam") activity.uiText("考试") + " · " + course.name
                    else course.name, MonthCalendarEntryKind.COURSE))
            }
            activities.forEach { item ->
                add(MonthCalendarEntry(item.title, MonthCalendarEntryKind.PERSONAL_ACTIVITY))
            }
            assignments.forEach { assignment ->
                add(MonthCalendarEntry(
                    "${activity.uiText("作")} ${assignment.title}",
                    MonthCalendarEntryKind.ASSIGNMENT,
                ))
            }
            schoolNotices.forEach { notice ->
                add(MonthCalendarEntry(
                    "${activity.uiText("校")} ${notice.name}",
                    MonthCalendarEntryKind.SCHOOL_NOTICE,
                    notice,
                ))
            }
            publicDeadlines.forEach { deadline ->
                add(MonthCalendarEntry(
                    "${activity.uiText("公")} ${deadline.name}",
                    monthEntryKind(deadline),
                    deadline,
                ))
            }
        }
        cell.findViewById<LinearLayout>(R.id.calendar_month_expanded_entries).apply {
            tag = MonthEntriesRenderState(entries, selected, day.timeInMillis)
        }
        cell.findViewById<TextView>(R.id.calendar_month_compact_marker).apply {
            text = buildString {
                holidays.firstOrNull()?.let {
                    append(activity.uiText(if (it.type == "holiday") "休" else "班"))
                }
                if (holidays.isNotEmpty() && courses.isNotEmpty()) append("  ")
                if (activities.isNotEmpty()) append("◆${activities.size} ")
                repeat(courses.size.coerceAtMost(3)) { append("•") }
                if (assignments.isNotEmpty()) append("  ${activity.uiText("作")}${assignments.size}")
                if (schoolNotices.isNotEmpty()) append("  ${activity.uiText("校")}${schoolNotices.size}")
                if (publicDeadlines.isNotEmpty()) {
                    append("  ${activity.uiText("公")}${publicDeadlines.size}")
                }
            }
            setThemeTextColor { when {
                selected -> Palette.onPrimary
                supplementaryKinds.isNotEmpty() ->
                    DeadlineVisualLogic.color(supplementaryKinds.first())
                activities.isNotEmpty() -> Palette.conferenceDeadline
                else -> Palette.muted
            } }
        }
        val expandedProgress = TeachingCalendarLogic.monthCellExpansionProgress(sheetPosition)
        val initialCellHeightDp = measuredCellHeightDp
            ?: (resolvedMonthRowHeightPx(sheetPosition) / activity.resources.displayMetrics.density).toInt()
        applyMonthDayCellProgress(cell, expandedProgress, initialCellHeightDp)
        UiText.localizeTree(cell)
    }

    private fun applyMonthDayCellProgress(
        cell: LinearLayout,
        progress: Float,
        cellHeightDp: Int,
    ) {
        val resolved = progress.coerceIn(0f, 1f)
        cell.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        val markerHeightDp = TeachingCalendarLogic.interpolateMonthMetric(12, 0, resolved)
        val bottomPaddingDp = TeachingCalendarLogic.interpolateMonthMetric(5, 2, resolved)
        cell.setPadding(
            activity.dp(TeachingCalendarLogic.interpolateMonthMetric(4, 3, resolved)),
            activity.dp(TeachingCalendarLogic.expandedMonthDayTopPaddingDp),
            activity.dp(TeachingCalendarLogic.interpolateMonthMetric(4, 3, resolved)),
            activity.dp(bottomPaddingDp),
        )
        cell.findViewById<TextView>(R.id.calendar_month_day_label).apply {
            textSize = 15f
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(24),
            )
        }
        cell.findViewById<LinearLayout>(R.id.calendar_month_expanded_entries).apply {
            val availableHeightDp = TeachingCalendarLogic.monthEntryAvailableHeightDp(
                cellHeightDp = cellHeightDp,
                expandedProgress = resolved,
            )
            visibility = if (resolved <= 0.01f) View.GONE else View.VISIBLE
            alpha = resolved
            layoutParams = layoutParams.apply {
                height = activity.dp(availableHeightDp)
            }
            renderMonthEntries(this, availableHeightDp)
        }
        cell.findViewById<TextView>(R.id.calendar_month_compact_marker).apply {
            visibility = if (resolved >= 0.99f) View.GONE else View.VISIBLE
            alpha = 1f - resolved
            includeFontPadding = false
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(markerHeightDp),
            )
        }
    }

    private fun renderMonthEntries(container: LinearLayout, availableHeightDp: Int) {
        val state = container.tag as? MonthEntriesRenderState ?: return
        val slotCapacity = TeachingCalendarLogic.monthEntrySlotCapacity(availableHeightDp)
        if (state.slotCapacity == slotCapacity) return
        state.slotCapacity = slotCapacity
        container.removeAllViews()
        if (slotCapacity <= 0) return
        val visibleCount = TeachingCalendarLogic.visibleMonthEntryCount(
            state.entries.size,
            slotCapacity,
        )
        state.entries.take(visibleCount).forEach { entry ->
            container.addView(monthEntryView(entry, state.selected), LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(14),
            ).apply { topMargin = activity.dp(1) })
        }
        TeachingCalendarLogic.hiddenMonthEntryCount(state.entries.size, slotCapacity)
            .takeIf { it > 0 }
            ?.let { hiddenCount ->
                val overflow = monthEntryView(
                    MonthCalendarEntry("+$hiddenCount", MonthCalendarEntryKind.OVERFLOW),
                    state.selected,
                ).apply {
                    contentDescription = activity.uiText(
                        TeachingCalendarLogic.monthOverflowDescription(hiddenCount),
                    )
                }
                container.addView(overflow, LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    activity.dp(14),
                ).apply { topMargin = activity.dp(1) })
            }
    }

    private fun applyMonthSheetPosition(
        monthView: ViewGroup,
        position: Float,
    ) {
        val resolved = position.coerceIn(0f, 2f)
        renderedMonthSheetPosition = resolved
        val expandedProgress = TeachingCalendarLogic.monthCellExpansionProgress(resolved)
        val grid = monthView.findViewById<ViewGroup>(R.id.calendar_month_grid)
        val selectedWeekIndex = (grid.tag as? Int) ?: 0
        val rowHeightPx = resolvedMonthRowHeightPx(resolved)
        val rowHeightDp = (rowHeightPx / activity.resources.displayMetrics.density).toInt()
        grid.layoutParams = grid.layoutParams.apply {
            height = TeachingCalendarLogic.monthGridContentHeight(
                rowCount = grid.childCount,
                rowHeight = rowHeightPx,
            )
        }
        repeat(grid.childCount) { rowIndex ->
            val row = grid.getChildAt(rowIndex) as ViewGroup
            row.layoutParams = row.layoutParams.apply {
                height = rowHeightPx
            }
            repeat(row.childCount) { cellIndex ->
                applyMonthDayCellProgress(
                    row.getChildAt(cellIndex) as LinearLayout,
                    expandedProgress,
                    rowHeightDp,
                )
            }
        }
        monthView.findViewById<FrameLayout>(R.id.calendar_month_grid_viewport).apply {
            layoutParams = layoutParams.apply {
                height = TeachingCalendarLogic.monthGridViewportHeight(
                    position = resolved,
                    rowCount = grid.childCount,
                    rowHeight = rowHeightPx,
                )
            }
        }
        grid.translationY = TeachingCalendarLogic.monthGridTranslationY(
            position = resolved,
            selectedWeekIndex = selectedWeekIndex,
            rowHeight = rowHeightPx,
        ).toFloat()
        monthView.findViewById<MonthDetailsScrollView>(R.id.calendar_month_selected_details).apply {
            visibility = if (resolved <= 0.01f) View.GONE else View.VISIBLE
            alpha = resolved.coerceIn(0f, 1f)
            isDetailsScrollingEnabled =
                resolved >= TeachingCalendarLogic.monthSheetWeekPosition - 0.01f
        }
        monthView.findViewById<View>(R.id.calendar_month_drag_handle).apply {
            contentDescription = monthSheetContentDescription(resolved)
        }
        monthView.findViewById<MonthExpansionIndicatorView>(R.id.calendar_month_drag_indicator)
            .setExpansionProgress(expandedProgress)
        monthView.requestLayout()
    }

    private fun cancelMonthExpansion() {
        val previous = monthExpansionAnimator
        monthExpansionAnimator = null
        monthAnimationView = null
        previous?.cancel()
    }

    private fun animateMonthSheetPosition(
        monthView: ViewGroup,
        targetPosition: Float,
        onSettled: () -> Unit,
    ) {
        cancelMonthExpansion()
        if (!monthView.isAttachedToWindow || activeMonthView() !== monthView) return
        val target = targetPosition.coerceIn(0f, 2f)
        val start = renderedMonthSheetPosition.coerceIn(0f, 2f)
        if (abs(target - start) <= 0.001f ||
            (Build.VERSION.SDK_INT >= 26 && !ValueAnimator.areAnimatorsEnabled())
        ) {
            renderedMonthSheetPosition = target
            applyMonthSheetPosition(monthView, target)
            onSettled()
            return
        }
        val next = ValueAnimator.ofFloat(start, target).apply {
            duration = (120L + 160L * abs(target - start)).roundToInt().toLong()
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener { animator ->
                if (monthExpansionAnimator !== animator) return@addUpdateListener
                if (!monthView.isAttachedToWindow || activeMonthView() !== monthView) {
                    cancelMonthExpansion()
                    return@addUpdateListener
                }
                renderedMonthSheetPosition = animator.animatedValue as Float
                applyMonthSheetPosition(monthView, renderedMonthSheetPosition)
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (monthExpansionAnimator !== animation || monthAnimationView !== monthView) return
                    monthExpansionAnimator = null
                    monthAnimationView = null
                    if (!monthView.isAttachedToWindow || activeMonthView() !== monthView) return
                    renderedMonthSheetPosition = target
                    applyMonthSheetPosition(monthView, target)
                    onSettled()
                }
            })
        }
        monthExpansionAnimator = next
        monthAnimationView = monthView
        next.start()
    }

    private fun monthSheetContentDescription(position: Float): String =
        when (position.roundToInt().coerceIn(0, 2)) {
            0 -> "收起月历并显示当日日程"
            1 -> "展开月历"
            else -> "显示完整月份"
        }

    private fun monthEntryView(
        entry: MonthCalendarEntry,
        selected: Boolean,
    ): TextView = TextView(activity).apply {
        id = R.id.calendar_month_entry
        text = entry.title
        UiText.preserveRawText(this)
        textSize = 9.5f
        gravity = Gravity.CENTER_VERTICAL
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
        setPadding(activity.dp(3), 0, activity.dp(3), 0)
        fun accent() = monthEntryAccent(entry.kind)
        fun fill(): Int {
            val result = if (selected) blend(accent(), Palette.selectedDate, 0.52f)
                else blend(accent(), Palette.surface, 0.14f)
            return if (selected && Palette.selection.preset != "default") ColorThemeLogic.fill(result) else result
        }
        setThemeTextColor {
            when {
                selected -> Palette.onPrimary
                Palette.selection.preset != "default" &&
                    entry.kind in listOf(MonthCalendarEntryKind.COURSE, MonthCalendarEntryKind.OVERFLOW) ->
                    ColorThemeLogic.readableText(accent(), fill())
                else -> accent()
            }
        }
        background = themedRoundedBackground(
            activity, { fill() }, { blend(accent(), Palette.border, 0.42f) },
            radius = 4,
            borderWidthDp = 0.75f)
        disableMonthGridEntryInteraction()
    }

    private fun yearView(onDateChanged: () -> Unit): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setThemeBackgroundColor { Palette.background }
        val year = selectedDate.get(Calendar.YEAR)
        addView(TextView(activity).apply {
            text = "颜色越深表示当天课程越多，彩色边框表示作业与 DDL"
            textSize = 12f
            setThemeTextColor { Palette.muted }
            includeFontPadding = false
            setPadding(0, 0, 0, activity.dp(12))
        })
        addView(
            YearCalendarView(
                context = activity,
                year = year,
                days = yearCalendarDays(year),
                availableWidthDp = availableWidthDp,
                initialSelectedDate = selectedDate,
                onDateSelected = { anchor, day, tapX, tapY ->
                    performCalendarHaptic()
                    selectDate(day)
                    showDayPopover(anchor, day, tapX, tapY, onDateChanged)
                },
                onMonthSelected = { month ->
                    performCalendarHaptic()
                    selectDate(month)
                    pendingModeSelectionFrom = selectedMode
                    pendingPageDirection = TeachingCalendarLogic.modeTransitionDirection(
                        selectedMode.ordinal,
                        Mode.MONTH.ordinal,
                    )
                    selectedMode = Mode.MONTH
                    requestCalendarDataForSelection()
                    onDateChanged()
                },
            ).also {
                it.id = R.id.calendar_year_view
                activeYearCalendar = it
            },
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
    }

    private fun allDayStrip(
        days: List<TimelineDay>,
        itemsByDay: List<List<CalendarSupplementaryItem>>,
        compact: Boolean,
    ): View {
        if (days.size == 1) {
            return singleDayAllDayStrip(days.first(), itemsByDay.first())
        }
        return LinearLayout(activity).apply {
            id = R.id.calendar_all_day_strip
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            orientation = LinearLayout.HORIZONTAL
            isBaselineAligned = false
            setThemeBackgroundColor { Palette.surface }
            val axisWidth = CalendarTimelineLogic.axisWidthPx(activity, compact)
            addView(TextView(activity).apply {
                text = activity.uiText("全天")
                textSize = 12f
                gravity = Gravity.CENTER
                setThemeTextColor { Palette.muted }
                setTypeface(typeface, Typeface.BOLD)
                includeFontPadding = false
                maxLines = 1
                fitAxisHeading(axisWidth)
            }, LinearLayout.LayoutParams(axisWidth, ViewGroup.LayoutParams.MATCH_PARENT))
            addView(LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                isBaselineAligned = false
                setPadding(1, 0, 0, 0)
                setThemeBackgroundColor { Palette.border }
                days.forEachIndexed { index, day ->
                    val items = itemsByDay[index]
                    val visibleCount = TeachingCalendarLogic.agendaVisibleItemCount(items.size, compactWeek = true)
                    val hiddenCount = TeachingCalendarLogic.agendaHiddenItemCount(items.size, compactWeek = true)
                    val inset = activity.dp(2)
                    val rowHeight = activity.dp(26)
                    addView(LinearLayout(activity).apply {
                        orientation = LinearLayout.VERTICAL
                        setThemeBackgroundColor { Palette.surface }
                        items.take(visibleCount).forEach { item ->
                            addView(dayWeekAllDayBlock(day.date, item, items, week = true),
                                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, rowHeight - 2 * inset)
                                    .apply { setMargins(inset, inset, inset, inset) })
                        }
                        if (hiddenCount > 0) addView(dayWeekAllDayOverflow(day.date, items, hiddenCount, week = true),
                            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, rowHeight))
                    }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
                }
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
    }

    private fun singleDayAllDayStrip(
        day: TimelineDay,
        items: List<CalendarSupplementaryItem>,
    ): HorizontalScrollView = HorizontalScrollView(activity).apply {
        id = R.id.calendar_all_day_strip
        val dateKey = contractDate().format(day.date.time)
        val offset = sessionState.savedAllDayScrollX(dateKey)
        setOnScrollChangeListener { _, x, _, _, _ ->
            if (isAttachedToWindow && sameDay(day.date, selectedDate)) sessionState.updateAllDayScrollX(dateKey, x)
        }
        if (offset > 0) addOnLayoutChangeListener(object : View.OnLayoutChangeListener {
            override fun onLayoutChange(v: View, l: Int, t: Int, r: Int, b: Int, ol: Int, ot: Int, or: Int, ob: Int) {
                v.removeOnLayoutChangeListener(this)
                v.scrollTo(offset, 0)
            }
        })
        isHorizontalScrollBarEnabled = false
        overScrollMode = View.OVER_SCROLL_NEVER
        setThemeBackgroundColor { Palette.surface }
        addView(LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            isBaselineAligned = false
            setPadding(activity.dp(16), activity.dp(8), activity.dp(16), activity.dp(8))
            addView(TextView(activity).apply {
                text = activity.uiText("全天")
                textSize = 12f
                setThemeTextColor { Palette.muted }
                includeFontPadding = false
                gravity = Gravity.CENTER_VERTICAL
                contentDescription = activity.uiText("打开全天日程详情")
                setOnClickListener { showDayWeekAllDayDialog(day.date, items) }
            })
            items.take(3).forEach { item ->
                addView(dayWeekAllDayBlock(day.date, item, items, week = false), LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply { marginStart = activity.dp(8) })
            }
            val hiddenCount = TeachingCalendarLogic.agendaHiddenItemCount(items.size, compactWeek = false)
            if (hiddenCount > 0) addView(dayWeekAllDayOverflow(day.date, items, hiddenCount, week = false),
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    .apply { marginStart = activity.dp(8) })
        })
    }

    private fun dayWeekAllDayBlock(
        day: Calendar,
        item: CalendarSupplementaryItem,
        items: List<CalendarSupplementaryItem>,
        week: Boolean,
    ): TextView = (if (week) WeekAgendaLabel(activity) else TextView(activity)).apply {
        val title = item.title.lineSequence().joinToString(" ")
        text = if (week || item.personalActivity != null) title else "${displayMonthDay(day)} · $title"
        UiText.preserveRawText(this)
        textSize = if (week) 9.5f else 12f
        setTypeface(typeface, Typeface.BOLD)
        includeFontPadding = false
        gravity = Gravity.CENTER
        maxLines = 1
        if (week) ellipsize = TextUtils.TruncateAt.END
        background = themedRoundedBackground(
            activity,
            { blend(supplementaryAccent(item.kind), Palette.surface, 0.10f) },
            radius = if (week) 4 else 100,
        )
        setThemeTextColor { if (item.personalActivity != null) Palette.text else supplementaryAccent(item.kind) }
        val horizontal = activity.dp(if (week) 1 else 10)
        val vertical = if (week) 0 else activity.dp(5)
        setPadding(horizontal, vertical, horizontal, vertical)
        isClickable = true
        isFocusable = true
        contentDescription = listOfNotNull(displayMonthDay(day), activity.uiText("全天"), item.title, item.detail).joinToString("，")
        bindShareSelection(this, item.selectionItem) {
            if (item.personalActivity != null) {
                openPersonalActivity(item.personalActivity)
            } else {
                val courseKey = item.courseDetailKey
                if (item.kind != CalendarSupplementaryKind.ASSIGNMENT || courseKey == null || !activity.showCachedCourseDetails(courseKey)) {
                    showDayWeekAllDayDialog(day, items)
                }
            }
        }
    }

    private fun dayWeekAllDayOverflow(
        day: Calendar,
        items: List<CalendarSupplementaryItem>,
        hiddenCount: Int,
        week: Boolean,
    ): TextView = (if (week) WeekAgendaLabel(activity) else TextView(activity)).apply {
        text = "+$hiddenCount"
        textSize = 12f
        maxLines = 1
        setThemeTextColor { if (week) Palette.text else Palette.primaryText }
        includeFontPadding = false
        gravity = Gravity.CENTER
        if (!week) {
            setTypeface(typeface, Typeface.BOLD)
            background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = 7)
            setPadding(activity.dp(8), activity.dp(5), activity.dp(8), activity.dp(5))
        }
        isClickable = true
        isFocusable = true
        contentDescription = "${activity.uiText("打开全天日程详情")} · +$hiddenCount"
        setOnClickListener { showDayWeekAllDayDialog(day, items) }
    }

    private fun showDayWeekAllDayDialog(
        day: Calendar,
        items: List<CalendarSupplementaryItem>,
    ) {
        showCenteredAgendaDialog(
            title = activity.uiText(if (selectedMode == Mode.WEEK) "周视图全天日程" else "全天日程"),
            allDayDate = android.text.format.DateFormat.getBestDateTimePattern(displayLocale(), "yMMMMEEEEd")
                .let { pattern -> SimpleDateFormat(pattern, displayLocale()).apply { timeZone = shanghai }.format(day.time) },
            rows = items.map { item ->
                CenteredAgendaRow(
                    title = item.title,
                    subtitle = item.personalActivity?.let { personalActivityUi.timingLabel(it) } ?: item.detail,
                    accent = supplementaryAccent(item.kind),
                    deadlineItem = item.deadlineItem,
                    courseDetailKey = item.courseDetailKey.takeIf { item.kind == CalendarSupplementaryKind.ASSIGNMENT },
                    selectionItem = item.selectionItem,
                    personalActivity = item.personalActivity,
                )
            },
            contentDescription = activity.uiText(
                if (selectedMode == Mode.WEEK) "周视图全天日程弹窗" else "日视图全天日程弹窗",
            ),
        )
    }

    private fun showCenteredAgendaDialog(
        title: String,
        rows: List<CenteredAgendaRow>,
        contentDescription: String,
        allDayDate: String? = null,
    ) {
        performCalendarHaptic()
        val dialog = Dialog(activity).apply {
            requestWindowFeature(Window.FEATURE_NO_TITLE)
        }
        val panel = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            this.contentDescription = contentDescription
            background = themedRoundedBackground(
                activity, { Palette.elevated }, { Palette.border },
                radius = 14)
            if (allDayDate != null) {
                setPadding(activity.dp(16), activity.dp(16), activity.dp(16), activity.dp(16))
                addView(allDayDialogHeader(title, allDayDate, dialog))
                addView(View(activity).apply { setThemeBackgroundColor { Palette.border } },
                    LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1).apply {
                        topMargin = activity.dp(12)
                        bottomMargin = activity.dp(12)
                    })
            } else {
                setPadding(activity.dp(20), activity.dp(18), activity.dp(20), activity.dp(14))
                addView(TextView(activity).apply {
                    text = title
                    textSize = 18f
                    setThemeTextColor { Palette.text }
                    setTypeface(typeface, Typeface.BOLD)
                    includeFontPadding = false
                    setPadding(0, 0, 0, activity.dp(12))
                })
            }
            addView(shareSelectionBar())
            val scroll = if (allDayDate == null) ScrollView(activity) else object : ScrollView(activity) {
                override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                    val cap = activity.dp(360)
                    val available = if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED) cap
                        else minOf(MeasureSpec.getSize(heightMeasureSpec), cap)
                    super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(available, MeasureSpec.AT_MOST))
                }
            }
            addView(scroll.apply {
                isVerticalScrollBarEnabled = allDayDate != null
                overScrollMode = View.OVER_SCROLL_NEVER
                addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    rows.forEachIndexed { index, row ->
                        if (allDayDate != null && index > 0) addView(spacer(activity, 8))
                        addView(supplementaryDetailRow(
                            label = "•",
                            allDay = allDayDate != null,
                            personal = row.personalActivity != null,
                            title = row.title,
                            subtitle = row.subtitle.orEmpty(),
                            accent = row.accent,
                            deadlineItem = row.deadlineItem,
                            selectionItem = row.selectionItem,
                            normalAction = row.personalActivity?.let { item -> { openPersonalActivity(item) } }
                                ?: row.courseDetailKey?.let { key ->
                                { if (activity.showCachedCourseDetails(key)) dialog.dismiss() }
                            },
                        ))
                    }
                })
            }, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ))
            if (allDayDate == null) addView(TextView(activity).apply {
                text = activity.uiText("完成")
                textSize = 15f
                gravity = Gravity.CENTER
                setThemeTextColor { Palette.primaryText }
                setTypeface(typeface, Typeface.BOLD)
                isClickable = true
                isFocusable = true
                background = themedRoundedBackground(
                    activity, { Palette.surfaceVariant },
                    radius = 8)
                setOnClickListener { dialog.dismiss() }
            }, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(42),
            ).apply { topMargin = activity.dp(12) })
        }
        dialog.setContentView(panel)
        dialog.setCanceledOnTouchOutside(true)
        activeSelectionDialog = dialog
        activeSelectionDialogHost = panel
        dialog.setOnDismissListener {
            if (activeSelectionDialog === dialog) {
                activeSelectionDialog = null
                activeSelectionDialogHost = null
            }
        }
        dialog.show()
        UiText.localizeDialog(dialog)
        dialog.window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            setGravity(Gravity.CENTER)
            if (allDayDate != null) setDimAmount(0.34f)
            val maximumWidth = activity.dp(if (allDayDate == null) 440 else 380)
            val availableWidth = activity.resources.displayMetrics.widthPixels - activity.dp(if (allDayDate == null) 32 else 40)
            setLayout(minOf(maximumWidth, availableWidth), WindowManager.LayoutParams.WRAP_CONTENT)
        }
    }

    private fun allDayDialogHeader(title: String, date: String, dialog: Dialog): View =
        LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
            addView(LinearLayout(activity).apply {
                orientation = LinearLayout.VERTICAL
                addView(TextView(activity).apply {
                    text = title
                    textSize = 17f
                    setTypeface(typeface, Typeface.BOLD)
                    setThemeTextColor { Palette.text }
                    includeFontPadding = false
                })
                addView(TextView(activity).apply {
                    text = date
                    textSize = 12f
                    setThemeTextColor { Palette.muted }
                    setPadding(0, activity.dp(3), 0, 0)
                    includeFontPadding = false
                })
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(TextView(activity).apply {
                text = "×"
                contentDescription = activity.uiText("关闭全天日程")
                minHeight = activity.dp(36)
                textSize = 21f
                gravity = Gravity.CENTER
                includeFontPadding = false
                setThemeTextColor { Palette.text }
                isFocusable = true
                setOnClickListener { dialog.dismiss() }
            }, LinearLayout.LayoutParams(activity.dp(40), ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                marginStart = activity.dp(8)
            })
        }

    private fun supplementaryAccent(kind: CalendarSupplementaryKind): Int = when (kind) {
        CalendarSupplementaryKind.HOLIDAY -> Palette.holiday
        CalendarSupplementaryKind.ASSIGNMENT -> Palette.assignment
        CalendarSupplementaryKind.SCHOOL_NOTICE -> Palette.schoolNotice
        CalendarSupplementaryKind.COMPETITION -> Palette.publicDeadline
        CalendarSupplementaryKind.CONFERENCE_OR_JOURNAL -> Palette.conferenceDeadline
        CalendarSupplementaryKind.SUMMER_CAMP_OR_PRE_ADMISSION -> Palette.summerCampDeadline
        CalendarSupplementaryKind.HACKATHON -> Palette.hackathonDeadline
        CalendarSupplementaryKind.CUSTOM -> Palette.customDeadline
        CalendarSupplementaryKind.PERSONAL_ACTIVITY -> Palette.accent
    }

    private fun monthEntryAccent(kind: MonthCalendarEntryKind): Int = when (kind) {
        MonthCalendarEntryKind.HOLIDAY -> Palette.holiday
        MonthCalendarEntryKind.COURSE -> Palette.primary
        MonthCalendarEntryKind.ASSIGNMENT -> Palette.assignment
        MonthCalendarEntryKind.SCHOOL_NOTICE -> Palette.schoolNotice
        MonthCalendarEntryKind.COMPETITION -> Palette.publicDeadline
        MonthCalendarEntryKind.CONFERENCE_OR_JOURNAL -> Palette.conferenceDeadline
        MonthCalendarEntryKind.SUMMER_CAMP_OR_PRE_ADMISSION -> Palette.summerCampDeadline
        MonthCalendarEntryKind.HACKATHON -> Palette.hackathonDeadline
        MonthCalendarEntryKind.CUSTOM -> Palette.customDeadline
        MonthCalendarEntryKind.PERSONAL_ACTIVITY -> Palette.conferenceDeadline
        MonthCalendarEntryKind.OVERFLOW -> Palette.primaryText
    }

    private fun showDayPopover(
        anchor: YearCalendarView,
        day: Calendar,
        tapX: Float,
        tapY: Float,
        onDateChanged: () -> Unit,
    ) {
        dismissYearPopover()
        anchor.selectDate(day)
        activePopupAnchor = anchor
        requestDailyInfoForDates(listOf(day))

        val visibleFrame = Rect().also(anchor::getWindowVisibleDisplayFrame)
        val panelWidth = minOf(activity.dp(300), visibleFrame.width() - activity.dp(32))
        val maximumHeight = (visibleFrame.height() - activity.dp(32)).coerceAtLeast(activity.dp(112))
        val panel = ScrollView(activity).apply {
            scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
            background = themedRoundedBackground(activity, { Palette.elevated }, { Palette.border }, radius = 6)
            setPadding(activity.dp(14), activity.dp(14), activity.dp(14), activity.dp(14))
            addView(LinearLayout(activity).apply {
                orientation = LinearLayout.VERTICAL
                addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(shareSelectionBar())
                    addView(selectedDayDetails(day, includeSupplementary = true))
                    activePopupDetailsHost = this
                    activePopupDateMillis = day.timeInMillis
                })
                addView(spacer(activity, 12))
                addView(TextView(activity).apply {
                    text = "跳转到"
                    textSize = 12f
                    setThemeTextColor { Palette.muted }
                    setPadding(0, 0, 0, activity.dp(6))
                })
                addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    listOf(Mode.DAY, Mode.WEEK, Mode.MONTH).forEach { mode ->
                        addView(fixedTab(activity, mode.label) {
                            performCalendarHaptic()
                            selectDate(day)
                            pendingModeSelectionFrom = selectedMode
                            pendingPageDirection = TeachingCalendarLogic.modeTransitionDirection(
                                selectedMode.ordinal,
                                mode.ordinal,
                            )
                            selectedMode = mode
                            requestCalendarDataForSelection()
                            dismissYearPopover()
                            onDateChanged()
                        }.apply {
                            setSelectedStyle(activity, false)
                        }, LinearLayout.LayoutParams(0, activity.dp(38), 1f).apply {
                            marginEnd = activity.dp(6)
                        })
                    }
                })
            })
            measure(
                View.MeasureSpec.makeMeasureSpec(panelWidth, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(maximumHeight, View.MeasureSpec.AT_MOST),
            )
        }
        val panelHeight = panel.measuredHeight.coerceIn(activity.dp(112), maximumHeight)
        val location = IntArray(2).also(anchor::getLocationOnScreen)
        val targetX = location[0] + tapX.toInt()
        val targetY = location[1] + tapY.toInt()
        val popupX = (targetX - panelWidth / 2).coerceIn(
            visibleFrame.left + activity.dp(16),
            (visibleFrame.right - panelWidth - activity.dp(16)).coerceAtLeast(visibleFrame.left),
        )
        val below = targetY + activity.dp(8)
        val popupY = if (below + panelHeight <= visibleFrame.bottom - activity.dp(16)) {
            below
        } else {
            (targetY - panelHeight - activity.dp(8)).coerceAtLeast(visibleFrame.top + activity.dp(16))
        }

        lateinit var popup: PopupWindow
        popup = PopupWindow(panel, panelWidth, panelHeight, true).apply {
            isOutsideTouchable = true
            elevation = activity.dp(10).toFloat()
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            enterTransition = Fade().apply { duration = 160L }
            exitTransition = Fade().apply { duration = 120L }
            setOnDismissListener {
                if (activePopup === popup) {
                    anchor.selectDate(selectedDate)
                    activePopup = null
                    activePopupAnchor = null
                    activePopupDetailsHost = null
                    activePopupDateMillis = null
                }
            }
        }
        activePopup = popup
        popup.showAtLocation(anchor, Gravity.TOP or Gravity.START, popupX, popupY)
    }

    private fun monthSelectedDetails(day: Calendar): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        val date = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = shanghai }
            .format(day.time)
        addView(selectedDayDetails(day, asCard = true))
        addView(spacer(activity, 10))
        addView(assignmentDeadlineCard(date))
        if (preferences.almanacEnabled) {
            addView(spacer(activity, 10))
            addView(almanacCard(date))
        }
        if (preferences.hasCalendarDeadlinesToDisplay) {
            addView(spacer(activity, 10))
            addView(publicDeadlineCard(date))
        }
        setPadding(0, 0, 0, activity.dp(4))
    }

    private fun assignmentDeadlineCard(date: String): LinearLayout =
        dailyDetailCard("课程作业 DDL").apply {
            val items = dailyInfoRepository.assignments(date).orEmpty()
            val incompleteCourses = dailyInfoRepository.partialAssignmentCourseNames()
            incompleteCourses?.let {
                addView(statusText(activity.partialAssignmentWarning(it)).apply {
                    setOnClickListener {
                        activity.performControlHaptic(this)
                        dailyInfoRepository.loadAllAssignments(force = true)
                    }
                })
            }
            when {
                items.isNotEmpty() -> items.forEach { item ->
                    addView(LinearLayout(activity).apply {
                        orientation = LinearLayout.HORIZONTAL
                        gravity = Gravity.CENTER_VERTICAL
                        setPadding(0, activity.dp(7), 0, activity.dp(7))
                        addView(LinearLayout(activity).apply {
                            orientation = LinearLayout.VERTICAL
                            addView(TextView(activity).apply {
                                text = item.title
                                UiText.preserveRawText(this)
                                textSize = 14f
                                setThemeTextColor { Palette.text }
                                setTypeface(typeface, Typeface.BOLD)
                            })
                            addView(TextView(activity).apply {
                                text = listOfNotNull(item.courseName, item.status).joinToString(" · ")
                                    .ifEmpty { "课程名称未标注" }
                                textSize = 12f
                                setThemeTextColor { Palette.muted }
                                setPadding(0, activity.dp(2), 0, 0)
                            })
                        }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                        addView(TextView(activity).apply {
                            text = item.deadline.substringAfter(' ').take(5)
                            textSize = 13f
                            setThemeTextColor { Palette.primaryText }
                            setTypeface(typeface, Typeface.BOLD)
                        })
                        bindShareSelection(this, shareSelection.assignment(item))
                    })
                }
                dailyInfoRepository.isLoadingAssignments(date) ->
                    addView(statusText("正在同步云课堂作业…"))
                dailyInfoRepository.assignmentError(date) != null -> addView(TextView(activity).apply {
                    text = "${dailyInfoRepository.assignmentError(date)}，点击重试"
                    textSize = 13f
                    setThemeTextColor { Palette.danger }
                    setPadding(0, activity.dp(6), 0, activity.dp(6))
                    setOnClickListener {
                        activity.performControlHaptic(this)
                        dailyInfoRepository.loadAssignments(date, force = true) {}
                        refreshSelectedMonthDetailsInPlace(date)
                    }
                })
                incompleteCourses == null -> addView(statusText("当天暂无课程作业 DDL"))
            }
            addView(thirdPartyFooter(
                "第三方来源：北京邮电大学云课堂",
                listOf("打开作业列表" to CalendarDailyInfoSources.assignments),
            ))
        }

    private fun almanacCard(date: String): LinearLayout = dailyDetailCard("黄历信息").apply {
        val info = dailyInfoRepository.almanac(date)
        when {
            info != null -> {
                addView(TextView(activity).apply {
                    text = "农历 ${info.lunarDate} · ${info.weekday}"
                    textSize = 16f
                    setThemeTextColor { Palette.text }
                    setTypeface(typeface, Typeface.BOLD)
                })
                addView(TextView(activity).apply {
                    text = "${info.ganzhiYear}年 · ${info.ganzhiMonth}月 · " +
                        "${info.ganzhiDay}日 · 肖${info.zodiac}"
                    textSize = 13f
                    setThemeTextColor { Palette.muted }
                    setPadding(0, activity.dp(4), 0, 0)
                })
                listOfNotNull(info.solarTerm, info.lunarFestival, info.solarFestival)
                    .takeIf(List<String>::isNotEmpty)
                    ?.let { festivals ->
                        addView(TextView(activity).apply {
                            text = festivals.joinToString(" · ")
                            textSize = 12f
                            setThemeTextColor { Palette.muted }
                            setPadding(0, activity.dp(4), 0, 0)
                        })
                    }
                info.yi?.let { addView(almanacAdviceRow("宜", it, Palette.primaryText)) }
                info.ji?.let { addView(almanacAdviceRow("忌", it, Palette.danger)) }
            }
            dailyInfoRepository.isLoadingAlmanac(date) -> addView(statusText("正在查询黄历…"))
            dailyInfoRepository.almanacError(date) != null -> addView(TextView(activity).apply {
                text = "${dailyInfoRepository.almanacError(date)}，点击重试"
                textSize = 13f
                setThemeTextColor { Palette.danger }
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    dailyInfoRepository.loadAlmanac(date, force = true) {}
                    refreshSelectedMonthDetailsInPlace(date)
                }
            })
            else -> addView(statusText("正在查询黄历…"))
        }
        addView(thirdPartyFooter(
            "民俗信息仅供参考 · 第三方来源",
            listOf(
                "农历：UAPI" to "https://uapis.cn/docs/api-reference/get-misc-lunartime",
                "宜忌：Timeless" to "https://api.timelessq.com/docs/api-15277838",
            ),
        ))
    }

    private fun publicDeadlineCard(date: String): LinearLayout = dailyDetailCard("活动 DDL").apply {
        val snapshot = dailyInfoRepository.deadlines(date)
        val items = snapshot?.items.orEmpty().filter(::deadlineIsEnabled)
        when {
            items.isNotEmpty() -> items.forEach { addView(publicDeadlineRow(it)) }
            dailyInfoRepository.isLoadingDeadlines(date) ->
                addView(statusText("正在同步竞赛、夏令营与黑客松…"))
            dailyInfoRepository.deadlineError(date) != null -> addView(TextView(activity).apply {
                text = "${dailyInfoRepository.deadlineError(date)}，点击重试"
                textSize = 13f
                setThemeTextColor { Palette.danger }
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    dailyInfoRepository.loadDeadlines(date, force = true) {}
                    refreshSelectedMonthDetailsInPlace(date)
                }
            })
            else -> addView(statusText("当天没有已收录的活动截止事项"))
        }
        val selectedSource = when (snapshot?.source) {
            CalendarDailyInfoSources.deadlineMirror -> "本次使用 Contest DDL 镜像数据"
            CalendarDailyInfoSources.deadlineBackup -> "本次使用备用 API"
            else -> null
        }
        selectedSource?.let { label ->
            addView(TextView(activity).apply {
                text = label
                textSize = 11f
                setThemeTextColor { Palette.muted }
                setPadding(0, activity.dp(6), 0, 0)
            })
        }
        addView(thirdPartyFooter(
            "第三方来源 · 校内竞赛通知由脚本从学校内部网站公开通知页提取整理，仅供参考",
            buildList {
                addAll(listOf(
                "主数据：Contest DDL" to CalendarDailyInfoSources.deadlinePrimaryPage,
                "较新镜像数据" to CalendarDailyInfoSources.deadlineMirror,
                "备用 API" to CalendarDailyInfoSources.deadlineBackup,
                "校内竞赛通知" to CalendarDailyInfoSources.schoolContestNotices,
                ))
                items.firstOrNull { it.source == PublicDeadlineSource.CUSTOM }
                    ?.sourceHomepage
                    ?.let { homepage ->
                        add(
                            "自定义来源：${items.first { it.source == PublicDeadlineSource.CUSTOM }
                                .sourceName ?: PublicDeadlineSource.CUSTOM.title}" to homepage,
                        )
                    }
            },
        ))
    }

    private fun dailyDetailCard(title: String): LinearLayout =
        surface(activity, showsBorder = false).apply {
            orientation = LinearLayout.VERTICAL
            background = themedRoundedBackground(activity, { Palette.surface }, radius = 10)
            setPadding(activity.dp(14), activity.dp(12), activity.dp(14), activity.dp(12))
            addView(TextView(activity).apply {
                text = title
                textSize = 14f
                setThemeTextColor { Palette.text }
                setTypeface(typeface, Typeface.BOLD)
                includeFontPadding = false
                setPadding(0, 0, 0, activity.dp(8))
            })
        }

    private fun statusText(value: String): TextView = TextView(activity).apply {
        text = value
        textSize = 13f
        setThemeTextColor { Palette.muted }
    }

    private fun almanacAdviceRow(label: String, value: String, color: Int): LinearLayout =
        buildAlmanacAdviceRow(activity, label, value, color).apply {
            findViewById<TextView>(R.id.calendar_almanac_advice_label).setThemeTextColor {
                if (label == "宜") Palette.primaryText else Palette.danger
            }
        }

    private fun publicDeadlineRow(item: PublicDeadlineItem): LinearLayout =
        LinearLayout(activity).apply {
            val accent = DeadlineVisualLogic.color(item)
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = themedRoundedBackground(activity, { Palette.background }, { accent }, radius = 7)
            setPadding(activity.dp(10), activity.dp(7), activity.dp(5), activity.dp(7))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = activity.dp(7) }
            addView(LinearLayout(activity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.TOP
                addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(TextView(activity).apply {
                        text = item.name
                        UiText.preserveRawText(this)
                        textSize = 13f
                        setThemeTextColor { Palette.text }
                        setTypeface(typeface, Typeface.BOLD)
                        maxLines = 2
                        ellipsize = TextUtils.TruncateAt.END
                    })
                    addView(TextView(activity).apply {
                        text = listOfNotNull(deadlineCategoryTitle(item), item.organizer)
                            .joinToString(" · ")
                        textSize = 11f
                        setThemeTextColor { accent }
                        setPadding(0, activity.dp(2), 0, 0)
                    })
                }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(TextView(activity).apply {
                    text = deadlineTime(item.deadline)
                    textSize = 11f
                    setThemeTextColor { Palette.muted }
                    setPadding(activity.dp(8), 0, 0, 0)
                })
                item.officialURL?.let {
                    isClickable = true
                    isFocusable = true
                    contentDescription = "${item.name}，${activity.uiText("打开原文")}"
                }
                bindShareSelection(this, shareSelection.custom(item), item.officialURL?.let { url -> { openExternalURL(url) } })
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(favoriteDeadlineButton(item), LinearLayout.LayoutParams(
                activity.dp(38),
                activity.dp(38),
            ).apply { marginStart = activity.dp(5) })
        }

    private fun favoriteDeadlineButton(item: PublicDeadlineItem): ImageView =
        ImageView(activity).apply {
            id = R.id.calendar_deadline_favorite
            scaleType = ImageView.ScaleType.CENTER
            isClickable = true
            isFocusable = true
            background = themedRoundedBackground(activity, { Color.TRANSPARENT }, radius = 8)
            tag = item.favoriteID
            setTag(R.id.favorite_deadline_item_key, item.favoriteID)
            fun bind() {
                val favorite = preferences.isFavorite(item)
                setImageResource(
                    if (favorite) R.drawable.ic_star_filled else R.drawable.ic_star_outline,
                )
                bindTheme("imageTintList") { imageTintList = ColorStateList.valueOf(
                    if (favorite) Palette.accent else Palette.muted,
                ) }
                contentDescription = activity.uiText(if (favorite) "取消收藏" else "收藏日程")
            }
            bind()
            setOnClickListener {
                activity.performControlHaptic(it)
                preferences.setFavorite(item, favorite = !preferences.isFavorite(item))
                bind()
            }
        }

    private fun thirdPartyFooter(
        label: String,
        links: List<Pair<String, String>>,
    ): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(0, activity.dp(9), 0, 0)
        addView(TextView(activity).apply {
            text = label
            textSize = 10.5f
            setThemeTextColor { Palette.muted }
        })
        addView(LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            links.forEachIndexed { index, (title, url) ->
                addView(TextView(activity).apply {
                    text = title
                    textSize = 10.5f
                    setThemeTextColor { Palette.primaryText }
                    isClickable = true
                    isFocusable = true
                    setPadding(0, activity.dp(3), activity.dp(if (index == links.lastIndex) 0 else 12), 0)
                    setOnClickListener { openExternalURL(url) }
                })
            }
        })
    }

    private fun deadlineIsEnabled(item: PublicDeadlineItem): Boolean {
        if (preferences.isFavorite(item)) return true
        if (item.source == PublicDeadlineSource.SCHOOL_NOTICE) {
            return preferences.schoolContestNoticesEnabled
        }
        return when (item.kind) {
            PublicDeadlineKind.COMPETITION -> preferences.competitionDeadlinesEnabled
            PublicDeadlineKind.CONFERENCE -> preferences.conferenceDeadlinesEnabled
            PublicDeadlineKind.JOURNAL_SPECIAL_ISSUE ->
                preferences.conferenceDeadlinesEnabled
            PublicDeadlineKind.SUMMER_CAMP -> preferences.summerCampDeadlinesEnabled
            PublicDeadlineKind.HACKATHON -> preferences.hackathonDeadlinesEnabled
            PublicDeadlineKind.PRE_ADMISSION -> preferences.summerCampDeadlinesEnabled
            PublicDeadlineKind.CUSTOM -> preferences.customDeadlinesEnabled
        }
    }

    private fun deadlineCategoryTitle(item: PublicDeadlineItem): String = when {
        item.source == PublicDeadlineSource.CUSTOM && item.sourceName != null ->
            "${activity.uiText(item.kind.title)} · ${item.sourceName}"
        item.source == PublicDeadlineSource.SCHOOL_NOTICE -> item.source.title
        else -> item.kind.title
    }

    private fun deadlineTime(value: String): String =
        if (value.length >= 16) value.substring(11, 16) else value

    private fun openExternalURL(url: String) {
        runCatching {
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        }.onFailure {
            Toast.makeText(
                activity,
                activity.uiText("无法打开链接"),
                Toast.LENGTH_SHORT,
            ).show()
        }
    }

    private fun selectedDayDetails(
        day: Calendar,
        asCard: Boolean = false,
        includeSupplementary: Boolean = false,
    ): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        if (asCard) {
            background = themedRoundedBackground(
                activity, { Palette.surface },
                radius = 10,
                borderWidthDp = TeachingCalendarLogic.monthDetailsBorderWidthDp())
            setPadding(activity.dp(14), activity.dp(14), activity.dp(14), activity.dp(14))
            addView(TextView(activity).apply {
                text = "当日日程"
                textSize = 11f
                setThemeTextColor { Palette.muted }
                setTypeface(typeface, Typeface.BOLD)
                includeFontPadding = false
                setPadding(0, 0, 0, activity.dp(4))
            })
        }
        val formatter = SimpleDateFormat("yyyy年M月d日 EEEE", displayLocale()).apply { timeZone = shanghai }
        addView(TextView(activity).apply {
            text = formatter.format(day.time)
            textSize = 16f
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
            setPadding(0, 0, 0, activity.dp(8))
        })
        holidaysOn(day).forEach { item ->
            addView(TextView(activity).apply {
                text = activity.getString(
                    R.string.holiday_item_format,
                    activity.getString(
                        if (item.type == "holiday") R.string.holiday_marker else R.string.workday_marker,
                    ),
                    item.name,
                )
                textSize = 13f
                setThemeTextColor { if (item.type == "holiday") Palette.holiday else Palette.primaryText }
                setPadding(0, 0, 0, activity.dp(5))
                isClickable = true
                isFocusable = true
                setOnClickListener { showHolidayDetails(item) }
            })
        }
        personalActivitiesOn(day).forEach { item ->
            addView(supplementaryDetailRow(
                label = "◆",
                title = item.title,
                subtitle = personalActivityUi.timingLabel(item),
                accent = Palette.conferenceDeadline,
                selectionItem = shareSelection.personalActivity(item),
                normalAction = { openPersonalActivity(item) },
            ))
        }
        if (includeSupplementary) {
            assignmentsOn(day).forEach { assignment ->
                addView(supplementaryDetailRow(
                    label = "作",
                    title = assignment.title,
                    subtitle = listOfNotNull(
                        assignment.courseName,
                        assignment.deadline,
                        assignment.status,
                    ).joinToString(" · "),
                    accent = Palette.assignment,
                    selectionItem = shareSelection.assignment(assignment),
                ))
            }
            schoolNoticesOn(day).forEach { notice ->
                addView(supplementaryDetailRow(
                    label = "校",
                    title = notice.name,
                    subtitle = listOfNotNull(notice.deadline, notice.organizer)
                        .joinToString(" · "),
                    accent = Palette.schoolNotice,
                    deadlineItem = notice,
                ))
            }
            publicDeadlinesOn(day).forEach { deadline ->
                addView(supplementaryDetailRow(
                    label = publicDeadlineLabel(deadline.kind),
                    title = deadline.name,
                    subtitle = listOfNotNull(deadline.deadline, deadline.organizer)
                        .joinToString(" · "),
                    accent = DeadlineVisualLogic.color(deadline),
                    deadlineItem = deadline,
                    selectionItem = shareSelection.custom(deadline),
                ))
            }
            val dateKey = contractDate().format(day.time)
            if (dailyInfoRepository.isLoadingAssignments(dateKey) ||
                dailyInfoRepository.isLoadingDeadlines(dateKey)
            ) {
                addView(TextView(activity).apply {
                    text = "正在同步作业与活动 DDL…"
                    textSize = 12f
                    setThemeTextColor { Palette.muted }
                    setPadding(0, activity.dp(3), 0, activity.dp(3))
                })
            }
        }
        val courses = coursesOn(day)
        if (courses.isEmpty()) {
            addView(TextView(activity).apply {
                text = "暂无课程"
                textSize = 13f
                setThemeTextColor { Palette.muted }
            })
        } else {
            courses.forEach { course ->
                addView(selectedDayCourseRow(day, course))
            }
        }
    }

    private fun supplementaryDetailRow(
        label: String,
        title: String,
        subtitle: String,
        accent: Int,
        deadlineItem: PublicDeadlineItem? = null,
        selectionItem: CalendarShareItem? = null,
        normalAction: (() -> Unit)? = null,
        allDay: Boolean = false,
        personal: Boolean = false,
    ): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.TOP
        if (allDay) {
            val inset = activity.dp(if (personal) 8 else 10)
            setPadding(inset, inset, inset, inset)
            background = themedRoundedBackground(activity, { blend(accent, Palette.elevated, 0.08f) }, radius = 8)
            if (personal) {
                addView(ImageView(activity).apply {
                    setImageResource(R.drawable.ic_nav_calendar)
                    bindTheme("imageTintList") { imageTintList = ColorStateList.valueOf(ColorThemeLogic.readableText(accent, Palette.elevated)) }
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                }, LinearLayout.LayoutParams(activity.dp(18), activity.dp(18)).apply { marginEnd = activity.dp(9) })
            } else {
                addView(View(activity).apply {
                    background = themedRoundedBackground(activity, { accent }, radius = 4)
                }, LinearLayout.LayoutParams(activity.dp(8), activity.dp(8)).apply {
                    topMargin = activity.dp(5)
                    marginEnd = activity.dp(9)
                })
            }
        } else {
            setPadding(0, activity.dp(4), 0, activity.dp(4))
            addView(TextView(activity).apply {
                text = label
                textSize = 11f
                gravity = Gravity.CENTER
                setThemeTextColor { accent }
                setTypeface(typeface, Typeface.BOLD)
                background = themedRoundedBackground(activity, { blend(accent, Palette.surface, 0.14f) }, radius = 5)
            }, LinearLayout.LayoutParams(activity.dp(30), activity.dp(30)).apply { marginEnd = activity.dp(9) })
        }
        addView(LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            addView(TextView(activity).apply {
                text = title
                UiText.preserveRawText(this)
                textSize = if (allDay) 15f else 13f
                setThemeTextColor { Palette.text }
                setTypeface(typeface, Typeface.BOLD)
                includeFontPadding = !allDay
            })
            if (subtitle.isNotBlank()) addView(TextView(activity).apply {
                text = subtitle
                UiText.preserveRawText(this)
                textSize = if (allDay) 12f else 11f
                setThemeTextColor { Palette.muted }
                setPadding(0, activity.dp(2), 0, 0)
                includeFontPadding = !allDay
            })
            deadlineItem?.officialURL?.let {
                isClickable = true
                isFocusable = true
                contentDescription = "$title，${activity.uiText("打开原文")}"
            }
            bindShareSelection(this, selectionItem, normalAction ?: deadlineItem?.officialURL?.let { url -> { openExternalURL(url) } })
        }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        deadlineItem?.let { item ->
            addView(favoriteDeadlineButton(item), LinearLayout.LayoutParams(
                activity.dp(38),
                activity.dp(38),
            ).apply { marginStart = activity.dp(5) })
        }
    }

    private fun selectedDayCourseRow(day: Calendar, course: Course): LinearLayout =
        LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
            isClickable = true
            isFocusable = true
            background = themedRoundedBackground(activity, { Color.TRANSPARENT }, radius = 6)
            contentDescription = listOf(
                course.name,
                activity.uiText(course.timeRange),
                course.room,
                course.teacher,
            ).filter(String::isNotEmpty).joinToString("，")
            setPadding(0, activity.dp(4), 0, activity.dp(4))
            addView(View(activity).apply {
                background = themedRoundedBackground(activity, { Palette.primary }, radius = 2)
            }, LinearLayout.LayoutParams(activity.dp(4), activity.dp(38)).apply {
                marginEnd = activity.dp(10)
            })
            addView(LinearLayout(activity).apply {
                orientation = LinearLayout.VERTICAL
                addView(TextView(activity).apply {
                    text = course.name
                    UiText.preserveRawText(this)
                    textSize = 13f
                    setThemeTextColor { Palette.text }
                    setTypeface(typeface, Typeface.BOLD)
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                    includeFontPadding = false
                })
                addView(TextView(activity).apply {
                    text = listOf(
                        if (course.eventKind == "exam") activity.uiText("考试") else "",
                        activity.uiText(course.timeRange),
                        course.room,
                        course.teacher.takeIf(String::isNotEmpty)?.let { activity.uiText("教师：") + it }.orEmpty(),
                    ).filter(String::isNotEmpty).joinToString(" · ")
                    textSize = 11f
                    setThemeTextColor { Palette.muted }
                    maxLines = 2
                    ellipsize = TextUtils.TruncateAt.END
                    includeFontPadding = false
                    setPadding(0, activity.dp(2), 0, 0)
                })
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            bindShareSelection(this, shareSelection.course(day, course)) { showCourseDetails(day, course) }
        }

    private fun showCourseDetails(day: Calendar, course: Course) {
        performCalendarHaptic()
        val displayedTermID = scheduleRepository.schedule?.termID.orEmpty()
        val dialog = Dialog(activity).apply {
            requestWindowFeature(Window.FEATURE_NO_TITLE)
            setCanceledOnTouchOutside(true)
        }
        val card = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            background = themedRoundedBackground(activity, { Palette.elevated }, { Palette.border }, radius = 10)
            setPadding(activity.dp(18), activity.dp(18), activity.dp(18), activity.dp(14))
        }
        card.addView(LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
            addView(View(activity).apply {
                background = themedRoundedBackground(activity, { Palette.accent }, radius = 2)
            }, LinearLayout.LayoutParams(activity.dp(4), activity.dp(44)).apply {
                marginEnd = activity.dp(12)
            })
            addView(LinearLayout(activity).apply {
                orientation = LinearLayout.VERTICAL
                addView(TextView(activity).apply {
                    text = course.name
                    UiText.preserveRawText(this)
                    textSize = 18f
                    setThemeTextColor { Palette.text }
                    setTypeface(typeface, Typeface.BOLD)
                    maxLines = 2
                    ellipsize = TextUtils.TruncateAt.END
                    includeFontPadding = false
                })
                addView(TextView(activity).apply {
                    text = when (course.eventKind) {
                        "exam" -> "考试安排"
                        sharedTimetableCourseKind -> activity.timetableShareText("他人课表", "Shared timetable")
                        else -> "课程详情"
                    }
                    textSize = 11f
                    setThemeTextColor { Palette.muted }
                    includeFontPadding = false
                    setPadding(0, activity.dp(3), 0, 0)
                })
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(TextView(activity).apply {
                text = "×"
                textSize = 24f
                gravity = Gravity.CENTER
                setThemeTextColor { Palette.muted }
                includeFontPadding = false
                isClickable = true
                isFocusable = true
                contentDescription = "关闭"
                background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = 8)
                setOnClickListener { dialog.dismiss() }
            }, LinearLayout.LayoutParams(activity.dp(36), activity.dp(36)).apply {
                marginStart = activity.dp(8)
            })
        })
        card.addView(spacer(activity, 16))
        val date = SimpleDateFormat("yyyy年M月d日 EEEE", displayLocale()).apply {
            timeZone = shanghai
        }.format(day.time)
        val fields = buildList {
            add("日期" to date)
            add("时间" to activity.uiText(course.timeRange.ifEmpty { "未标注" }))
            if (course.eventKind != "exam") add("节次" to course.sectionText.ifEmpty { "未标注" })
            add("地点" to course.room.ifEmpty { "未标注" })
            if (course.eventKind != "exam") {
                add("教师" to course.teacher.ifEmpty { "未标注" })
                add("教学周" to course.weekText.ifEmpty { course.weekNumbers.joinToString("、") })
            }
        }
        card.addView(courseDetailFields(fields))
        val periodEndRows = TeachingCalendarLogic.coursePeriodEndRows(course)
        if (periodEndRows.isNotEmpty()) {
            card.addView(TextView(activity).apply {
                text = activity.uiText("每节下课时间")
                textSize = 12f
                setTypeface(typeface, Typeface.BOLD)
                setThemeTextColor { Palette.muted }
                includeFontPadding = false
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                topMargin = activity.dp(12)
            })
            val durationFormat = MeasureFormat.getInstance(displayLocale(), MeasureFormat.FormatWidth.SHORT)
            periodEndRows.forEach { (period, time, minutes) ->
                val rest = minutes?.let {
                    val duration = if (AppLocale.isChinese(activity)) "$it ${activity.getString(R.string.course_reminder_minutes)}"
                        else durationFormat.formatMeasures(Measure(it, MeasureUnit.MINUTE))
                    "${activity.getString(R.string.widget_break)} $duration"
                }
                card.addView(coursePeriodRow(activity.getString(R.string.ui_format_period, period), time, rest),
                    LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                        .apply { topMargin = activity.dp(6) })
            }
        }
        shareSelection.course(day, course)?.let { item ->
            card.addView(fixedTab(activity, activity.uiText("多选日程")) {
                if (toggleShareItem(item)) dialog.dismiss()
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, activity.dp(44)).apply {
                topMargin = activity.dp(12)
            })
        }
        (if (course.eventKind == "exam" || course.eventKind == sharedTimetableCourseKind) emptyList() else listOf(
            "仅删除这一次" to CourseDeletionScope.SINGLE_OCCURRENCE,
            "删除本学期整门课程" to CourseDeletionScope.WHOLE_COURSE,
        )).forEach { (label, scope) ->
            card.addView(TextView(activity).apply {
                text = label
                textSize = 13f
                gravity = Gravity.CENTER
                setThemeTextColor { Palette.danger }
                isClickable = true
                isFocusable = true
                minimumHeight = activity.dp(44)
                setPadding(activity.dp(10), activity.dp(10), activity.dp(10), activity.dp(10))
                background = themedRoundedBackground(activity, { Palette.dangerSurface }, radius = 8)
                setOnClickListener courseDeleteClick@ {
                    if (!it.isAttachedToWindow || !dialog.isShowing || activity.isFinishing || activity.isDestroyed) return@courseDeleteClick
                    activity.performControlHaptic(it)
                    val source = it
                    val detail = if (scope == CourseDeletionScope.SINGLE_OCCURRENCE) {
                        "${contractDate().format(day.time)} · ${course.timeRange}"
                    } else activity.uiText("本学期所有教学周和上课时段")
                    val active = AtomicBoolean(source.isAttachedToWindow && !activity.isFinishing && !activity.isDestroyed)
                    val confirmation = AlertDialog.Builder(activity)
                        .setTitle(activity.uiText(label))
                        .setMessage(course.name + "\n" + detail + "\n\n" + activity.uiText(
                            "仅从本机个人课表中删除，可在设置的已删除课程中恢复。不会修改学校课表或已导出的系统日历。",
                        ))
                        .setNegativeButton(activity.uiText("取消"), null)
                        .setPositiveButton(activity.uiText("删除"), null)
                        .create()
                    val owner = object : View.OnAttachStateChangeListener {
                        override fun onViewAttachedToWindow(view: View) = Unit
                        override fun onViewDetachedFromWindow(view: View) { active.set(false); confirmation.dismiss() }
                    }
                    source.addOnAttachStateChangeListener(owner)
                    confirmation.setOnDismissListener { active.set(false); source.removeOnAttachStateChangeListener(owner) }
                    val weakActivity = WeakReference(activity)
                    val weakConfirmation = WeakReference(confirmation)
                    val weakDetail = WeakReference(dialog)
                    confirmation.setOnShowListener {
                        val delete = confirmation.getButton(AlertDialog.BUTTON_POSITIVE)
                        delete.setOnClickListener confirmDeleteClick@ {
                            if (!active.get() || !source.isAttachedToWindow || !dialog.isShowing || activity.isFinishing || activity.isDestroyed) {
                                confirmation.dismiss()
                                return@confirmDeleteClick
                            }
                            delete.isEnabled = false
                            delete.text = activity.uiText("正在删除…")
                            confirmation.getButton(AlertDialog.BUTTON_NEGATIVE).isEnabled = false
                            confirmation.setCancelable(false)
                            scheduleRepository.deleteCourseAsync(course, day, scope, displayedTermID, active::get) { result ->
                                val current = weakActivity.get() ?: return@deleteCourseAsync
                                val confirm = weakConfirmation.get() ?: return@deleteCourseAsync
                                val detail = weakDetail.get() ?: return@deleteCourseAsync
                                if (!confirm.isShowing || !detail.isShowing || current.isFinishing || current.isDestroyed) return@deleteCourseAsync
                                result.onSuccess {
                                    confirm.dismiss()
                                    detail.dismiss()
                                    current.personalScheduleWasEdited()
                                    Toast.makeText(current, current.uiText("课程已删除，可在设置中恢复"), Toast.LENGTH_SHORT).show()
                                }.onFailure { error ->
                                    confirm.getButton(AlertDialog.BUTTON_POSITIVE).apply { isEnabled = true; text = current.uiText("删除") }
                                    confirm.getButton(AlertDialog.BUTTON_NEGATIVE).isEnabled = true
                                    confirm.setCancelable(true)
                                    Toast.makeText(current, current.uiText(error.message ?: "无法保存课程删除记录"), Toast.LENGTH_LONG).show()
                                }
                            }
                        }
                    }
                    confirmation.show()
                    UiText.localizeDialog(confirmation)
                }
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                topMargin = activity.dp(10)
            })
        }
        card.addView(TextView(activity).apply {
            text = "完成"
            textSize = 14f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.onPrimary }
            setTypeface(typeface, Typeface.BOLD)
            includeFontPadding = false
            isClickable = true
            isFocusable = true
            background = themedRoundedBackground(activity, { Palette.primaryFill }, radius = 8)
            setOnClickListener { dialog.dismiss() }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, activity.dp(42)).apply {
            topMargin = activity.dp(18)
        })
        dialog.setContentView(ScrollView(activity).apply {
            clipToPadding = false
            setPadding(activity.dp(1), activity.dp(1), activity.dp(1), activity.dp(1))
            addView(card, ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ))
        })
        dialog.show()
        UiText.localizeDialog(dialog)
        dialog.window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            attributes = attributes.apply { dimAmount = 0.34f }
            val availableWidth = (
                activity.resources.displayMetrics.widthPixels - activity.dp(32)
            ).coerceAtLeast(activity.dp(240))
            setLayout(minOf(activity.dp(420), availableWidth), ViewGroup.LayoutParams.WRAP_CONTENT)
            setGravity(Gravity.CENTER)
        }
    }

    private fun coursePeriodRow(period: String, time: String, rest: String?): View =
        ChipFlowLayout(activity, gapDp = 6).apply {
            fun cell(value: String, size: Float, widthDp: Int, color: () -> Int) = TextView(activity).apply {
                text = value
                UiText.preserveRawText(this)
                textSize = size
                minWidth = activity.dp(widthDp)
                minHeight = activity.dp(20)
                gravity = Gravity.CENTER_VERTICAL
                includeFontPadding = false
                setThemeTextColor(color)
            }
            addView(cell(period, 12f, 48) { Palette.muted })
            addView(cell(time, 14f, 54) { Palette.text }.apply { fontFeatureSettings = "tnum" })
            if (rest != null) addView(cell(rest, 12f, 0) { Palette.primaryText })
        }

    private fun courseDetailFields(fields: List<Pair<String, String>>): View {
        val rows = fields.map { (label, value) ->
            val name = TextView(activity).apply {
                text = activity.uiText(label)
                textSize = 11f
                setThemeTextColor { Palette.muted }
                includeFontPadding = false
            }
            val detail = TextView(activity).apply {
                text = value
                textSize = 14f
                setThemeTextColor { Palette.text }
                includeFontPadding = false
            }
            LinearLayout(activity).apply {
                addView(name, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
                addView(detail, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            }
        }
        return object : LinearLayout(activity) {
            init {
                orientation = VERTICAL
                rows.forEachIndexed { index, row ->
                    addView(row, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                        if (index > 0) topMargin = activity.dp(10)
                    })
                }
            }

            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val width = MeasureSpec.getSize(widthMeasureSpec)
                val column = rows.maxOf { row ->
                    val label = row.getChildAt(0) as TextView
                    ceil(android.text.Layout.getDesiredWidth(label.text, label.paint)).toInt() + activity.dp(10)
                }.coerceAtLeast(activity.dp(54))
                // Keep one shared column unless it would leave less than half the row for the value.
                val stacked = MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED && column * 2 > width
                for (row in rows) {
                    row.orientation = if (stacked) VERTICAL else HORIZONTAL
                    row.getChildAt(0).layoutParams.width = if (stacked) LayoutParams.MATCH_PARENT else column
                    (row.getChildAt(1).layoutParams as LayoutParams).apply {
                        this.width = if (stacked) LayoutParams.MATCH_PARENT else 0
                        weight = if (stacked) 0f else 1f
                        topMargin = if (stacked) activity.dp(2) else 0
                    }
                }
                super.onMeasure(widthMeasureSpec, heightMeasureSpec)
            }
        }
    }

    private fun showHolidayDetails(item: HolidayItem) {
        performCalendarHaptic()
        AlertDialog.Builder(activity)
            .setTitle(item.name)
            .setMessage(
                "${activity.uiText("日期")}: ${item.date}\n" +
                    "${activity.uiText("类型")}: ${activity.uiText(
                        if (item.type == "holiday") "法定节假日" else "调休工作日",
                    )}",
            )
            .setPositiveButton(activity.uiText("完成"), null)
            .show()
    }

    private fun yearCalendarDays(year: Int): List<YearCalendarDay> {
        return buildList {
            for (month in 1..12) {
                val date = Calendar.getInstance(shanghai).apply {
                    set(year, month - 1, 1, 12, 0, 0)
                    set(Calendar.MILLISECOND, 0)
                }
                repeat(date.getActualMaximum(Calendar.DAY_OF_MONTH)) { dayOffset ->
                    date.set(Calendar.DAY_OF_MONTH, dayOffset + 1)
                    val snapshot = date.clone() as Calendar
                    add(yearCalendarDay(snapshot))
                }
            }
        }
    }

    private fun yearCalendarDay(day: Calendar): YearCalendarDay = YearCalendarDay(
        date = day.clone() as Calendar,
        courseCount = ScheduleLogic.courses(scheduleRepository.schedule, day).size + sharedCourses.courseCountOn(day),
        holidays = holidaysOn(day),
        supplementaryKinds = YearCalendarLogic.supplementaryKinds(
            assignmentCount = assignmentsOn(day).size,
            deadlineItems = schoolNoticesOn(day) + publicDeadlinesOn(day),
        ),
    )

    private fun dismissYearPopover() {
        val popup = activePopup
        activePopup = null
        activePopupDetailsHost = null
        activePopupDateMillis = null
        if (popup?.isShowing == true) popup.dismiss()
        activePopupAnchor?.selectDate(selectedDate)
        activePopupAnchor = null
    }

    private fun calendarCellBackground(
        selected: Boolean,
        today: Boolean,
        courseCount: Int,
        muted: Boolean,
        supplementaryKinds: List<DeadlineVisualKind> = emptyList(),
    ): Drawable {
        fun fill() = when {
            selected -> Palette.selectedDate
            muted -> Color.TRANSPARENT
            courseCount <= 0 -> Color.TRANSPARENT
            else -> blend(
                Palette.primary,
                Palette.background,
                TeachingCalendarLogic.yearCourseOpacity(courseCount),
            )
        }
        val borderKinds = YearCalendarLogic.borderKinds(supplementaryKinds)
        val outerKind = borderKinds.firstOrNull()
        val borderColor = TeachingCalendarLogic.monthCellBorderColor(
            supplementaryKind = outerKind,
            today = today,
            assignmentColor = Palette.assignment,
            schoolNoticeColor = Palette.schoolNotice,
            publicDeadlineColor = Palette.publicDeadline,
            todayColor = Palette.nowIndicator,
            conferenceDeadlineColor = Palette.conferenceDeadline,
            summerCampDeadlineColor = Palette.summerCampDeadline,
            hackathonDeadlineColor = Palette.hackathonDeadline,
            customDeadlineColor = Palette.customDeadline,
        )
        val borderWidthDp = TeachingCalendarLogic.monthCellBorderWidthDp(
            outerKind,
            today,
        )
        val outer = themedRoundedBackground(
            activity, { fill() }, {
                if (selected && !today && outerKind == null && Palette.selection.preset != "default")
                    Palette.selectedDateOutline else borderColor
            },
            radius = 9,
            borderWidthDp = borderWidthDp)
        val innerKind = borderKinds.getOrNull(1) ?: return outer
        val inner = themedRoundedBackground(
            activity, { Color.TRANSPARENT }, { TeachingCalendarLogic.monthCellBorderColor(
                supplementaryKind = innerKind,
                today = false,
                assignmentColor = Palette.assignment,
                schoolNoticeColor = Palette.schoolNotice,
                publicDeadlineColor = Palette.publicDeadline,
                todayColor = Palette.nowIndicator,
                conferenceDeadlineColor = Palette.conferenceDeadline,
                summerCampDeadlineColor = Palette.summerCampDeadline,
                hackathonDeadlineColor = Palette.hackathonDeadline,
                customDeadlineColor = Palette.customDeadline,
            ) },
            radius = 7,
            borderWidthDp = TeachingCalendarLogic.monthCellInnerBorderWidthDp())
        val inset = (
            TeachingCalendarLogic.monthCellInnerBorderInsetDp() *
                activity.resources.displayMetrics.density
            ).roundToInt()
        return LayerDrawable(arrayOf(outer, inner)).apply {
            setLayerInset(1, inset, inset, inset, inset)
        }
    }

    private fun timelineDay(date: Calendar): TimelineDay = TimelineDay(
        date = date.clone() as Calendar,
        courses = coursesOn(date),
        holidays = holidaysOn(date),
        deadlines = CalendarCourseworkProjection.onDate(timelineDeadlines(), contractDate().format(date.time)),
        personalActivities = personalActivitiesOn(date).filter { it.startMinute != null },
    )

    private fun timelineDeadlines(): List<TimelineDeadline> =
        CalendarCourseworkProjection.cloud(dailyInfoRepository.allAssignments().orEmpty(),
            dailyInfoRepository.currentTeachingCloudCourses().orEmpty()) +
            activity.qmplusState().takeIf { it.isFeatureEnabled }?.snapshot?.let {
                CalendarCourseworkProjection.qmplus(it, activity.calendarShowsOtherQMplusCourses())
            }.orEmpty()

    private fun showTimelineDeadlineDetails(day: Calendar, items: List<TimelineDeadline>) {
        val single = items.singleOrNull()
        if (single?.courseDetailKey?.let(activity::showCachedCourseDetails) == true) return
        showCenteredAgendaDialog(activity.uiText("作业 DDL") + activity.uiText("（北京时间）") + " · " + displayMonthDayWithWeekday(day),
            items.map { item -> CenteredAgendaRow(item.title,
                listOfNotNull(item.courseName, "%02d:%02d".format(Locale.ROOT, item.minute / 60, item.minute % 60),
                    activity.uiText("未提交").takeIf { item.clearlyPending }).joinToString(" · "),
                Palette.primaryText, courseDetailKey = item.courseDetailKey,
                selectionItem = shareSelection.assignment(item)) }, activity.uiText("作业 DDL"))
    }

    private fun visibleYears(): Set<Int> = when (selectedMode) {
        Mode.DAY -> setOf(selectedDate.get(Calendar.YEAR))
        Mode.WEEK -> weekDates().mapTo(mutableSetOf()) { it.get(Calendar.YEAR) }
        Mode.MONTH -> monthGridDates().mapTo(mutableSetOf()) { it.get(Calendar.YEAR) }
        Mode.YEAR -> setOf(selectedDate.get(Calendar.YEAR))
    }

    private fun holidayStatus(): String? = visibleYears()
        .map(holidayRepository::status)
        .firstOrNull(String::isNotEmpty)

    private fun holidaysOn(date: Calendar): List<HolidayItem> {
        val target = contractDate().format(date.time)
        return holidayRepository.items(date.get(Calendar.YEAR)).filter { it.date == target }
    }

    private fun assignmentsOn(date: Calendar): List<AssignmentDeadlineItem> =
        dailyInfoRepository.assignments(contractDate().format(date.time)).orEmpty()

    private fun schoolNoticesOn(date: Calendar): List<PublicDeadlineItem> {
        return dailyInfoRepository.deadlines(contractDate().format(date.time))
            ?.items
            .orEmpty()
            .filter { it.source == PublicDeadlineSource.SCHOOL_NOTICE && deadlineIsEnabled(it) }
    }

    private fun publicDeadlinesOn(date: Calendar): List<PublicDeadlineItem> =
        dailyInfoRepository.deadlines(contractDate().format(date.time))
            ?.items
            .orEmpty()
            .filter { it.source != PublicDeadlineSource.SCHOOL_NOTICE && deadlineIsEnabled(it) }

    private fun supplementaryItemsOn(date: Calendar): List<CalendarSupplementaryItem> = buildList {
        personalActivitiesOn(date).filter { it.startMinute == null }.forEach { item ->
            add(CalendarSupplementaryItem(
                kind = CalendarSupplementaryKind.PERSONAL_ACTIVITY,
                title = item.title,
                subtitle = null,
                selectionItem = shareSelection.personalActivity(item),
                personalActivity = item,
            ))
        }
        holidaysOn(date).forEach { holiday ->
            add(CalendarSupplementaryItem(
                kind = CalendarSupplementaryKind.HOLIDAY,
                title = activity.uiText(if (holiday.type == "holiday") "休" else "班") +
                    " ${holiday.name}",
                subtitle = null,
            ))
        }
        assignmentsOn(date).forEach { assignment ->
            val courses = dailyInfoRepository.currentTeachingCloudCourses().orEmpty()
            val matches = courses.filter { course -> assignment.courseID?.let { it == course.id } ?:
                (assignment.courseName?.takeIf { it.isNotBlank() }?.trim()?.let { it == course.name?.trim() } == true) }
            add(CalendarSupplementaryItem(
                kind = CalendarSupplementaryKind.ASSIGNMENT,
                title = assignment.title,
                category = activity.uiText("作业 DDL"),
                subtitle = listOfNotNull(
                    assignment.courseName,
                    assignment.deadline.substringAfter(' ').take(5),
                ).joinToString(" · ").takeIf(String::isNotEmpty),
                courseDetailKey = matches.singleOrNull()?.let { "teaching-cloud.course.${it.id}" },
                selectionItem = shareSelection.assignment(assignment),
            ))
        }
        activity.qmplusState().takeIf { it.isFeatureEnabled }?.snapshot?.let(QmplusSnapshotCodec::assessmentCourses)?.let { snapshot ->
            val courseIDs = snapshot.courses.filter { it.currentTermStatus == "current" || activity.calendarShowsOtherQMplusCourses() }
                .map { it.id }.toSet()
            snapshot.activities.filter { it.courseID in courseIDs }.forEach { item ->
                val deadline = if (item.kind == "quiz") item.closesAt else item.dueAt
                val dueDate = deadline?.let(QmplusSnapshotCodec::parseUTCDate)
                if (dueDate != null && contractDate().format(dueDate) == contractDate().format(date.time)) {
                    val selected = deadline?.let(CalendarCourseworkProjection::timestamp)?.let { stamp ->
                        shareSelection.assignment(TimelineDeadline("qmplus:${item.courseID}:${item.kind}:${item.id}", item.title,
                            snapshot.courses.firstOrNull { it.id == item.courseID }?.name, stamp.first, stamp.second,
                            "qmplus.course.${item.courseID}"))
                    }
                    add(CalendarSupplementaryItem(CalendarSupplementaryKind.ASSIGNMENT,
                        item.title,
                        java.text.SimpleDateFormat("HH:mm", java.util.Locale.ROOT).apply { timeZone = TimeZone.getTimeZone("Asia/Shanghai") }
                            .format(dueDate), courseDetailKey = "qmplus.course.${item.courseID}", selectionItem = selected,
                        category = activity.uiText(if (item.kind == "quiz") "测验" else "作业 DDL")))
                }
            }
        }
        schoolNoticesOn(date).forEach { notice ->
            add(CalendarSupplementaryItem(
                kind = CalendarSupplementaryKind.SCHOOL_NOTICE,
                title = notice.name,
                category = activity.uiText("校内竞赛通知"),
                subtitle = listOfNotNull(
                    deadlineTime(notice.deadline),
                    notice.organizer,
                ).joinToString(" · ").takeIf(String::isNotEmpty),
                deadlineItem = notice,
            ))
        }
        publicDeadlinesOn(date).forEach { deadline ->
            add(CalendarSupplementaryItem(
                kind = calendarSupplementaryKind(deadline),
                title = deadline.name,
                category = activity.uiText(deadlineKindTitle(deadline.kind)),
                subtitle = listOfNotNull(
                    deadlineTime(deadline.deadline),
                    deadline.organizer,
                ).joinToString(" · ").takeIf(String::isNotEmpty),
                deadlineItem = deadline,
                selectionItem = shareSelection.custom(deadline),
            ))
        }
    }

    private fun deadlineKindTitle(kind: PublicDeadlineKind): String = when (kind) {
        PublicDeadlineKind.COMPETITION -> "学科竞赛 DDL"
        PublicDeadlineKind.CONFERENCE -> "学术会议 DDL"
        PublicDeadlineKind.JOURNAL_SPECIAL_ISSUE -> "期刊专题 DDL"
        PublicDeadlineKind.SUMMER_CAMP -> "夏令营 DDL"
        PublicDeadlineKind.HACKATHON -> "黑客松 DDL"
        PublicDeadlineKind.PRE_ADMISSION -> "预推免 DDL"
        PublicDeadlineKind.CUSTOM -> "自定义日程"
    }

    private fun publicDeadlineLabel(kind: PublicDeadlineKind): String = activity.uiText(when (kind) {
        PublicDeadlineKind.COMPETITION -> "赛"
        PublicDeadlineKind.CONFERENCE -> "会"
        PublicDeadlineKind.JOURNAL_SPECIAL_ISSUE -> "刊"
        PublicDeadlineKind.SUMMER_CAMP -> "营"
        PublicDeadlineKind.HACKATHON -> "黑"
        PublicDeadlineKind.PRE_ADMISSION -> "推"
        PublicDeadlineKind.CUSTOM -> "自"
    })

    private fun calendarSupplementaryKind(item: PublicDeadlineItem): CalendarSupplementaryKind =
        when (DeadlineVisualLogic.kind(item)) {
            DeadlineVisualKind.ASSIGNMENT -> CalendarSupplementaryKind.ASSIGNMENT
            DeadlineVisualKind.SCHOOL_NOTICE -> CalendarSupplementaryKind.SCHOOL_NOTICE
            DeadlineVisualKind.COMPETITION -> CalendarSupplementaryKind.COMPETITION
            DeadlineVisualKind.CONFERENCE_OR_JOURNAL ->
                CalendarSupplementaryKind.CONFERENCE_OR_JOURNAL
            DeadlineVisualKind.SUMMER_CAMP_OR_PRE_ADMISSION ->
                CalendarSupplementaryKind.SUMMER_CAMP_OR_PRE_ADMISSION
            DeadlineVisualKind.HACKATHON -> CalendarSupplementaryKind.HACKATHON
            DeadlineVisualKind.CUSTOM -> CalendarSupplementaryKind.CUSTOM
        }

    private fun monthEntryKind(item: PublicDeadlineItem): MonthCalendarEntryKind =
        when (DeadlineVisualLogic.kind(item)) {
            DeadlineVisualKind.ASSIGNMENT -> MonthCalendarEntryKind.ASSIGNMENT
            DeadlineVisualKind.SCHOOL_NOTICE -> MonthCalendarEntryKind.SCHOOL_NOTICE
            DeadlineVisualKind.COMPETITION -> MonthCalendarEntryKind.COMPETITION
            DeadlineVisualKind.CONFERENCE_OR_JOURNAL ->
                MonthCalendarEntryKind.CONFERENCE_OR_JOURNAL
            DeadlineVisualKind.SUMMER_CAMP_OR_PRE_ADMISSION ->
                MonthCalendarEntryKind.SUMMER_CAMP_OR_PRE_ADMISSION
            DeadlineVisualKind.HACKATHON -> MonthCalendarEntryKind.HACKATHON
            DeadlineVisualKind.CUSTOM -> MonthCalendarEntryKind.CUSTOM
        }

    private fun coursesOn(date: Calendar): List<Course> {
        val personal = ScheduleLogic.courses(scheduleRepository.schedule, date)
        val shared = sharedCourses.coursesOn(date)
        return if (shared.isEmpty()) personal
        else (personal + shared).sortedBy { AcademicScheduleLogic.interval(it)?.first ?: Int.MAX_VALUE }
    }

    private fun weekDates(): List<Calendar> {
        val first = selectedDate.clone() as Calendar
        first.add(Calendar.DAY_OF_MONTH, -((first.get(Calendar.DAY_OF_WEEK) + 5) % 7))
        return (0 until 7).map { offset ->
            (first.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, offset) }
        }
    }

    private fun monthGridDates(): List<Calendar> = monthGridDates(
        selectedDate.get(Calendar.YEAR),
        selectedDate.get(Calendar.MONTH) + 1,
    )

    private fun monthGridDates(year: Int, month: Int): List<Calendar> {
        val first = Calendar.getInstance(shanghai).apply {
            set(year, month - 1, 1, 12, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        first.add(Calendar.DAY_OF_MONTH, -((first.get(Calendar.DAY_OF_WEEK) + 5) % 7))
        return (0 until 42).map { offset ->
            (first.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, offset) }
        }
    }

    private fun yearDates(year: Int): List<Calendar> = buildList {
        val date = Calendar.getInstance(shanghai).apply {
            set(year, Calendar.JANUARY, 1, 12, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        repeat(date.getActualMaximum(Calendar.DAY_OF_YEAR)) {
            add(date.clone() as Calendar)
            date.add(Calendar.DAY_OF_MONTH, 1)
        }
    }

    private fun stepDate(direction: Int) {
        when (selectedMode) {
            Mode.DAY -> {
                selectedDate.add(Calendar.DAY_OF_MONTH, direction)
                sessionState.preferredDayOfMonth = selectedDate.get(Calendar.DAY_OF_MONTH)
            }
            Mode.WEEK -> {
                selectedDate.add(Calendar.DAY_OF_MONTH, direction * 7)
                sessionState.preferredDayOfMonth = selectedDate.get(Calendar.DAY_OF_MONTH)
            }
            Mode.MONTH -> selectedDate.timeInMillis = TeachingCalendarLogic.movedMonth(
                selectedDate,
                direction,
                sessionState.preferredDayOfMonth,
            ).timeInMillis
            Mode.YEAR -> selectedDate.timeInMillis = TeachingCalendarLogic.movedYear(
                selectedDate,
                direction,
                sessionState.preferredDayOfMonth,
            ).timeInMillis
        }
        requestCalendarDataForSelection()
    }

    private fun selectDate(day: Calendar) {
        selectedDate.timeInMillis = day.timeInMillis
        sessionState.preferredDayOfMonth = selectedDate.get(Calendar.DAY_OF_MONTH)
    }

    private fun selectDate(year: Int, month: Int, day: Int) {
        selectedDate.set(year, month, day, 12, 0, 0)
        selectedDate.set(Calendar.MILLISECOND, 0)
        sessionState.preferredDayOfMonth = selectedDate.get(Calendar.DAY_OF_MONTH)
    }

    private fun performCalendarHaptic() {
        activity.window.decorView.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
    }

    private fun swipeContainer(
        view: View,
        onChanged: () -> Unit,
        monthSheetPosition: Float = TeachingCalendarLogic.monthSheetExpandedPosition,
        onMonthSheetSettled: ((Float) -> Unit)? = null,
        onMonthSheetProgress: ((Float) -> Unit)? = null,
    ): CalendarSwipeContainer =
        CalendarSwipeContainer(activity).apply {
            id = R.id.calendar_swipe_surface
            this.monthSheetPosition = monthSheetPosition
            this.onMonthSheetSettled = onMonthSheetSettled
            this.onMonthSheetProgress = onMonthSheetProgress
            this.monthSheetTravelDp = ::measuredMonthSheetTravelDp
            addView(view, FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ))
            onPageSwipe = { direction ->
                stepDate(direction)
                pendingPageDirection = direction
                onChanged()
            }
        }

    private fun sameDay(left: Calendar, right: Calendar): Boolean =
        left.get(Calendar.ERA) == right.get(Calendar.ERA) &&
            left.get(Calendar.YEAR) == right.get(Calendar.YEAR) &&
            left.get(Calendar.DAY_OF_YEAR) == right.get(Calendar.DAY_OF_YEAR)

    private fun contractDate(): SimpleDateFormat = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
        timeZone = shanghai
        isLenient = false
    }

    private fun displayLocale(): Locale = AppLocale.calendarLocale(activity)

    private fun displayMonthDay(day: Calendar): String = SimpleDateFormat(
        AppLocale.monthDayPattern(activity),
        displayLocale(),
    ).apply { timeZone = shanghai }.format(day.time)

    private fun displayMonthDayWithWeekday(day: Calendar): String = SimpleDateFormat(
        AppLocale.monthDayPattern(activity, includesWeekday = true),
        displayLocale(),
    ).apply { timeZone = shanghai }.format(day.time)

    private fun blend(foreground: Int, background: Int, amount: Float): Int = Color.rgb(
        (Color.red(background) + (Color.red(foreground) - Color.red(background)) * amount).toInt(),
        (Color.green(background) + (Color.green(foreground) - Color.green(background)) * amount).toInt(),
        (Color.blue(background) + (Color.blue(foreground) - Color.blue(background)) * amount).toInt(),
    )

}
