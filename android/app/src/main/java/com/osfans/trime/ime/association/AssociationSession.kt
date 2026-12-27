package com.osfans.trime.ime.association

/** Follows what was just typed and suggests what usually comes next. Rules: shared/association/README.md. */
internal class AssociationSession(
    private val table: AssociationTable,
    private val habits: AssociationHabits,
    private val changed: () -> Unit = {},
) {
    /** Han characters directly before the cursor that came from this keyboard. */
    var context = ""
        private set
    var suggestions: List<String> = emptyList()
        private set
    private var lastText = ""

    fun committed(text: String, learn: Boolean) {
        val tail = text.takeLastWhile(::isHan)
        if (tail.isEmpty()) return reset()
        if (tail.length < text.length) {
            context = ""
            lastText = ""
        }
        if (learn) learn(tail)
        context = (context + tail).takeLast(CONTEXT_LIMIT)
        lastText = tail
        suggestions = suggest()
    }

    fun reset() {
        context = ""
        lastText = ""
        suggestions = emptyList()
    }

    /** Hides the row but keeps the context, so the next word is still learned. */
    fun hide() {
        suggestions = emptyList()
    }

    private fun learn(text: String) {
        val words = split(text)
        val pairs = LinkedHashSet<Pair<String, String>>()
        words.zipWithNext().forEach(pairs::add)
        if (lastText.isNotEmpty()) {
            // A lone character at the edge of a longer text is usually part of a word the list lacks.
            for (from in setOf(lastText, split(lastText).last())) {
                if (from.length == 1 && from != lastText) continue
                for (to in setOf(text, words.first())) if (to.length > 1 || to == text) pairs += from to to
            }
        }
        pairs.removeAll { (from, to) -> from.length > WORD_LIMIT || to.length > WORD_LIMIT }
        if (pairs.isEmpty()) return
        pairs.forEach { (from, to) -> habits.record(from, to) }
        changed()
    }

    /** Longest known word first. */
    private fun split(text: String): List<String> = buildList {
        var start = 0
        while (start < text.length) {
            val size = (minOf(WORD_LIMIT, text.length - start) downTo 2)
                .firstOrNull { text.substring(start, start + it) in table } ?: 1
            add(text.substring(start, start + size))
            start += size
        }
    }

    private fun suggest(): List<String> {
        val usual = mutableListOf<String>()
        val once = mutableListOf<String>()
        val common = mutableListOf<String>()
        for (size in minOf(WORD_LIMIT, context.length) downTo 1) {
            if (size == 1 && (usual.isNotEmpty() || once.isNotEmpty() || common.isNotEmpty())) break
            val word = context.takeLast(size)
            habits.next(word).forEach { (if (it.count >= USUAL) usual else once) += it.next }
            common += table.next(word)
        }
        return (usual + common.take(3) + once + common.drop(3)).distinct().take(SUGGESTION_LIMIT)
    }

    companion object {
        const val WORD_LIMIT = 4
        const val CONTEXT_LIMIT = 8
        const val SUGGESTION_LIMIT = 15
        const val USUAL = 2

        fun isHan(char: Char) = char in '\u3400'..'\u9fff'
    }
}
