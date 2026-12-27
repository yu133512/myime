package com.osfans.trime.ime.voice

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.text.Layout
import android.text.StaticLayout
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import com.osfans.trime.data.theme.ThemeScope
import com.osfans.trime.ime.core.panelButtonBackground
import com.osfans.trime.ime.core.panelColor
import splitties.dimensions.dp

internal class VoicePanel(
    context: Context,
    private val scope: ThemeScope,
    cancel: () -> Unit,
    leave: () -> Unit,
    delete: () -> Unit,
    finish: () -> Unit,
    send: () -> Unit,
    keepSpokenText: () -> Unit,
    private val retry: (VoiceSession.Retry) -> Unit,
) : LinearLayout(context) {
    private fun textView(size: Float) = TextView(context).apply {
        gravity = Gravity.CENTER
        textSize = size
        includeFontPadding = false
    }

    private fun action(label: String, size: Float, click: () -> Unit) = textView(size).apply {
        text = label
        setOnClickListener { click() }
    }

    private val close = action("取消", 14f, cancel)
    private val keyboard = action("返回键盘", 14f, leave)
    private val status = textView(16f).apply { accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE }
    private val waveform = Waveform(context)
    private var transcript = ""
    private val preview = textView(15f).apply {
        maxLines = 2
        gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
        setPadding(context.dp(8), 0, context.dp(8), 0)
    }
    private val backspace = action("⌫", 22f, delete).apply { contentDescription = "退格" }
    private var refining = false
    private val done = action("说完了", 19f) { if (refining) keepSpokenText() else finish() }
    private val sendButton = action("发送", 15f, send)
    private var retryMode = VoiceSession.Retry.Speak
    private val tryAgain = action("重说", 17f) { retry(retryMode) }
    private val privacy = textView(12f)

    init {
        orientation = VERTICAL
        isClickable = true
        val pad = context.dp(9)
        setPadding(pad, context.dp(4), pad, context.dp(4))
        addView(row(close to 1f, status to 2.5f, keyboard to 1.3f), LayoutParams(-1, context.dp(40)))
        addView(waveform, LayoutParams(-1, 0, 1.2f))
        addView(preview, LayoutParams(-1, 0, 1f))
        addView(row(backspace to 1f, done to 2.2f, sendButton to 1f), LayoutParams(-1, context.dp(50)).apply {
            topMargin = context.dp(8)
        })
        addView(tryAgain, LayoutParams(-1, context.dp(50)).apply {
            topMargin = context.dp(8)
            marginStart = context.dp(3)
            marginEnd = context.dp(3)
        })
        addView(privacy, LayoutParams(-1, context.dp(28)))
        preview.addOnLayoutChangeListener { _, left, _, right, _, oldLeft, _, oldRight, _ ->
            if (right - left != oldRight - oldLeft) showPreview()
        }
        refreshColors()
    }

    private fun row(vararg items: Pair<View, Float>) = LinearLayout(context).apply {
        gravity = Gravity.CENTER
        items.forEach { (view, weight) ->
            addView(view, LayoutParams(0, LayoutParams.MATCH_PARENT, weight).apply {
                marginStart = context.dp(3)
                marginEnd = context.dp(3)
            })
        }
    }

    fun refreshColors() {
        setBackgroundColor(scope.panelColor("board", "keyboard_back_color"))
        val foreground = scope.panelColor("text", "key_text_color")
        for (view in listOf(close, keyboard, status, preview, backspace, sendButton)) view.setTextColor(foreground)
        privacy.setTextColor(scope.panelColor("secondary", "key_symbol_color"))
        waveform.tint = scope.panelColor("enter", "on_key_back_color")
        for (view in listOf(close, keyboard, backspace, sendButton)) {
            view.background = panelButtonBackground(scope.panelColor("function", "off_key_back_color"), context.dp(9).toFloat())
        }
        for (view in listOf(done, tryAgain)) {
            view.setTextColor(scope.panelColor("enter_text", "on_key_text_color"))
            view.background = panelButtonBackground(scope.panelColor("enter", "on_key_back_color"), context.dp(9).toFloat())
        }
    }

    fun render(state: VoiceSession.State) {
        val listening = state.phase == VoiceSession.Phase.Listening
        val failed = state.phase == VoiceSession.Phase.Failed
        refining = state.phase == VoiceSession.Phase.Refining
        val title = when (state.phase) {
            VoiceSession.Phase.Keyboard -> ""
            VoiceSession.Phase.Preparing -> "正在准备语音"
            VoiceSession.Phase.Listening -> "正在听"
            VoiceSession.Phase.Finishing -> "正在识别收尾"
            VoiceSession.Phase.Refining -> "AI 整理中…"
            VoiceSession.Phase.Failed -> "语音输入"
        }
        if (status.text != title) status.text = title
        // Error messages need two lines on narrow screens, which the title row cannot hold.
        preview.accessibilityLiveRegion = if (failed) ACCESSIBILITY_LIVE_REGION_POLITE else ACCESSIBILITY_LIVE_REGION_NONE
        val nextPreview = if (failed) state.message else state.preview.takeLast(240)
        if (transcript != nextPreview) {
            transcript = nextPreview
            showPreview()
        }
        (done.parent as View).visibility = if (failed) GONE else VISIBLE
        for (view in listOf(backspace, sendButton)) view.isEnabled = listening
        done.isEnabled = listening || refining
        done.text = if (refining) "用原文" else "说完了"
        privacy.text = if (state.sendsText) "录音只在本机识别，文字会发给 AI 整理" else "只在本机识别，不上传"
        tryAgain.visibility = if (failed) VISIBLE else GONE
        retryMode = state.retry
        tryAgain.text = when (retryMode) {
            VoiceSession.Retry.Speak -> "重说"
            VoiceSession.Retry.Permission -> "重新授权"
            VoiceSession.Retry.Settings -> "去设置开启"
        }
        waveform.visibility = if (failed) INVISIBLE else VISIBLE
        waveform.push(if (listening) state.level else 0f)
    }

    @Suppress("DEPRECATION")
    private fun showPreview() {
        val width = preview.width - preview.paddingLeft - preview.paddingRight
        if (width <= 0 || transcript.isEmpty()) {
            preview.text = ""
            return
        }
        val layout = StaticLayout(transcript, preview.paint, width, Layout.Alignment.ALIGN_CENTER, 1f, 0f, false)
        val first = (layout.lineCount - 2).coerceAtLeast(0)
        preview.text = transcript.substring(layout.getLineStart(first))
    }

    private class Waveform(context: Context) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
        private val levels = FloatArray(23)
        var tint: Int
            get() = paint.color
            set(value) { paint.color = value; invalidate() }

        fun push(level: Float) {
            levels.copyInto(levels, endIndex = levels.lastIndex, destinationOffset = 1)
            levels[0] = level
            invalidate()
        }

        override fun onDraw(canvas: Canvas) {
            val step = width / 31f
            paint.strokeWidth = step * .42f
            for (i in levels.indices) {
                val x = (i + 4.5f) * step
                val half = height * (.05f + levels[i] * .37f)
                canvas.drawLine(x, height / 2f - half, x, height / 2f + half, paint)
            }
        }
    }
}
