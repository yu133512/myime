package com.osfans.trime.ime.voice

/** Writes only to the connection captured when this session was started. */
internal class VoiceEditor(
    private val current: () -> Boolean,
    private val compose: (String) -> Boolean,
    private val finishComposition: () -> Unit,
    private val insert: (String) -> Boolean,
    private val enter: () -> Unit,
    allowComposing: Boolean = true,
) {
    private var inline = allowComposing
    private var composing = false
    private var closed = false
    private var commitAttempted = false
    private var lastText = ""

    fun valid() = !closed && current()

    fun present(text: String): Boolean {
        if (!valid() || !inline) return false
        if (text == lastText) return true
        inline = safely { compose(text) }
        if (inline) {
            composing = text.isNotEmpty()
            lastText = text
        }
        return inline
    }

    fun commit(text: String, send: Boolean): Boolean {
        if (!valid() || text.isEmpty() || commitAttempted) return false
        commitAttempted = true
        val inserted = safely { insert(text) }
        if (inserted) {
            closed = true
            composing = false
            if (send && current()) safely { enter(); true }
        }
        return inserted
    }

    fun cancel() {
        if (composing && valid()) {
            safely {
                if (compose("")) finishComposition()
                true
            }
        }
        closed = true
        composing = false
    }

    private inline fun safely(operation: () -> Boolean): Boolean = try {
        operation()
    } catch (_: RuntimeException) {
        false
    }
}
