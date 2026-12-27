/*
 * SPDX-FileCopyrightText: 2015 - 2025 Rime community
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

package com.osfans.trime.ime.bar.ui

import android.content.Context
import android.content.res.ColorStateList
import android.view.Gravity
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ImageSpan
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.ViewAnimator
import androidx.core.content.ContextCompat
import com.osfans.trime.ime.core.panelButtonBackground
import com.osfans.trime.ime.core.panelColor
import splitties.dimensions.dp
import androidx.annotation.DrawableRes
import androidx.constraintlayout.widget.ConstraintLayout
import androidx.core.view.children
import com.osfans.trime.R
import com.osfans.trime.data.theme.Theme
import com.osfans.trime.data.theme.ThemeScope
import com.osfans.trime.data.theme.model.ToolBar
import splitties.views.dsl.constraintlayout.after
import splitties.views.dsl.constraintlayout.before
import splitties.views.dsl.constraintlayout.centerVertically
import splitties.views.dsl.constraintlayout.constraintLayout
import splitties.views.dsl.constraintlayout.endOfParent
import splitties.views.dsl.constraintlayout.lParams
import splitties.views.dsl.constraintlayout.matchConstraints
import splitties.views.dsl.constraintlayout.startOfParent
import splitties.views.dsl.core.Ui
import splitties.views.dsl.core.add
import splitties.views.dsl.core.lParams
import splitties.views.dsl.core.matchParent
import timber.log.Timber

class AlwaysUi(
    override val ctx: Context,
    private val scope: ThemeScope,
    private val onButtonClick: ((String) -> Unit)? = null,
) : Ui {
    private val theme: Theme get() = scope.theme

    enum class State {
        Toolbar,
        Clipboard,
        InlineSuggestion,
        Association,
    }

    var currentState = State.Toolbar
        private set

    private fun toolButton(
        buttonConfig: ToolBar.Button?,
        @DrawableRes icon: Int = 0,
    ): ToolButton = if (buttonConfig != null) {
        ToolButton(ctx, buttonConfig, scope).apply {
            setOnClickListener { onButtonClick?.invoke(buttonConfig.action) }
            val longPressAction = buttonConfig.longPressAction
            if (longPressAction.isNotEmpty()) {
                setOnLongClickListener {
                    onButtonClick?.invoke(longPressAction)
                    true
                }
            }
        }
    } else {
        ToolButton(ctx, icon, scope).apply {
            setOnClickListener { onButtonClick?.invoke("") }
        }
    }

    val buttonsUi = ButtonsBarUi(ctx, scope, onButtonClick)

    val clipboardUi = ClipboardSuggestionUi(ctx, scope)

    val inlineSuggestionsUi = InlineSuggestionsUi(ctx)

    val associationUi = AssociationUi(ctx, scope)

    val hideKeyboardButton = ToolButton(ctx, R.drawable.ic_baseline_arrow_drop_down_24, scope).apply {
        contentDescription = "收起键盘"
    }
    private val voiceToolbar = theme.toolBar.primaryButton == null && theme.toolBar.buttons.isEmpty()

    val voiceButton = TextView(ctx).apply {
        gravity = Gravity.CENTER
        text = "点击说话"
        textSize = 14f
        maxLines = 1
        // A short pill that still gives way on narrow screens and grows with a large system font.
        minWidth = ctx.dp(160)
        setPadding(ctx.dp(12), 0, ctx.dp(12), 0)
        contentDescription = "点击说话"
    }

    val aiButton = ToolButton(ctx, R.drawable.ic_ai_24, scope).apply {
        contentDescription = "AI 助手"
    }

    val clipboardButton = ToolButton(ctx, R.drawable.ic_clipboard_24, scope).apply {
        contentDescription = "剪贴板"
    }

    private val defaultToolbar = LinearLayout(ctx).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(
            FrameLayout(ctx).apply {
                addView(
                    voiceButton,
                    FrameLayout.LayoutParams(
                        FrameLayout.LayoutParams.WRAP_CONTENT,
                        ctx.dp(36),
                        Gravity.START or Gravity.CENTER_VERTICAL,
                    ).apply { marginStart = ctx.dp(10) },
                )
            },
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f),
        )
        val size = buttonsUi.getButtonSize(null)
        addView(aiButton, LinearLayout.LayoutParams(size.first, size.second))
        addView(clipboardButton, LinearLayout.LayoutParams(size.first, size.second))
    }

    private val rightMostButton =
        ViewAnimator(ctx).apply {
            add(hideKeyboardButton, lParams(matchParent, matchParent))
            buttonsUi.firstButton?.let { add(it, lParams(matchParent, matchParent)) }
        }

    private val leftMostButton = toolButton(
        theme.toolBar.primaryButton,
        R.drawable.ic_baseline_more_horiz_24,
    ).apply { if (voiceToolbar) contentDescription = "功能" }

    private val animator =
        ViewAnimator(ctx).apply {
            add(if (voiceToolbar) defaultToolbar else buttonsUi.root, lParams(matchParent, matchParent))
            add(clipboardUi.root, lParams(matchParent, matchParent))
            add(inlineSuggestionsUi.root, lParams(matchParent, matchParent))
            add(associationUi.root, lParams(matchParent, matchParent))
        }

    override val root: ConstraintLayout = constraintLayout {
        val (leftWidth, leftHeight) = buttonsUi.getButtonSize(theme.toolBar.primaryButton)
        val (rightWidth, rightHeight) = buttonsUi.getButtonSize(theme.toolBar.buttons.firstOrNull())

        add(
            leftMostButton,
            lParams(leftWidth, leftHeight) {
                startOfParent()
                centerVertically()
            },
        )
        add(
            rightMostButton,
            lParams(rightWidth, rightHeight) {
                endOfParent()
                centerVertically()
            },
        )
        add(
            animator,
            lParams(matchConstraints, matchParent) {
                after(leftMostButton)
                before(rightMostButton)
                centerVertically()
            },
        )
    }.apply {
        updateRightMostButton(State.Toolbar)
        if (voiceToolbar) refreshVoiceColors()
    }

    fun setAssistAvailable(enabled: Boolean) {
        for (button in listOf(voiceButton, aiButton)) {
            button.isEnabled = enabled
            button.alpha = if (enabled) 1f else .45f
        }
    }

    /** Only looks unavailable: the click itself checks the lock again. */
    fun setClipboardAvailable(available: Boolean) {
        clipboardButton.alpha = if (available) 1f else .45f
    }

    private fun refreshVoiceColors() {
        val foreground = scope.panelColor("text", "key_text_color")
        val icon = ContextCompat.getDrawable(ctx, R.drawable.ic_voice_mic_24)?.mutate()?.apply {
            setTintList(ColorStateList.valueOf(foreground))
            val size = ctx.dp(18)
            setBounds(0, 0, size, size)
        }
        voiceButton.text = if (icon == null) "点击说话" else SpannableString("  点击说话").apply {
            setSpan(ImageSpan(icon, ImageSpan.ALIGN_BOTTOM), 0, 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        voiceButton.setTextColor(foreground)
        voiceButton.background = panelButtonBackground(scope.panelColor("function", "off_key_back_color"), ctx.dp(18).toFloat())
        aiButton.refreshColors()
        clipboardButton.refreshColors()
    }

    fun updateButtonsStyle(option: String, enabled: Boolean) {
        leftMostButton.updateStyle(option, enabled)
        buttonsUi.firstButton?.updateStyle(option, enabled)
        buttonsUi.updateStyle(option, enabled)
    }

    fun toggleOptions(): Set<String> = buildSet {
        leftMostButton.option?.let { add(it) }
        buttonsUi.firstButton?.option?.let { add(it) }
        buttonsUi.root.children.forEach { (it as ToolButton).option?.let { add(it) } }
    }

    fun updateState(state: State) {
        Timber.d("Switch always ui to $state")
        animator.displayedChild = state.ordinal
        currentState = state
        updateRightMostButton(state)
        updateLeftMostButton(state)
    }

    /** Restyles the toolbar area after a scheme switch. */
    fun refreshColors() {
        leftMostButton.refreshColors()
        hideKeyboardButton.refreshColors()
        buttonsUi.refreshColors()
        clipboardUi.refreshColors()
        associationUi.refreshColors()
        if (voiceToolbar) refreshVoiceColors()
    }

    private fun updateRightMostButton(state: State) {
        val hasFirstButton = buttonsUi.firstButton != null
        val showFirst = hasFirstButton && (theme.toolBar.buttons.isNotEmpty() || state != State.Toolbar)
        rightMostButton.displayedChild = if (showFirst) 1 else 0
    }

    private fun updateLeftMostButton(state: State) {
        val buttonConfig =
            if (state == State.Toolbar) {
                theme.toolBar.primaryButton
            } else {
                theme.toolBar.buttons.firstOrNull()
            }

        val (buttonWidth, buttonHeight) = buttonsUi.getButtonSize(buttonConfig)
        leftMostButton.layoutParams = leftMostButton.layoutParams.apply {
            width = buttonWidth
            height = buttonHeight
        }
    }
}
