package com.nemoyu.wheretostudy.nativeapp

import android.app.AlertDialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import android.text.InputFilter
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast

internal fun Context.timetableShareText(chinese: String, english: String): String =
    if (AppLocale.resolvedLanguage(this) == AppLanguage.SIMPLIFIED_CHINESE ||
        AppLocale.resolvedLanguage(this) == AppLanguage.TRADITIONAL_CHINESE) chinese else english

internal class SharedTimetableUi(
    private val activity: MainActivity,
    private val library: SharedTimetableLibrary,
    private val personalSchedule: () -> ScheduleSnapshot?,
) {
    private fun words(chinese: String, english: String) = activity.timetableShareText(chinese, english)
    private fun message(chinese: String, english: String) =
        Toast.makeText(activity, words(chinese, english), Toast.LENGTH_LONG).show()

    fun showMenu() {
        val choices = arrayOf(
            words("分享整学期", "Share semester"),
            words("选择课程分享", "Share selected courses"),
            words("导入他人课表", "Import a shared timetable"),
            words("管理他人课表", "Manage shared timetables"),
        )
        AlertDialog.Builder(activity).setTitle(words("共享课表", "Share timetables"))
            .setItems(choices) { _, index ->
                when (index) {
                    0 -> export()
                    1 -> selectCourses()
                    2 -> showImport()
                    3 -> showLibrary()
                }
            }
            .setNegativeButton(android.R.string.cancel, null).show()
    }

    private fun selectCourses() {
        val schedule = personalSchedule()
        if (schedule == null) {
            message("请先获取个人课表。", "Fetch your personal timetable first.")
            return
        }
        val names = schedule.courses.filter {
            it.eventKind.isNullOrEmpty() && it.eventDate.isNullOrEmpty() && it.weekNumbers.isNotEmpty()
        }.map(Course::name).distinct().sorted()
        if (names.isEmpty()) {
            message("没有可分享的课程。", "There are no classes to share.")
            return
        }
        val checked = BooleanArray(names.size)
        val dialog = AlertDialog.Builder(activity).setTitle(words("选择课程分享", "Share selected courses"))
            .setMultiChoiceItems(names.toTypedArray(), checked) { _, index, selected -> checked[index] = selected }
            .setPositiveButton(words("继续", "Continue"), null)
            .setNegativeButton(android.R.string.cancel, null).create()
        dialog.setOnShowListener {
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                val selected = names.filterIndexed { index, _ -> checked[index] }.toSet()
                if (selected.isEmpty()) message("请至少选择一门课。", "Select at least one class.")
                else { dialog.dismiss(); export(schedule, selected) }
            }
        }
        dialog.show()
    }

    private fun export(schedule: ScheduleSnapshot? = personalSchedule(), selected: Set<String>? = null) {
        if (schedule == null) {
            message("请先获取个人课表。", "Fetch your personal timetable first.")
            return
        }
        val payload = runCatching {
            SharedTimetableCodec.encode(SharedTimetableCodec.fromPersonalSchedule(schedule, selected))
        }.getOrElse {
            message("课表为空、格式不正确或超出分享上限。", "The timetable is empty, invalid, or exceeds the sharing limit.")
            return
        }
        val choices = arrayOf(words("系统分享", "System sharing"), words("复制文本", "Copy text"), words("显示二维码", "Show QR code"))
        AlertDialog.Builder(activity)
            .setTitle(words("分享课表", "Share timetable"))
            .setItems(choices) { _, index ->
                when (index) {
                    0 -> shareText(payload)
                    1 -> copyText(payload)
                    2 -> showQR(payload)
                }
            }
            .setNegativeButton(android.R.string.cancel, null).show()
    }

    private fun shareText(payload: String) {
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, payload)
        runCatching { activity.startActivity(Intent.createChooser(intent, words("分享课表", "Share timetable"))) }
            .onFailure { message("系统分享暂不可用。", "System sharing is unavailable.") }
    }

    private fun copyText(payload: String) {
        activity.getSystemService(ClipboardManager::class.java)
            ?.setPrimaryClip(ClipData.newPlainText(words("共享课表", "Shared timetable"), payload))
    }

    private fun showQR(payload: String) {
        val bitmap = runCatching { SharedTimetableQr.bitmap(payload) }.getOrElse {
            message("课表太大，无法生成单个二维码。请使用文本分享。", "The timetable is too large for one QR code. Share it as text.")
            return
        }
        val image = ImageView(activity).apply {
            adjustViewBounds = true
            setImageBitmap(bitmap)
            setPadding(activity.dp(12), 0, activity.dp(12), 0)
            contentDescription = words("课表二维码", "Timetable QR code")
        }
        val dialog = AlertDialog.Builder(activity).setTitle(words("课表二维码", "Timetable QR code"))
            .setView(panel(image))
            .setNeutralButton(words("保存图片", "Save image")) { _, _ -> activity.saveSharedTimetableQr(payload) }
            .setPositiveButton(android.R.string.ok, null).create()
        dialog.setOnDismissListener {
            image.setImageDrawable(null)
            bitmap.recycle()
        }
        dialog.show()
    }

    private fun showImport() {
        val input = editor(words("粘贴课表分享文本", "Paste the shared timetable text"), SharedTimetableCodec.maximumBytes, multiline = true)
        val paste = action(words("从剪贴板粘贴", "Paste from clipboard")) {
            val clip = activity.getSystemService(ClipboardManager::class.java)?.primaryClip
            val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text
            if (text.isNullOrBlank() || text.length > SharedTimetableCodec.maximumBytes) {
                message("剪贴板中没有可用的课表文本。", "The clipboard has no usable timetable text.")
            } else input.setText(text)
        }
        val dialog = AlertDialog.Builder(activity)
            .setTitle(words("导入他人课表", "Import a shared timetable"))
            .setView(panel(input, paste))
            .setNeutralButton(words("从图片读取二维码", "Import QR image")) { _, _ -> activity.pickSharedTimetableQr() }
            .setPositiveButton(words("预览", "Preview"), null)
            .setNegativeButton(android.R.string.cancel, null).create()
        dialog.setOnShowListener {
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                if (previewText(input.text.toString())) dialog.dismiss()
            }
        }
        dialog.show()
    }

    fun previewText(payload: String): Boolean {
        val timetable = runCatching { SharedTimetableCodec.decode(payload.trim()) }.getOrElse {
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
        val name = editor(words("课表名称", "Timetable name"), 48)
        val dialog = AlertDialog.Builder(activity)
            .setTitle(words("预览共享课表", "Preview shared timetable"))
            .setView(panel(name, timetableDetails(timetable)))
            .setPositiveButton(words("保存到本机", "Save on this device"), null)
            .setNegativeButton(android.R.string.cancel, null)
            .create()
        dialog.setOnShowListener {
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                val value = name.text.toString().trim()
                if (value.isEmpty() || !SharedTimetableCodec.isValidText(value, required = true)) {
                    name.error = words("请输入有效的课表名称。", "Enter a valid timetable name.")
                    return@setOnClickListener
                }
                runCatching { library.add(value, timetable) }
                    .onSuccess {
                        dialog.dismiss()
                        activity.sharedTimetableDidChange()
                        message("已保存到本机。可在管理他人课表中开启日历显示。", "Saved on this device. Enable calendar visibility in Manage shared timetables.")
                    }
                    .onFailure { error ->
                        when (error) {
                            is DuplicateSharedTimetable -> message("该课表已经导入。", "This timetable is already imported.")
                            is SharedTimetableLibraryFull -> message("已达本机课表上限，请先删除一份。", "Remove a timetable before importing another.")
                            else -> message("无法保存课表。", "Could not save the timetable.")
                        }
                    }
            }
        }
        dialog.show()
        return true
    }

    private fun timetableDetails(timetable: SharedTimetable): TextView = TextView(activity).apply {
        val weekdays = listOf("周一", "周二", "周三", "周四", "周五", "周六", "周日")
        text = buildString {
            append(words("学期开始：", "Term starts ")).append(timetable.start)
            timetable.courses.forEach { course ->
                val slot = AppMetadata.slots[course.firstSlot].start + "–" + AppMetadata.slots[course.lastSlot].end
                append("\n\n").append(course.name).append("\n")
                append(listOf(activity.uiText(weekdays[course.weekday - 1]), slot, course.room, course.teacher)
                    .filter(String::isNotEmpty).joinToString(" · "))
                append("\n").append(words("第 ", "Weeks ")).append(course.weeks.joinToString(", ")).append(words(" 周", ""))
            }
        }
        textSize = 14f
        setThemeTextColor { Palette.text }
        UiText.preserveRawText(this)
    }

    private fun showLibrary() {
        val items = library.snapshot()
        val rows = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            if (items.isEmpty()) addView(TextView(activity).apply {
                text = words("尚未导入他人课表。", "No shared timetables have been imported.")
                setThemeTextColor { Palette.muted }
            })
            items.forEach { item -> addView(libraryRow(item)) }
        }
        AlertDialog.Builder(activity).setTitle(words("管理他人课表", "Manage shared timetables"))
            .setView(panel(rows)).setPositiveButton(android.R.string.ok, null).show()
    }

    private fun LinearLayout.libraryRow(item: StoredSharedTimetable): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(0, activity.dp(8), 0, activity.dp(8))
        addView(TextView(activity).apply {
            text = item.name
            UiText.preserveRawText(this)
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
        })
        addView(TextView(activity).apply {
            text = buildString {
                append(words("学期开始：", "Term starts "))
                append(item.timetable.start)
            }
            setThemeTextColor { Palette.muted }
        })
        addView(Switch(activity).apply {
            text = words("在日历中显示", "Show in calendar")
            setThemeTextColor { Palette.text }
            isChecked = item.visible
            var reverting = false
            setOnCheckedChangeListener { button, checked ->
                if (reverting) return@setOnCheckedChangeListener
                runCatching { library.setVisible(item.id, checked) }
                    .onSuccess { activity.sharedTimetableDidChange() }
                    .onFailure {
                        reverting = true
                        button.isChecked = !checked
                        reverting = false
                        message("无法更新课表。", "Could not update the timetable.")
                    }
            }
        })
        val row = this
        addView(ChipFlowLayout(activity, gapDp = 6).apply {
            addView(action(words("查看课表", "View timetable")) {
                AlertDialog.Builder(activity).setTitle(item.name).setView(panel(timetableDetails(item.timetable)))
                    .setPositiveButton(android.R.string.ok, null).show()
            })
            addView(action(words("删除课表", "Remove timetable")) {
                AlertDialog.Builder(activity).setTitle(words("删除课表", "Remove timetable"))
                    .setMessage(item.name)
                    .setNegativeButton(android.R.string.cancel, null)
                    .setPositiveButton(words("删除", "Remove")) { _, _ ->
                        runCatching { library.remove(item.id) }
                            .onSuccess { this@libraryRow.removeView(row); activity.sharedTimetableDidChange() }
                            .onFailure { message("无法删除课表。", "Could not remove the timetable.") }
                    }.show()
            })
        })
    }

    private fun editor(placeholder: String, limit: Int, multiline: Boolean = false): EditText = EditText(activity).apply {
        hint = placeholder
        filters = arrayOf(InputFilter.LengthFilter(limit))
        inputType = InputType.TYPE_CLASS_TEXT or if (multiline) InputType.TYPE_TEXT_FLAG_MULTI_LINE else 0
        setSingleLine(!multiline)
        if (multiline) { minLines = 3; maxLines = 6; gravity = Gravity.TOP }
        setThemeTextColor { Palette.text }
    }

    private fun action(label: String, click: () -> Unit): TextView = fixedTab(activity, label, click).apply {
        minimumHeight = activity.dp(44)
        setPadding(activity.dp(8), activity.dp(4), activity.dp(8), activity.dp(4))
        background = themedRoundedBackground(activity, { Palette.selectionSurface }, radius = UiMetrics.controlRadiusDp)
    }

    private fun panel(vararg content: View): ScrollView = ScrollView(activity).apply {
        addView(LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(activity.dp(20), activity.dp(4), activity.dp(20), activity.dp(12))
            content.forEach { addView(it, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)) }
        })
    }
}
