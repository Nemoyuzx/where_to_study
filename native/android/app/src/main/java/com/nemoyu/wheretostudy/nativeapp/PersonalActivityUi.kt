package com.nemoyu.wheretostudy.nativeapp

import android.app.DatePickerDialog
import android.app.Dialog
import android.app.TimePickerDialog
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import androidx.core.view.AccessibilityDelegateCompat
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.Locale

internal class PersonalActivityUi(
    private val activity: MainActivity,
    private val store: PersonalActivityStore,
    private val onChange: (String?) -> Unit,
) {
    fun edit(selectedDate: String, existing: PersonalActivity? = null) {
        var date = existing?.date ?: selectedDate.takeIf(PersonalActivityLogic::validDate)
            ?: CampusPublicDay.date().coerceIn(PersonalActivityLogic.firstDate, PersonalActivityLogic.lastDate)
        var start = existing?.startMinute ?: PersonalActivityLogic.defaultStart
        var end = existing?.endMinute ?: PersonalActivityLogic.defaultEnd
        val error = errorLabel()
        val title = input("活动名称", existing?.title.orEmpty(), R.id.personal_activity_title)
        val location = input("地点", existing?.location.orEmpty(), R.id.personal_activity_location)
        val notes = input("备注", existing?.notes.orEmpty(), R.id.personal_activity_notes, multiline = true)
        val edited = object : TextWatcher {
            override fun beforeTextChanged(text: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(text: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(text: Editable?) { error.visibility = View.GONE }
        }
        listOf(title, location, notes).forEach { it.addTextChangedListener(edited) }
        val dateView = picker("日期", date, R.id.personal_activity_date) { view ->
            chooseDate(date) { picked ->
                date = picked
                view.text = picked
                error.visibility = View.GONE
            }
        }
        val allDay = Switch(activity).apply {
            id = R.id.personal_activity_all_day
            text = activity.uiText("全天")
            textSize = 14f
            setThemeTextColor { Palette.text }
            bindTheme("activity-switch") {
                thumbTintList = android.content.res.ColorStateList.valueOf(Palette.primary)
            }
            minimumHeight = activity.dp(44)
            isChecked = existing == null || existing.startMinute == null
        }
        val timeFields = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(timeColumn("开始时间", picker("开始时间", PersonalActivityLogic.clock(start), R.id.personal_activity_start) { view ->
                chooseTime("开始时间", start) { picked ->
                    start = picked
                    view.text = PersonalActivityLogic.clock(picked)
                    error.visibility = View.GONE
                }
            }), equalColumn())
            addView(spacer(activity, 0), LinearLayout.LayoutParams(activity.dp(10), 1))
            addView(timeColumn("结束时间", picker("结束时间", PersonalActivityLogic.clock(end), R.id.personal_activity_end) { view ->
                chooseTime("结束时间", end) { picked ->
                    end = picked
                    view.text = PersonalActivityLogic.clock(picked)
                    error.visibility = View.GONE
                }
            }), equalColumn())
        }
        val times = column().apply {
            addView(timeFields)
            addView(label("（北京时间）").apply {
                text = text.toString().trim()
                gravity = Gravity.END
            })
            visibility = if (allDay.isChecked) View.GONE else View.VISIBLE
        }
        allDay.setOnCheckedChangeListener { _, checked ->
            times.visibility = if (checked) View.GONE else View.VISIBLE
            error.visibility = View.GONE
        }
        val dialog = newDialog()
        val fields = column().apply {
            appendField("活动名称", title)
            appendField("日期", dateView)
            addView(allDay)
            addView(times)
            appendField("地点", location)
            appendField("备注", notes)
            addView(error)
        }
        val buttons = actionRow(
            action("取消", onClick = dialog::dismiss),
            action("保存", primary = true) {
                val name = title.text.toString()
                val place = location.text.toString()
                val note = notes.text.toString()
                val review = PersonalActivityLogic.validate(name, date, allDay.isChecked, start, end, place, note)
                if (review != null) {
                    showError(error, review.message)
                    return@action
                }
                val commit = runCatching {
                    val item = if (existing != null) {
                        PersonalActivityLogic.make(name, date, allDay.isChecked, start, end, place, note, existing.id)
                    } else {
                        PersonalActivityLogic.make(name, date, allDay.isChecked, start, end, place, note)
                    }
                    store.save(item, editing = existing != null)
                }
                if (commit.isFailure) {
                    showError(error, "活动保存失败")
                } else {
                    dialog.dismiss()
                    onChange(date)
                }
            },
        )
        show(dialog, if (existing == null) "添加活动" else "编辑活动", fields, buttons, subtitle = "仅保存在本机")
    }

    fun details(item: PersonalActivity) {
        val dialog = newDialog()
        val error = errorLabel()
        val content = column().apply {
            addView(TextView(activity).apply {
                text = item.title
                UiText.preserveRawText(this)
                textSize = 20f
                setTypeface(typeface, Typeface.BOLD)
                setThemeTextColor { Palette.text }
            })
            detailField("日期", item.date)
            addView(TextView(activity).apply {
                text = timingLabel(item, includeTimeZone = true)
                textSize = 14f
                setThemeTextColor { Palette.primaryText }
            })
            if (item.location.isNotEmpty()) detailField("地点", item.location)
            if (item.notes.isNotEmpty()) detailField("备注", item.notes)
            addView(error)
        }
        val buttons = actionRow(
            action("删除活动", destructive = true) { confirmDelete(item, dialog, error) },
            action("编辑活动", primary = true) {
                dialog.dismiss()
                edit(item.date, item)
            },
        )
        show(dialog, "个人活动", content, buttons)
    }

    fun timingLabel(item: PersonalActivity, includeTimeZone: Boolean = false): String =
        item.timeRange?.let { range -> range + if (includeTimeZone) activity.uiText("（北京时间）") else "" }
            ?: activity.uiText("全天")

    private fun confirmDelete(item: PersonalActivity, details: Dialog, error: TextView) {
        val dialog = newDialog()
        val content = column().apply {
            addView(TextView(activity).apply {
                text = item.title
                UiText.preserveRawText(this)
                textSize = 15f
                setThemeTextColor { Palette.text }
            })
        }
        val buttons = actionRow(
            action("取消", onClick = dialog::dismiss),
            action("确认删除", destructive = true) {
                dialog.dismiss()
                if (runCatching { store.remove(item.id) }.isSuccess) {
                    details.dismiss()
                    onChange(null)
                } else {
                    showError(error, "活动删除失败")
                }
            },
        )
        show(dialog, "删除此活动？", content, buttons)
    }

    private fun chooseDate(date: String, onPick: (String) -> Unit) {
        val value = requireNotNull(CampusPublicDay.calendar(date))
        DatePickerDialog(
            activity,
            { _, year, month, day -> onPick("%04d-%02d-%02d".format(Locale.ROOT, year, month + 1, day)) },
            value.get(Calendar.YEAR), value.get(Calendar.MONTH), value.get(Calendar.DAY_OF_MONTH),
        ).apply {
            datePicker.minDate = GregorianCalendar(2000, Calendar.JANUARY, 1).timeInMillis
            datePicker.maxDate = GregorianCalendar(2099, Calendar.DECEMBER, 31).timeInMillis
            show()
            UiText.localizeDialog(this)
        }
    }

    private fun chooseTime(label: String, time: Int, onPick: (Int) -> Unit) {
        TimePickerDialog(
            activity, { _, hour, minute -> onPick(hour * 60 + minute) }, time / 60, time % 60, true,
        ).apply {
            setTitle(activity.uiText(label) + activity.uiText("（北京时间）"))
            show()
            UiText.localizeDialog(this)
        }
    }

    private fun newDialog() = Dialog(activity).apply {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        setCanceledOnTouchOutside(false)
    }

    private fun show(
        dialog: Dialog,
        heading: String,
        content: View,
        buttons: View,
        subtitle: String? = null,
    ) {
        val panel = column().apply {
            isFocusableInTouchMode = true
            background = themedRoundedBackground(activity, { Palette.elevated }, { Palette.border }, radius = 14)
            setPadding(activity.dp(18), activity.dp(16), activity.dp(18), activity.dp(14))
            addView(TextView(activity).apply {
                text = activity.uiText(heading)
                textSize = 19f
                setTypeface(typeface, Typeface.BOLD)
                setThemeTextColor { Palette.text }
                ViewCompat.setAccessibilityHeading(this, true)
            })
            subtitle?.let {
                addView(TextView(activity).apply {
                    text = activity.uiText(it)
                    textSize = 12f
                    setThemeTextColor { Palette.muted }
                })
            }
            addView(ScrollView(activity).apply {
                isVerticalScrollBarEnabled = false
                overScrollMode = View.OVER_SCROLL_NEVER
                addView(content)
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                .apply { topMargin = activity.dp(10) })
            addView(buttons, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { topMargin = activity.dp(10) })
        }
        dialog.setContentView(panel)
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
            WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN)
        panel.requestFocus()
        dialog.show()
        dialog.window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            setGravity(Gravity.CENTER)
            setLayout(minOf(activity.dp(430), activity.resources.displayMetrics.widthPixels - activity.dp(28)),
                WindowManager.LayoutParams.WRAP_CONTENT)
        }
    }

    private fun column() = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }

    private fun label(text: String, target: View? = null) = TextView(activity).apply {
        this.text = activity.uiText(text)
        textSize = 12f
        setThemeTextColor { Palette.muted }
        if (target != null) labelFor = target.id
        setPadding(0, activity.dp(6), 0, activity.dp(3))
    }

    private fun LinearLayout.appendField(name: String, control: View) {
        addView(label(name, control))
        addView(control, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }

    private fun LinearLayout.detailField(name: String, value: String) {
        addView(label(name))
        addView(TextView(activity).apply {
            text = value
            UiText.preserveRawText(this)
            textSize = 14f
            setThemeTextColor { Palette.text }
        })
    }

    private fun timeColumn(name: String, control: View) = column().apply { appendField(name, control) }

    private fun equalColumn() = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)

    private fun input(name: String, value: String, fieldId: Int, multiline: Boolean = false) = EditText(activity).apply {
        id = fieldId
        isSingleLine = !multiline
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or
            if (multiline) InputType.TYPE_TEXT_FLAG_MULTI_LINE else 0
        gravity = Gravity.TOP or Gravity.START
        minLines = if (multiline) 2 else 1
        maxLines = if (multiline) 4 else 1
        hint = activity.uiText(name)
        setText(value)
        UiText.preserveRawText(this)
        textSize = 15f
        setThemeTextColor { Palette.text }
        bindTheme("activity-input-hint") { setHintTextColor(Palette.muted) }
        minimumHeight = activity.dp(42)
        background = themedRoundedBackground(activity, { Palette.surface }, { Palette.border }, radius = 7)
        setPadding(activity.dp(10), activity.dp(9), activity.dp(10), activity.dp(9))
    }

    private fun picker(name: String, value: String, fieldId: Int, onPick: (TextView) -> Unit) =
        control(value, tone = { Palette.primaryText }).apply {
            id = fieldId
            gravity = Gravity.CENTER_VERTICAL or Gravity.START
            ViewCompat.setAccessibilityDelegate(this, object : AccessibilityDelegateCompat() {
                override fun onInitializeAccessibilityNodeInfo(
                    host: View,
                    info: AccessibilityNodeInfoCompat,
                ) {
                    super.onInitializeAccessibilityNodeInfo(host, info)
                    info.contentDescription = activity.uiText(name) + " " + text
                }
            })
            setOnClickListener { onPick(this) }
        }

    private fun errorLabel() = TextView(activity).apply {
        id = R.id.personal_activity_error
        setThemeTextColor { Palette.danger }
        textSize = 13f
        visibility = View.GONE
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        setPadding(0, activity.dp(6), 0, 0)
    }

    private fun showError(view: TextView, key: String) {
        view.text = activity.uiText(key)
        view.visibility = View.VISIBLE
        view.post { view.requestRectangleOnScreen(android.graphics.Rect(0, 0, view.width, view.height)) }
    }

    private fun action(text: String, primary: Boolean = false, destructive: Boolean = false, onClick: () -> Unit) =
        control(activity.uiText(text), fill = {
            when {
                primary -> Palette.primaryFill
                destructive -> Palette.dangerSurface
                else -> Palette.surfaceVariant
            }
        }, tone = {
            when {
                primary -> Palette.onPrimary
                destructive -> Palette.danger
                else -> Palette.primaryText
            }
        }).apply {
            gravity = Gravity.CENTER
            setTypeface(typeface, Typeface.BOLD)
            setOnClickListener {
                activity.performControlHaptic(this)
                onClick()
            }
        }

    private fun actionRow(left: View, right: View) = LinearLayout(activity).apply {
        orientation = LinearLayout.HORIZONTAL
        addView(left, equalColumn())
        addView(right, equalColumn().apply { marginStart = activity.dp(8) })
    }

    private fun control(value: String, fill: () -> Int = { Palette.surface }, tone: () -> Int) = TextView(activity).apply {
        text = value
        textSize = 14f
        setThemeTextColor(tone)
        background = themedRoundedBackground(activity, fill, { Palette.border }, radius = 7)
        minimumHeight = activity.dp(42)
        setPadding(activity.dp(9), activity.dp(5), activity.dp(9), activity.dp(5))
        isClickable = true
        isFocusable = true
    }
}
