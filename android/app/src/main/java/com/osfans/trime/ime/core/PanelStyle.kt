package com.osfans.trime.ime.core

import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import com.osfans.trime.data.theme.ThemeScope

/** Colors for the voice and AI panels: the Wanxiang role, or a common key for other themes. */
internal fun ThemeScope.panelColor(role: String, fallback: String): Int {
    val key = "wanxiang_$role"
    return color(if (activeColorScheme?.containsKey(key) == true) key else fallback)
}

internal fun panelButtonBackground(color: Int, radius: Float) =
    RippleDrawable(ColorStateList.valueOf(0x40808080), GradientDrawable().apply {
        setColor(color)
        cornerRadius = radius
    }, null)
