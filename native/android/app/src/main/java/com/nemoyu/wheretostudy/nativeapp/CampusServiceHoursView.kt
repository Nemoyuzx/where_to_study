package com.nemoyu.wheretostudy.nativeapp

import android.app.AlertDialog
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.Switch
import android.widget.TextView
import androidx.core.graphics.ColorUtils

internal class CampusServiceQueryState {
    var campus: String? = null
    var category = "全部"
    var search = ""
    var chosenDate: String? = null
    var onlyOpen = false

    fun dates(now: Long): List<String> {
        val today = CampusPublicDay.date(now)
        return listOf(today) + CampusPublicDay.nextDays(today, 6)
    }

    fun date(dates: List<String>): String {
        val selected = chosenDate
        if (selected != null && selected in dates) return selected
        chosenDate = null
        return dates.first()
    }

    fun availableCategory(categories: List<String>): String {
        if (category !in categories) category = "全部"
        return category
    }
}

internal class CampusServiceHoursView(
    private val activity: MainActivity,
    private val repository: CampusPublicQueryRepository,
    private val holidayRepository: HolidayRepository?,
    private val state: CampusServiceQueryState,
    private val defaultCampus: String,
    private val compact: Boolean,
) {
    private data class ServiceCard(val estimate: ServiceEstimate, val stateLabel: String, val timeline: ServiceTimelineRow)
    private data class Results(
        val date: String,
        val category: String,
        val cards: List<ServiceCard>,
        val scale: ServiceTimelineScale,
        val notices: List<ServiceNotice>,
        val source: String?,
        val noticesUrl: String?,
    )

    private lateinit var content: LinearLayout
    private lateinit var requestStatus: LinearLayout
    private lateinit var results: LinearLayout
    private lateinit var campusTabs: ViewGroup
    private lateinit var categoryTabs: ViewGroup
    private lateinit var dateButton: TextView
    private lateinit var refreshButton: TextView
    private lateinit var onlyOpenSwitch: Switch
    private var lastRequestElapsed: Long? = null
    private var picker: AlertDialog? = null
    private var renderedStatus: String? = null
    private var renderedResults: Results? = null
    private val timelines = mutableListOf<CampusServiceTimelineView>()
    private var momentLabel: TextView? = null

    private val tick = object : Runnable {
        override fun run() {
            if (!content.isAttachedToWindow) return
            val elapsed = SystemClock.elapsedRealtime()
            if (content.windowVisibility == View.VISIBLE) {
                if (activity.allowsAutomaticPageLoads() && elapsed - (lastRequestElapsed ?: 0L) >= 5 * 60_000) {
                    reload(force = false)
                } else render()
            }
            scheduleNextMinute()
        }
    }

    private val campus: String
        get() = state.campus ?: defaultCampus

    fun build(): LinearLayout {
        content = object : LinearLayout(activity) {
            override fun onWindowVisibilityChanged(visibility: Int) {
                super.onWindowVisibilityChanged(visibility)
                if (visibility == View.VISIBLE && isAttachedToWindow) {
                    removeCallbacks(tick)
                    post(tick)
                }
            }
        }.apply { orientation = LinearLayout.VERTICAL }
        content.addView(header())
        content.addView(surface(activity, showsBorder = false, compact = compact).apply {
            setPadding(activity.dp(8), activity.dp(4), activity.dp(8), activity.dp(4))
            dateButton = action("") {
                val dates = state.dates(repository.serviceTime())
                choose("查询日期", dates, state.date(dates), { dateLabel(it, dates) }) {
                    state.chosenDate = it
                    render()
                }
            }
            refreshButton = action("刷新") { reload(force = true) }
            if (compact) addView(placeSearch())
            addView(LinearLayout(activity).apply {
                gravity = Gravity.CENTER_VERTICAL
                if (!compact) {
                    addView(placeSearch(), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                        .apply { marginEnd = activity.dp(8) })
                }
                addView(dateButton)
                addView(refreshButton, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = activity.dp(4) })
            })
        })
        requestStatus = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        content.addView(requestStatus)
        results = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        content.addView(results)
        content.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                repository.addObserver(view, ::render)
                holidayRepository?.addObserver(view) { render() }
                reload(force = false)
                scheduleNextMinute()
            }

            override fun onViewDetachedFromWindow(view: View) {
                repository.removeObserver(view)
                holidayRepository?.removeObserver(view)
                content.removeCallbacks(tick)
                picker?.dismiss()
                picker = null
            }
        })
        render()
        return content
    }

    private fun header(): LinearLayout {
        val title = sectionTitle(activity, "服务时间", R.drawable.ic_section_clock)
        campusTabs = segmentGroup(wrap = false)
        categoryTabs = segmentGroup(wrap = true)
        return LinearLayout(activity).apply {
            if (compact) {
                orientation = LinearLayout.VERTICAL
                addView(ChipFlowLayout(activity, gapDp = 6).apply {
                    addView(title)
                    addView(campusTabs)
                }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
                addView(categoryTabs, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    .apply { topMargin = activity.dp(4); bottomMargin = activity.dp(4) })
            } else {
                gravity = Gravity.CENTER_VERTICAL
                addView(title, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
                addView(campusTabs, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    .apply { marginStart = activity.dp(8); marginEnd = activity.dp(6) })
                addView(categoryTabs, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            }
        }
    }

    private fun placeSearch(): LinearLayout = LinearLayout(activity).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(EditText(activity).apply {
            hint = activity.uiText("搜索地点")
            contentDescription = hint
            setSingleLine()
            imeOptions = android.view.inputmethod.EditorInfo.IME_FLAG_NO_EXTRACT_UI
            setText(state.search)
            textSize = 14f
            minHeight = activity.dp(40)
            setThemeTextColor { Palette.text }
            bindTheme("hintTextColor") { setHintTextColor(Palette.muted) }
            UiText.preserveRawText(this)
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(value: CharSequence?, start: Int, count: Int, after: Int) = Unit
                override fun afterTextChanged(value: Editable?) = Unit
                override fun onTextChanged(value: CharSequence?, start: Int, before: Int, count: Int) {
                    state.search = value?.toString().orEmpty()
                    render()
                }
            })
        }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = activity.dp(8) })
        onlyOpenSwitch = Switch(activity).apply {
            text = activity.uiText("仅看开放")
            textSize = 13f
            minHeight = activity.dp(40)
            maxWidth = activity.dp(160)
            switchPadding = activity.dp(6)
            setThemeTextColor { Palette.text }
            isEnabled = false
        }
        addView(onlyOpenSwitch)
    }

    private fun updateOpenFilter(enabled: Boolean) {
        onlyOpenSwitch.setOnCheckedChangeListener(null)
        onlyOpenSwitch.isEnabled = enabled
        onlyOpenSwitch.isChecked = enabled && state.onlyOpen
        onlyOpenSwitch.setOnCheckedChangeListener { _, checked ->
            state.onlyOpen = checked
            render()
        }
    }

    private fun segmentGroup(wrap: Boolean): ViewGroup {
        val group = if (wrap) ChipFlowLayout(activity, gapDp = 2) else LinearLayout(activity).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(activity.dp(2), activity.dp(1), activity.dp(2), activity.dp(1))
        }
        group.background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = UiMetrics.controlRadiusDp)
        return group
    }

    private fun updateSegments(group: ViewGroup, options: List<String>, selected: String,
        description: String, display: (String) -> String, onSelected: (String) -> Unit) {
        if ((0 until group.childCount).map { group.getChildAt(it).tag } != options) {
            group.removeAllViews()
            options.forEach { option ->
                group.addView(fixedTab(activity, display(option)) { onSelected(option) }.apply {
                    tag = option
                    textSize = 13f
                    minHeight = activity.dp(40)
                    isSingleLine = false
                    setPadding(activity.dp(8), 0, activity.dp(8), 0)
                    UiText.preserveRawText(this)
                    contentDescription = listOf(activity.uiText(description), text).joinToString(" · ")
                })
            }
        }
        repeat(group.childCount) { index ->
            val tab = group.getChildAt(index) as TextView
            val isSelected = tab.tag == selected
            tab.isSelected = isSelected
            tab.typeface = Typeface.DEFAULT
            tab.setCompactSelectedStyle(activity, isSelected)
        }
    }

    private fun reload(force: Boolean) {
        lastRequestElapsed = SystemClock.elapsedRealtime()
        repository.loadServices(force)
        render()
    }

    private fun scheduleNextMinute() {
        content.removeCallbacks(tick)
        content.postDelayed(tick, 60_000 - repository.serviceTime() % 60_000 + 20)
    }

    private fun dateLabel(day: String, dates: List<String>): String = when (dates.indexOf(day)) {
        0 -> activity.uiText("今天") + " · " + day
        1 -> activity.uiText("明天") + " · " + day
        else -> day
    }

    private fun categoryLabel(name: String): String = activity.uiText(if (name == "生活场馆") "浴室" else name)

    private fun categories(): List<String> =
        listOf("全部") + repository.services.data?.campuses?.get(campus).orEmpty().map(CampusService::category).distinct()

    private fun render() {
        val current = repository.services
        val now = repository.serviceTime()
        val dates = state.dates(now)
        val date = state.date(dates)
        val minute = CampusPublicDay.clockMinutes(now)
        val categories = categories()
        val activeCategory = if (current.data == null) "全部" else state.availableCategory(categories)
        updateSegments(campusTabs, AppMetadata.campuses.map(CampusMetadata::name), campus, "校区", activity::uiText) {
            state.campus = it
            render()
        }
        updateSegments(categoryTabs, categories, activeCategory, "服务分类", ::categoryLabel) {
            state.category = it
            render()
        }
        dateButton.text = when (dates.indexOf(date)) {
            0 -> activity.uiText("今天")
            1 -> activity.uiText("明天")
            else -> date
        }
        dateButton.contentDescription = listOf(activity.uiText("查询日期"), dateLabel(date, dates)).joinToString(" · ")
        refreshButton.isEnabled = !current.loading
        val statuses = mutableMapOf<String, HolidayDayStatus>()
        fun holidayStatus(day: String): HolidayDayStatus = statuses.getOrPut(day) {
            HolidayDayLogic.status(day, day.take(4).toIntOrNull()?.let { holidayRepository?.authoritativeSnapshot(it) })
        }
        if (content.isAttachedToWindow && activity.allowsAutomaticPageLoads()) {
            (listOf(date) + CampusPublicDay.nextDays(date, 7)).mapNotNull { it.take(4).toIntOrNull() }.distinct()
                .forEach { holidayRepository?.ensureAuthoritative(it) }
        }
        val requestMessage = when {
            current.loading -> "正在获取…"
            current.failed && current.data == null -> "服务时间暂不可用"
            current.failed -> "当前展示最近一次成功同步的缓存"
            else -> null
        }
        val messages = listOfNotNull(requestMessage,
            "节假日安排未确认，仅供参考".takeIf { current.data != null && holidayStatus(date) == HolidayDayStatus.UNKNOWN })
        val message = messages.joinToString("\n").ifEmpty { null }
        if (message != renderedStatus) {
            renderedStatus = message
            requestStatus.removeAllViews()
            messages.forEach { requestStatus.addView(status(activity.uiText(it))) }
        }
        val data = repository.serviceSnapshotForEstimation() ?: return
        val matches = CampusServiceHours.select(data, campus, activeCategory, state.search, onlyOpen = false,
            date, minute, now, ::holidayStatus)
        val scale = ServiceTimelineScale.forMatches(data.campuses[campus].orEmpty(), matches)
        updateOpenFilter(CampusServiceHours.canFilterOpen(matches))
        val estimates = CampusServiceHours.filterOpen(matches, state.onlyOpen)
        val cards = estimates.map { estimate ->
            val stateLabel = if (estimate.service.selfService && estimate.state == ServiceState.OPEN) {
                if (estimate.periods.any { minute in it.start until it.end }) "常规营业" else "自助售卖"
            } else estimate.state.label
            ServiceCard(estimate, stateLabel, ServiceTimelineRow.from(estimate, date, minute))
        }
        val nextResults = Results(date, activeCategory, cards, scale, data.notices.orEmpty().filter { it.applies(date, campus) },
            data.source, data.noticesUrl)
        if (renderedResults == nextResults) {
            timelines.forEach { it.minute = minute }
            momentLabel?.text = momentText(minute)
            return
        }
        renderedResults = nextResults
        results.removeAllViews()
        timelines.clear()
        momentLabel = null
        nextResults.notices.forEach { notice ->
            results.addView(link(notice.title, notice.url))
        }
        if (cards.isEmpty()) results.addView(status(activity.uiText("暂无匹配地点")))
        if (cards.any { it.timeline.periods.isNotEmpty() }) results.addView(timelineLegend(cards, minute))
        cards.groupBy { it.estimate.service.category }.forEach { (name, services) ->
            if (activeCategory == "全部") {
                results.addView(label(categoryLabel(name), bold = true).apply { setPadding(0, activity.dp(4), 0, activity.dp(2)) })
            }
            services.forEach { results.addView(serviceCard(it, date, scale, minute)) }
        }
        results.addView(status(activity.uiText("按常规时段估算，以现场和学校通知为准。")))
        results.addView(surface(activity, showsBorder = false, compact = compact).apply {
            addView(label(activity.uiText("数据来源"), bold = true))
            data.source?.let { addView(link(activity.uiText("食堂"), it)) }
            data.noticesUrl?.let { addView(link(activity.uiText("后勤公告"), it)) }
            addView(websiteAction(), LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { gravity = Gravity.START; topMargin = activity.dp(4) })
        })
    }

    private fun momentText(minute: Int) = activity.uiText("查询时间") + " " + CampusPublicDay.clock(minute) +
        " · " + activity.uiText("北京时间")

    private fun timelineLegend(cards: List<ServiceCard>, minute: Int): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(activity.dp(6), activity.dp(8), activity.dp(6), activity.dp(6))
        val rows = cards.map(ServiceCard::timeline).filter { it.periods.isNotEmpty() }
        addView(ChipFlowLayout(activity, gapDp = 12).apply {
            val kinds = buildList {
                if (rows.any { row -> row.periods.any(row::isMeal) }) add(ServiceTimelineLegendKind.MEAL)
                if (rows.any { row -> row.periods.any { !row.isMeal(it) } }) add(ServiceTimelineLegendKind.CONTINUOUS)
                if (rows.any { it.service.selfService }) add(ServiceTimelineLegendKind.SELF)
            }
            kinds.forEach { addView(legendItem(it, activity.uiText(it.label))) }
            addView(legendItem(ServiceTimelineLegendKind.MOMENT, momentText(minute)))
        })
    }

    private fun legendItem(kind: ServiceTimelineLegendKind, text: String): LinearLayout = LinearLayout(activity).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(ServiceTimelineLegendMark(activity, kind), LinearLayout.LayoutParams(activity.dp(14), activity.dp(14))
            .apply { marginEnd = activity.dp(5) })
        val title = label(text).apply { textSize = 12f; setPadding(0, 0, 0, 0) }
        addView(title)
        if (kind == ServiceTimelineLegendKind.MOMENT) momentLabel = title
    }

    private fun serviceCard(card: ServiceCard, date: String, scale: ServiceTimelineScale, minute: Int): LinearLayout =
        surface(activity, showsBorder = false, compact = compact).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { bottomMargin = activity.dp(4) }
            setPadding(paddingLeft, activity.dp(6), paddingRight, activity.dp(6))
            val estimate = card.estimate
            val service = estimate.service
            val title = if (service.category == "食堂") "${service.place} · ${service.name}" else service.name
            addView(label(title, bold = true))
            val reference = if (service.reference) " · " + activity.uiText("仅供参考") else ""
            addView(label(activity.uiText(card.stateLabel) + reference, bold = true).apply {
                setThemeTextColor { if (estimate.state == ServiceState.OPEN) Palette.primaryText else Palette.muted }
            })
            if (estimate.periods.isNotEmpty()) {
                val timeline = CampusServiceTimelineView(activity, scale, card.timeline, minute)
                timelines += timeline
                addView(timeline, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    .apply { topMargin = activity.dp(4) })
                addView(ChipFlowLayout(activity, gapDp = 10).apply {
                    estimate.periods.forEach { period ->
                        val time = CampusPublicDay.clock(period.start) + "–" + CampusPublicDay.clock(period.end)
                        val periodLabel = period.label?.let(activity::uiText) ?:
                            if (service.selfService) activity.uiText("常规营业") else ""
                        val value = listOf(periodLabel, time).filter(String::isNotEmpty).joinToString(" ")
                        val active = period in card.timeline.active
                        addView(label(value, bold = active).apply {
                            textSize = 14f
                            setPadding(0, 0, 0, 0)
                            setThemeTextColor {
                                if (active) ColorThemeLogic.readableText(
                                    if (card.timeline.isMeal(period)) ServiceTimelineColors.meal(activity)
                                    else ServiceTimelineColors.continuous(activity), themeSurfaceColor())
                                else Palette.text
                            }
                            contentDescription = listOfNotNull(activity.uiText("常规时段"), value,
                                activity.uiText("开放中").takeIf { active }).joinToString(" · ")
                        })
                    }
                })
            }
            estimate.next?.let { next ->
                val day = if (date == next.date) "" else next.date + " · "
                val change = if (service.selfService) {
                    if (next.opens) "转常规" else "转自助"
                } else if (next.opens) "开门" else "关门"
                addView(label(day + CampusPublicDay.clock(next.minute) + " · " + activity.uiText(change)))
            }
            service.location?.let { addView(label(it)) }
            if (service.weekdaysOnly) addView(label(activity.uiText("仅工作日")))
            service.note?.let { addView(label(it)) }
            service.sourceLabel?.let { addView(link(it, service.sourceUrl)) }
        }

    private fun choose(title: String, options: List<String>, selected: String,
        display: (String) -> String = ::categoryLabel, onSelected: (String) -> Unit) {
        picker = AlertDialog.Builder(activity)
            .setTitle(activity.uiText(title))
            .setSingleChoiceItems(options.map(display).toTypedArray(), options.indexOf(selected)) { dialog, index ->
                dialog.dismiss()
                onSelected(options[index])
            }
            .showLocalized()
    }

    private fun action(source: String, onClick: () -> Unit): TextView = fixedTab(activity, activity.uiText(source)) { onClick() }.apply {
        minHeight = activity.dp(40)
        isSingleLine = true
        setPadding(activity.dp(8), activity.dp(2), activity.dp(8), activity.dp(2))
        background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = UiMetrics.controlRadiusDp)
    }

    private fun label(value: String, bold: Boolean = false): TextView = TextView(activity).apply {
        text = value
        UiText.preserveRawText(this)
        textSize = if (bold) 16f else 14f
        setThemeTextColor { if (bold) Palette.text else Palette.muted }
        if (bold) setTypeface(typeface, Typeface.BOLD)
        setPadding(0, 0, 0, activity.dp(2))
    }

    private fun link(title: String, url: String?): TextView = label(title).apply {
        val uri = url?.let(Uri::parse)?.takeIf { it.scheme == "https" && !it.host.isNullOrBlank() && it.userInfo == null }
        if (uri != null) {
            minHeight = activity.dp(40)
            gravity = Gravity.CENTER_VERTICAL
            isFocusable = true
            setThemeTextColor { Palette.primaryText }
            setOnClickListener { runCatching { activity.startActivity(Intent(Intent.ACTION_VIEW, uri)) } }
        }
    }

    private fun websiteAction(): TextView = link(activity.uiText("查看官网"), CampusPublicQueries.SERVICES_PAGE).apply {
        textSize = 14f
        typeface = if (Build.VERSION.SDK_INT >= 28) Typeface.create(Typeface.DEFAULT, 600, false)
            else Typeface.create("sans-serif-medium", Typeface.NORMAL)
        minHeight = activity.dp(44)
        gravity = Gravity.START or Gravity.CENTER_VERTICAL
        setPaddingRelative(activity.dp(14), 0, activity.dp(14), 0)
        background = themedRoundedBackground(activity, {
            ColorUtils.blendARGB(Palette.surface, Palette.primaryFill, .10f)
        }, radius = 12)
        val icon = activity.getDrawable(R.drawable.ic_shuttle_external)?.mutate()?.apply {
            val size = activity.dp(16)
            setBounds(0, 0, size, size)
        }
        setCompoundDrawablesRelative(icon, null, null, null)
        compoundDrawablePadding = activity.dp(6)
        bindTheme("websiteIcon") { compoundDrawableTintList = ColorStateList.valueOf(Palette.primaryText) }
        contentDescription = text
    }

    private fun status(message: String): TextView = label(message).apply { setPadding(0, activity.dp(4), 0, activity.dp(4)) }
}
