package com.nemoyu.wheretostudy.nativeapp

import android.app.AlertDialog
import android.app.Dialog
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import android.widget.TimePicker
import java.util.concurrent.atomic.AtomicBoolean
import java.lang.ref.WeakReference

class SettingsPage internal constructor(
    private val activity: MainActivity,
    private val credentialStore: SecureCredentialStore,
    private val preferences: AppPreferences,
    private val scheduleRepository: ScheduleRepository,
    private val classroomRepository: ClassroomRepository,
    private val availableWidthDp: Int,
    private val usesBottomNavigation: Boolean,
    private val restoredDraft: SettingsPageDraft? = null,
) {
    private val toastHandler = Handler(Looper.getMainLooper())
    private var transientToast: Toast? = null
    private var refreshSchedulePresentation: (() -> Unit)? = null
    private var favoriteCountButton: TextView? = null
    private var updateInfo: UpdateInfoView? = null

    internal fun updateCheckDidChange() { updateInfo?.render() }
    private var scheduleRefreshButton: TextView? = null
    private var accountIdentityReady = false
    private var customURLField: EditText? = null
    private var customSaveButton: TextView? = null
    private lateinit var pageRoot: ScrollView
    private var captureCampus: () -> Int? = { null }
    private var captureAcademicPassword: () -> Boolean = { false }
    private var captureAutomaticTerm: () -> Boolean? = { null }
    private var captureCustomEnabled: () -> Boolean? = { null }
    private var captureReminderOffsets: () -> List<String>? = { null }
    private var pendingLanguageCommit: Runnable? = null
    private var pendingLanguageSource: WeakReference<View>? = null
    private var languagePickerDialog: Dialog? = null
    private var languageRevision = 0
    private var qmplusDetailsExpanded: Boolean? = restoredDraft?.qmplusDetailsExpanded

    internal fun captureDraft(): SettingsPageDraft = SettingsPageDraft(
        if (::pageRoot.isInitialized) captureInputDrafts(pageRoot) else emptyMap(),
        captureCampus(), captureAcademicPassword(), captureAutomaticTerm(), captureCustomEnabled(), captureReminderOffsets(),
        qmplusDetailsExpanded,
    )

    internal fun scheduleDidRefresh() {
        refreshScheduleAction()
        refreshSchedulePresentation?.invoke()
    }

    private fun refreshScheduleAction() {
        scheduleRefreshButton?.let { button ->
            val refreshing = scheduleRepository.isRefreshing
            button.text = activity.uiText(if (refreshing) "正在获取…" else "获取/刷新个人课表")
            button.isEnabled = !refreshing && accountIdentityReady
        }
    }

    internal fun favoriteDeadlinesDidChange() {
        favoriteCountButton?.text = activity.uiText("收藏管理（${preferences.favoriteDeadlines.size}）")
    }

    internal fun customValidationDidComplete(submitted: String, result: Result<CustomDeadlineFeedMetadata>) {
        customSaveButton?.apply { isEnabled = true; text = activity.uiText("校验并保存自定义日程") }
        if (result.isSuccess) customURLField?.takeIf { it.text.toString().trim() == submitted }?.setText(submitted)
    }

    private fun showSavedToast() {
        transientToast?.cancel()
        val toast = Toast.makeText(activity, activity.uiText("设置已保存"), Toast.LENGTH_SHORT)
        transientToast = toast
        toast.show()
        toastHandler.postDelayed({
            if (transientToast === toast) {
                toast.cancel()
                transientToast = null
            }
        }, 1_800L)
    }

    private fun refreshScheduleAutomaticallyAfterSave() {
        scheduleRepository.refreshAutomatically(activity.scheduleCompletionCallback())
        refreshScheduleAction()
    }

    fun build(): ScrollView = ScrollView(activity).apply {
        pageRoot = this
        isFillViewport = true
        clipToPadding = false
        scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
        setThemeBackgroundColor { Palette.background }
        addView(verticalPage(activity).apply {
            if (isCompact) {
                setPadding(activity.dp(20), activity.dp(16), activity.dp(20), activity.dp(88))
                if (!usesBottomNavigation) {
                    setPadding(activity.dp(20), activity.dp(16), activity.dp(20), activity.dp(28))
                }
            }
            addView(if (isCompact) compactSettingsTitle() else pageTitle(activity, "设置"))
            addView(referenceNotice())
            addView(spacer(activity, UiMetrics.sectionSpacingDp))
            if (availableWidthDp >= 760) {
                addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.TOP
                    addView(LinearLayout(activity).apply {
                        orientation = LinearLayout.VERTICAL
                        addView(accountSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(qmplusSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(semesterSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(deletedCoursesSurface())
                    }, LinearLayout.LayoutParams(
                        0,
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        1f,
                    ).apply { marginEnd = activity.dp(8) })
                    addView(LinearLayout(activity).apply {
                        orientation = LinearLayout.VERTICAL
                        addView(notificationSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(informationSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(widgetSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(ColorThemeSettingsView(activity, isCompact, availableWidthDp))
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(appSettingsSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(languageSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(aboutSurface())
                        addView(spacer(activity, UiMetrics.sectionSpacingDp))
                        addView(localDataSurface())
                    }, LinearLayout.LayoutParams(
                        0,
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        2f,
                    ).apply { marginStart = activity.dp(8) })
                })
            } else {
                addView(accountSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(qmplusSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(semesterSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(deletedCoursesSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(notificationSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(informationSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(widgetSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(ColorThemeSettingsView(activity, isCompact, availableWidthDp))
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(appSettingsSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(languageSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(aboutSurface())
                addView(spacer(activity, UiMetrics.sectionSpacingDp))
                addView(localDataSurface())
            }
        })
        restoredDraft?.inputs?.let { drafts ->
            uiDescendants(this).filterIsInstance<EditText>().forEach { field ->
                field.sessionKey()?.let(drafts::get)?.let { draft ->
                    field.setText(draft.text)
                    field.setSelection(draft.selectionStart.coerceIn(0, draft.text.length), draft.selectionEnd.coerceIn(0, draft.text.length))
                }
            }
            postOnAnimation {
                if (isAttachedToWindow) uiDescendants(this).filterIsInstance<EditText>().firstOrNull {
                    it.sessionKey()?.let(drafts::get)?.focused == true
                }?.requestFocus()
            }
        }
    }

    private fun appSettingsSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        tag = "settings.network-assistance"
        addView(sectionTitle(activity, "系统网络辅助", R.drawable.ic_settings_language))
        val toggle = featureSwitch(activity.getString(R.string.cellular_assist_title), preferences.cellularAssistEnabled) {}
            .apply { id = R.id.settings_cellular_assist }
        var restoring = false
        toggle.setOnCheckedChangeListener { button, enabled ->
            if (restoring) return@setOnCheckedChangeListener
            activity.performControlHaptic(button)
            try {
                preferences.cellularAssistEnabled = enabled
            } catch (_: Exception) {
                // The transport's session-off fence is owned by its preference
                // setter; reflect the effective preference without recursing.
                restoring = true
                toggle.isChecked = preferences.cellularAssistEnabled
                restoring = false
                Toast.makeText(activity, activity.getString(R.string.cellular_assist_save_failed), Toast.LENGTH_LONG).show()
            }
        }
        addView(toggle)
        addView(TextView(activity).apply {
            text = activity.getString(R.string.cellular_assist_description)
            textSize = 12f; setThemeTextColor { Palette.muted }; setLineSpacing(0f, 1.1f)
            setPadding(0, activity.dp(7), 0, 0)
        })
    }

    private fun languageSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        id = R.id.settings_language_section
        applyCompactSurfacePadding()
        addView(sectionTitle(activity, "语言", R.drawable.ic_settings_language))
        val languages = AppLanguage.entries
        val current = languages.indexOfFirst { it.code == preferences.languageCode }
            .coerceAtLeast(0)
        val languageControl = settingsActionButton(AppLocale.displayName(activity, languages[current]), false) {}
            .apply {
                id = R.id.settings_language_selector; UiText.preserveRawText(this)
                contentDescription = activity.uiText("语言") + ": " + text
            }
        fun selectLanguage(position: Int, source: View) {
            val selectedLanguage = languages[position]
            cancelPendingLanguageCommit()
            languageControl.text = AppLocale.displayName(activity, selectedLanguage)
            languageControl.contentDescription = activity.uiText("语言") + ": " + languageControl.text
            if (selectedLanguage.code != preferences.languageCode) {
                activity.performControlHaptic(source)
                val revision = languageRevision
                val weakPage = WeakReference(this@SettingsPage)
                val weakActivity = WeakReference(activity)
                val weakSource = WeakReference(source)
                val action = object : Runnable {
                    override fun run() {
                        val page = weakPage.get() ?: return
                        if (page.pendingLanguageCommit !== this || revision != page.languageRevision) return
                        page.pendingLanguageCommit = null
                        val owner = weakActivity.get() ?: return
                        if (weakSource.get()?.isAttachedToWindow == true && owner.isCurrentUiOwner()) owner.updateAppLanguage(selectedLanguage)
                    }
                }
                pendingLanguageCommit = action
                pendingLanguageSource = weakSource
                source.postDelayed(action, SEGMENT_SELECTION_COMMIT_DELAY_MILLIS)
            } else if(activity.languageTransitionPhase() != "idle") {
                activity.updateAppLanguage(selectedLanguage)
            }
        }
        val weakPage = WeakReference(this@SettingsPage)
        languageControl.setOnClickListener { source ->
            if (!source.isAttachedToWindow || !activity.isCurrentUiOwner()) return@setOnClickListener
            activity.performControlHaptic(source)
            languagePickerDialog?.dismiss()
            val selected = languages.indexOfFirst { it.code == preferences.languageCode }.coerceAtLeast(0)
            val dialog = Dialog(activity)
            dialog.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
            val panel = LinearLayout(activity).apply {
                tag = "settings.language.picker"
                orientation = LinearLayout.VERTICAL
                setPadding(activity.dp(16), activity.dp(16), activity.dp(16), activity.dp(16))
                background = themedRoundedBackground(activity, { Palette.surface }, radius = UiMetrics.phoneSurfaceRadiusDp)
                addView(sectionTitle(activity, activity.uiText("语言"), R.drawable.ic_settings_language))
            }
            val options = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
            languages.forEachIndexed { position, language ->
                options.addView(LinearLayout(activity).apply {
                    tag = "settings.language.option.${language.code}"
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    minimumHeight = activity.dp(UiMetrics.controlHeightDp)
                    isSelected = position == selected
                    isClickable = true; isFocusable = true
                    val title = AppLocale.displayName(activity, language)
                    contentDescription = title
                    setPadding(activity.dp(12), activity.dp(6), activity.dp(12), activity.dp(6))
                    background = themedRoundedBackground(activity, {
                        if (isSelected) Palette.selectionSurface else Palette.surface
                    }, radius = UiMetrics.phoneControlRadiusDp)
                    addView(TextView(activity).apply {
                        text = title; textSize = 15f; includeFontPadding = false
                        UiText.preserveRawText(this)
                        textDirection = View.TEXT_DIRECTION_FIRST_STRONG
                        setThemeTextColor { if (position == selected) Palette.primaryText else Palette.text }
                    }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                    addView(TextView(activity).apply {
                        text = if (position == selected) "✓" else ""
                        textSize = 16f; gravity = Gravity.CENTER
                        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                        setThemeTextColor { Palette.primaryText }
                    }, LinearLayout.LayoutParams(activity.dp(24), ViewGroup.LayoutParams.WRAP_CONTENT))
                    setOnClickListener {
                        if (source.isAttachedToWindow && activity.isCurrentUiOwner()) selectLanguage(position, source)
                        dialog.dismiss()
                    }
                }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    if (position > 0) topMargin = activity.dp(4)
                })
            }
            val availableHeight = activity.window.decorView.height.takeIf { it > 0 }
                ?: activity.resources.displayMetrics.heightPixels
            panel.addView(object : ScrollView(activity) {
                override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                    val limit = (availableHeight * .6f).toInt()
                    val height = if (View.MeasureSpec.getMode(heightMeasureSpec) == View.MeasureSpec.UNSPECIFIED)
                        limit else minOf(limit, View.MeasureSpec.getSize(heightMeasureSpec))
                    super.onMeasure(widthMeasureSpec, View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
                }
            }.apply { addView(options) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            panel.addView(settingsActionButton(activity.uiText("取消"), false) {
                dialog.dismiss()
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                topMargin = activity.dp(12)
            })
            dialog.setContentView(panel)
            languagePickerDialog = dialog
            dialog.setOnDismissListener {
                weakPage.get()?.let { page -> if (page.languagePickerDialog === dialog) page.languagePickerDialog = null }
            }
            dialog.show()
            dialog.window?.apply {
                setBackgroundDrawable(android.graphics.drawable.ColorDrawable(Color.TRANSPARENT))
                val width = minOf(activity.dp(360), activity.window.decorView.width - activity.dp(32))
                setLayout(width.coerceAtLeast(activity.dp(160)), ViewGroup.LayoutParams.WRAP_CONTENT)
            }
        }
        languageControl.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) = Unit
            override fun onViewDetachedFromWindow(view: View) {
                weakPage.get()?.let { page -> page.cancelPendingLanguageCommit(); page.languagePickerDialog?.dismiss() }
            }
        })
        addView(languageControl)
        addView(TextView(activity).apply {
            text = "更改语言后将立即重新加载界面。"
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(7), 0, 0)
        })
    }

    private fun qmplusSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        id = R.id.settings_qmplus_section
        applyCompactSurfacePadding()
        val qmHeader = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            addView(sectionTitle(activity, "QMplus", R.drawable.ic_section_check))
            addView(TextView(activity).apply {
                text = activity.uiText("仅适用国院"); textSize = 12f; setThemeTextColor { Palette.muted }
                setPadding(activity.dp(8), 0, 0, activity.dp(12))
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
        addView(qmHeader)
        val notice = TextView(activity).apply {
            text = activity.uiText("登录与同步在后台完成，只在需要验证码或 MFA 时自动显示官方窗口。无法识别的页面会暂停，您可手动继续。"); textSize = 12f
            setThemeTextColor { Palette.muted }; setLineSpacing(0f, 1.1f)
            setPadding(0, 0, 0, activity.dp(10))
        }
        val repository = activity.qmplusState()
        if (qmplusDetailsExpanded == null) qmplusDetailsExpanded = repository.isFeatureEnabled
        var previousEnabled = repository.isFeatureEnabled
        val indicator = android.widget.ImageView(activity).apply {
            setImageResource(R.drawable.ic_chevron_down)
            imageTintList = android.content.res.ColorStateList.valueOf(Palette.muted)
            isClickable = true; isFocusable = true
        }
        qmHeader.addView(indicator, LinearLayout.LayoutParams(activity.dp(UiMetrics.controlHeightDp), activity.dp(UiMetrics.controlHeightDp)))
        var restoringFeatureSwitch = false
        val enabledSwitch = featureSwitch(activity.uiText("启用 QMplus"), repository.isFeatureEnabled) {}
        enabledSwitch.id = R.id.settings_qmplus_enabled
        enabledSwitch.contentDescription = activity.uiText("启用 QMplus")
        enabledSwitch.setOnCheckedChangeListener { button, enabled ->
            if (!restoringFeatureSwitch) {
                activity.performControlHaptic(button)
                activity.setQMplusEnabled(enabled)
                restoringFeatureSwitch = true
                enabledSwitch.isChecked = repository.isFeatureEnabled
                restoringFeatureSwitch = false
            }
        }
        val stateText = TextView(activity).apply { textSize = 13f; setThemeTextColor { Palette.muted } }
        val connect = settingsActionButton(activity.getString(R.string.qmplus_connect), false) { activity.connectQmplus() }
            .apply { id = R.id.settings_qmplus_connect }
        val credentialEditor = QmplusCredentialSettingsEditor(activity)
        val details = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, activity.dp(10), 0, 0)
            addView(notice); addView(stateText); addView(spacer(activity, 10)); addView(connect)
            addView(spacer(activity, 10)); addView(credentialEditor.view())
            addView(spacer(activity, 10))
            addView(TextView(activity).apply {
                text = activity.uiText("QMplus 使用独立的官方网页登录，与北邮教务账号无关。")
                textSize = 12f; setThemeTextColor { Palette.muted }; setLineSpacing(0f, 1.1f)
            })
        }
        val detailViewport = NaturalDisclosureViewport(activity).apply {
            visibility = if (qmplusDetailsExpanded == true) View.VISIBLE else View.GONE
            addView(details, android.widget.FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        var disclosureTarget = qmplusDetailsExpanded == true
        val motion = DisclosureMotionController(this, detailViewport, indicator, onDetached = {
            detailViewport.visibility = if (qmplusDetailsExpanded == true) View.VISIBLE else View.GONE
            detailViewport.layoutParams.height = ViewGroup.LayoutParams.WRAP_CONTENT
            detailViewport.alpha = 1f
            indicator.rotation = if (qmplusDetailsExpanded == true) 180f else 0f
        })
        fun update() {
            restoringFeatureSwitch = true
            enabledSwitch.isChecked = repository.isFeatureEnabled
            restoringFeatureSwitch = false
            // Feature Off must remain available to cancel an in-flight sync.
            enabledSwitch.isEnabled = !repository.isClearingSession
            if (repository.isFeatureEnabled != previousEnabled) {
                previousEnabled = repository.isFeatureEnabled
                qmplusDetailsExpanded = repository.isFeatureEnabled
            }
            val desired = qmplusDetailsExpanded == true
            if (desired != disclosureTarget) {
                disclosureTarget = desired
                motion.animateTo(desired)
            } else if (!motion.isRunning) {
                detailViewport.visibility = if (desired) View.VISIBLE else View.GONE
                indicator.rotation = if (desired) 180f else 0f
            }
            indicator.contentDescription = activity.uiText(if (qmplusDetailsExpanded == true) "已展开" else "已折叠")
            stateText.text = activity.getString(when {
                repository.isClearingSession -> R.string.qmplus_clearing_session
                repository.isLoading -> R.string.qmplus_loading
                repository.snapshot != null -> R.string.qmplus_connected
                else -> R.string.qmplus_not_connected
            })
            connect.isEnabled = repository.isFeatureEnabled && !repository.isLoading && !repository.isSavingLogin && !repository.isClearingSession && repository.connection == null
            connect.text = if (repository.manualContinuationRequired) activity.uiText("手动继续") else activity.getString(R.string.qmplus_connect)
            credentialEditor.update()
        }
        indicator.setOnClickListener {
            qmplusDetailsExpanded = qmplusDetailsExpanded != true
            update()
        }
        update()
        addView(enabledSwitch); addView(detailViewport)
        addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) {
                repository.addObserver(view) { if (view.isAttachedToWindow) update() }
                update()
            }
            override fun onViewDetachedFromWindow(view: View) { repository.removeObserver(view) }
        })
    }

    private fun cancelPendingLanguageCommit() {
        languageRevision++
        pendingLanguageCommit?.let { action -> pendingLanguageSource?.get()?.removeCallbacks(action) }
        pendingLanguageCommit = null
        pendingLanguageSource = null
    }

    private fun deletedCoursesSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        addView(sectionTitle(activity, "已删除课程"))
        addView(TextView(activity).apply {
            text = "管理当前账号、本学期的本地删除记录。恢复后立即重新显示课程。"
            textSize = 12f
            setThemeTextColor { Palette.muted }
        })
        addView(spacer(activity, compactGap))
        addView(TextView(activity).apply {
            text = "管理已删除课程"
            textSize = 14f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.primary }
            background = themedRoundedBackground(activity, { Palette.selectionSurface }, radius = 8)
            isClickable = true
            isFocusable = true
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, activity.dp(44))
            applyPhoneButtonStyle()
            setOnClickListener {
                activity.performControlHaptic(it)
                showDeletedCourses(it)
            }
        })
    }

    private fun showDeletedCourses(source: View) {
        if (!isCourseDialogOwnerValid(source)) return
        val loading = AlertDialog.Builder(activity)
            .setTitle(activity.uiText("已删除课程"))
            .setMessage(activity.uiText("正在获取…"))
            .setNegativeButton(activity.uiText("取消"), null)
            .create()
        source.isEnabled = false
        val active = bindCourseDialogOwner(loading, source) { source.isEnabled = true }
        loading.show()
        UiText.localizeDialog(loading)
        val weakPage = WeakReference(this)
        val weakSource = WeakReference(source)
        val weakLoading = WeakReference(loading)
        scheduleRepository.loadDeletedCourses(active::get) { result ->
            val page = weakPage.get() ?: return@loadDeletedCourses
            val anchor = weakSource.get() ?: return@loadDeletedCourses
            val dialog = weakLoading.get() ?: return@loadDeletedCourses
            if (!page.isCourseDialogOwnerValid(anchor) || !dialog.isShowing) return@loadDeletedCourses
            dialog.dismiss()
            result.onSuccess { records -> page.showDeletedCourseRecords(records, anchor) }
                .onFailure(page::showCourseDeletionError)
        }
    }

    private fun showDeletedCourseRecords(records: List<CourseDeletion>, source: View) {
        if (!isCourseDialogOwnerValid(source)) return
        if (records.isEmpty()) {
            val empty = AlertDialog.Builder(activity)
                .setTitle(activity.uiText("已删除课程"))
                .setMessage(activity.uiText("当前账号、本学期暂无课程删除记录"))
                .setPositiveButton(activity.uiText("完成"), null)
                .create()
            bindCourseDialogOwner(empty, source)
            empty.show()
            UiText.localizeDialog(empty)
            return
        }
        val labels = records.map { record ->
            val scope = if (record.scope == CourseDeletionScope.WHOLE_COURSE) {
                activity.uiText("本学期整门课程")
            } else {
                "${record.date} · ${(record.startSlot ?: 0) + 1}-${(record.endSlot ?: 0) + 1} " + activity.uiText("节次")
            }
            "${record.courseName}\n${record.teacher} · $scope"
        }
        val list = AlertDialog.Builder(activity)
            .setTitle(activity.uiText("已删除课程"))
            .setItems(labels.toTypedArray()) { shown, index ->
                if (!isCourseDialogOwnerValid(source)) {
                    shown.dismiss()
                    return@setItems
                }
                val record = records[index]
                val confirmation = AlertDialog.Builder(activity)
                    .setTitle(activity.uiText("恢复课程"))
                    .setMessage(labels[index] + "\n\n" + activity.uiText("将移除此条删除记录；其他删除记录仍然有效。"))
                    .setNegativeButton(activity.uiText("取消"), null)
                    .setPositiveButton(activity.uiText("恢复"), null)
                    .create()
                val active = bindCourseDialogOwner(confirmation, source)
                val weakPage = WeakReference(this)
                val weakSource = WeakReference(source)
                val weakConfirmation = WeakReference(confirmation)
                confirmation.setOnShowListener {
                    val restore = confirmation.getButton(AlertDialog.BUTTON_POSITIVE)
                    restore.setOnClickListener restoreClick@ {
                        if (!active.get() || !isCourseDialogOwnerValid(source)) {
                            confirmation.dismiss()
                            return@restoreClick
                        }
                        restore.isEnabled = false
                        restore.text = activity.uiText("正在恢复…")
                        confirmation.getButton(AlertDialog.BUTTON_NEGATIVE).isEnabled = false
                        confirmation.setCancelable(false)
                        scheduleRepository.restoreCourseAsync(record.id, active::get) { result ->
                            val page = weakPage.get() ?: return@restoreCourseAsync
                            val anchor = weakSource.get() ?: return@restoreCourseAsync
                            val dialog = weakConfirmation.get() ?: return@restoreCourseAsync
                            if (!page.isCourseDialogOwnerValid(anchor) || !dialog.isShowing) return@restoreCourseAsync
                            result.onSuccess {
                                dialog.dismiss()
                                page.activity.personalScheduleWasEdited()
                                Toast.makeText(page.activity, page.activity.uiText("课程删除记录已恢复"), Toast.LENGTH_SHORT).show()
                            }.onFailure { error ->
                                dialog.getButton(AlertDialog.BUTTON_POSITIVE).apply {
                                    isEnabled = true; text = page.activity.uiText("恢复")
                                }
                                dialog.getButton(AlertDialog.BUTTON_NEGATIVE).isEnabled = true
                                dialog.setCancelable(true)
                                page.showCourseDeletionError(error)
                            }
                        }
                    }
                }
                confirmation.show()
                UiText.localizeDialog(confirmation)
            }
            .setNegativeButton(activity.uiText("取消"), null)
            .create()
        bindCourseDialogOwner(list, source)
        list.show()
        UiText.localizeDialog(list)
    }

    private fun isCourseDialogOwnerValid(source: View): Boolean =
        source.isAttachedToWindow && !activity.isFinishing && !activity.isDestroyed

    private fun bindCourseDialogOwner(dialog: AlertDialog, source: View, onDismiss: () -> Unit = {}): AtomicBoolean {
        val active = AtomicBoolean(isCourseDialogOwnerValid(source))
        val listener = object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(view: View) = Unit
            override fun onViewDetachedFromWindow(view: View) {
                active.set(false)
                dialog.dismiss()
            }
        }
        source.addOnAttachStateChangeListener(listener)
        dialog.setOnDismissListener {
            active.set(false)
            source.removeOnAttachStateChangeListener(listener)
            onDismiss()
        }
        return active
    }

    private fun showCourseDeletionError(error: Throwable) {
        Toast.makeText(activity, activity.uiText(error.message ?: "无法读取或保存课程删除记录"), Toast.LENGTH_LONG).show()
    }

    private fun accountSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        val savedIdentity = credentialStore.cachedIdentity()
        accountIdentityReady = savedIdentity != null
        var accountSaveButton: TextView? = null
        var persistedAccount = savedIdentity?.account.orEmpty()
        var hasPersistedPassword = savedIdentity?.hasPassword == true
        var hasPersistedCloudPassword = savedIdentity?.hasTeachingCloudPassword == true
        var useAcademicPassword = restoredDraft?.useAcademicPassword ?: false
        captureAcademicPassword = { useAcademicPassword }
        addView(sectionTitle(activity, "个人账户", R.drawable.ic_settings_account))
        val account = field("教务账号", persistedAccount, false)
        val accountIdentityRestore = AccountIdentityRestorePolicy(account.text.toString())
        var applyingLoadedIdentity = false
        val password = field("教务密码", "", true)
        val cloudPassword = field("教学云平台密码（可选）", "", true)
        val cloudPasswordStatus = TextView(activity).apply {
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(activity.dp(2), activity.dp(7), activity.dp(2), 0)
        }
        val passwordStatus = TextView(activity).apply {
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(activity.dp(2), activity.dp(7), activity.dp(2), 0)
        }
        fun updatePasswordStatus() {
            val preservesSavedPassword = hasPersistedPassword &&
                persistedAccount == account.text.toString().trim()
            passwordStatus.text = if (preservesSavedPassword) {
                activity.uiText("密码已安全保存，留空保持不变")
            } else if (hasPersistedPassword && account.text.toString().trim().isNotEmpty()) {
                activity.uiText("更换账号时请输入新密码")
            } else {
                ""
            }
            passwordStatus.visibility = if (passwordStatus.text.isEmpty()) View.GONE else View.VISIBLE
            cloudPasswordStatus.text = activity.uiText(when {
                cloudPassword.text.isNotEmpty() -> "保存后使用独立教学云平台密码获取作业 DDL"
                useAcademicPassword -> "保存后使用教务密码获取作业 DDL"
                hasPersistedCloudPassword && persistedAccount == account.text.toString().trim() ->
                    "教学云平台密码已安全保存，留空保持不变"
                else -> ""
            })
            cloudPasswordStatus.visibility =
                if (cloudPasswordStatus.text.isEmpty()) View.GONE else View.VISIBLE
        }
        account.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(value: CharSequence?, start: Int, count: Int, after: Int) = Unit

            override fun onTextChanged(value: CharSequence?, start: Int, before: Int, count: Int) {
                accountIdentityRestore.onTextChanged(value?.toString().orEmpty(), applyingLoadedIdentity)
                updatePasswordStatus()
            }

            override fun afterTextChanged(value: Editable?) = Unit
        })
        cloudPassword.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(value: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(value: CharSequence?, start: Int, before: Int, count: Int) {
                if (!value.isNullOrEmpty()) useAcademicPassword = false
                updatePasswordStatus()
            }
            override fun afterTextChanged(value: Editable?) = Unit
        })
        updatePasswordStatus()
        class AccountIdentityListener : View.OnAttachStateChangeListener {
            private var attachedView = WeakReference<View>(null)
            fun isAttached(): Boolean = attachedView.get()?.isAttachedToWindow == true
            fun applyIdentity(identity: CredentialIdentity?) {
                if (!isAttached()) return
                persistedAccount = identity?.account.orEmpty()
                hasPersistedPassword = identity?.hasPassword == true
                hasPersistedCloudPassword = identity?.hasTeachingCloudPassword == true
                val hasDraft = account.sessionKey()?.let { restoredDraft?.inputs?.containsKey(it) } == true
                if (accountIdentityRestore.shouldReplaceText(
                        account.text.toString(), persistedAccount, hasDraft,
                    )) {
                    applyingLoadedIdentity = true
                    try {
                        account.setText(persistedAccount)
                    } finally {
                        applyingLoadedIdentity = false
                    }
                }
                accountIdentityReady = true
                accountSaveButton?.isEnabled = true
                refreshScheduleAction()
                updatePasswordStatus()
            }
            override fun onViewAttachedToWindow(view: View) {
                attachedView = WeakReference(view)
                val weakListener = WeakReference(this)
                scheduleRepository.loadCredentialIdentity({ weakListener.get()?.isAttached() == true }) { result ->
                    result.onSuccess { identity -> weakListener.get()?.applyIdentity(identity) }
                }
            }
            override fun onViewDetachedFromWindow(view: View) { attachedView.clear() }
        }
        addOnAttachStateChangeListener(AccountIdentityListener())
        addView(account)
        addView(spacer(activity, compactGap))
        addView(password)
        addView(passwordStatus)
        addView(TextView(activity).apply {
            text = "用于移动教务登录和查询课表、成绩及考试安排；可能与统一身份认证密码不同。部分账号的初始密码可能是八位出生日期（YYYYMMDD），请以本人实际设置为准。"
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(activity.dp(2), activity.dp(5), activity.dp(2), 0)
        })
        addView(spacer(activity, compactGap))
        addView(cloudPassword)
        addView(cloudPasswordStatus)
        addView(TextView(activity).apply {
            text = "用于课程作业 DDL 查询，通常是统一身份认证密码；未单独设置时使用教务密码。已保存的独立密码留空不变；修改后请保存设置。"
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(activity.dp(2), activity.dp(5), activity.dp(2), activity.dp(8))
        })
        addView(TextView(activity).apply {
            text = "改用教务密码"
            textSize = 13f
            setThemeTextColor { Palette.primaryText }
            gravity = Gravity.CENTER
            minHeight = activity.dp(controlHeight)
            setPadding(activity.dp(12), 0, activity.dp(12), 0)
            background = themedRoundedBackground(activity, { Palette.surfaceVariant },
                { Palette.border }, radius = 8)
            val iconSize = activity.dp(16)
            val icon = activity.getDrawable(R.drawable.ic_refresh)?.mutate()?.apply {
                setBounds(0, 0, iconSize, iconSize)
            }
            setCompoundDrawablesRelative(icon, null, null, null)
            compoundDrawablePadding = activity.dp(6)
            bindTheme("passwordActionIcon") {
                compoundDrawableTintList = android.content.res.ColorStateList.valueOf(Palette.primaryText)
            }
            contentDescription = activity.uiText("改用教务密码")
            isClickable = true
            isFocusable = true
            setOnClickListener {
                activity.performControlHaptic(it)
                cloudPassword.text.clear()
                useAcademicPassword = true
                updatePasswordStatus()
            }
        })
        addView(spacer(activity, if (isCompact) 10 else 16))
        addView(TextView(activity).apply {
            text = "默认校区"
            textSize = 13f
            setThemeTextColor { Palette.muted }
            setPadding(0, 0, 0, activity.dp(if (isCompact) 5 else 7))
        })
        val campusLabels = AppMetadata.campuses.map { activity.uiText(it.name) }
        var selectedCampusIndex = restoredDraft?.campusIndex ?: AppMetadata.campuses
            .indexOfFirst { it.id == preferences.campusID }
            .coerceAtLeast(0)
        captureCampus = { selectedCampusIndex }
        val campus = segmentedControl(
            labels = campusLabels,
            initialIndex = selectedCampusIndex,
            viewID = R.id.settings_campus_selector,
        ) { position, source ->
            activity.performControlHaptic(source)
            selectedCampusIndex = position
        }
        addView(campus)
        addView(spacer(activity, if (isCompact) 12 else 18))
        fun saveSettings(): Result<Credentials> {
            var credentialTransactionStarted = false
            val result = runCatching {
                val savedCredentials = credentialStore.load()
                val credentials = CredentialUpdateLogic.resolve(
                    saved = savedCredentials,
                    requestedAccount = account.text.toString(),
                    enteredPassword = password.text.toString(),
                    enteredTeachingCloudPassword = cloudPassword.text.toString(),
                    useAcademicPassword = useAcademicPassword,
                )
                val accountChanged = CredentialUpdateLogic.changesAccount(
                    savedCredentials,
                    credentials,
                )
                val credentialsChanged = CredentialUpdateLogic.changesStoredFields(savedCredentials, credentials)
                val persist: () -> Credentials = {
                    credentials.also {
                        credentialStore.save(credentials)
                        if (credentialsChanged) {
                            activity.clearAcademicGrades()
                            activity.clearCalendarAssignmentData()
                        }
                        preferences.campusID = AppMetadata.campuses[selectedCampusIndex].id
                    }
                }
                if (accountChanged) {
                    credentialTransactionStarted = true
                    activity.clearCalendarAssignmentData()
                    check(DailyClassroomRefreshScheduler.cancel(activity)) {
                        "无法可靠撤销旧账号的空教室后台刷新，设置未保存。"
                    }
                    check(activity.clearDailyCourseNotificationsForAccountChange()) {
                        "无法可靠撤销旧账号的课程提醒，设置未保存。"
                    }
                    LocalDataCoordinator.clear {
                        scheduleRepository.clearLocalDataCoordinated(clearCourseDeletions = false)
                        classroomRepository.clearLocalDataCoordinated()
                        persist()
                    }
                } else {
                    credentialTransactionStarted = true
                    if (credentialsChanged) {
                        LocalDataCoordinator.clear {
                            scheduleRepository.invalidatePendingCredentialRequests()
                            persist()
                        }
                    } else {
                        val generation = LocalDataCoordinator.snapshot()
                        LocalDataCoordinator.withCurrent(generation, persist)
                    }
                }
                check(DailyClassroomRefreshScheduler.ensureScheduled(activity)) {
                    "无法更新空教室后台刷新任务。"
                }
                credentials
            }
            if (result.isFailure && credentialTransactionStarted &&
                !DailyClassroomRefreshScheduler.cancel(activity)
            ) {
                return Result.failure(
                    IllegalStateException(
                        "账号设置失败，且无法可靠撤销空教室后台刷新。",
                        result.exceptionOrNull(),
                    ),
                )
            }
            return result
        }
        fun applySavedCredentials(credentials: Credentials) {
            persistedAccount = credentials.account
            hasPersistedPassword = credentials.password.isNotEmpty()
            hasPersistedCloudPassword = !credentials.teachingCloudPassword.isNullOrEmpty()
            useAcademicPassword = false
            password.text.clear()
            cloudPassword.text.clear()
            updatePasswordStatus()
        }

        addView(TextView(activity).apply {
            text = "保存设置"
            accountSaveButton = this
            isEnabled = accountIdentityReady
            textSize = 15f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.onPrimary }
            setTypeface(typeface, Typeface.BOLD)
            background = themedRoundedBackground(
                activity, { Palette.primaryFill },
                radius = 6)
            isClickable = true
            isFocusable = true
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(UiMetrics.controlHeightDp),
            )
            applyPhoneButtonStyle(primary = true)
            setOnClickListener {
                if (!accountIdentityReady) return@setOnClickListener
                activity.performControlHaptic(it)
                saveSettings().onSuccess { credentials ->
                    applySavedCredentials(credentials)
                    showSavedToast()
                    refreshScheduleAutomaticallyAfterSave()
                }.onFailure { error ->
                    Toast.makeText(
                        activity,
                        activity.uiText(error.message ?: "无法安全保存账户信息"),
                        Toast.LENGTH_LONG,
                    ).show()
                }
            }
        })
        addView(spacer(activity, compactGap))
        addView(TextView(activity).apply {
            text = activity.uiText(if (scheduleRepository.isRefreshing) "正在获取…" else "获取/刷新个人课表")
            scheduleRefreshButton = this
            isEnabled = !scheduleRepository.isRefreshing && accountIdentityReady
            textSize = 15f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.primaryText }
            setTypeface(typeface, Typeface.BOLD)
            background = themedRoundedBackground(
                activity, { Palette.surface }, { Palette.primary },
                radius = 6)
            isClickable = true
            isFocusable = true
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(UiMetrics.controlHeightDp),
            )
            applyPhoneButtonStyle()
            setOnClickListener {
                if (!accountIdentityReady) return@setOnClickListener
                activity.performControlHaptic(it)
                val button = it as TextView
                if (scheduleRepository.isRefreshing) {
                    refreshScheduleAction()
                    return@setOnClickListener
                }
                val saveResult = saveSettings()
                if (saveResult.isFailure) {
                    Toast.makeText(
                        activity,
                        activity.uiText(
                            saveResult.exceptionOrNull()?.message ?: "无法安全保存账户信息",
                        ),
                        Toast.LENGTH_LONG,
                    ).show()
                    return@setOnClickListener
                }
                applySavedCredentials(saveResult.getOrThrow())
                button.text = activity.uiText("正在获取…")
                button.isEnabled = false
                scheduleRepository.refresh(activity.scheduleCompletionCallback(userRequested = true))
            }
        })
        addView(TextView(activity).apply {
            text = activity.getString(R.string.credential_security_note)
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(if (isCompact) 8 else 12), 0, 0)
        })
        addView(TextView(activity).apply {
            text = activity.getString(R.string.account_privacy_notice)
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setLineSpacing(0f, 1.1f)
            setPadding(0, activity.dp(if (isCompact) 8 else 12), 0, activity.dp(8))
        })
        addView(settingsLinkButton(activity.getString(R.string.view_full_privacy_policy)) {
            showPrivacyPolicy()
        }.apply {
            id = R.id.account_privacy_policy_button
            contentDescription = activity.getString(R.string.view_full_privacy_policy)
        })
    }

    private fun semesterSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        addView(sectionTitle(activity, "学期设置", R.drawable.ic_nav_calendar))
        val termID = field("学期编号", preferences.termID, false)
        val termStartDate = field("第一周周一（YYYY-MM-DD）", preferences.termStartDate, false)
        var displayedTermID = termID.text.toString()
        var displayedStartDate = termStartDate.text.toString()
        val autoDetect = Switch(activity).apply {
            text = "自动检测当前学期"
            textSize = 15f
            setThemeTextColor { Palette.text }
            isChecked = restoredDraft?.automaticTerm ?: preferences.automaticTermDetectionEnabled
            minHeight = activity.dp(UiMetrics.controlHeightDp)
            setPadding(0, 0, 0, 0)
            applyPhoneSwitchStyle()
        }
        captureAutomaticTerm = { autoDetect.isChecked }
        refreshSchedulePresentation = {
            // A repository publication updates automatic/pristine fields only;
            // unsaved manual input and focused editors remain owned by this page.
            if (autoDetect.isChecked && !termID.hasFocus() && termID.text.toString() == displayedTermID) {
                displayedTermID = preferences.termID
                if (termID.text.toString() != displayedTermID) termID.setText(displayedTermID)
            }
            if (autoDetect.isChecked && !termStartDate.hasFocus() && termStartDate.text.toString() == displayedStartDate) {
                displayedStartDate = preferences.termStartDate
                if (termStartDate.text.toString() != displayedStartDate) termStartDate.setText(displayedStartDate)
            }
        }
        fun updateManualFields() {
            val enabled = !autoDetect.isChecked
            termID.isEnabled = enabled
            termStartDate.isEnabled = enabled
            termID.alpha = if (enabled) 1f else 0.62f
            termStartDate.alpha = if (enabled) 1f else 0.62f
        }
        addView(autoDetect)
        addView(spacer(activity, compactGap))
        addView(termID)
        addView(spacer(activity, compactGap))
        addView(termStartDate)
        addView(TextView(activity).apply {
            text = if (autoDetect.isChecked) {
                "启动或获取/刷新课表后，会自动应用教务返回的学期与开学日期。"
            } else {
                "关闭自动检测后，将使用手动填写的学期信息。"
            }
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(8), 0, activity.dp(if (isCompact) 8 else 12))
            autoDetect.setOnCheckedChangeListener { button, checked ->
                activity.performControlHaptic(button)
                updateManualFields()
                text = activity.uiText(if (checked) {
                    "启动或获取/刷新课表后，会自动应用教务返回的学期与开学日期。"
                } else {
                    "关闭自动检测后，将使用手动填写的学期信息。"
                })
            }
        })
        updateManualFields()
        addView(settingsActionButton("保存学期设置", primary = false) {
            runCatching {
                if (autoDetect.isChecked) {
                    val resolved = scheduleRepository.automaticTermForCurrentLaunch()
                    preferences.termID = resolved.termId
                    preferences.termStartDate = resolved.termStartDate
                } else {
                    val resolvedTermID = SettingsInputLogic.resolveTermID(
                        termID.text.toString(),
                    )
                    val resolvedStartDate = SettingsInputLogic.resolveTermStartDate(
                        termStartDate.text.toString(),
                    )
                    preferences.termID = resolvedTermID
                    preferences.termStartDate = resolvedStartDate
                }
                preferences.automaticTermDetectionEnabled = autoDetect.isChecked
            }.onSuccess {
                if (autoDetect.isChecked) {
                    termID.setText(preferences.termID)
                    termStartDate.setText(preferences.termStartDate)
                }
                displayedTermID = termID.text.toString()
                displayedStartDate = termStartDate.text.toString()
                showSavedToast()
                activity.reconcileDailyCourseNotifications()
                if (autoDetect.isChecked) {
                    refreshScheduleAutomaticallyAfterSave()
                }
            }.onFailure { error ->
                Toast.makeText(
                    activity,
                    activity.uiText(error.message ?: "无法保存学期设置"),
                    Toast.LENGTH_LONG,
                ).show()
            }
        })
    }

    private fun notificationSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        addView(sectionTitle(activity, "课程提醒", R.drawable.ic_settings_notification))
        addView(Switch(activity).apply {
            id = R.id.settings_daily_course_notification_toggle
            text = activity.getString(R.string.daily_course_notification_toggle)
            textSize = 15f
            setThemeTextColor { Palette.text }
            isChecked = preferences.dailyCourseNotificationsEnabled
            minHeight = activity.dp(UiMetrics.controlHeightDp)
            setPadding(0, 0, 0, 0)
            applyPhoneSwitchStyle()
            setOnClickListener {
                activity.performControlHaptic(it)
                val requested = isChecked
                isEnabled = false
                activity.setDailyCourseNotificationsEnabled(requested) { enabled ->
                    isChecked = enabled
                    isEnabled = true
                    val message = when {
                        enabled -> "每日课程摘要已开启"
                        requested -> "通知权限未开启，无法启用课程摘要"
                        else -> "每日课程摘要已关闭"
                    }
                    Toast.makeText(activity, activity.uiText(message), Toast.LENGTH_SHORT).show()
                }
            }
        })
        val timeButton = settingsActionButton("", primary = false) { }.apply {
            id = R.id.settings_daily_course_notification_time
            if (isCompact) {
                gravity = Gravity.START or Gravity.CENTER_VERTICAL
                setTypeface(typeface, Typeface.NORMAL)
                setCompoundDrawablesRelativeWithIntrinsicBounds(R.drawable.ic_section_clock, 0, 0, 0)
                compoundDrawablePadding = activity.dp(8)
                bindTheme("compoundDrawableTintList") {
                    compoundDrawableTintList = android.content.res.ColorStateList.valueOf(Palette.primaryText)
                }
                (layoutParams as LinearLayout.LayoutParams).apply {
                    topMargin = activity.dp(8)
                    bottomMargin = activity.dp(6)
                }
            }
        }
        fun updateTimeLabel() {
            timeButton.text = activity.getString(
                R.string.daily_course_notification_time_format,
                DailyCourseSummaryLogic.formattedTime(preferences.dailyCourseNotificationMinutes),
            )
        }
        timeButton.setOnClickListener {
            activity.performControlHaptic(it)
            val minutes = preferences.dailyCourseNotificationMinutes
            val picker = TimePicker(activity).apply {
                id = R.id.settings_daily_course_notification_time_picker
                setIs24HourView(true)
                hour = minutes / 60
                minute = minutes % 60
            }
            AlertDialog.Builder(activity)
                .setTitle(R.string.daily_course_notification_time_title)
                .setView(picker)
                .setNegativeButton(android.R.string.cancel, null)
                .setPositiveButton(android.R.string.ok) { _, _ ->
                    picker.clearFocus()
                    val success = DailyCourseSummaryScheduler.updateTime(activity, picker.hour * 60 + picker.minute)
                    updateTimeLabel()
                    if (!success) Toast.makeText(activity,
                        activity.getString(R.string.daily_course_notification_time_error), Toast.LENGTH_LONG).show()
                }
                .showLocalized()
        }
        updateTimeLabel()
        addView(timeButton)
        addView(TextView(activity).apply {
            text = activity.getString(R.string.daily_course_notification_description)
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(4), 0, 0)
        })
        addView(spacer(activity, UiMetrics.sectionSpacingDp))
        addView(Switch(activity).apply {
            id = R.id.settings_course_reminder_toggle
            text = activity.getString(R.string.course_reminder_toggle)
            textSize = 15f
            setThemeTextColor { Palette.text }
            isChecked = preferences.courseRemindersEnabled
            minHeight = activity.dp(UiMetrics.controlHeightDp)
            setPadding(0, 0, 0, 0)
            applyPhoneSwitchStyle()
            setOnClickListener {
                activity.performControlHaptic(it)
                val requested = isChecked
                isEnabled = false
                activity.setCourseRemindersEnabled(requested) { enabled ->
                    isChecked = enabled
                    isEnabled = true
                    if (requested && !enabled) Toast.makeText(activity,
                        activity.getString(R.string.course_reminder_enable_error), Toast.LENGTH_LONG).show()
                }
            }
        })
        val values = (restoredDraft?.reminderOffsets ?: preferences.courseReminderOffsets.map(Int::toString)).toMutableList()
        captureReminderOffsets = { values.toList() }
        val countLabel = TextView(activity).apply {
            id = R.id.settings_course_reminder_count
            textSize = 13f
            setThemeTextColor { Palette.muted }
        }
        addView(countLabel)
        val rows = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        addView(rows)
        val addButton = settingsActionButton(activity.getString(R.string.course_reminder_add), false) { }
            .apply { id = R.id.settings_course_reminder_add }
        lateinit var renderRows: () -> Unit
        renderRows = {
            rows.removeAllViews()
            countLabel.text = activity.getString(R.string.course_reminder_count, values.size)
            values.forEachIndexed { index, value ->
                rows.addView(LinearLayout(activity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = activity.dp(6) }
                    addView(TextView(activity).apply {
                        text = activity.getString(R.string.course_reminder_lead_label, index + 1)
                        textSize = 13f
                        setThemeTextColor { Palette.text }
                        setPadding(0, 0, activity.dp(6), 0)
                    })
                    addView(field("1–1440", value, secure = false).apply {
                        tag = "course-reminder-offset-$index"
                        contentDescription = activity.getString(R.string.course_reminder_offset_accessibility, index + 1)
                        inputType = InputType.TYPE_CLASS_NUMBER
                        layoutParams = LinearLayout.LayoutParams(0, activity.dp(UiMetrics.controlHeightDp), 1f)
                        addTextChangedListener(object : TextWatcher {
                            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) { values[index] = s.toString() }
                            override fun afterTextChanged(s: Editable?) = Unit
                        })
                    })
                    addView(TextView(activity).apply {
                        text = activity.getString(R.string.course_reminder_minutes)
                        textSize = 13f
                        setThemeTextColor { Palette.muted }
                        setPadding(activity.dp(6), 0, activity.dp(6), 0)
                    })
                    addView(settingsActionButton("−", false) {
                        values.removeAt(index)
                        renderRows()
                    }.apply {
                        tag = "course-reminder-remove-$index"
                        contentDescription = activity.getString(R.string.course_reminder_remove, index + 1)
                        isEnabled = values.size > 1
                        alpha = if (isEnabled) 1f else 0.4f
                        layoutParams = LinearLayout.LayoutParams(activity.dp(UiMetrics.controlHeightDp), activity.dp(UiMetrics.controlHeightDp))
                    })
                })
            }
            addButton.isEnabled = values.size < CourseReminderPlanning.maximumReminders
            addButton.alpha = if (addButton.isEnabled) 1f else 0.4f
        }
        addButton.setOnClickListener {
            activity.performControlHaptic(it)
            val next = listOf(5, 10, 15, 30, 60).firstOrNull { value -> value.toString() !in values } ?: 10
            values.add(next.toString())
            renderRows()
        }
        renderRows()
        addView(spacer(activity, 8))
        addView(addButton)
        addView(spacer(activity, 8))
        addView(settingsActionButton(activity.getString(R.string.course_reminder_save), false) {
            runCatching {
                val normalized = CourseReminderPlanning.parseInput(values)
                check(CourseReminderScheduler.updateOffsets(activity, normalized))
                values.clear()
                values.addAll(normalized.map(Int::toString))
                renderRows()
            }.onSuccess { showSavedToast() }.onFailure {
                Toast.makeText(activity, activity.getString(R.string.course_reminder_input_error), Toast.LENGTH_LONG).show()
            }
        }.apply { id = R.id.settings_course_reminder_save })
        addView(TextView(activity).apply {
            id = R.id.settings_course_reminder_delivery_status
            text = activity.getString(if (CourseReminderScheduler.hasExactAccess(activity))
                R.string.course_reminder_exact_description else R.string.course_reminder_inexact_description)
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(8), 0, 0)
        })
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            activity.packageManager.getPackageInfo(activity.packageName, android.content.pm.PackageManager.GET_PERMISSIONS)
                .requestedPermissions.orEmpty().contains(android.Manifest.permission.SCHEDULE_EXACT_ALARM)) {
            addView(spacer(activity, 8))
            addView(settingsActionButton(activity.getString(R.string.course_reminder_exact_access), false) {
                runCatching {
                    activity.startActivity(Intent(android.provider.Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                        Uri.parse("package:${activity.packageName}")))
                }.onFailure {
                    Toast.makeText(activity, activity.getString(R.string.course_reminder_exact_access_error), Toast.LENGTH_LONG).show()
                }
            }.apply { id = R.id.settings_course_reminder_exact_access })
        }
    }

    private fun widgetSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        addView(sectionTitle(activity, "桌面小组件", R.drawable.ic_nav_classroom))

        val previewContent = TodayCourseWidgetLogic.previewContent()
        val previewFrame = FrameLayout(activity).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = activity.dp(8) }
        }
        val preview = LayoutInflater.from(activity).inflate(
            R.layout.widget_today_course, previewFrame, false,
        ).apply {
            isClickable = false
            isFocusable = false
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        }
        previewFrame.addView(preview)
        var previewCapacity = 3
        fun updatePreview() {
            // Match the three WidgetKit preview families without stretching the card across tablets.
            val maxWidth = activity.dp(if (previewCapacity == 2) 174 else 360)
            val width = minOf(maxWidth, previewFrame.width.takeIf { it > 0 } ?: maxWidth)
            val height = if (previewCapacity == 3) maxOf(activity.dp(160), (width / 2.12f).toInt()) else width
            preview.layoutParams = FrameLayout.LayoutParams(width, height, Gravity.CENTER_HORIZONTAL)
            TodayCourseWidgetPreviewBinder.bind(
                root = preview,
                content = previewContent,
                showsLocation = preferences.widgetShowsLocation,
                showsTeacher = preferences.widgetShowsTeacher,
                rowLimit = minOf(previewCapacity, preferences.widgetCourseLimit),
            )
        }
        previewFrame.addOnLayoutChangeListener { _, left, _, right, _, oldLeft, _, oldRight, _ ->
            if (right - left != oldRight - oldLeft) updatePreview()
        }

        addView(Switch(activity).apply {
            text = "显示课程地点"
            textSize = 15f
            setThemeTextColor { Palette.text }
            isChecked = preferences.widgetShowsLocation
            minHeight = activity.dp(UiMetrics.controlHeightDp)
            setPadding(0, 0, 0, 0)
            applyPhoneSwitchStyle()
            setOnCheckedChangeListener { button, checked ->
                activity.performControlHaptic(button)
                preferences.widgetShowsLocation = checked
                TodayCourseWidgetProvider.refresh(activity)
                updatePreview()
            }
        })
        addView(Switch(activity).apply {
            text = "显示任课教师"
            textSize = 15f
            setThemeTextColor { Palette.text }
            isChecked = preferences.widgetShowsTeacher
            minHeight = activity.dp(UiMetrics.controlHeightDp)
            setPadding(0, 0, 0, 0)
            applyPhoneSwitchStyle()
            setOnCheckedChangeListener { button, checked ->
                activity.performControlHaptic(button)
                preferences.widgetShowsTeacher = checked
                TodayCourseWidgetProvider.refresh(activity)
                updatePreview()
            }
        })
        addView(TextView(activity).apply {
            text = "最多显示课程"
            textSize = 13f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(8), 0, activity.dp(5))
        })
        addView(segmentedControl(
            labels = (1..6).map(Int::toString),
            initialIndex = preferences.widgetCourseLimit - 1,
            viewID = R.id.settings_widget_course_limit_selector,
        ) { position, source ->
            val limit = position + 1
            if (limit != preferences.widgetCourseLimit) {
                activity.performControlHaptic(source)
                preferences.widgetCourseLimit = limit
                TodayCourseWidgetProvider.refresh(activity)
                updatePreview()
            }
        })

        addView(View(activity).apply {
            setThemeBackgroundColor { Palette.border }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, activity.dp(1)).apply {
            topMargin = activity.dp(14)
            bottomMargin = activity.dp(12)
        })
        addView(TextView(activity).apply {
            text = "样式预览 · 示例内容"
            textSize = 14f
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
        })
        val previewLabels = listOf("小号", "中号", "大号").map(activity::uiText)
        val previewCapacities = listOf(2, 3, 6)
        addView(segmentedControl(
            labels = previewLabels,
            initialIndex = 1,
            viewID = R.id.settings_widget_preview_size_selector,
        ) { position, source ->
            val capacity = previewCapacities[position]
            if (capacity != previewCapacity) {
                activity.performControlHaptic(source)
                previewCapacity = capacity
                updatePreview()
            }
        }.apply {
            (layoutParams as LinearLayout.LayoutParams).topMargin = activity.dp(7)
        })
        updatePreview()
        addView(previewFrame)
        addView(TextView(activity).apply {
            text = activity.getString(R.string.widget_preview_description)
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(8), 0, 0)
        })
    }

    private fun informationSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        addView(sectionTitle(activity, "日期详情与生活信息", R.drawable.ic_section_summary))
        addView(featureSwitch("校区天气", preferences.weatherEnabled) {
            preferences.weatherEnabled = it
        })
        addView(featureSwitch("黄历与宜忌", preferences.almanacEnabled) {
            preferences.almanacEnabled = it
        })
        addView(View(activity).apply { setThemeBackgroundColor { Palette.border } },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, activity.dp(1)).apply {
                topMargin = activity.dp(8)
                bottomMargin = activity.dp(8)
            })
        addView(deadlineLegendRow(
            label = "课程作业 DDL",
            rowID = R.id.settings_assignment_deadline_legend_row,
            dotID = R.id.settings_assignment_deadline_legend_dot,
            color = Palette.assignment,
        ))
        addView(featureSwitchLegendRow(
            label = "学科竞赛 DDL",
            checked = preferences.competitionDeadlinesEnabled,
            switchID = R.id.settings_competition_deadlines_switch,
            dotID = R.id.settings_competition_deadlines_dot,
            color = Palette.publicDeadline,
        ) {
            preferences.competitionDeadlinesEnabled = it
            if (it) activity.prewarmPublicDeadlinesIfEnabled()
        })
        addView(featureSwitchLegendRow(
            label = "学术会议 DDL",
            checked = preferences.conferenceDeadlinesEnabled,
            switchID = R.id.settings_conference_deadlines_switch,
            dotID = R.id.settings_conference_deadlines_dot,
            color = Palette.conferenceDeadline,
        ) {
            preferences.conferenceDeadlinesEnabled = it
            if (it) activity.prewarmPublicDeadlinesIfEnabled()
        })
        addView(featureSwitchLegendRow(
            label = "校内竞赛通知",
            checked = preferences.schoolContestNoticesEnabled,
            switchID = R.id.settings_school_contest_notices_switch,
            dotID = R.id.settings_school_contest_notices_dot,
            color = Palette.schoolNotice,
        ) {
            preferences.schoolContestNoticesEnabled = it
            if (it) activity.prewarmPublicDeadlinesIfEnabled()
        })
        addView(featureSwitchLegendRow(
            label = "夏令营 DDL",
            checked = preferences.summerCampDeadlinesEnabled,
            switchID = R.id.settings_summer_camp_deadlines_switch,
            dotID = R.id.settings_summer_camp_deadlines_dot,
            color = Palette.summerCampDeadline,
        ) {
            preferences.summerCampDeadlinesEnabled = it
            if (it) activity.prewarmPublicDeadlinesIfEnabled()
        })
        addView(featureSwitchLegendRow(
            label = "黑客松 DDL",
            checked = preferences.hackathonDeadlinesEnabled,
            switchID = R.id.settings_hackathon_deadlines_switch,
            dotID = R.id.settings_hackathon_deadlines_dot,
            color = Palette.hackathonDeadline,
        ) {
            preferences.hackathonDeadlinesEnabled = it
            if (it) activity.prewarmPublicDeadlinesIfEnabled()
        })
        addView(View(activity).apply { setThemeBackgroundColor { Palette.border } },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, activity.dp(1)).apply {
                topMargin = activity.dp(10)
                bottomMargin = activity.dp(8)
            })
        val customRow = featureSwitchLegendRow(
            label = "自定义日程源",
            checked = restoredDraft?.customEnabled ?: preferences.customDeadlinesEnabled,
            switchID = R.id.settings_custom_deadlines_switch,
            dotID = R.id.settings_custom_deadlines_dot,
            color = Palette.customDeadline,
        ) { }
        val customEnabled = customRow.findViewById<Switch>(R.id.settings_custom_deadlines_switch)
        captureCustomEnabled = { customEnabled.isChecked }
        addView(customRow)
        val customURL = field("自定义日程 HTTPS JSON 地址", preferences.customDeadlinesURL, false).apply {
            id = R.id.settings_custom_deadlines_url
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        }
        customURLField = customURL
        addView(customURL)
        addView(TextView(activity).apply {
            text = "只发送无凭据 GET；拒绝重定向、本机及私有/保留 IP，响应上限 2 MiB。"
            textSize = 11f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(5), 0, activity.dp(7))
        })
        lateinit var saveCustomButton: TextView
        saveCustomButton = settingsActionButton("校验并保存自定义日程", primary = false) {
            val normalized = customURL.text.toString().trim()
            if (normalized.isEmpty()) {
                if (customEnabled.isChecked) {
                    Toast.makeText(
                        activity,
                        activity.uiText("请先填写自定义日程 HTTPS 地址。"),
                        Toast.LENGTH_LONG,
                    ).show()
                } else {
                    preferences.customDeadlinesEnabled = false
                    preferences.customDeadlinesURL = ""
                    activity.reloadDeadlineSettings()
                    showSavedToast()
                }
                return@settingsActionButton
            }
            val validated = runCatching {
                CustomDeadlineFeedURLValidator.validatedURI(normalized).toString()
            }.getOrElse { error ->
                Toast.makeText(
                    activity,
                    activity.uiText(error.message ?: "自定义日程地址格式不正确。"),
                    Toast.LENGTH_LONG,
                ).show()
                return@settingsActionButton
            }
            saveCustomButton.isEnabled = false
            saveCustomButton.text = activity.uiText("正在校验自定义日程…")
            activity.validateAndSaveCustomDeadlineFeed(validated, customEnabled.isChecked)
        }.apply { id = R.id.settings_custom_deadlines_save }
        customSaveButton = saveCustomButton
        if (activity.isCustomValidationPending()) {
            saveCustomButton.isEnabled = false
            saveCustomButton.text = activity.uiText("正在校验自定义日程…")
        }
        addView(saveCustomButton)
        addView(spacer(activity, compactGap))
        addView(settingsLinkButton(
            "收藏管理（${preferences.favoriteDeadlines.size}）",
        ) { activity.openFavoriteManagement() }.apply {
            id = R.id.settings_favorite_deadlines_button
            favoriteCountButton = this
        })
        addView(TextView(activity).apply {
            text = "天气、黄历和 DDL 来自第三方公开服务；已收藏日程会保存完整快照，来源关闭、失败或删除后仍会显示，直到取消收藏。"
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setPadding(0, activity.dp(6), 0, 0)
        })
    }

    private fun referenceNotice(): TextView = TextView(activity).apply {
        text = "显示数据仅供参考，请以实际情况为准。\n" +
            "Displayed data is for reference only; please rely on the actual official information."
        textSize = 13f
        setThemeTextColor { Palette.muted }
        background = themedRoundedBackground(activity, { Palette.surfaceVariant }, radius = 9)
        setPadding(activity.dp(12), activity.dp(10), activity.dp(12), activity.dp(10))
        contentDescription = text
    }

    private fun featureSwitch(
        label: String,
        checked: Boolean,
        save: (Boolean) -> Unit,
    ): Switch = Switch(activity).apply {
        text = label
        textSize = 15f
        setThemeTextColor { Palette.text }
        isChecked = checked
        minHeight = activity.dp(UiMetrics.controlHeightDp)
        setPadding(0, 0, 0, 0)
        applyPhoneSwitchStyle()
        setOnCheckedChangeListener { button, enabled ->
            activity.performControlHaptic(button)
            save(enabled)
        }
    }

    /**
     * Native counterpart of the segmented Pickers used by the Apple clients.
     * The selected thumb slides between real, fully clickable regions; this is
     * reserved for multi-value choices, while Boolean preferences remain
     * platform Switches with their built-in thumb animation.
     */
    private fun segmentedControl(
        labels: List<String>,
        initialIndex: Int,
        viewID: Int,
        onSelected: (Int, View) -> Unit,
    ): FrameLayout {
        require(labels.isNotEmpty())
        var selectedIndex = initialIndex.coerceIn(labels.indices)
        val control = FrameLayout(activity).apply {
            id = viewID
            background = themedRoundedBackground(
                activity, { Palette.surfaceVariant }, { if (isCompact) Color.TRANSPARENT else Palette.border },
                radius = if (isCompact) UiMetrics.phoneControlRadiusDp else 9)
            clipChildren = false
            clipToPadding = false
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                if (isCompact) ViewGroup.LayoutParams.WRAP_CONTENT else activity.dp(UiMetrics.controlHeightDp),
            )
            minimumHeight = activity.dp(controlHeight)
        }
        val thumbInset = activity.dp(3)
        val thumb = View(activity).apply {
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            background = themedRoundedBackground(
                activity, { if (isCompact) Palette.segmentedSelection else Palette.primaryFill },
                radius = if (isCompact) UiMetrics.phoneControlRadiusDp - 2 else 7)
        }
        control.addView(
            thumb,
            FrameLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT).apply {
                setMargins(thumbInset, thumbInset, thumbInset, thumbInset)
            },
        )
        val row = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(thumbInset, 0, thumbInset, 0)
        }
        labels.forEachIndexed { index, label ->
            row.addView(
                TextView(activity).apply {
                    text = label
                    textSize = if (labels.size >= 5) 12f else 13f
                    gravity = Gravity.CENTER
                    includeFontPadding = false
                    maxLines = 2
                    minimumHeight = activity.dp(controlHeight)
                    if (isCompact) setPadding(activity.dp(4), activity.dp(10), activity.dp(4), activity.dp(10))
                    setThemeTextColor { if (isCompact || index != selectedIndex) Palette.text else Palette.onPrimary }
                    setTypeface(
                        typeface,
                        if (index == selectedIndex) Typeface.BOLD else Typeface.NORMAL,
                    )
                    isSelected = index == selectedIndex
                    isClickable = true
                    isFocusable = true
                    contentDescription = label
                    setOnClickListener { source ->
                        if (index == selectedIndex) return@setOnClickListener
                        selectedIndex = index
                        repeat(row.childCount) { tabIndex ->
                            val tab = row.getChildAt(tabIndex) as TextView
                            val selected = tabIndex == selectedIndex
                            tab.isSelected = selected
                            tab.setThemeTextColor { if (isCompact || !selected) Palette.text else Palette.onPrimary }
                            tab.setTypeface(
                                Typeface.DEFAULT,
                                if (selected) Typeface.BOLD else Typeface.NORMAL,
                            )
                            tab.animate().cancel()
                            tab.alpha = if (selected) 0.72f else 1f
                            tab.animate()
                                .alpha(1f)
                                .setDuration(SEGMENT_ANIMATION_DURATION_MILLIS)
                                .start()
                        }
                        moveSegmentThumb(
                            control,
                            thumb,
                            selectedIndex,
                            labels.size,
                            animate = true,
                        )
                        onSelected(index, source)
                    }
                },
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f),
            )
        }
        control.addView(
            row,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                if (isCompact) ViewGroup.LayoutParams.WRAP_CONTENT else ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        control.post {
            moveSegmentThumb(control, thumb, selectedIndex, labels.size, animate = false)
        }
        return control
    }

    private fun moveSegmentThumb(
        control: FrameLayout,
        thumb: View,
        selectedIndex: Int,
        itemCount: Int,
        animate: Boolean,
    ) {
        if (control.width <= 0 || itemCount <= 0) return
        val inset = activity.dp(3)
        val segmentWidth = ((control.width - inset * 2) / itemCount).coerceAtLeast(1)
        thumb.layoutParams = (thumb.layoutParams as FrameLayout.LayoutParams).apply {
            width = segmentWidth
        }
        // The thumb's layout margin already contributes the leading inset.
        val targetX = (selectedIndex * segmentWidth).toFloat()
        thumb.animate().cancel()
        if (animate) {
            thumb.animate()
                .translationX(targetX)
                .setDuration(SEGMENT_ANIMATION_DURATION_MILLIS)
                .start()
        } else {
            thumb.translationX = targetX
        }
    }

    private fun deadlineLegendRow(
        label: String,
        rowID: Int,
        dotID: Int,
        color: Int,
    ): LinearLayout = LinearLayout(activity).apply {
        id = rowID
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        isClickable = false
        isFocusable = false
        minimumHeight = activity.dp(controlHeight)
        addView(deadlineLegendLabel(label, dotID, color), LinearLayout.LayoutParams(
            0,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            1f,
        ))
    }

    private fun featureSwitchLegendRow(
        label: String,
        checked: Boolean,
        switchID: Int,
        dotID: Int,
        color: Int,
        save: (Boolean) -> Unit,
    ): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = activity.dp(controlHeight)
        addView(deadlineLegendLabel(label, dotID, color), LinearLayout.LayoutParams(
            0,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            1f,
        ))
        addView(featureSwitch(label, checked, save).apply {
            id = switchID
            text = ""
            contentDescription = activity.uiText(label)
        }, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        ))
    }

    private fun deadlineLegendLabel(label: String, dotID: Int, color: Int): LinearLayout =
        LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(TextView(activity).apply {
                text = label
                textSize = 15f
                setThemeTextColor { Palette.text }
                includeFontPadding = false
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(deadlineLegendDot(label, dotID, color))
            setPadding(0, activity.dp(6), activity.dp(8), activity.dp(6))
        }

    private fun deadlineLegendDot(label: String, dotID: Int, color: Int): View =
        View(activity).apply {
            id = dotID
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(color)
            }
            contentDescription = "$label 图例颜色"
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
            layoutParams = LinearLayout.LayoutParams(activity.dp(10), activity.dp(10)).apply {
                marginStart = activity.dp(8)
            }
        }

    private fun settingsActionButton(
        label: String,
        primary: Boolean,
        onClick: () -> Unit,
    ): TextView = TextView(activity).apply {
        text = label
        textSize = 15f
        gravity = Gravity.CENTER
        setThemeTextColor { if (primary) Palette.onPrimary else Palette.primaryText }
        setTypeface(typeface, Typeface.BOLD)
        background = themedRoundedBackground(
            activity, { if (primary) Palette.primaryFill else Palette.surface }, { if (primary) Palette.primaryFill else Palette.primary },
            radius = 6)
        isClickable = true
        isFocusable = true
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            activity.dp(UiMetrics.controlHeightDp),
        )
        applyPhoneButtonStyle(primary = primary)
        setOnClickListener {
            activity.performControlHaptic(it)
            onClick()
        }
    }

    private fun localDataSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        id = R.id.settings_local_data_section
        applyCompactSurfacePadding()
        addView(sectionTitle(activity, "本地数据", R.drawable.ic_settings_storage))
        addView(TextView(activity).apply {
            text = "个人课表、空教室缓存、节假日缓存、账号与偏好均只保存在本机。"
            textSize = 12f
            setThemeTextColor { Palette.muted }
            setLineSpacing(0f, 1.1f)
            setPadding(0, 0, 0, activity.dp(if (isCompact) 8 else 12))
        })
        addView(TextView(activity).apply {
            text = "清除本地数据"
            textSize = 15f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.danger }
            setTypeface(typeface, Typeface.BOLD)
            background = themedRoundedBackground(
                activity, { Palette.dangerSurface }, { Palette.dangerBorder },
                radius = 6)
            isClickable = true
            isFocusable = true
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(UiMetrics.controlHeightDp),
            )
            applyPhoneButtonStyle(destructive = true)
            setOnClickListener {
                activity.performControlHaptic(it)
                AlertDialog.Builder(activity)
                    .setTitle("清除全部本地数据？")
                    .setMessage(activity.uiText("将删除保存的账号、密码、个人课表、空教室缓存、自定义日程地址、收藏和设置。此操作无法撤销。") +
                        "\n" + activity.uiText("已导入的好友课表也会删除。") + "\n" + activity.uiText("个人活动也会删除。"))
                    .setNegativeButton("取消") { _, _ -> activity.performControlHaptic() }
                    .setPositiveButton("确认清除") { _, _ ->
                        activity.performControlHaptic()
                        val result = activity.clearAllLocalData()
                        val message = if (result.failedItems.isEmpty() && result.pendingItems.isNotEmpty()) {
                            activity.getString(R.string.qmplus_local_data_clear_pending)
                        } else if (result.isComplete) {
                            "本地数据已清除"
                        } else {
                            "已清除其余本地数据；未能清除：${result.failedItems.joinToString("、")}" +
                                if (result.pendingItems.isNotEmpty()) "\n" + activity.getString(R.string.qmplus_clearing_session) else ""
                        }
                        Toast.makeText(
                            activity,
                            activity.uiText(message),
                            if (result.isComplete) Toast.LENGTH_SHORT else Toast.LENGTH_LONG,
                        ).show()
                    }
                    .showLocalized()
            }
        })
    }

    private fun aboutSurface(): LinearLayout = surface(activity, showsBorder = false).apply {
        applyCompactSurfacePadding()
        id = R.id.settings_about_section
        addView(sectionTitle(activity, "关于本应用", R.drawable.ic_settings_info))
        addView(TextView(activity).apply {
            text = "Where To Study  ${BuildConfig.VERSION_NAME}\n北邮课表与空教室查询的独立非官方客户端，不由北京邮电大学运营。"
            textSize = 13f
            setThemeTextColor { Palette.muted }
            setLineSpacing(0f, 1.12f)
            setPadding(0, 0, 0, activity.dp(if (isCompact) 8 else 12))
        })
        addView(featureSwitch("自动检查更新", activity.updates.automatic) {
            activity.updates.setAutomatic(it)
        }.apply { id = R.id.settings_update_auto })
        addView(TextView(activity).apply {
            text = activity.uiText("每天自动检查一次，仅获取公开版本信息。")
            textSize = 13f
            setThemeTextColor { Palette.muted }
        })
        addView(UpdateInfoView(activity, activity.updates).also { updateInfo = it })
        addView(spacer(activity, compactGap))
        addView(settingsLinkButton(APP_FILING_LABEL) {
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(APP_FILING_URL)))
        }.apply { id = R.id.settings_app_filing_link })
        addView(spacer(activity, compactGap))
        addView(settingsLinkButton("GitHub 项目主页") {
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(PROJECT_URL)))
        }.apply { id = R.id.settings_github_link })
        addView(spacer(activity, compactGap))
        addView(TextView(activity).apply {
            id = R.id.privacy_policy_button
            text = "隐私说明"
            textSize = 15f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.primaryText }
            setTypeface(typeface, Typeface.BOLD)
            background = themedRoundedBackground(
                activity, { Palette.surface }, { Palette.border },
                radius = 6)
            isClickable = true
            isFocusable = true
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(UiMetrics.controlHeightDp),
            )
            applyPhoneButtonStyle()
            setOnClickListener {
                activity.performControlHaptic(it)
                showPrivacyPolicy()
            }
        })
    }

    private fun field(hintText: String, value: String, secure: Boolean): EditText = EditText(activity).apply {
        tag = "settings.field/$hintText"
        hint = hintText
        setText(value)
        textSize = 15f
        setThemeTextColor { Palette.text }
        bindTheme("hint") { setHintTextColor(Palette.muted) }
        isSingleLine = true
        inputType = if (secure) {
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        } else {
            InputType.TYPE_CLASS_TEXT
        }
        if (secure) isSaveEnabled = false
        if (secure && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            setAutofillHints(null)
        }
        background = themedRoundedBackground(
            activity, { if (Palette.selection.preset == "default") Palette.surface else Palette.surfaceVariant }, { Palette.border },
            radius = 6)
        setPadding(activity.dp(13), 0, activity.dp(13), 0)
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            activity.dp(UiMetrics.controlHeightDp),
        )
        if (isCompact) {
            background = themedRoundedBackground(
                activity,
                { if (Palette.selection.preset == "default") Palette.background else Palette.surfaceVariant },
                radius = UiMetrics.phoneControlRadiusDp,
            )
            minHeight = activity.dp(controlHeight)
            setPadding(activity.dp(13), 0, activity.dp(13), 0)
            layoutParams.height = ViewGroup.LayoutParams.WRAP_CONTENT
        }
    }

    private fun settingsLinkButton(label: String, onClick: () -> Unit): TextView =
        TextView(activity).apply {
            text = label
            textSize = 15f
            gravity = Gravity.CENTER
            setThemeTextColor { Palette.primaryText }
            setTypeface(typeface, Typeface.BOLD)
            background = themedRoundedBackground(
                activity, { Palette.surface }, { Palette.border },
                radius = 6)
            isClickable = true
            isFocusable = true
            minHeight = activity.dp(UiMetrics.controlHeightDp)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                activity.dp(UiMetrics.controlHeightDp),
            )
            applyPhoneButtonStyle()
            setOnClickListener {
                activity.performControlHaptic(it)
                onClick()
            }
        }

    private fun compactSettingsTitle(): LinearLayout = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(0, 0, 0, activity.dp(12))
        addView(TextView(activity).apply {
            text = activity.getString(R.string.planner_eyebrow)
            textSize = 11f
            setThemeTextColor { Palette.muted }
            setTypeface(typeface, Typeface.BOLD)
            includeFontPadding = false
        })
        addView(TextView(activity).apply {
            text = "设置"
            textSize = UiMetrics.phonePageTitleSizeSp
            setThemeTextColor { Palette.text }
            setTypeface(typeface, Typeface.BOLD)
            includeFontPadding = false
            setPadding(0, activity.dp(3), 0, 0)
        })
    }

    private fun LinearLayout.applyCompactSurfacePadding() {
        if (isCompact) {
            background = themedRoundedBackground(activity, { Palette.surface }, radius = UiMetrics.phoneSurfaceRadiusDp)
        }
        // The 16dp inset remains aligned with SwiftUI Surface on every width.
    }

    private fun TextView.applyPhoneButtonStyle(primary: Boolean = false, destructive: Boolean = false) {
        if (!isCompact) return
        minimumHeight = activity.dp(controlHeight)
        includeFontPadding = false
        setPadding(activity.dp(12), 0, activity.dp(12), 0)
        layoutParams.height = ViewGroup.LayoutParams.WRAP_CONTENT
        background = themedRoundedBackground(
            activity,
            { when {
                destructive -> Palette.dangerSurface
                primary -> Palette.primaryFill
                else -> Palette.selectionSurface
            } },
            radius = UiMetrics.phoneControlRadiusDp,
        )
    }

    private fun Switch.applyPhoneSwitchStyle() {
        if (!isCompact) return
        minHeight = activity.dp(controlHeight)
        minWidth = activity.dp(controlHeight)
        switchPadding = activity.dp(12)
        setPadding(0, 0, 0, 0)
    }

    private fun showPrivacyPolicy() {
        val content = LinearLayout(activity).apply {
            id = R.id.privacy_policy_content
            orientation = LinearLayout.VERTICAL
            setThemeBackgroundColor { Palette.surface }
            setPadding(
                activity.dp(20),
                activity.dp(18),
                activity.dp(20),
                activity.dp(18),
            )
            addView(TextView(activity).apply {
                text = "隐私声明 / Privacy Policy"
                textSize = 24f
                setThemeTextColor { Palette.text }
                setTypeface(typeface, Typeface.BOLD)
            })
            addView(TextView(activity).apply {
                text = "生效日期 / Effective date: 2026-10-05"
                textSize = 13f
                setThemeTextColor { Palette.muted }
                setPadding(0, activity.dp(4), 0, activity.dp(14))
            })
            addView(privacyParagraph(
                "Where To Study 是用于查看北京邮电大学个人课表、空教室及相关学习信息的独立非官方客户端，不由学校运营，也不代表学校官方立场。\n\n" +
                    "Where To Study is an independent, unofficial client for BUPT schedules, empty classrooms, and related study information. It is not operated by or affiliated with BUPT.",
            ))
            privacySections().forEach { (title, body) ->
                addView(privacySection(title, body))
            }
            addView(TextView(activity).apply {
                id = R.id.privacy_github_link
                text = "在 GitHub 查看完整声明 / Full policy on GitHub ↗"
                textSize = 15f
                gravity = Gravity.CENTER
                setThemeTextColor { Palette.primaryText }
                setTypeface(typeface, Typeface.BOLD)
                background = themedRoundedBackground(
                    activity, { Palette.surface }, { Palette.border },
                    radius = 6)
                isClickable = true
                isFocusable = true
                contentDescription = "在 GitHub 查看完整隐私声明"
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    activity.dp(UiMetrics.controlHeightDp),
                ).apply {
                    topMargin = activity.dp(18)
                }
                setOnClickListener {
                    activity.performControlHaptic(it)
                    activity.startActivity(
                        Intent(
                            Intent.ACTION_VIEW,
                            Uri.parse(PrivacyConsentStore.PRIVACY_POLICY_URL),
                        ),
                    )
                }
            })
        }
        val scroll = ScrollView(activity).apply {
            isFillViewport = true
            scrollBarStyle = View.SCROLLBARS_INSIDE_OVERLAY
            setThemeBackgroundColor { Palette.surface }
            addView(content)
        }
        AlertDialog.Builder(activity)
            .setView(scroll)
            .setNegativeButton("关闭") { _, _ -> activity.performControlHaptic() }
            .showLocalized()
    }

    private fun privacySection(title: String, body: String): LinearLayout =
        LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, activity.dp(16), 0, 0)
            addView(TextView(activity).apply {
                text = title
                textSize = 16f
                setThemeTextColor { Palette.text }
                setTypeface(typeface, Typeface.BOLD)
            })
            addView(privacyParagraph(body).apply {
                setPadding(0, activity.dp(6), 0, 0)
            })
        }

    private fun privacyParagraph(body: String): TextView = TextView(activity).apply {
        text = when (AppLocale.resolvedLanguage(activity)) {
            AppLanguage.ENGLISH -> body.substringAfter("\n\n", body)
            AppLanguage.SIMPLIFIED_CHINESE -> body
            else -> if (body.startsWith("QMplus 与北邮教务账号独立。") ||
                body.startsWith("服务时间与其它日期空教室预测") || body.startsWith("默认在启动或返回前台时") ||
                body.startsWith("学号和密码保存在操作系统的受保护凭据存储中。")) body
                else activity.uiText(body.substringBefore("\n\n"))
        }
        // This disclosure already carries its current translation. Generic
        // prefix fallbacks must not replace it with an older policy paragraph.
        UiText.preserveRawText(this)
        textSize = 14f
        setThemeTextColor { Palette.muted }
        setLineSpacing(0f, 1.15f)
    }

    private fun privacySections(): List<Pair<String, String>> = listOf(
        "账户与教务请求 / Account and academic requests" to
            ("学号和密码保存在操作系统的受保护凭据存储中。保存有效凭据且开启自动学期检测后，启动时会自动刷新一次个人课表，用于校验学期号和第一周周一。你主动请求课表、空教室或作业时也会按对应用途通过 HTTPS 使用凭据。个人课表请求发送到 jwglweixin.bupt.edu.cn。当天空教室在已保存有效教务凭据时优先请求该教务接口。未保存凭据或教务请求失败时，向 https://where-to-study.cn/api/classrooms 发送匿名 HTTPS 请求，不附带查询参数、账号、密码、令牌或 Cookie。平台允许时可能自动刷新当天空教室。维护者无法读取凭据，设置接口也不会返回密码。\n\n" +
                "Credentials stay in protected OS storage. With valid saved credentials and automatic term detection enabled, the app refreshes the personal schedule once at launch to verify the term identifier and first Monday. Credentials are also used over HTTPS for schedules, classrooms, or assignments you request. Personal schedule requests go to jwglweixin.bupt.edu.cn. If academic credentials are saved, requests for today’s classrooms try the university endpoint first. Without credentials, or if the university request fails, the app sends an anonymous HTTPS request to https://where-to-study.cn/api/classrooms with no query parameters, account, password, token, or cookies. Supported platforms may refresh today’s classrooms automatically. The maintainer cannot read credentials, and settings APIs never return a password."),
        "本地数据 / Local data" to
            ("课表、空教室、校区、学期、开关、自定义日程地址和最多 500 条收藏快照保存在设备上；课程小组件只读取本地课表。课程删除记录按账号和学期隔离，仅影响本机有效课表，可在设置中恢复。“清除本地数据”会一并移除这些内容。\n\n" +
                "Schedules, classroom results, campus, term, switches, the custom feed URL, and up to 500 favorite snapshots stay locally. Course widgets read only the local schedule. Course deletions are isolated by account and term, affect only the effective timetable on this device, and can be restored in Settings. Clear local data removes all of these items."),
        "节假日数据 / Holiday data" to
            ("应用通过 unpkg 按年自动更新 holiday-calendar 的中国节假日和调休数据。请求仅含 CN 和年份。Android 已获日历读取权限时，优先采用系统中国节假日日历中明确的休息日和补班日，缺失日期由年度数据补充。日历内容仅在本机处理。\n\n" +
                "The app automatically updates China’s public holiday and adjusted workday data by year from holiday-calendar via unpkg. Requests contain only CN and the year. If calendar read access is already granted on Android, the app gives priority to days off and make-up workdays explicitly marked in the system’s Chinese holiday calendar. The annual data fills any missing dates. Calendar contents are processed only on the device."),
        "课表分享 / Schedule sharing" to
            ("课表分享只包含你选中的本人普通课程，包括课程名、教师、地点、学期起始日期、周次和节次。混选考试、作业截止或自定义日程时，仅发送日期、时间、类型和标题的文字清单，并过滤链接及控制字符。好友课表不能二次分享。文本与二维码为明文，发送前请核对内容。仅在你主动粘贴或导入时读取分享内容。预览确认后，好友课表独立保存在本机，可单独删除，也会随清除本地数据一起移除。\n\n" +
                "Timetable sharing includes only your selected classes, including names, teachers, locations, term start, weeks and periods. Selections containing exams, assignment deadlines or custom events are shared only as text with dates, times, types and titles; links and control characters are removed. Friends’ timetables cannot be reshared. Text and QR codes are readable by recipients. Check the contents before sending. Shared data is read only when you paste or import it. After you confirm the preview, the schedule is stored separately on this device. Delete it individually or clear local data to remove it."),
        "服务时间与空教室预测 / Service hours and classroom forecasts" to
            ("服务时间与其它日期空教室预测通过 HTTPS 从 where-to-study.cn 的公开接口获取。服务时间的校区、分类、搜索和日期筛选在本机进行。预测请求的查询参数仅包含你选定的校区和日期。个人课表只在本机参与筛选，查询不会上传账号、密码或个人课表。营业状态根据常规时段和北京时间当前时刻估算，空教室预测根据历史样本生成，两者均仅供参考。\n\n" +
                "Service hours and classroom forecasts for other dates come from public HTTPS endpoints on where-to-study.cn. Campus, category, search, and date filters for service hours run on your device. A forecast request includes only the selected campus and date as query parameters. Personal schedules are used locally for filtering. These queries do not upload account details, passwords, or personal schedules. Estimated opening status uses standard hours and the current Beijing time. Classroom forecasts use historical observations. Both are for reference only."),
        "版本检查 / Update checks" to
            ("默认在启动或返回前台时通过 HTTPS 向 where-to-study.cn 匿名查询公开正式版本，每 24 小时最多自动查询一次。可在设置的「关于本应用」中关闭或手动检查。版本比较在本机完成，不上传账号、密码、课表或已安装版本号，也不会自动下载安装包。\n\n" +
                "When the app opens or returns to the foreground, it checks public release information anonymously over HTTPS at where-to-study.cn, at most once every 24 hours by default. You can disable this or check manually in Settings → About. The comparison is local. No account, password, schedule or installed version is sent, and updates are not downloaded or installed automatically."),
        "天气、黄历与公开活动 / Weather, almanac, and public events" to
            ("UAPI 按校区行政区提供天气与基础黄历，不读取 GPS；Timeless 可补充宜忌。公开活动优先读取 GitHub 上的 Contest DDL，where-to-study.cn 镜像仅在数据更新时间较新时使用，两者不可用时改用原有备用 API；校内竞赛通知另有来源。这些公开请求均不附带个人凭据。自定义日程只向用户填写的 HTTPS 地址发送无凭据 GET，拒绝重定向、本机和私有/保留 IP 字面量，响应上限 2 MiB。所有显示数据仅供参考。\n\n" +
                "UAPI provides district-level weather and base almanac data without GPS. Timeless may add advice. Public events use Contest DDL on GitHub first; the where-to-study.cn mirror is selected only when its generated data is newer, and the existing API is a fallback if both fail. Campus contest notices have a separate source. These public requests carry no personal credentials. Custom schedules use credential-free GET requests only to the user-provided HTTPS URL, reject redirects, localhost, and literal private/reserved IPs, and limit responses to 2 MiB. Displayed data is for reference only."),
        "云课堂作业 / UCloud assignments" to
            ("密码仅通过 HTTPS 提交给 auth.bupt.edu.cn，一次性票据换取内存令牌后从 apiucloud.bupt.edu.cn 读取作业。可单独设置教学云平台密码，并保存在同一受保护凭据存储中；未设置时使用教务密码。应用不读取浏览器 Cookie，不向 UCloud API 发送密码，也不把票据、Cookie 或令牌写入磁盘。经过校验的课程、作业与原始获取时间保存在应用私有 noBackup 有界 AtomicFile 缓存，随机非秘密作用域由受保护凭据记录管理；普通业务缓存不保存账号、密码、凭据哈希或网页 HTML。重启先显示缓存再由唯一数据入口静默更新，页面共用进行中的请求。凭据真实改变或清除数据先撤销旧作用域并串行清除缓存；失败及部分更新保留并标注此前资料。\n\n" +
                "The password is submitted only to auth.bupt.edu.cn over HTTPS. An optional separate Teaching Cloud Platform password uses the same protected credential storage; otherwise the academic password is used. An in-memory token is used with apiucloud.bupt.edu.cn. Tickets, cookies and tokens are never persisted. Validated courses, assignments and original fetch times use a bounded app-private noBackup AtomicFile cache with a non-secret random scope managed in the protected credential record. Business caches contain no accounts, passwords, credential hashes or HTML. Restart restores cached data before a silent update through one shared data owner; pages join in-flight requests. Genuine credential changes or clearing revoke the old scope and serially remove the cache. Failed or partial updates retain labelled prior information."),
        "QMplus 独立连接 / Independent QMplus connection" to
            ("QMplus 与北邮教务账号独立。启用功能后，应用可在独立的 :qmplus 进程及应用管理的 WebView profile 后台核查已有官方会话；仅在识别到验证码或 MFA 且应用处于系统前台时，自动显示需要本人处理的官方窗口。旧系统的应用默认网页区只供 QMplus 使用，不读取系统浏览器 Cookie，也不复用北邮密码。保存选项首次默认开启，并保留你明确关闭的选择；预选开关不会保存凭据或建立授权，只有点击“保存”后，独立 Android Keystore 域才在本机加密保存 QMplus 账号和密码并建立授权。经核验且与保存账号精确匹配的普通 SSO 步骤可在应用内静默完成，账号选择、用户名、密码及普通“保持登录”（KMSI）各最多执行一次。验证码和 MFA 由你完成；未匹配账号、未知页面、风险确认和新协议会暂停自动化，等待你选择“手动继续”，不自动点击或重放验证 POST。有效会话可在应用内静默只读同步；静默连接同样只有确认的验证码或 MFA 才自动显示官方窗口，完成后继续同步。进入系统后台会暂停登录自动化，不抢占焦点或弹窗；未知或错误页面保留缓存并提供“手动继续”。系统 WebView 引擎管理本机持久 Cookie 和网页存储，成功同步时请求引擎刷新 Cookie 保存；不导出到普通设置、业务快照、日志或本项目服务器，不改变官方有效期或验证策略，不保证永久登录或免 MFA。重新核验同一已授权安全记录和相同密码后，重复保存可保留会话，但不解除已有待清理标记。更换资料、退出或清除会撤销旧连接，并以待清理状态阻止旧会话用于新身份；Cookie 清理等待私有进程的删除完成回调及当前请求匹配的回执，网页存储删除请求交由引擎处理。清理或状态保存失败会提示重试，不能把发出请求、暂停同步或保存新资料当作成功删除旧 Cookie。关闭“启用 QMplus”只暂停连接和同步，保留 Cookie、已保存资料及课程缓存；删除资料、退出并清除或清除本地数据会移除相应独立安全记录，失败不声称已删除。只读脚本仅获取名称去空白后以大写 EBU 或 BBC 开头的课程及已发布 Assignment／Quiz 业务资料，不请求 QMplus 日历或 Timeline、不提交作业、开始测验或访问答案，不返回密码、Cookie、sesskey、令牌或完整 HTML，不使用第三方 Worker。业务快照保存在应用私有的有界缓存中；真实部分失败保留并标注已核实或此前资料。本项目服务器不接收身份或课程数据；更换北邮账号不会自动更换 QMplus 身份。官方服务按其政策处理你提交的登录信息和网络元数据。\n\n" +
                "QMplus is independent of BUPT credentials. When enabled, the app may silently check an existing official session in the separate :qmplus process and app-managed WebView profile. Only a recognized CAPTCHA or MFA challenge automatically reveals the official window while the app is in the OS foreground. On older systems, the application default web area is reserved for QMplus. System-browser cookies and BUPT passwords are never reused. The save option is initially selected and preserves an explicit Off choice. Preselection does not store credentials or grant authorization; clicking Save encrypts separate QMplus credentials locally in an Android Keystore domain and grants authorization. Verified ordinary SSO steps that exactly match the saved account can complete silently within the app, with account selection, username, password and ordinary Keep me signed in (KMSI) attempted at most once each. You complete CAPTCHA and MFA. Unmatched accounts, unknown pages, risk confirmations and new terms pause automation until you choose Continue manually, without automatically clicking them or replaying verification POSTs. A valid session can synchronize read-only silently within the app. Silent connection also reveals only confirmed CAPTCHA or MFA challenges automatically, then resumes synchronization after completion. Moving to the OS background pauses login automation without taking focus or opening a window. Unknown or error pages preserve the cache and offer Continue manually. The WebView engine manages persistent cookies and web storage locally, with a cookie flush requested after successful sync. They are never exported into ordinary settings, business snapshots, logs or the project server. Official expiry and verification rules are unchanged; permanent sign-in or exemption from MFA is not guaranteed. Revalidating the same authorized secure record and password may preserve the session on resave without removing a pending cleanup marker. Credential replacement, logout or clearing retires the old connection and uses pending cleanup state to block the old session for a new identity. Cookie cleanup waits for the private-process removal callback and a matching acknowledgment for the current request; web-storage deletion requests are handled by the engine. Cleanup or metadata-write failures require retry. Sending a request, pausing sync or saving new credentials is not proof that old cookies were deleted. Turning off “Enable QMplus” pauses connection and sync while retaining cookies, saved credentials and course cache. Deleting credentials, disconnecting and clearing, or clearing local data removes the separate secure record, with failures not claimed as successful deletion. The read-only script retrieves courses whose trimmed names begin with uppercase EBU or BBC, plus published Assignment/Quiz business data, never QMplus calendar/Timeline, submissions, quiz attempts or answers, and never returns passwords, cookies, session keys, tokens or full HTML or uses a third-party Worker. Business snapshots use a bounded app-private cache; genuine partial failures retain clearly labelled verified or prior information. The project server receives no identity or course data; changing BUPT credentials does not switch QMplus identity. Official services process submitted sign-in information and network metadata under their policies."),
        "系统日历、通知与小组件 / Calendar, notifications, and widgets" to
            ("日历写入和本地课程通知需要你的操作与权限；应用只管理带 Where To Study 标记的事件。课程小组件只在支持的平台提供，相关数据不上传。\n\n" +
                "Calendar writes and local course notifications require your action and permission, and only marked events are managed. Widgets exist only on supported platforms. This data is not uploaded."),
        "不收集的数据与第三方元数据 / Data not collected and third-party metadata" to
            ("本项目通过固定接口提供公开校园数据和版本信息，不提供用户账户、云端同步、广告、分析或行为跟踪服务，也不收集 GPS 位置、联系人、广告标识符、诊断或使用行为。北邮服务、unpkg、UAPI、Timeless、GitHub Pages、Where To Study 固定公开接口和用户选择的自定义日程服务器可能依据各自政策处理 IP 地址、请求时间等普通网络元数据。\n\n" +
                "The project operates fixed endpoints for public campus data and release information. It provides no user accounts, cloud synchronization, advertising, analytics, or behavioral tracking and does not collect GPS location, contacts, advertising identifiers, diagnostics, or usage behavior. BUPT services, unpkg, UAPI, Timeless, GitHub Pages, the fixed public Where To Study endpoints, and a user-selected custom schedule server may process ordinary network metadata such as IP address and request time under their own policies."),
        "保留与删除 / Retention and deletion" to
            ("凭据与缓存保留在设备上，直到被替换、清除或随卸载移除；清除本地数据不会删除学校或第三方持有的记录。\n\n" +
                "Credentials and caches stay on your device until replaced, cleared, or removed with the app. Clearing local data does not delete third-party records."),
        "安全与联系 / Security and contact" to
            ("请按 SECURITY.md 报告安全问题；隐私问题可在 GitHub 提交不含敏感信息的 Issue。请勿公开账号、密码、令牌或个人课表。\n\n" +
                "Follow SECURITY.md for security reports. Open only non-sensitive privacy issues on GitHub, and never publish credentials, tokens, or personal schedules."),
    )

    private companion object {
        const val APP_FILING_LABEL = "APP 备案：琼ICP备2026012322号-2A"
        const val APP_FILING_URL = "https://beian.miit.gov.cn/"
        const val PROJECT_URL = "https://github.com/Nemoyuzx/where_to_study"
        const val SEGMENT_ANIMATION_DURATION_MILLIS = 220L
        const val SEGMENT_SELECTION_COMMIT_DELAY_MILLIS = 160L
    }

    private val isCompact: Boolean
        get() = availableWidthDp < AdaptiveLayoutLogic.MEDIUM_BREAKPOINT_DP

    private val compactGap: Int
        get() = if (isCompact) 7 else 10

    private val controlHeight: Int
        get() = if (isCompact) UiMetrics.phoneControlMinHeightDp else UiMetrics.controlHeightDp
}
