package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.util.TypedValue
import android.view.View
import androidx.core.graphics.ColorUtils
import java.util.Calendar
import kotlin.math.ceil

internal data class ServiceTimelineScale(val start: Int) {
    val ticks: List<Int> get() = if (start == 0) listOf(0, 360, 720, 1080, 1440)
        else listOf(start, 600, 840, 1080, 1440)

    fun fraction(minute: Int): Float = (minute - start).toFloat() / (1440 - start)
    fun shows(minute: Int): Boolean = minute in start..1440

    companion object {
        fun forMatches(campus: List<CampusService>, matches: List<ServiceEstimate>): ServiceTimelineScale {
            if (matches.any { it.service.selfService }) return ServiceTimelineScale(0)
            val earliest = campus.flatMap(CampusService::periods).minOfOrNull(ServicePeriod::start) ?: 360
            return ServiceTimelineScale(minOf(360, earliest / 60 * 60))
        }
    }
}

internal data class ServiceTimelineRow(
    val service: CampusService,
    val periods: List<ServicePeriod>,
    val muted: Boolean,
    val active: List<ServicePeriod>,
) {
    fun isMeal(period: ServicePeriod): Boolean = service.category == "食堂" && period.label != null

    companion object {
        fun from(estimate: ServiceEstimate, date: String, minute: Int): ServiceTimelineRow {
            val weekday = CampusPublicDay.calendar(date)?.get(Calendar.DAY_OF_WEEK)
            val muted = estimate.state == ServiceState.UNKNOWN ||
                (estimate.service.weekdaysOnly && (weekday == null || weekday !in Calendar.MONDAY..Calendar.FRIDAY))
            val active = if (estimate.state == ServiceState.OPEN && !muted)
                estimate.periods.filter { minute in it.start until it.end } else emptyList()
            return ServiceTimelineRow(estimate.service, estimate.periods, muted, active)
        }
    }
}

internal object ServiceTimelineColors {
    private fun dark(context: Context) = context.resources.configuration.uiMode and
        Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

    fun meal(context: Context) = if (dark(context)) 0xFF65C7A5.toInt() else 0xFF228568.toInt()
    fun continuous(context: Context) = if (dark(context)) 0xFF82B1EC.toInt() else 0xFF4E80BD.toInt()
    fun moment(context: Context) = if (dark(context)) 0xFFFFB46D.toInt() else 0xFFBD5B23.toInt()
    fun hatch(context: Context) = if (dark(context)) ColorUtils.blendARGB(Palette.border, Palette.muted, .48f) else Palette.border
}

/** Decorative chart. A visible legend, service state and actual period texts provide its accessible equivalent. */
internal class CampusServiceTimelineView(
    context: Context,
    private val scale: ServiceTimelineScale,
    private val row: ServiceTimelineRow,
    minute: Int,
) : View(context) {
    private val density = resources.displayMetrics.density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val track = RectF()
    private val clip = Path()
    private val axisLabels = scale.ticks.map(CampusPublicDay::clock)
    var minute: Int = minute
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        bindTheme("timeline") { invalidate() }
    }

    private fun dp(value: Float) = value * density
    private fun axisFont() {
        paint.textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 11f, resources.displayMetrics)
        paint.color = Palette.muted
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        axisFont()
        val desiredHeight = ceil(paint.fontMetrics.descent - paint.fontMetrics.ascent + dp(29f)).toInt()
        setMeasuredDimension(resolveSize(context.dp(200), widthMeasureSpec), resolveSize(desiredHeight, heightMeasureSpec))
    }

    override fun onDraw(canvas: Canvas) {
        axisFont()
        val left = dp(4f)
        val right = width - dp(4f)
        if (right <= left) return
        fun x(minute: Int) = left + scale.fraction(minute) * (right - left)
        val baseline = -paint.fontMetrics.ascent
        val axisBottom = baseline + paint.fontMetrics.descent
        drawAxis(canvas, baseline, left, right, ::x)

        val top = axisBottom + dp(8f)
        val bottom = top + dp(14f)
        track.set(left, top, right, bottom)
        paint.color = Palette.surfaceVariant
        canvas.drawRoundRect(track, dp(4f), dp(4f), paint)
        clip.reset()
        clip.addRoundRect(track, dp(4f), dp(4f), Path.Direction.CW)
        canvas.save()
        canvas.clipPath(clip)
        if (row.service.selfService) drawHatching(canvas, track)
        paint.color = Palette.border
        scale.ticks.drop(1).dropLast(1).forEach { tick ->
            canvas.drawRect(x(tick), top, x(tick) + dp(1f), bottom, paint)
        }
        row.periods.forEach { period ->
            val color = if (row.muted) Palette.muted else if (row.isMeal(period))
                ServiceTimelineColors.meal(context) else ServiceTimelineColors.continuous(context)
            paint.color = ColorUtils.setAlphaComponent(color, if (row.muted) 115 else if (period in row.active) 255 else 191)
            canvas.drawRoundRect(x(period.start), top, x(period.end), bottom, dp(4f), dp(4f), paint)
        }
        canvas.restore()
        if (scale.shows(minute)) {
            val marker = x(minute)
            paint.color = themeSurfaceColor()
            canvas.drawRect(marker - dp(2f), top - dp(4f), marker + dp(2f), bottom + dp(4f), paint)
            paint.color = ServiceTimelineColors.moment(context)
            canvas.drawRect(marker - dp(1f), top - dp(4f), marker + dp(1f), bottom + dp(4f), paint)
            canvas.drawCircle(marker, top - dp(5f), dp(3f), paint)
        }
    }

    private fun drawAxis(canvas: Canvas, baseline: Float, left: Float, right: Float, x: (Int) -> Float) {
        val firstWidth = paint.measureText(axisLabels.first())
        val lastWidth = paint.measureText(axisLabels.last())
        val gap = dp(6f)
        if (firstWidth + lastWidth > right - left) return
        canvas.drawText(axisLabels.first(), left, baseline, paint)
        var previousRight = left + firstWidth
        val lastLeft = right - lastWidth
        for (index in 1 until axisLabels.lastIndex) {
            val label = axisLabels[index]
            val labelWidth = paint.measureText(label)
            val labelLeft = x(scale.ticks[index]) - labelWidth / 2
            if (labelLeft >= previousRight + gap && labelLeft + labelWidth <= lastLeft - gap) {
                canvas.drawText(label, labelLeft, baseline, paint)
                previousRight = labelLeft + labelWidth
            }
        }
        canvas.drawText(axisLabels.last(), lastLeft, baseline, paint)
    }

    private fun drawHatching(canvas: Canvas, bounds: RectF) {
        paint.color = ServiceTimelineColors.hatch(context)
        paint.strokeWidth = dp(2f)
        var stripe = bounds.left - bounds.height()
        while (stripe < bounds.right) {
            canvas.drawLine(stripe, bounds.bottom, stripe + bounds.height(), bounds.top, paint)
            stripe += dp(6f)
        }
    }
}

internal enum class ServiceTimelineLegendKind(val label: String) {
    MEAL("分餐供应"), CONTINUOUS("连续开放"), SELF("自助售卖"), MOMENT("查询时间")
}

internal class ServiceTimelineLegendMark(context: Context, private val kind: ServiceTimelineLegendKind) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        bindTheme("legend") { invalidate() }
    }

    override fun onDraw(canvas: Canvas) {
        val center = width / 2f
        val middle = height / 2f
        when (kind) {
            ServiceTimelineLegendKind.MOMENT -> {
                paint.color = ServiceTimelineColors.moment(context)
                canvas.drawRect(center - context.dp(1), 0f, center + context.dp(1), height.toFloat(), paint)
                canvas.drawCircle(center, context.dp(3).toFloat(), context.dp(3).toFloat(), paint)
            }
            ServiceTimelineLegendKind.SELF -> {
                val top = middle - context.dp(4)
                val bottom = middle + context.dp(4)
                paint.color = Palette.surfaceVariant
                canvas.drawRoundRect(0f, top, width.toFloat(), bottom, context.dp(3).toFloat(), context.dp(3).toFloat(), paint)
                canvas.save()
                canvas.clipRect(0f, top, width.toFloat(), bottom)
                paint.color = ServiceTimelineColors.hatch(context)
                paint.strokeWidth = context.dp(2).toFloat()
                var x = -context.dp(8).toFloat()
                while (x < width) {
                    canvas.drawLine(x, bottom, x + context.dp(8), top, paint)
                    x += context.dp(6)
                }
                canvas.restore()
            }
            else -> {
                paint.color = if (kind == ServiceTimelineLegendKind.MEAL) ServiceTimelineColors.meal(context)
                    else ServiceTimelineColors.continuous(context)
                canvas.drawRoundRect(0f, middle - context.dp(4), width.toFloat(), middle + context.dp(4),
                    context.dp(3).toFloat(), context.dp(3).toFloat(), paint)
            }
        }
    }
}
