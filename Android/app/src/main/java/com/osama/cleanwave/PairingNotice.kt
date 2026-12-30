package com.osama.cleanwave

import android.app.Activity
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout

/** A drawing of Sukut's own pairing notification, in the app's language and theme. It shows where the code goes. */
internal object PairingNotice {
    fun view(activity: Activity): View {
        val ui = MobileUi(activity)
        val dark = UiPrefs.isDark(activity)
        val surface = if (dark) 0xFF2B2D31.toInt() else 0xFFFFFFFF.toInt()
        // The strip behind it stands for the top of the phone, with the notification hanging from it.
        return LinearLayout(activity).apply {
            tag = "guide_notice"
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(ThemeColors.mix(ui.cardColor, ui.accent, if (dark) .34f else .30f), ThemeColors.mix(ui.cardColor, ui.accent, .08f)))
                .apply { cornerRadius = ui.dp(20).toFloat() }
            setPadding(ui.dp(14), ui.dp(16), ui.dp(14), ui.dp(16))
            contentDescription = activity.getString(R.string.guide_notice_description)
            isFocusable = true
            addView(LinearLayout(activity).apply {
                orientation = LinearLayout.VERTICAL
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                background = ui.rounded(surface, 18)
                elevation = ui.dp(3).toFloat()
                setPaddingRelative(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14))
                addView(LinearLayout(activity).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.icon(R.drawable.ic_sukut_tile, ThemeColors.onAccent(ui.accent), 36).apply {
                        background = ui.circle(ui.accent)
                        setPadding(ui.dp(7), ui.dp(7), ui.dp(7), ui.dp(7))
                    }, LinearLayout.LayoutParams(ui.dp(36), ui.dp(36)))
                    addView(ui.text(R.string.local_title, 15f, true), LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = ui.dp(12) })
                    addView(ui.text(R.string.guide_notice_now, 12f, color = ui.secondary))
                })
                // The same action the real notification has, outlined because it is the one to press.
                addView(ui.text(R.string.local_enter_code, 14f, true, ui.accent).apply {
                    gravity = Gravity.CENTER
                    textAlignment = View.TEXT_ALIGNMENT_CENTER
                    background = ui.rounded(ThemeColors.mix(surface, ui.accent, .12f), 14).apply { setStroke(ui.dp(2), ui.accent) }
                    setPadding(ui.dp(12), ui.dp(9), ui.dp(12), ui.dp(9))
                }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = ui.dp(12) })
            }, LinearLayout.LayoutParams(-1, -2))
        }
    }
}
