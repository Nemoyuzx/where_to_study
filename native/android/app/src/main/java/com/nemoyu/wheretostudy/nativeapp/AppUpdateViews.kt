package com.nemoyu.wheretostudy.nativeapp

import android.app.Activity
import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/** Lives above the page, in its own measured row so it cannot cover fields or navigation. */
internal class UpdateBanner(
    private val activity: MainActivity,
    private val check: AppUpdateCheck,
) : LinearLayout(activity) {
    private val label = TextView(activity)

    init {
        id = R.id.update_banner
        visibility = GONE
        gravity = Gravity.CENTER_VERTICAL
        background = themedRoundedBackground(activity, { Palette.selectionSurface }, radius = 12)
        label.apply {
            id = R.id.update_view_notes
            setThemeTextColor { Palette.primaryText }
            setTypeface(typeface, Typeface.BOLD)
            textSize = 14f
            minHeight = activity.dp(44)
            gravity = Gravity.CENTER_VERTICAL
            setPaddingRelative(activity.dp(14), activity.dp(5), 0, activity.dp(5))
            isFocusable = true
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
            setOnClickListener {
                activity.performControlHaptic(it)
                check.dismiss()
                activity.showUpdateInfo()
            }
        }
        addView(label, LayoutParams(0, WRAP_CONTENT, 1f))
        addView(TextView(activity).apply {
            id = R.id.update_dismiss
            text = "×"
            contentDescription = activity.uiText("关闭提示")
            textSize = 22f
            setThemeTextColor { Palette.primaryText }
            gravity = Gravity.CENTER
            isFocusable = true
            setOnClickListener {
                activity.performControlHaptic(it)
                check.dismiss()
            }
        }, LayoutParams(activity.dp(48), activity.dp(48)))
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        if (hasWindowFocus && isShown) check.banner?.let { check.markShown(it.version) }
    }

    fun render() {
        val info = check.banner
        visibility = if (info == null) GONE else VISIBLE
        if (info == null) return
        label.text = "${activity.uiText("发现新版本")} ${info.version}   ·   ${activity.uiText("查看更新说明")}"
        post {
            if (isShown && activity.hasWindowFocus() && check.banner == info) check.markShown(info.version)
        }
    }
}

internal class UpdateInfoView(
    private val activity: MainActivity,
    private val check: AppUpdateCheck,
) : LinearLayout(activity) {
    private val status = TextView(activity)
    private val notes = TextView(activity)
    private val checkButton = action("检查更新") { check.check(manual = true) }
    private val storePage by lazy { officialStore(activity) }
    private val details = action("查看详情") {
        val release = check.release ?: return@action
        val target = storePage ?: release.url
        runCatching { activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(target))) }
            .onFailure { Toast.makeText(activity, activity.uiText("无法打开链接"), Toast.LENGTH_SHORT).show() }
    }

    init {
        id = R.id.settings_update_info
        orientation = VERTICAL
        status.apply {
            id = R.id.settings_update_status
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            setThemeTextColor { Palette.primaryText }
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
            setPadding(0, activity.dp(8), 0, 0)
            UiText.preserveRawText(this)
        }
        notes.apply {
            id = R.id.settings_update_notes
            setThemeTextColor { Palette.muted }
            textSize = 13f
            setLineSpacing(0f, 1.12f)
            setPadding(0, activity.dp(4), 0, 0)
            UiText.preserveRawText(this)
        }
        checkButton.id = R.id.settings_update_check
        details.id = R.id.settings_update_details
        addView(checkButton)
        addView(status)
        addView(notes)
        addView(details)
        render()
    }

    private fun action(key: String, action: () -> Unit): TextView = TextView(activity).apply {
        text = activity.uiText(key)
        setThemeTextColor { Palette.primaryText }
        background = themedRoundedBackground(activity, { Palette.selectionSurface }, radius = 12)
        setTypeface(typeface, Typeface.BOLD)
        textSize = 14f
        gravity = Gravity.CENTER
        minHeight = activity.dp(44)
        setPadding(activity.dp(8), activity.dp(6), activity.dp(8), activity.dp(6))
        layoutParams = LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = activity.dp(8) }
        isFocusable = true
        UiText.preserveRawText(this)
        setOnClickListener { activity.performControlHaptic(it); action() }
    }

    fun render() {
        val info = check.release
        val busy = check.status == UpdateStatus.CHECKING
        checkButton.isEnabled = !busy
        checkButton.text = activity.uiText(if (busy) "正在检查更新…" else "检查更新")
        status.text = when (check.status) {
            UpdateStatus.CURRENT -> activity.uiText("已是最新版本")
            UpdateStatus.FAILED -> activity.uiText("暂时无法检查更新")
            UpdateStatus.AVAILABLE -> "${activity.uiText("发现新版本")} ${info?.version.orEmpty()}"
            else -> ""
        }
        status.visibility = if (status.text.isEmpty()) GONE else VISIBLE
        val show = check.status == UpdateStatus.AVAILABLE && info != null
        notes.text = if (show) listOfNotNull(info?.notes?.takeIf { it.isNotBlank() },
            if (storePage != null) activity.uiText("商店可安装版本以应用商店为准。") else null).joinToString("\n") else ""
        notes.visibility = if (notes.text.isEmpty()) GONE else VISIBLE
        details.visibility = if (show) VISIBLE else GONE
        if (show) details.text = activity.uiText(if (storePage != null) "前往应用商店" else "查看详情")
        if (show && info != null) post {
            if (isShown && activity.hasWindowFocus() && check.release == info) check.markShown(info.version)
        }
    }

    private fun officialStore(activity: Activity): String? {
        val installer = runCatching {
            if (Build.VERSION.SDK_INT >= 30) activity.packageManager.getInstallSourceInfo(activity.packageName).installingPackageName
            else @Suppress("DEPRECATION") activity.packageManager.getInstallerPackageName(activity.packageName)
        }.getOrNull()
        return when (installer) {
            "com.huawei.appmarket" -> "https://appgallery.huawei.com/app/C118727859"
            "com.bbk.appstore", "com.vivo.appstore" ->
                "https://h5coml.vivo.com.cn/h5coml/appdetail_h5/browser_v2/index.html?appId=5107547"
            else -> null
        }
    }
}
