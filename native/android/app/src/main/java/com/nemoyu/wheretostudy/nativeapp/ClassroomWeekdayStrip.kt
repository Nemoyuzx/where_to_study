package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.graphics.Typeface
import android.text.Layout
import android.text.TextPaint
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import kotlin.math.ceil

/** Lays out every date in equal cells using the actual available card width. */
internal class ClassroomWeekdayStrip(context: Context) : ViewGroup(context) {
    private data class DateLabel(val full: String, val compact: String?)
    private val gap = context.dp(2)
    private val boldMeasurePaint = TextPaint()
    private val labels = mutableMapOf<TextView, DateLabel>()
    private var rowSizes = emptyList<Int>()
    private var cellWidth = 0
    private var cellHeight = 0

    fun addDate(tab: TextView, fullLabel: String, compactLabel: String? = null) {
        labels[tab] = DateLabel(fullLabel, compactLabel)
        tab.contentDescription = fullLabel
        UiText.preserveRawText(tab)
        addView(tab, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
    }

    private fun boldWidth(child: TextView, label: CharSequence): Int {
        boldMeasurePaint.set(child.paint)
        boldMeasurePaint.typeface = Typeface.create(child.typeface, Typeface.BOLD)
        return ceil(Layout.getDesiredWidth(label, boldMeasurePaint)).toInt()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (childCount == 0) {
            rowSizes = emptyList()
            setMeasuredDimension(resolveSize(suggestedMinimumWidth, widthMeasureSpec),
                resolveSize(suggestedMinimumHeight, heightMeasureSpec))
            return
        }
        val horizontalPadding = paddingLeft + paddingRight
        val specifiedWidth = MeasureSpec.getSize(widthMeasureSpec)
        val compactChinese = MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED &&
            labels.values.any { it.compact != null } &&
            AdaptiveContentLogic.compactChineseClassroomDates(childCount, specifiedWidth - horizontalPadding, gap,
                labels.maxOf { (child, label) -> boldWidth(child, label.full) }, context.dp(44), context.dp(6))
        labels.forEach { (tab, label) ->
            val visible = if (compactChinese) label.compact ?: label.full else label.full
            if (tab.text.toString() != visible) tab.text = visible
        }
        val unspecified = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        var widest = 0
        repeat(childCount) { index ->
            val child = getChildAt(index)
            child.measure(unspecified, unspecified)
            widest = maxOf(widest, child.measuredWidth)
            if (child is TextView) {
                // Every label can become bold when selected. Reserve that width even while it is unselected.
                val boldWidth = boldWidth(child, child.text) +
                    child.compoundPaddingLeft + child.compoundPaddingRight
                widest = maxOf(widest, boldWidth)
            }
        }
        val naturalWidth = horizontalPadding + widest * childCount + gap * (childCount - 1)
        val width = if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED) {
            naturalWidth
        } else MeasureSpec.getSize(widthMeasureSpec)
        val usableWidth = (width - horizontalPadding).coerceAtLeast(0)
        rowSizes = AdaptiveContentLogic.classroomDateRows(childCount, usableWidth, widest, gap)
        val columns = rowSizes.first()
        cellWidth = (usableWidth - gap * (columns - 1)).coerceAtLeast(0) / columns
        val childWidthSpec = MeasureSpec.makeMeasureSpec(cellWidth, MeasureSpec.EXACTLY)
        cellHeight = 0
        repeat(childCount) { index ->
            val child = getChildAt(index)
            child.measure(childWidthSpec, unspecified)
            cellHeight = maxOf(cellHeight, child.measuredHeight)
        }
        val childHeightSpec = MeasureSpec.makeMeasureSpec(cellHeight, MeasureSpec.EXACTLY)
        repeat(childCount) { index ->
            getChildAt(index).measure(childWidthSpec, childHeightSpec)
        }
        val height = paddingTop + paddingBottom + rowSizes.size * cellHeight + gap * (rowSizes.size - 1)
        setMeasuredDimension(resolveSize(width, widthMeasureSpec), resolveSize(height, heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        val usableWidth = width - paddingLeft - paddingRight
        var index = 0
        rowSizes.forEachIndexed { row, rowCount ->
            val rowWidth = rowCount * cellWidth + (rowCount - 1) * gap
            val y = paddingTop + row * (cellHeight + gap)
            repeat(rowCount) { column ->
                val physicalColumn = if (layoutDirection == View.LAYOUT_DIRECTION_RTL) rowCount - 1 - column else column
                val x = paddingLeft + (usableWidth - rowWidth) / 2 + physicalColumn * (cellWidth + gap)
                getChildAt(index++).layout(x, y, x + cellWidth, y + cellHeight)
            }
        }
    }
}
