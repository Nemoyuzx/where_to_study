package com.nemoyu.wheretostudy.nativeapp

import android.app.Dialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.TextWatcher
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.text.style.StyleSpan
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.ViewTreeObserver
import android.view.Window
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import androidx.core.graphics.ColorUtils
import androidx.core.view.ViewCompat

internal fun Context.timetableShareText(chinese: String, english: String): String =
    when (AppLocale.resolvedLanguage(this)) {
        AppLanguage.SIMPLIFIED_CHINESE, AppLanguage.TRADITIONAL_CHINESE -> chinese
        else -> english
    }

internal fun Context.timetableShareTitle(): String = timetableShareText("课表分享", "Schedule sharing")

internal class SharedTimetableUi(
    private val activity: MainActivity,
    private val library: SharedTimetableLibrary,
    private val personalSchedule: () -> ScheduleSnapshot?,
) {
    private enum class Tab { SHARE, IMPORT, FRIENDS }
    private enum class ActionStyle { SOFT, PRIMARY, DANGER }

    private val weekdayLabels = listOf("周一", "周二", "周三", "周四", "周五", "周六", "周日")
    private var sheet: Sheet? = null
    private fun words(chinese: String, english: String) = activity.timetableShareText(chinese, english)
    private fun dp(value: Int) = activity.dp(value)
    private fun message(chinese: String, english: String) =
        Toast.makeText(activity, words(chinese, english), Toast.LENGTH_LONG).show()

    fun showMenu() = openSheet().selectTab(Tab.SHARE)
    fun previewSelectedTimetable(timetable: SharedTimetable) = openSheet().showSelectedTimetable(timetable)
    fun previewSelectedEvents(text: String) = openSheet().showSelectedEvents(text)

    fun dismiss() {
        sheet?.dismiss()
        sheet = null
    }

    private fun openSheet(): Sheet = sheet ?: Sheet().also { sheet = it }

    fun previewText(payload: String): Boolean {
        val timetable = runCatching { SharedTimetableCodec.decode(payload) }.getOrElse {
            message("无法读取共享课表，请检查文本是否完整。", "The shared timetable could not be read. Check that the text is complete.")
            return false
        }
        return preview(timetable)
    }

    fun preview(timetable: SharedTimetable): Boolean {
        if (library.snapshot().any { it.timetable == timetable }) {
            message("该课表已经导入。", "This timetable is already imported.")
            return false
        }
        openSheet().showImportPreview(timetable)
        return true
    }

    private inner class Sheet {
        private var tab = Tab.SHARE
        private var importedText = ""
        private var selectCourses = false
        private val selectedCourses = linkedSetOf<String>()
        private var goBack: (() -> Unit)? = null
        private val dialog = Dialog(activity).apply {
            requestWindowFeature(Window.FEATURE_NO_TITLE)
            setCanceledOnTouchOutside(true)
            val handleBack = { goBack?.invoke() ?: dismiss() }
            if (Build.VERSION.SDK_INT >= 33) {
                val callback = OnBackInvokedCallback(handleBack)
                val dispatcher = onBackInvokedDispatcher
                dispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, callback)
                setOnDismissListener {
                    dispatcher.unregisterOnBackInvokedCallback(callback)
                    clearSheet()
                }
            } else {
                setOnKeyListener { _, keyCode, event ->
                    if (keyCode != KeyEvent.KEYCODE_BACK) return@setOnKeyListener false
                    if (event.action == KeyEvent.ACTION_UP && !event.isCanceled) handleBack()
                    true
                }
                setOnDismissListener { clearSheet() }
            }
        }

        private fun clearSheet() {
            if (sheet === this) sheet = null
        }

        fun dismiss() = dialog.dismiss()

        fun selectTab(value: Tab) {
            tab = value
            when (tab) {
                Tab.SHARE -> showShare()
                Tab.IMPORT -> showImport()
                Tab.FRIENDS -> showFriends()
            }
        }

        private fun showShare() {
            val schedule = personalSchedule()
            if (schedule == null) {
                render { add(note(words("请先获取个人课表。", "Fetch your personal timetable first."))) }
                return
            }
            val courses = schedule.courses.filter(Course::isShareableTimetableCourse).groupBy(Course::name).toSortedMap()
            if (courses.isEmpty()) {
                render { add(note(words("没有可分享的课程。", "There are no classes to share."))) }
                return
            }

            selectedCourses.retainAll(courses.keys)
            val count = note("").apply { accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE }
            val preview = action(words("预览分享", "Preview share"), ActionStyle.PRIMARY) {
                showSharePreview(schedule, if (selectCourses) selectedCourses.toSet() else null, ::showShare)
            }
            val selectAll = action("") {
                if (selectedCourses.size == courses.size) selectedCourses.clear() else selectedCourses.addAll(courses.keys)
                showShare()
            }
            fun updateSelection() {
                val selected = if (selectCourses) selectedCourses.size else courses.size
                count.text = words("已选 $selected / ${courses.size} 门", "$selected of ${courses.size} selected")
                selectAll.text = if (selected == courses.size) words("清空选择", "Clear selection") else words("全选", "Select all")
                preview.isEnabled = selected > 0
            }
            updateSelection()
            render(footer = preview) {
                add(LinearLayout(activity).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(heading(words("分享范围", "Share scope")), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
                    addView(count, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { marginStart = dp(8) })
                })
                add(segments(
                    listOf(words("整学期", "Full semester"), words("选择课程", "Select courses")),
                    selectedIndex = if (selectCourses) 1 else 0,
                ) { index ->
                    val newSelection = index == 1
                    if (selectCourses != newSelection) {
                        selectCourses = newSelection
                        showShare()
                    }
                }, 8)
                if (selectCourses && courses.size > 1) add(selectAll, 8)
                add(card(padding = 4) {
                    courses.entries.forEachIndexed { index, (name, meetings) ->
                        if (index > 0) add(divider())
                        val first = meetings.first()
                        val detail = if (meetings.size == 1) {
                            listOf(first.teacher, weekdayLabels.getOrNull(first.weekday - 1)?.let(activity::uiText).orEmpty(),
                                first.timeRange, first.room).filter(String::isNotBlank).joinToString(" · ")
                        } else words("${meetings.size} 项上课安排", "${meetings.size} class times")
                        val onToggle: ((Boolean) -> Boolean)? = if (selectCourses) {
                            { checked ->
                                if (checked) selectedCourses.add(name) else selectedCourses.remove(name)
                                updateSelection()
                                true
                            }
                        } else null
                        add(toggle(name, !selectCourses || name in selectedCourses, rawText = true,
                            metadata = detail, onToggle = onToggle))
                    }
                }, 10)
            }
        }

        private fun showSharePreview(schedule: ScheduleSnapshot, selected: Set<String>? = null, back: () -> Unit) {
            val (timetable, payload) = runCatching {
                val timetable = SharedTimetableCodec.fromPersonalSchedule(schedule, selected)
                timetable to SharedTimetableCodec.encode(timetable)
            }.getOrElse {
                message("课表为空、格式不正确或超出分享上限。", "The timetable is empty, invalid, or exceeds the sharing limit.")
                return
            }
            showSharePreview(timetable, payload, back)
        }

        fun showSelectedTimetable(timetable: SharedTimetable) {
            val payload = runCatching { SharedTimetableCodec.encode(timetable) }.getOrElse {
                message("课表为空、格式不正确或超出分享上限。", "The timetable is empty, invalid, or exceeds the sharing limit.")
                clearSheet()
                return
            }
            showSharePreview(SharedTimetableCodec.decode(payload), payload, ::dismiss, showDates = true)
        }

        fun showSelectedEvents(text: String) {
            render(::dismiss, pair(
                action(activity.uiText("分享所选"), ActionStyle.PRIMARY) { shareText(text) },
                action(words("复制文本", "Copy text")) { copyText(text) },
            )) {
                add(heading(words("核对分享内容", "Review what you’re sharing")))
                add(label(text, 14f, { Palette.text }, rawText = true), 10)
            }
        }

        private fun showSharePreview(timetable: SharedTimetable, payload: String, back: () -> Unit, showDates: Boolean = false) {
            render(back, column().apply {
                add(action(words("发送课表", "Send timetable"), ActionStyle.PRIMARY) { shareText(payload) })
                add(pair(
                    action(words("复制文本", "Copy text")) { copyText(payload) },
                    action(words("显示二维码", "Show QR code")) { showQR(payload) { showSharePreview(timetable, payload, back, showDates) } },
                ), 8)
            }) {
                add(heading(words("核对分享内容", "Review what you’re sharing")))
                add(note(words("下方是将要发送的内容。文本和二维码均为明文。", "Anyone with the text or QR code can read the details below.")), 6)
                add(timetableDetails(timetable, showDates), 10)
            }
        }

        private fun shareText(payload: String) {
            val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, payload)
            runCatching { activity.startActivity(Intent.createChooser(intent, activity.timetableShareTitle())) }
                .onFailure { message("系统分享暂不可用。", "System sharing is unavailable.") }
        }

        private fun copyText(payload: String) {
            activity.getSystemService(ClipboardManager::class.java)
                ?.setPrimaryClip(ClipData.newPlainText(activity.timetableShareTitle(), payload))
            message("课表文本已复制。", "Timetable text copied.")
        }

        private fun showQR(payload: String, back: () -> Unit) {
            val bitmap = runCatching { SharedTimetableQr.bitmap(payload) }.getOrElse {
                message("课表太大，无法生成单个二维码。请使用文本分享。", "The timetable is too large for one QR code. Share it as text.")
                return
            }
            val title = words("课表二维码", "Timetable QR code")
            render(back, action(words("保存图片", "Save image"), ActionStyle.PRIMARY) { activity.saveSharedTimetableQr(payload) }) {
                add(heading(title))
                addView(ImageView(activity).apply {
                    setImageBitmap(bitmap)
                    scaleType = ImageView.ScaleType.FIT_CENTER
                    contentDescription = title
                }, LinearLayout.LayoutParams(MATCH_PARENT, dp(216)).apply { topMargin = dp(10) })
            }
        }

        private fun showImport() {
            val input = editor(words("粘贴课表分享文本", "Paste timetable text"), SharedTimetableCodec.maximumBytes, multiline = true)
            input.setText(importedText)
            input.addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(text: CharSequence?, start: Int, count: Int, after: Int) = Unit
                override fun onTextChanged(text: CharSequence?, start: Int, before: Int, count: Int) = Unit
                override fun afterTextChanged(text: Editable?) { importedText = text?.toString().orEmpty() }
            })
            render(footer = action(words("预览", "Preview"), ActionStyle.PRIMARY) { previewText(importedText) }) {
                add(input)
                add(pair(
                    action(words("从剪贴板粘贴", "Paste from clipboard")) {
                        val clip = activity.getSystemService(ClipboardManager::class.java)?.primaryClip
                        val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text
                        if (text.isNullOrBlank() || text.length > SharedTimetableCodec.maximumBytes) {
                            message("剪贴板中没有可用的课表文本。", "The clipboard has no usable timetable text.")
                        } else input.setText(text)
                    },
                    action(words("读取二维码图片", "Import QR image"), click = activity::pickSharedTimetableQr),
                ), 8)
            }
        }

        fun showImportPreview(timetable: SharedTimetable) {
            tab = Tab.IMPORT
            val name = editor(words("课表名称", "Timetable name"), 48)
            val error = label("", 13f, { Palette.danger }).apply {
                visibility = View.GONE
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }
            render(::showImport, action(words("保存到本机", "Save on this device"), ActionStyle.PRIMARY) {
                val value = name.text.toString().trim()
                if (!SharedTimetableCodec.isValidText(value, required = true)) {
                    error.text = words("请输入有效的课表名称。", "Enter a valid timetable name.")
                    error.visibility = View.VISIBLE
                    name.requestFocus()
                } else {
                    runCatching { library.add(value, timetable) }
                        .onSuccess {
                            activity.sharedTimetableDidChange()
                            importedText = ""
                            selectTab(Tab.FRIENDS)
                            message("已保存到本机。", "Saved on this device.")
                        }
                        .onFailure { failure ->
                            when (failure) {
                                is DuplicateSharedTimetable -> message("该课表已经导入。", "This timetable is already imported.")
                                is SharedTimetableLibraryFull -> message("已达本机课表上限，请先删除一份。", "Remove a timetable before importing another.")
                                else -> message("无法保存课表。", "Could not save the timetable.")
                            }
                        }
                }
            }) {
                add(heading(words("预览共享课表", "Preview shared timetable")))
                add(note(words("仅保存到本机，默认不显示在日历中。", "Saved on this device only and hidden from your calendar by default.")), 6)
                add(name, 10)
                add(error)
                add(timetableDetails(timetable), 10)
            }
        }

        private fun showFriends() {
            render {
                val items = library.snapshot()
                if (items.isEmpty()) {
                    add(note(words("尚未导入好友课表。", "No friends’ timetables yet.")))
                    add(action(words("导入课表", "Import a timetable"), ActionStyle.PRIMARY) { selectTab(Tab.IMPORT) }, 10)
                }
                items.forEachIndexed { index, item ->
                    add(card {
                        add(heading(item.name, rawText = true))
                        add(note(termStart(item.timetable)), 6)
                        add(toggle(words("在日历中显示", "Show in calendar"), item.visible, switch = true) { checked ->
                            runCatching { library.setVisible(item.id, checked) }.onSuccess {
                                activity.sharedTimetableDidChange()
                            }.onFailure {
                                message("无法更新课表。", "Could not update the timetable.")
                            }.isSuccess
                        }, 6)
                        add(pair(
                            action(words("查看课表", "View timetable")) {
                                render(::showFriends) {
                                    add(heading(item.name, rawText = true))
                                    add(timetableDetails(item.timetable), 10)
                                }
                            },
                            action(words("删除课表", "Remove timetable"), ActionStyle.DANGER) { confirmRemoval(item) },
                        ), 6)
                    }, if (index == 0) 0 else 10)
                }
            }
        }

        private fun confirmRemoval(item: StoredSharedTimetable) {
            render(::showFriends, pair(
                action(words("取消", "Cancel"), ActionStyle.SOFT, ::showFriends),
                action(words("删除", "Remove"), ActionStyle.DANGER) {
                    runCatching { library.remove(item.id) }.onSuccess {
                        activity.sharedTimetableDidChange()
                        showFriends()
                    }.onFailure { message("无法删除课表。", "Could not remove the timetable.") }
                },
            )) {
                add(heading(words("删除好友课表？", "Remove this timetable?")))
                add(note(item.name, rawText = true), 6)
                add(note(words("课表会从本机和日历中移除。", "This removes it from your device and calendar.")), 6)
            }
        }

        private fun render(back: (() -> Unit)? = null, footer: View? = null, content: LinearLayout.() -> Unit) {
            goBack = back
            val window = requireNotNull(dialog.window)
            dialog.currentFocus?.takeIf { it is EditText }?.let {
                activity.getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(it.windowToken, 0)
            }
            val panel = SharePanel().apply {
                isFocusableInTouchMode = true
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                background = themedRoundedBackground(activity, { Palette.elevated }, radius = 22)
                setPadding(dp(16), dp(12), dp(16), dp(16))
                add(LinearLayout(activity).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    if (back != null) {
                        addView(icon("‹", words("返回", "Back"), back), LinearLayout.LayoutParams(dp(48), WRAP_CONTENT).apply {
                            marginEnd = dp(8)
                        })
                    }
                    addView(heading(activity.timetableShareTitle(), 20f), LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
                    addView(icon("×", words("关闭", "Close")) { dialog.dismiss() }, LinearLayout.LayoutParams(dp(48), WRAP_CONTENT).apply {
                        marginStart = dp(8)
                    })
                })
                if (back == null) add(segments(
                    listOf(words("分享", "Share"), words("导入", "Import"), words("好友", "Friends")),
                    selectedIndex = tab.ordinal,
                ) { selectTab(Tab.entries[it]) }, 8)
                addView(ScrollView(activity).apply {
                    isFillViewport = false
                    isVerticalScrollBarEnabled = false
                    addView(column().apply(content), android.widget.FrameLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
                }, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT, 1f).apply { topMargin = dp(12) })
                footer?.let { add(it, 12) }
            }
            dialog.setContentView(panel)
            panel.requestFocus()
            window.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            window.setDimAmount(0.38f)
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN)
            if (!dialog.isShowing) dialog.show()
            val width = activity.resources.configuration.screenWidthDp
            window.setLayout(dp((width - 32).coerceIn(1, 520)), WRAP_CONTENT)
            window.setGravity(Gravity.CENTER)
        }

        private fun segments(labels: List<String>, selectedIndex: Int, onSelect: (Int) -> Unit) = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = 14)
            setPadding(dp(4), dp(4), dp(4), dp(4))
            labels.forEachIndexed { index, value ->
                val chosen = index == selectedIndex
                addView(ControlLabel().apply {
                    text = value
                    textSize = 14f
                    setTypeface(typeface, Typeface.BOLD)
                    gravity = Gravity.CENTER
                    minimumHeight = dp(48)
                    setPadding(dp(4), dp(5), dp(4), dp(5))
                    setThemeTextColor { if (chosen) Palette.primaryText else Palette.text }
                    if (chosen) background = themedRoundedBackground(activity, { Palette.surface }, radius = 10)
                    isSelected = chosen
                    pressFeedback(10) { onSelect(index) }
                }, LinearLayout.LayoutParams(0, MATCH_PARENT, 1f))
            }
        }
    }

    private inner class SharePanel : LinearLayout(activity) {
        private val visibleFrame = Rect()
        private var heightLimit = Int.MAX_VALUE
        private val visibleFrameChanged = ViewTreeObserver.OnGlobalLayoutListener {
            // The IME can shrink the floating window without remeasuring its wrap-content panel.
            getWindowVisibleDisplayFrame(visibleFrame)
            val height = visibleFrame.height()
            if (height > 0 && height != heightLimit) {
                heightLimit = height
                requestLayout()
            }
        }

        init { orientation = VERTICAL }

        override fun onAttachedToWindow() {
            super.onAttachedToWindow()
            viewTreeObserver.addOnGlobalLayoutListener(visibleFrameChanged)
        }

        override fun onDetachedFromWindow() {
            viewTreeObserver.removeOnGlobalLayoutListener(visibleFrameChanged)
            super.onDetachedFromWindow()
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val limit = heightLimit != Int.MAX_VALUE && (
                MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED ||
                    MeasureSpec.getSize(heightMeasureSpec) > heightLimit
                )
            val constrained = if (limit) MeasureSpec.makeMeasureSpec(heightLimit, MeasureSpec.AT_MOST) else heightMeasureSpec
            super.onMeasure(widthMeasureSpec, constrained)
        }
    }

    private fun termStart(timetable: SharedTimetable) =
        words("学期开始 ${timetable.start}", "Term starts ${timetable.start}")

    private fun timetableDetails(timetable: SharedTimetable, showDates: Boolean = false): View = card {
        add(note(termStart(timetable)))
        val detail = SpannableStringBuilder()
        timetable.courses.forEachIndexed { index, course ->
            if (index > 0) detail.append("\n\n")
            val start = detail.length
            detail.append(course.name)
            detail.setSpan(StyleSpan(Typeface.BOLD), start, detail.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            val slot = AppMetadata.slots[course.firstSlot].start + "–" + AppMetadata.slots[course.lastSlot].end
            detail.append("\n")
            detail.append(listOf(activity.uiText(weekdayLabels[course.weekday - 1]), slot, course.room, course.teacher)
                .filter(String::isNotEmpty).joinToString(" · "))
            val weeks = course.weeks.joinToString(", ")
            val date = if (showDates && course.weeks.size == 1) CampusPublicDay.calendar(timetable.start)?.apply {
                add(java.util.Calendar.DATE, (course.weeks.single() - 1) * 7 + course.weekday - 1)
            }?.let { CampusPublicDay.date(it.timeInMillis) } else null
            detail.append("\n").append(date ?: words("第 $weeks 周", "Weeks $weeks"))
        }
        add(label(detail, 14f, { Palette.text }, rawText = true), 10)
    }

    private fun column() = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }

    private fun LinearLayout.add(view: View, top: Int = 0) {
        addView(view, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(top) })
    }

    private fun card(padding: Int = 12, content: LinearLayout.() -> Unit) = column().apply {
        background = themedRoundedBackground(activity, { Palette.surface }, {
            ColorUtils.blendARGB(Palette.surface, Palette.border, 0.55f)
        }, radius = 14)
        val inset = dp(padding)
        setPadding(inset, inset, inset, inset)
        content()
    }

    private fun pair(first: View, second: View) = LinearLayout(activity).apply {
        addView(first, LinearLayout.LayoutParams(0, MATCH_PARENT, 1f).apply { marginEnd = dp(8) })
        addView(second, LinearLayout.LayoutParams(0, MATCH_PARENT, 1f))
    }

    private fun divider() = View(activity).apply {
        minimumHeight = dp(1)
        setThemeBackgroundColor { ColorUtils.blendARGB(Palette.surface, Palette.border, 0.55f) }
    }

    private fun label(value: CharSequence, size: Float, color: () -> Int, rawText: Boolean = false) = TextView(activity).apply {
        text = value
        textSize = size
        setThemeTextColor(color)
        if (rawText) UiText.preserveRawText(this)
    }

    private fun note(value: String, rawText: Boolean = false) = label(value, 14f, { Palette.muted }, rawText)

    private fun heading(value: String, size: Float = 17f, rawText: Boolean = false) =
        label(value, size, { Palette.text }, rawText).apply {
            setTypeface(typeface, Typeface.BOLD)
            ViewCompat.setAccessibilityHeading(this, true)
        }

    private fun editor(placeholder: String, limit: Int, multiline: Boolean = false) = EditText(activity).apply {
        hint = placeholder
        filters = arrayOf(InputFilter.LengthFilter(limit))
        setSingleLine(!multiline)
        inputType = InputType.TYPE_CLASS_TEXT or if (multiline) InputType.TYPE_TEXT_FLAG_MULTI_LINE else 0
        if (multiline) {
            minLines = 3
            maxLines = 5
            gravity = Gravity.TOP or Gravity.START
        }
        textSize = 15f
        minimumHeight = dp(48)
        setPadding(dp(12), dp(10), dp(12), dp(10))
        background = themedRoundedBackground(activity, { Palette.surface }, {
            if (hasFocus()) Palette.primaryText else Palette.border
        }, radius = 12)
        setOnFocusChangeListener { _, _ -> refreshColorTheme() }
        setThemeTextColor { Palette.text }
        bindTheme("hint") { setHintTextColor(Palette.muted) }
    }

    private fun action(value: String, style: ActionStyle = ActionStyle.SOFT, click: () -> Unit) = ControlLabel().apply {
        text = value
        textSize = 14f
        setTypeface(typeface, Typeface.BOLD)
        gravity = Gravity.CENTER
        minimumHeight = dp(48)
        setPadding(dp(10), dp(7), dp(10), dp(7))
        background = themedRoundedBackground(activity, {
            when (style) {
                ActionStyle.SOFT -> Palette.selectionSurface
                ActionStyle.PRIMARY -> Palette.primaryFill
                ActionStyle.DANGER -> Palette.dangerSurface
            }
        }, radius = 12)
        setThemeTextColor {
            when (style) {
                ActionStyle.SOFT -> Palette.primaryText
                ActionStyle.PRIMARY -> Palette.onPrimary
                ActionStyle.DANGER -> Palette.danger
            }
        }
        pressFeedback(12, click)
    }

    private fun icon(symbol: String, description: String, click: () -> Unit) = ControlLabel().apply {
        text = symbol
        contentDescription = description
        textSize = 26f
        gravity = Gravity.CENTER
        minimumHeight = dp(48)
        setThemeTextColor { Palette.muted }
        background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = 14)
        pressFeedback(14, click)
    }

    private fun View.pressFeedback(radius: Int, click: () -> Unit) {
        isFocusable = true
        setOnClickListener { click() }
        bindTheme("pressFeedback") {
            foreground = RippleDrawable(
                ColorStateList.valueOf(ColorUtils.setAlphaComponent(Palette.text, 32)),
                null, themedRoundedBackground(activity, { Color.WHITE }, radius = radius),
            )
        }
    }

    private inner class ControlLabel : TextView(activity) {
        override fun getAccessibilityClassName(): CharSequence = "android.widget.Button"

        override fun setEnabled(enabled: Boolean) {
            super.setEnabled(enabled)
            alpha = if (enabled) 1f else 0.48f
        }
    }

    private fun toggle(
        value: String,
        initial: Boolean,
        rawText: Boolean = false,
        switch: Boolean = false,
        metadata: String = "",
        onToggle: ((Boolean) -> Boolean)?,
    ): TextView {
        var checked = initial
        val control = object : TextView(activity) {
            override fun getAccessibilityClassName(): CharSequence =
                if (switch) "android.widget.Switch" else "android.widget.CheckBox"

            override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
                super.onInitializeAccessibilityNodeInfo(info)
                info.isCheckable = true
                info.isChecked = checked
                if (onToggle == null) info.isEnabled = false
            }
        }
        return control.apply {
            bindTheme("toggleLabel") {
                text = if (metadata.isEmpty()) value else SpannableStringBuilder(value).apply {
                    setSpan(StyleSpan(Typeface.BOLD), 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    append("\n")
                    val start = length
                    append(metadata)
                    setSpan(ForegroundColorSpan(Palette.muted), start, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                    setSpan(RelativeSizeSpan(0.85f), start, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
            }
            if (rawText) UiText.preserveRawText(this)
            textSize = 15f
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(48)
            setPadding(dp(10), dp(6), dp(10), dp(6))
            compoundDrawablePadding = dp(12)
            setThemeTextColor { Palette.text }
            val indicator = ToggleIndicator(switch) { checked }.apply {
                setBounds(0, 0, dp(if (switch) 36 else 22), dp(22))
            }
            if (switch) setCompoundDrawablesRelative(null, null, indicator, null)
            else setCompoundDrawablesRelative(indicator, null, null, null)
            if (onToggle != null) {
                pressFeedback(10) {
                    val next = !checked
                    if (onToggle(next)) {
                        checked = next
                        invalidate()
                    }
                }
            }
        }
    }

    private inner class ToggleIndicator(private val switch: Boolean, private val checked: () -> Boolean) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val track = RectF()

        override fun draw(canvas: Canvas) {
            track.set(bounds)
            val on = checked()
            val radius = if (switch) track.height() / 2 else dp(7).toFloat()
            paint.style = if (switch || on) Paint.Style.FILL else Paint.Style.STROKE
            paint.strokeWidth = dp(2).toFloat()
            paint.color = if (on) Palette.primaryFill else ColorUtils.blendARGB(Palette.border, Palette.muted, 0.8f)
            track.inset(dp(1).toFloat(), dp(1).toFloat())
            canvas.drawRoundRect(track, radius, radius, paint)
            if (switch) {
                paint.color = if (on) Palette.onPrimary else Palette.surface
                val end = on xor (layoutDirection == View.LAYOUT_DIRECTION_RTL)
                val x = if (end) track.right - dp(10) else track.left + dp(10)
                canvas.drawCircle(x, track.centerY(), dp(7).toFloat(), paint)
            } else if (on) {
                paint.color = Palette.onPrimary
                paint.strokeCap = Paint.Cap.ROUND
                val x = track.centerX()
                val y = track.centerY()
                canvas.drawLine(x - dp(4), y, x - dp(1), y + dp(3), paint)
                canvas.drawLine(x - dp(1), y + dp(3), x + dp(5), y - dp(3), paint)
            }
        }

        override fun setAlpha(alpha: Int) { paint.alpha = alpha }
        override fun setColorFilter(colorFilter: ColorFilter?) { paint.colorFilter = colorFilter }
        @Deprecated("Deprecated in Android")
        override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
    }
}
