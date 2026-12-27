/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.ime.keyboard

import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.text.style.RelativeSizeSpan
import android.text.style.StyleSpan
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.ScrollView
import android.view.ViewConfiguration
import com.osfans.trime.ime.voice.SpaceVoiceGesture
import android.widget.TextView
import androidx.core.view.children
import androidx.core.view.updateLayoutParams
import com.osfans.trime.core.DictionaryPreparation
import com.osfans.trime.core.RimeApi
import com.osfans.trime.core.RimeKeyMapping
import com.osfans.trime.core.T9Pinyin
import com.osfans.trime.core.WanxiangLayout
import com.osfans.trime.daemon.RimeSession
import com.osfans.trime.data.prefs.AppPrefs
import com.osfans.trime.data.theme.ThemeScope
import com.osfans.trime.data.theme.model.KeyActionToken
import com.osfans.trime.data.theme.model.TextKeyboard
import com.osfans.trime.ime.broadcast.EnterKeyDisplayDelegate
import com.osfans.trime.ime.core.TrimeInputMethodService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import splitties.dimensions.dp

internal class WanxiangKeyboardView(
    private val service: TrimeInputMethodService,
    private val scope: ThemeScope,
    private val rime: RimeSession,
    private val id: String,
    private val nine: TextKeyboard,
    private val full: TextKeyboard,
    private val enterDisplay: EnterKeyDisplayDelegate,
    private val listener: KeyboardActionListener,
    private val openSymbols: () -> Unit,
) : LinearLayout(service) {
    private enum class Role { Letter, Function, Enter }

    private var numeric = false
    private var shifted = false
    private var ascii = false
    private var asciiPending: Boolean? = null
    private var sidebar: LinearLayout? = null
    private var sidebarScroll: ScrollView? = null
    private var shownInput: String? = null
    private var enter: TextView? = null
    private var deleteRepeat: Runnable? = null
    private var cancelSpaceHold: (() -> Unit)? = null
    private var menu: PopupMenu? = null

    private val size = WanxiangBoardSize(
        AppPrefs.defaultInstance().keyboard.keyboardSize.getValue(),
        service.resources.configuration.screenHeightDp,
    )
    val boardHeight get() = context.dp(size.height)

    init {
        orientation = VERTICAL
        setPadding(context.dp(3), context.dp(3), context.dp(3), context.dp(3))
        updateMode()
    }

    fun updateMode() {
        val newMode = asciiPending ?: rime.run { statusCached.isAsciiMode && !statusCached.isDisabled }
        if (childCount == 0 || newMode != ascii) {
            ascii = newMode
            shifted = false
            rebuild()
        }
    }

    fun onAsciiOptionChanged() {
        asciiPending = null
        updateMode()
    }

    fun onEditorChanged() {
        numeric = false
        shifted = false
        rebuild()
    }

    fun refreshColors() = rebuild()

    fun cancelGestures() {
        cancelSpaceHold?.invoke()
        cancelSpaceHold = null
        deleteRepeat?.let(::removeCallbacks)
        deleteRepeat = null
        menu?.dismiss()
        menu = null
    }

    private fun rebuild() {
        cancelGestures()
        removeAllViews()
        sidebar = null
        sidebarScroll = null
        shownInput = null
        enter = null
        setBackgroundColor(color("board", "keyboard_back_color"))
        when {
            numeric -> buildNumber()
            WanxiangLayout.keyboard(id, ascii) == WanxiangLayout.NINE -> buildNine()
            else -> buildFull()
        }
        refreshInput()
        refreshEnter()
    }

    private fun color(role: String, fallback: String): Int {
        val key = "wanxiang_$role"
        return scope.color(if (scope.activeColorScheme?.containsKey(key) == true) key else fallback)
    }

    private fun group(vertical: Boolean = false) = LinearLayout(context).apply {
        orientation = if (vertical) VERTICAL else HORIZONTAL
        isBaselineAligned = false
    }

    private fun LinearLayout.weighted(child: View, weight: Float = 1f, gaps: Boolean = false) {
        val vertical = orientation == VERTICAL
        // The gap is inside the cell: as a margin it would distort the weights between columns.
        val cell = if (gaps) {
            FrameLayout(context).apply {
                val gap = context.dp(3)
                setPadding(gap, gap, gap, gap)
                addView(child, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
            }
        } else {
            child
        }
        addView(cell, LayoutParams(if (vertical) LayoutParams.MATCH_PARENT else 0,
            if (vertical) 0 else LayoutParams.MATCH_PARENT, weight))
    }

    private fun tile(label: CharSequence, role: Role = Role.Function, size: Float = 17f) = TextView(context).apply {
        text = label
        textSize = size * this@WanxiangKeyboardView.size.textScale
        gravity = Gravity.CENTER
        maxLines = 1
        typeface = Typeface.DEFAULT
        val (back, fore) = when (role) {
            Role.Letter -> color("letter", "key_back_color") to color("text", "key_text_color")
            Role.Function -> color("function", "off_key_back_color") to color("text", "off_key_text_color")
            Role.Enter -> color("enter", "on_key_back_color") to color("enter_text", "on_key_text_color")
        }
        setTextColor(fore)
        background = RippleDrawable(ColorStateList.valueOf(0x40808080), GradientDrawable().apply {
            setColor(back)
            cornerRadius = context.dp(9).toFloat()
        }, null)
    }

    private fun LinearLayout.key(
        label: CharSequence,
        weight: Float = 1f,
        role: Role = Role.Function,
        size: Float = 17f,
        tap: () -> Unit,
    ): TextView = tile(label, role, size).also { view ->
        weighted(view, weight, gaps = true)
        view.setOnClickListener {
            feedback(view)
            tap()
        }
    }

    private fun feedback(view: View, longPress: Boolean = false) {
        InputFeedbackManager.keyPressSound()
        InputFeedbackManager.keyPressVibrate(view, longPress)
    }

    private fun TextView.hold(action: () -> Unit) = setOnLongClickListener {
        feedback(it, true)
        action()
        true
    }

    private fun buildNine() {
        val keys = nine.keys
        val grid = group()
        weighted(grid)
        val main = group(vertical = true)
        grid.weighted(main, 4.3f)
        val upper = group()
        main.weighted(upper, 3f)
        val scroll = ScrollView(context).apply {
            isVerticalScrollBarEnabled = false
            background = tile("", Role.Function).background
        }
        sidebarScroll = scroll
        val items = group(vertical = true)
        sidebar = items
        scroll.addView(items)
        scroll.addOnLayoutChangeListener { _, _, top, _, bottom, _, oldTop, _, oldBottom ->
            if (bottom - top != oldBottom - oldTop) resizeSidebar(items, bottom - top)
        }
        upper.weighted(scroll, gaps = true)
        val digits = group(vertical = true)
        upper.weighted(digits, 3.3f)
        for (row in keys.take(9).chunked(3)) {
            val line = group()
            digits.weighted(line)
            for (definition in row) {
                val digit = (definition.click as? KeyActionToken.Plain)?.token?.singleOrNull() ?: continue
                line.key(definition.label, role = Role.Letter) { inputDigit(digit) }.hold { literal(digit.toString()) }
            }
        }
        val bottom = group()
        main.weighted(bottom)
        bottomKeys(bottom, keys.drop(11).take(4))

        val right = group(vertical = true)
        grid.weighted(right)
        repeatDelete(right.key(keys[9].label, tap = ::delete))
        right.key(keys[10].label) { engine { clearComposition() } }
        enter = right.key(keys[15].label, 2f, Role.Enter, tap = ::enterKey)
    }

    private fun buildFull() {
        val keys = full.keys
        var index = 0
        for (count in listOf(10, 9, 7)) {
            val row = group()
            weighted(row)
            if (count == 9) row.weighted(View(context), .5f)
            if (count == 7) row.key("⇧", 1.5f) {
                shifted = !shifted
                rebuild()
            }
            for (definition in keys.subList(index, index + count)) {
                val token = definition.click as? KeyActionToken.Plain ?: continue
                val label = if (shifted) token.token.uppercase() else token.token
                val view = row.key(label, role = Role.Letter) {
                    typeLetter(label)
                    if (shifted) {
                        shifted = false
                        rebuild()
                    }
                }
                val long = (definition.longClick as? KeyActionToken.Plain)?.token
                if (long != null) view.hold { literal(long) }
            }
            if (count == 9) row.weighted(View(context), .5f)
            if (count == 7) repeatDelete(row.key("⌫", 1.5f, tap = ::delete))
            index += count
        }
        val bottom = group()
        weighted(bottom)
        bottomKeys(bottom, keys.drop(26).take(4))
        enter = bottom.key(keys[30].label, 1.15f, Role.Enter, 15f, ::enterKey)
    }

    private fun bottomKeys(row: LinearLayout, keys: List<TextKeyboard.TextKey>) {
        row.key(keys[0].label, 1.15f) {
            engine {
                if (statusCached.isComposing) commitComposition()
                withContext(Dispatchers.Main) { if (isAttachedToWindow) openSymbols() }
            }
        }
        row.key(keys[1].label, .8f, Role.Letter) {
            if (canCompose()) {
                // Keep the engine schema and its ASCII option while the keypad is open.
                engine { if (statusCached.isComposing) commitComposition() }
                numeric = true
                rebuild()
            }
        }
        val space = row.key(keys[2].label, 2.1f, Role.Letter, tap = ::space)
        val userHold = keys[2].longClick
        if (userHold != null) space.hold { listener.onAction(scope.theme.resolveAction(userHold)) }
        else bindSpaceVoice(space)
        val main = if (ascii) "英" else "中"
        val other = if (ascii) "中" else "英"
        val label = SpannableString("$main$other").apply {
            setSpan(StyleSpan(Typeface.BOLD), 0, 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            setSpan(RelativeSizeSpan(.65f), 1, 2, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            setSpan(ForegroundColorSpan(color("secondary", "key_symbol_color")), 1, 2, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        val language = row.key(label, .85f, Role.Letter, tap = ::toggleAscii)
        language.contentDescription = if (ascii) "切到中文，长按切换布局" else "切到英文，长按切换布局"
        language.hold { layoutMenu(language) }
    }

    @android.annotation.SuppressLint("ClickableViewAccessibility")
    private fun bindSpaceVoice(view: TextView) {
        val gesture = SpaceVoiceGesture(ViewConfiguration.get(context).scaledTouchSlop)
        val timeout = Runnable {
            gesture.timeout {
                service.startVoice(hold = true).also { if (it) feedback(view, longPress = true) }
            }
        }
        cancelSpaceHold = {
            view.removeCallbacks(timeout)
            if (gesture.end()) service.cancelVoice()
        }
        view.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    gesture.down(event.x, event.y)
                    view.postDelayed(timeout, SpaceVoiceGesture.HOLD_MS)
                    false
                }
                MotionEvent.ACTION_MOVE -> {
                    gesture.move(event.x, event.y)
                    false
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    view.removeCallbacks(timeout)
                    if (gesture.end()) {
                        view.isPressed = false
                        if (event.actionMasked == MotionEvent.ACTION_UP) service.releaseVoiceHold()
                        else service.cancelVoice()
                        true
                    } else {
                        false
                    }
                }
                else -> false
            }
        }
    }

    private fun buildNumber() {
        for (digits in listOf("123", "456", "789", ".0-")) {
            val row = group()
            weighted(row)
            for (digit in digits) row.key(digit.toString(), role = Role.Letter) { literal(digit.toString()) }
            when (digits) {
                "123" -> repeatDelete(row.key("⌫", tap = ::delete))
                "456" -> row.key("返回") {
                    numeric = false
                    rebuild()
                }
                "789" -> row.key("空格", tap = ::space)
                else -> enter = row.key("换行", role = Role.Enter, tap = ::enterKey)
            }
        }
    }

    private fun layoutMenu(anchor: View) {
        val target = if (id == WanxiangLayout.NINE) WanxiangLayout.FULL else WanxiangLayout.NINE
        menu?.dismiss()
        menu = PopupMenu(context, anchor).apply {
            menu.add(if (target == WanxiangLayout.NINE) "切到九键" else "切到 26 键")
                .setOnMenuItemClickListener { service.switchWanxiangLayout(target); true }
            menu.add("切换输入法").setOnMenuItemClickListener { service.showImePicker(); true }
            show()
        }
    }

    fun refreshEnter() {
        enter?.text = enterDisplay.keyLabel.let { if (it == EnterKeyDisplayDelegate.DEFAULT_LABEL) "换行" else it }
    }

    fun refreshInput() {
        val list = sidebar ?: return
        val raw = rime.run { t9Input }
        if (shownInput == raw) return
        shownInput = raw
        list.removeAllViews()
        val entries = if (raw.isEmpty()) SYMBOLS else T9Pinyin.choices(raw)
        for (entry in entries) {
            val item = tile(entry, size = 15f)
            list.addView(item, LayoutParams(LayoutParams.MATCH_PARENT, context.dp(36)))
            item.setOnClickListener {
                feedback(item)
                if (raw.isEmpty()) {
                    literal(entry)
                } else {
                    T9Pinyin.lock(raw, entry)?.let { replacement -> engine { replaceT9Input(raw, replacement) } }
                }
            }
        }
        sidebarScroll?.height?.takeIf { it > 0 }?.let { resizeSidebar(list, it) }
        sidebarScroll?.scrollTo(0, 0)
    }

    private fun resizeSidebar(list: LinearLayout, height: Int) {
        // Divide the measured viewport so that four entries fit at any display density.
        list.children.forEachIndexed { index, item ->
            val itemHeight = (index + 1) * height / 4 - index * height / 4
            if (item.layoutParams.height != itemHeight) item.updateLayoutParams { this.height = itemHeight }
        }
    }

    private fun repeatDelete(view: TextView) {
        view.contentDescription = "删除"
        view.setOnTouchListener { _, motion ->
            if (motion.actionMasked == MotionEvent.ACTION_UP || motion.actionMasked == MotionEvent.ACTION_CANCEL) {
                deleteRepeat?.let(::removeCallbacks)
                deleteRepeat = null
            }
            false
        }
        view.hold {
            val timer = object : Runnable {
                override fun run() {
                    if (deleteRepeat !== this || !view.isPressed) return
                    delete()
                    postDelayed(this, 65L)
                }
            }
            deleteRepeat = timer
            timer.run()
        }
    }

    private fun canCompose() = service.dictionaryPreparation.value == DictionaryPreparation.Ready

    private fun engine(action: suspend RimeApi.() -> Unit) {
        if (!canCompose()) return
        val connection = service.currentInputConnection
        service.postRimeJob {
            if (dictionaryPreparation.value == DictionaryPreparation.Ready && service.currentInputConnection === connection) action()
        }
    }

    private fun inputDigit(digit: Char) {
        engine {
            val raw = getRawInput()
            when {
                digit != '1' -> replaceT9Input(raw, raw + digit)
                raw.isEmpty() -> commitLiteral("@")
                !raw.endsWith("'") -> replaceT9Input(raw, "$raw'")
            }
        }
    }

    private fun typeLetter(text: String) {
        if (service.dispatchUnpreparedText(text)) return
        engine { processKey(text.single().code) }
    }

    private fun literal(text: String) {
        if (service.dispatchUnpreparedText(text)) return
        engine { commitLiteral(text) }
    }

    private fun delete() {
        if (service.dispatchUnpreparedKey(KeyEvent.KEYCODE_DEL)) return
        engine {
            val raw = getRawInput()
            if (statusCached.schemaId == WanxiangLayout.NINE && !statusCached.isAsciiMode && raw.isNotEmpty() &&
                raw.all { it in 'a'..'z' || it in '2'..'9' || it == '\'' }
            ) {
                replaceT9Input(raw, T9Pinyin.delete(raw))
            } else {
                processKey(RimeKeyMapping.RimeKey_BackSpace)
            }
        }
    }

    private fun space() {
        if (service.dispatchUnpreparedKey(KeyEvent.KEYCODE_SPACE)) return
        engine {
            if (statusCached.schemaId != WanxiangLayout.NINE || getRawInput().isEmpty()) {
                processKey(RimeKeyMapping.RimeKey_space)
            } else if (!selectCandidate(0, global = true)) {
                commitComposition()
            }
        }
    }

    private fun enterKey() {
        if (!service.dispatchUnpreparedKey(KeyEvent.KEYCODE_ENTER)) listener.onKey(KeyEvent.KEYCODE_ENTER, 0)
    }

    private fun toggleAscii() {
        val target = !ascii
        if (!canCompose()) {
            asciiPending = target
            service.setPreparationAscii(target)
            updateMode()
            return
        }
        asciiPending = target
        service.postRimeJob {
            if (statusCached.isComposing) commitComposition()
            setRuntimeOption("ascii_mode", target)
        }
        updateMode()
    }

    private companion object {
        val SYMBOLS = listOf("，", "。", "？", "！", "、", "；", "：", "…", "（", "）", "《", "》")
    }
}
