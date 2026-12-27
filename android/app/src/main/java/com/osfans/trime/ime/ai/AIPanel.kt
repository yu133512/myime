package com.osfans.trime.ime.ai

import android.content.Context
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.osfans.trime.ai.AIAction
import com.osfans.trime.data.theme.ThemeScope
import com.osfans.trime.ime.core.panelButtonBackground
import com.osfans.trime.ime.core.panelColor
import splitties.dimensions.dp

/** Covers the keyboard while [AISession] is active, and only shows its state. */
internal class AIPanel(
    context: Context,
    private val scope: ThemeScope,
    private val session: AISession,
    private val openSettings: () -> Unit,
) : LinearLayout(context) {
    private var state = AIState()

    private val back = button("返回") { session.close() }
    private val tabs = AIAction.entries.associateWith { action -> button(action.title) { session.select(action) } }
    private val caption = TextView(context).apply {
        textSize = 13f
        maxLines = 2
        gravity = Gravity.CENTER_VERTICAL
        setPadding(dp(6), 0, dp(6), 0)
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val content = LinearLayout(context).apply { orientation = VERTICAL }
    private val scroll = ScrollView(context).apply { addView(content) }
    private val actions = LinearLayout(context)

    init {
        orientation = VERTICAL
        isClickable = true
        val pad = dp(9)
        setPadding(pad, dp(4), pad, dp(4))
        addView(
            LinearLayout(context).apply {
                addCell(back, 1.1f)
                tabs.values.forEach { addCell(it, 1f) }
            },
            LayoutParams(-1, dp(40)),
        )
        addView(caption, LayoutParams(-1, dp(34)))
        addView(scroll, LayoutParams(-1, 0, 1f))
        addView(actions, LayoutParams(-1, dp(46)).apply { topMargin = dp(6) })
        refreshColors()
    }

    fun refreshColors() {
        setBackgroundColor(scope.panelColor("board", "keyboard_back_color"))
        style(back, primary = false)
        update()
    }

    fun render(next: AIState) {
        if (next == state) return
        val sameContent = next.phase == state.phase && next.source == state.source &&
            next.messages == state.messages && next.results == state.results
        state = next
        update()
        if (!sameContent) scroll.scrollTo(0, 0)
    }

    private fun update() {
        tabs.forEach { (action, view) ->
            style(view, primary = action == state.action)
            view.isSelected = action == state.action
        }
        caption.setTextColor(scope.panelColor("secondary", "key_symbol_color"))
        caption.text = caption()
        content.removeAllViews()
        actions.removeAllViews()

        val source = state.source
        when (state.phase) {
            AIState.Phase.Closed, AIState.Phase.Checking -> {}
            AIState.Phase.Confirm -> {
                addText("此输入框要求不记录内容，仍要使用 AI 吗？继续后会先显示要发送的文字，点「开始」才会发送。")
                addAction("继续", primary = true) { session.confirm() }
            }
            AIState.Phase.Blocked, AIState.Phase.Empty -> {
                addText(state.message)
                if (state.needsSettings) addAction(SETTINGS, primary = true, click = openSettings)
            }
            AIState.Phase.Messages -> state.messages.forEach { addItem(it, lines = 2) { session.choose(it) } }
            AIState.Phase.Ready -> {
                addText(source?.text.orEmpty())
                addPickAgain()
                val label = if (state.action == AIAction.Reply) "生成回复" else "开始${state.action.title}"
                addAction(label, primary = true) { session.start() }
            }
            AIState.Phase.Working -> {
                addText(source?.text.orEmpty())
                addAction("取消") { session.cancel() }
            }
            AIState.Phase.Failed -> {
                addText(state.message)
                addAction("重试", primary = !state.needsSettings) { session.start() }
                if (state.needsSettings) addAction(SETTINGS, primary = true, click = openSettings)
            }
            AIState.Phase.Result -> showResult()
        }
        actions.visibility = if (actions.childCount == 0) GONE else VISIBLE
    }

    private fun showResult() {
        if (state.action == AIAction.Reply) {
            state.results.forEach { addItem(it, lines = Int.MAX_VALUE) { session.insert(it) } }
            addPickAgain()
        } else {
            addText(state.results.firstOrNull().orEmpty())
            addAction("替换", primary = true, enabled = state.replaceable) { session.replace() }
            addAction("插入") { state.results.firstOrNull()?.let(session::insert) }
            addAction("复制") { session.copyResult() }
        }
        addAction("重新生成", weight = 1.4f) { session.start() }
    }

    private fun caption(): String {
        val sending = "将发送 · ${state.source?.caption.orEmpty()}"
        return when (state.phase) {
            AIState.Phase.Closed, AIState.Phase.Checking, AIState.Phase.Confirm,
            AIState.Phase.Blocked, AIState.Phase.Empty,
            -> "AI 助手"
            AIState.Phase.Messages -> "选择要回复的消息"
            AIState.Phase.Ready -> sending
            AIState.Phase.Working -> "正在生成…"
            AIState.Phase.Failed -> "未完成"
            AIState.Phase.Result -> when {
                state.message.isNotEmpty() -> state.message
                state.action == AIAction.Reply -> "点选一条回复插入"
                !state.replaceable -> "原文或选区已变化，无法安全替换。可以插入或复制。"
                else -> "结果预览"
            }
        }
    }

    private fun addPickAgain() {
        if (state.source is AISource.Message) addAction("重选消息") { session.pickMessage() }
    }

    private fun addText(value: String) {
        content.addView(
            TextView(context).apply {
                text = value
                textSize = 16f
                setTextColor(scope.panelColor("text", "key_text_color"))
                setPadding(dp(6), dp(2), dp(6), dp(6))
            },
        )
    }

    private fun addItem(value: String, lines: Int, click: () -> Unit) {
        content.addView(
            button(value, click).apply {
                gravity = Gravity.CENTER_VERTICAL or Gravity.START
                maxLines = lines
                ellipsize = TextUtils.TruncateAt.END
                minHeight = dp(44)
                setPadding(dp(12), dp(8), dp(12), dp(8))
                setTextColor(scope.panelColor("text", "key_text_color"))
                background = panelButtonBackground(scope.panelColor("letter", "key_back_color"), dp(9).toFloat())
            },
            LayoutParams(-1, -2).apply { setMargins(dp(3), 0, dp(3), dp(6)) },
        )
    }

    private fun addAction(
        label: String,
        primary: Boolean = false,
        enabled: Boolean = true,
        weight: Float = 1f,
        click: () -> Unit,
    ) {
        val view = button(label, click)
        style(view, primary)
        view.isEnabled = enabled
        view.alpha = if (enabled) 1f else .45f
        actions.addCell(view, weight)
    }

    private fun button(label: String, click: () -> Unit) = TextView(context).apply {
        text = label
        textSize = 15f
        gravity = Gravity.CENTER
        includeFontPadding = false
        maxLines = 1
        setOnClickListener { click() }
    }

    private fun style(view: TextView, primary: Boolean) {
        val (text, background) = if (primary) {
            scope.panelColor("enter_text", "on_key_text_color") to scope.panelColor("enter", "on_key_back_color")
        } else {
            scope.panelColor("text", "key_text_color") to scope.panelColor("function", "off_key_back_color")
        }
        view.setTextColor(text)
        view.background = panelButtonBackground(background, dp(9).toFloat())
    }

    private fun LinearLayout.addCell(view: View, weight: Float) {
        addView(view, LayoutParams(0, LayoutParams.MATCH_PARENT, weight).apply {
            marginStart = dp(3)
            marginEnd = dp(3)
        })
    }

    private companion object {
        const val SETTINGS = "打开 MyIME 设置"
    }
}
