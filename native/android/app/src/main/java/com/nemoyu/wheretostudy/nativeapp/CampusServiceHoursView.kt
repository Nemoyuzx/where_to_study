package com.nemoyu.wheretostudy.nativeapp

import android.app.AlertDialog
import android.app.TimePickerDialog
import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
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

internal class CampusServiceQueryState {
    var campus: String? = null
    var category = "全部"
    var search = ""
    var chosenDate: String? = null
    var chosenMinute: Int? = null
    var onlyOpen = false

    fun date(dates: List<String>): String {
        val selected = chosenDate
        if (selected != null && selected in dates) return selected
        chosenDate = null
        return dates.first()
    }

    fun minute(now: Long): Int = chosenMinute ?: CampusPublicDay.clockMinutes(now)

    fun useCurrentTime() {
        chosenDate = null
        chosenMinute = null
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
    private lateinit var content: LinearLayout
    private lateinit var results: LinearLayout
    private lateinit var campusButton: TextView
    private lateinit var categoryButton: TextView
    private lateinit var dateButton: TextView
    private lateinit var timeButton: TextView
    private lateinit var nowButton: TextView
    private lateinit var refreshButton: TextView
    private var lastRequestElapsed: Long? = null
    private var picker: AlertDialog? = null

    private val tick = object : Runnable {
        override fun run() {
            if (!content.isAttachedToWindow) return
            val elapsed = SystemClock.elapsedRealtime()
            if (content.windowVisibility == View.VISIBLE) {
                if (activity.allowsAutomaticPageLoads() && elapsed - (lastRequestElapsed ?: 0L) >= 5 * 60_000) {
                    reload(force = false)
                } else render()
            }
            content.postDelayed(this, 60_000 - currentTime() % 60_000 + 20)
        }
    }

    private val campus: String
        get() = state.campus ?: defaultCampus

    fun build(): LinearLayout {
        content = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        content.addView(surface(activity, showsBorder = false, compact = compact).apply {
            campusButton = action("") {
                val campuses = AppMetadata.campuses.map(CampusMetadata::name)
                choose("校区", campuses, campus) { chosen ->
                    state.campus = chosen
                    render()
                }
            }
            categoryButton = action("") {
                choose("服务分类", categories(), state.category) { state.category = it; render() }
            }
            addView(equalRow(campusButton, categoryButton))
            addView(EditText(activity).apply {
                hint = activity.uiText("搜索地点")
                contentDescription = hint
                setSingleLine()
                setText(state.search)
                textSize = 15f
                minHeight = activity.dp(48)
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
            })
            dateButton = action("") {
                val dates = dates(repository.serviceTime())
                choose("查询日期", dates, state.date(dates), { dateLabel(it, dates) }) {
                    state.chosenDate = it
                    render()
                }
            }
            timeButton = action("") {
                val minute = state.minute(repository.serviceTime())
                picker = TimePickerDialog(activity, { _, hour, minutes ->
                    state.chosenMinute = hour * 60 + minutes
                    render()
                }, minute / 60, minute % 60, true).also {
                    it.show()
                    UiText.localizeDialog(it)
                }
            }
            if (compact) {
                addView(dateButton)
                addView(timeButton)
            } else {
                addView(equalRow(dateButton, timeButton))
            }
            nowButton = action("当前时间") {
                state.useCurrentTime()
                render()
            }
            refreshButton = action("刷新") { reload(force = true) }
            addView(equalRow(nowButton, refreshButton))
            addView(Switch(activity).apply {
                text = activity.uiText("仅看开放")
                minHeight = activity.dp(48)
                setThemeTextColor { Palette.text }
                isChecked = state.onlyOpen
                setOnCheckedChangeListener { _, checked -> state.onlyOpen = checked; render() }
            })
        })
        results = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        content.addView(results)
        content.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                repository.addObserver(view, ::render)
                holidayRepository?.addObserver(view) { render() }
                reload(force = false)
                content.postDelayed(tick, 60_000 - currentTime() % 60_000 + 20)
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

    private fun reload(force: Boolean) {
        lastRequestElapsed = SystemClock.elapsedRealtime()
        repository.loadServices(force)
        render()
    }

    private fun currentTime(): Long = repository.serviceTime()

    private fun dates(now: Long): List<String> {
        val today = CampusPublicDay.date(now)
        return listOf(today) + CampusPublicDay.nextDays(today, 7)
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
        val dates = dates(now)
        val date = state.date(dates)
        val minute = state.minute(now)
        if (current.data != null && state.category !in categories()) state.category = "全部"
        val activeCategory = state.category
        campusButton.text = activity.uiText(campus)
        categoryButton.text = categoryLabel(activeCategory)
        categoryButton.contentDescription = activity.uiText("服务分类") + " · " + categoryButton.text
        dateButton.text = listOf(activity.uiText("查询日期"), dateLabel(date, dates)).joinToString(" · ")
        timeButton.text = listOf(activity.uiText("查询时间"), CampusPublicDay.clock(minute)).joinToString(" · ")
        timeButton.contentDescription = listOf(timeButton.text, activity.uiText("北京时间")).joinToString(" · ")
        nowButton.isEnabled = state.chosenDate != null || state.chosenMinute != null
        refreshButton.isEnabled = !current.loading
        results.removeAllViews()
        if (current.loading) results.addView(status(activity.uiText("正在获取…")))
        if (current.failed) results.addView(status(activity.uiText(
            if (current.data == null) "服务时间暂不可用" else "当前展示最近一次成功同步的缓存")))
        val data = current.data ?: return
        val year = date.take(4).toInt()
        if (content.isAttachedToWindow && activity.allowsAutomaticPageLoads()) holidayRepository?.ensureAuthoritative(year)
        val holidays = holidayRepository?.authoritativeSnapshot(year)
        val estimates = CampusServiceHours.select(data, campus, activeCategory, state.search, state.onlyOpen,
            date, minute, now) { day -> ShuttleBusLogic.isPublicHoliday(holidays, day) }
        results.addView(status(activity.uiText("按常规时段估算，以现场和学校通知为准。")))
        data.notices.orEmpty().filter { it.applies(date, campus) }.forEach { notice ->
            results.addView(link(notice.title, notice.url))
        }
        if (estimates.isEmpty()) results.addView(status(activity.uiText("暂无匹配地点")))
        estimates.groupBy { it.service.category }.forEach { (name, services) ->
            results.addView(label(categoryLabel(name), bold = true).apply { setPadding(0, activity.dp(12), 0, activity.dp(4)) })
            services.forEach { results.addView(serviceCard(it, date, minute)) }
        }
        results.addView(surface(activity, showsBorder = false, compact = compact).apply {
            addView(label(activity.uiText("数据来源"), bold = true))
            data.source?.let { addView(link(activity.uiText("食堂"), it)) }
            data.noticesUrl?.let { addView(link(activity.uiText("后勤公告"), it)) }
            addView(link(activity.uiText("查看官网"), CampusPublicQueries.SERVICES_PAGE))
        })
    }

    private fun serviceCard(estimate: ServiceEstimate, date: String, minute: Int): LinearLayout =
        surface(activity, showsBorder = false, compact = compact).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { bottomMargin = activity.dp(6) }
            val service = estimate.service
            val title = if (service.category == "食堂") "${service.place} · ${service.name}" else service.name
            addView(label(title, bold = true))
            service.location?.let { addView(label(it)) }
            if (service.weekdaysOnly) addView(label(activity.uiText("仅工作日")))
            val inside = estimate.periods.any { minute in it.start until it.end }
            val state = if (service.selfService && estimate.state == ServiceState.OPEN) {
                if (inside) "常规营业" else "自助售卖"
            } else estimate.state.label
            val reference = if (service.reference) " · " + activity.uiText("仅供参考") else ""
            addView(label(activity.uiText(state) + reference, bold = true).apply {
                setThemeTextColor { if (estimate.state == ServiceState.OPEN) Palette.primaryText else Palette.muted }
            })
            if (estimate.periods.isNotEmpty()) {
                addView(label(activity.uiText("常规时段")))
                estimate.periods.forEach { period ->
                    val times = CampusPublicDay.clock(period.start) + "–" + CampusPublicDay.clock(period.end)
                    val meal = period.label?.let { activity.uiText(it) + " · " }.orEmpty()
                    addView(label(meal + times))
                }
            }
            estimate.next?.let { next ->
                val day = if (date == next.date) "" else next.date + " · "
                val change = if (service.selfService) {
                    if (next.opens) "转常规" else "转自助"
                } else if (next.opens) "开门" else "关门"
                addView(label(day + CampusPublicDay.clock(next.minute) + " · " + activity.uiText(change)))
            }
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
        minHeight = activity.dp(48)
        isSingleLine = false
        setPadding(activity.dp(8), activity.dp(5), activity.dp(8), activity.dp(5))
        background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = UiMetrics.controlRadiusDp)
    }

    private fun equalRow(first: View, second: View): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.HORIZONTAL
        addView(first, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = activity.dp(8) })
        addView(second, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
    }

    private fun label(value: String, bold: Boolean = false): TextView = TextView(activity).apply {
        text = value
        UiText.preserveRawText(this)
        textSize = if (bold) 16f else 14f
        setThemeTextColor { if (bold) Palette.text else Palette.muted }
        if (bold) setTypeface(typeface, Typeface.BOLD)
        setPadding(0, 0, 0, activity.dp(4))
    }

    private fun link(title: String, url: String?): TextView = label(title).apply {
        val uri = url?.let(Uri::parse)?.takeIf { it.scheme == "https" && !it.host.isNullOrBlank() && it.userInfo == null }
        if (uri != null) {
            minHeight = activity.dp(48)
            gravity = Gravity.CENTER_VERTICAL
            isFocusable = true
            setThemeTextColor { Palette.primaryText }
            setOnClickListener { runCatching { activity.startActivity(Intent(Intent.ACTION_VIEW, uri)) } }
        }
    }

    private fun status(message: String): TextView = label(message).apply { setPadding(0, activity.dp(8), 0, activity.dp(8)) }
}
