/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.ime.core

import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.view.inputmethod.EditorInfo
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.updatePadding
import androidx.lifecycle.lifecycleScope
import com.osfans.trime.core.DictionaryPreparation
import com.osfans.trime.util.isNightMode
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import splitties.dimensions.dp

internal class DictionaryStatusView(private val service: TrimeInputMethodService) : LinearLayout(service) {
    private val message = TextView(context).apply {
        gravity = Gravity.CENTER_VERTICAL
        setPadding(context.dp(8), 0, context.dp(8), 0)
        textSize = 13f
        maxLines = 2
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val retry = Button(context).apply {
        text = "重试"
        setOnClickListener { service.retryDictionary() }
    }
    private var observation: Job? = null

    init {
        gravity = Gravity.CENTER_VERTICAL
        addView(message, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        addView(retry, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT))
        val night = resources.configuration.isNightMode()
        setBackgroundColor(if (night) 0xff303236.toInt() else 0xffe2e4e8.toInt())
        message.setTextColor(if (night) Color.WHITE else Color.BLACK)
        update(service.dictionaryPreparation.value)
    }

    private fun update(state: DictionaryPreparation) {
        visibility = if (state == DictionaryPreparation.Ready) GONE else VISIBLE
        retry.visibility = if (state is DictionaryPreparation.Failed) VISIBLE else GONE
        message.text = when (state) {
            DictionaryPreparation.Ready -> ""
            DictionaryPreparation.Preparing -> "正在准备词库，首次约需一分钟"
            is DictionaryPreparation.Failed -> "词库准备失败：${state.reason ?: "Rime 部署未完成"}"
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        observation = service.lifecycleScope.launch {
            service.dictionaryPreparation.collect(::update)
        }
    }

    override fun onDetachedFromWindow() {
        observation?.cancel()
        super.onDetachedFromWindow()
    }
}

/** Available before the deployed theme can be loaded. */
internal class PreparationKeyboardView(private val service: TrimeInputMethodService) : LinearLayout(service) {
    private var shifted = false
    private var numeric = false
    private val keys = LinearLayout(context).apply { orientation = VERTICAL }
    private val night = resources.configuration.isNightMode()

    /** The input window fills the screen, so only this part may cover the app. */
    val board = LinearLayout(context).apply { orientation = VERTICAL }

    init {
        gravity = Gravity.BOTTOM
        board.setBackgroundColor(if (night) 0xff2b2c30.toInt() else 0xffdfe1e5.toInt())
        board.addView(DictionaryStatusView(service), LayoutParams(LayoutParams.MATCH_PARENT, context.dp(48)))
        board.addView(keys, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        addView(board, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))
        ViewCompat.setOnApplyWindowInsetsListener(this) { _, insets ->
            val types = WindowInsetsCompat.Type.navigationBars() or WindowInsetsCompat.Type.systemGestures()
            val inset = insets.getInsets(types).bottom
            // With gestures, the system still draws its 48 dp row of keyboard buttons.
            board.updatePadding(bottom = if (inset > 0) maxOf(inset, context.dp(48)) else 0)
            insets
        }
        refreshEditor()
    }

    fun refreshEditor() {
        keys.removeAllViews()
        val info = service.currentInputEditorInfo
        val isNumericEditor = PreparationKeyPolicy.numericEditor(info?.inputType ?: 0)
        val showNumeric = numeric || isNumericEditor
        val rows = if (showNumeric) listOf("123", "456", "789", ".0-") else listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
        for (letters in rows) {
            row {
                if (!showNumeric && letters == rows.last()) key("⇧") {
                    shifted = !shifted
                    refreshEditor()
                }
                for (letter in letters) {
                    val label = if (shifted) letter.uppercase() else letter.toString()
                    key(label) {
                        service.dispatchUnpreparedText(label)
                        if (shifted) {
                            shifted = false
                            refreshEditor()
                        }
                    }
                }
            }
        }
        row {
            val ascii = service.isPreparationAscii()
            key(if (ascii) "英" else "中") {
                service.setPreparationAscii(!ascii)
            }
            if (!isNumericEditor) key(if (numeric) "返回" else "123") {
                numeric = !numeric
                refreshEditor()
            }
            key("输入法") { service.showImePicker() }
            key("空格") { service.dispatchUnpreparedKey(KeyEvent.KEYCODE_SPACE) }
            key("删除") { service.dispatchUnpreparedKey(KeyEvent.KEYCODE_DEL) }
            val action = info?.let { EditorEnterAction.resolve(it.inputType, it.imeOptions, it.actionId, it.actionLabel) }
            val enter = when (action) {
                EditorInfo.IME_ACTION_SEARCH -> "搜索"
                EditorInfo.IME_ACTION_SEND -> "发送"
                EditorInfo.IME_ACTION_DONE -> "完成"
                else -> "换行"
            }
            key(enter) { service.dispatchUnpreparedKey(KeyEvent.KEYCODE_ENTER) }
        }
    }

    private fun row(content: LinearLayout.() -> Unit) {
        keys.addView(LinearLayout(context).apply(content), LayoutParams(LayoutParams.MATCH_PARENT, context.dp(50)))
    }

    private fun LinearLayout.key(label: String, action: () -> Unit) {
        addView(TextView(context).apply {
            text = label
            textSize = 16f
            maxLines = 1
            gravity = Gravity.CENTER
            setTextColor(if (night) 0xfff5f5f7.toInt() else 0xff17181a.toInt())
            background = RippleDrawable(ColorStateList.valueOf(0x40808080), GradientDrawable().apply {
                setColor(if (night) 0xff56585e.toInt() else Color.WHITE)
                cornerRadius = context.dp(9).toFloat()
            }, null)
            setOnClickListener { action() }
        }, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply {
            val gap = context.dp(3)
            setMargins(gap, gap, gap, gap)
        })
    }
}
