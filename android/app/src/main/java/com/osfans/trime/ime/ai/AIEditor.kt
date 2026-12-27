package com.osfans.trime.ime.ai

import com.osfans.trime.ai.AIAction
import com.osfans.trime.ai.AIWire

/** The text that will be sent, exactly as shown to the user. */
internal sealed class AISource(val caption: String) {
    abstract val text: String

    data class Selection(override val text: String) : AISource("选中的文字")
    data class BeforeCursor(override val text: String) : AISource("只处理光标前能读取到的部分")
    data class Message(override val text: String) : AISource("你选择的剪贴板消息")
}

/** The operations needed on the text field that was focused when the panel opened. */
internal interface AIField {
    fun isCurrent(): Boolean
    fun hasSelection(): Boolean
    fun selectedText(): CharSequence?
    fun textBeforeCursor(length: Int): CharSequence?
    fun collapseSelection(): Boolean

    /** Deletes [delete] UTF-16 units before the cursor, then types [text] over any selection. */
    fun edit(delete: Int, text: String): Boolean
}

internal class AIEditor(private val field: AIField) {
    enum class Outcome { Applied, SourceChanged, SelectionActive, Unavailable }

    fun read(action: AIAction): AISource? {
        if (!field.isCurrent()) return null
        val selected = field.selectedText()?.toString().orEmpty()
        if (selected.isNotBlank()) return AISource.Selection(selected)
        if (field.hasSelection() || action == AIAction.Reply) return null
        // Enough to tell that a text is over the limit even if every character is an emoji.
        val before = field.textBeforeCursor(READ_LIMIT)?.toString().orEmpty()
        val whole = if (before.firstOrNull()?.isLowSurrogate() == true) before.drop(1) else before
        return whole.takeIf { it.isNotBlank() }?.let(AISource::BeforeCursor)
    }

    fun canReplace(source: AISource): Boolean {
        if (!field.isCurrent()) return false
        return when (source) {
            is AISource.Selection -> field.selectedText()?.toString() == source.text
            is AISource.BeforeCursor -> !selectionActive() &&
                field.textBeforeCursor(source.text.length)?.toString() == source.text
            is AISource.Message -> false
        }
    }

    fun replace(source: AISource, text: String): Outcome {
        if (!field.isCurrent()) return Outcome.Unavailable
        if (!canReplace(source)) return Outcome.SourceChanged
        val delete = if (source is AISource.BeforeCursor) source.text.length else 0
        return if (field.edit(delete, text)) Outcome.Applied else Outcome.Unavailable
    }

    fun insert(text: String): Outcome {
        if (!field.isCurrent()) return Outcome.Unavailable
        if (selectionActive() && (!field.collapseSelection() || !field.selectedText().isNullOrEmpty())) {
            return Outcome.SelectionActive
        }
        return if (field.edit(0, text)) Outcome.Applied else Outcome.Unavailable
    }

    private fun selectionActive() = field.hasSelection() || !field.selectedText().isNullOrEmpty()

    private companion object {
        const val READ_LIMIT = (AIWire.INPUT_LIMIT + 1) * 2
    }
}
