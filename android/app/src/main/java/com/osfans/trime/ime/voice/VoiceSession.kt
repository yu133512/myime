package com.osfans.trime.ime.voice

/** Main-thread session coordinator. Backends report events through the owning thread. */
internal class VoiceSession(
    private val scheduleLimit: (Long) -> Unit,
    private val cancelLimit: () -> Unit,
    private val now: () -> Long,
    private val render: (State) -> Unit,
    /** Starts cleaning up the text, reports the result or null once, and returns how to stop it. */
    private val refine: (String, (String?) -> Unit) -> () -> Unit = { _, done -> done(null); {} },
) {
    enum class Phase { Keyboard, Preparing, Listening, Finishing, Refining, Failed }
    enum class Retry { Speak, Permission, Settings }
    data class State(
        val phase: Phase = Phase.Keyboard,
        val message: String = "",
        val preview: String = "",
        val level: Float = 0f,
        val retry: Retry = Retry.Speak,
        /** The recognized text will be sent to the AI service set up by the user. */
        val sendsText: Boolean = false,
    )

    interface Capture {
        fun finish()
        fun cancel()
    }

    var state = State()
        private set
    private var serial = 0L
    private var editor: VoiceEditor? = null
    private var capture: Capture? = null
    private var held = false
    private var listeningSince = 0L
    private var send = false
    private val erased = mutableSetOf<Int>()
    private var previousResult = ""
    private var refining: String? = null
    private var stopRefining: (() -> Unit)? = null

    val active get() = editor != null

    private fun show(value: State) {
        state = value
        render(value)
    }

    fun begin(target: VoiceEditor, hold: Boolean): Long {
        cancel()
        editor = target
        held = hold
        show(State(Phase.Preparing))
        return serial
    }

    fun owns(ticket: Long): Boolean = ticket == serial && editor != null

    fun attach(ticket: Long, running: Capture) {
        if (owns(ticket)) capture = running else running.cancel()
    }

    /** Has the text of this recording cleaned up before it is inserted. */
    fun allowRefinement(ticket: Long) {
        if (owns(ticket) && !state.sendsText) show(state.copy(sendsText = true))
    }

    fun listening(ticket: Long) {
        if (!owns(ticket) || state.phase != Phase.Preparing) return
        listeningSince = now()
        show(state.copy(phase = Phase.Listening))
        scheduleLimit(ticket)
    }

    fun partial(ticket: Long, text: String, level: Float) {
        if (!owns(ticket) || state.phase != Phase.Listening) return
        val target = editor ?: return
        if (!target.valid()) {
            cancel()
            return
        }
        val edited = edit(text)
        val inline = target.present(edited)
        show(state.copy(preview = if (inline) "" else edited, level = level))
    }

    private fun edit(text: String): String {
        if (text != previousResult) {
            val commonLength = text.commonPrefixWith(previousResult).length
            erased.removeAll { it >= commonLength }
            previousResult = text
        }
        if (erased.isEmpty()) return text
        return buildString(text.length) {
            var index = 0
            while (index < text.length) {
                val next = text.offsetByCodePoints(index, 1)
                if (index !in erased) append(text, index, next)
                index = next
            }
        }
    }

    fun delete() {
        if (state.phase != Phase.Listening) return
        val text = previousResult
        var index = text.length
        while (index > 0) {
            index = text.offsetByCodePoints(index, -1)
            if (erased.add(index)) {
                partial(serial, text, state.level)
                return
            }
        }
    }

    fun releaseHold() {
        if (!held) return
        held = false
        if (state.phase == Phase.Listening && now() - listeningSince >= MIN_HOLD_AUDIO_MS) finish()
    }

    fun limit(ticket: Long) {
        if (owns(ticket)) finish()
    }

    fun finish(send: Boolean = false) {
        if (state.phase != Phase.Listening) return
        this.send = send
        cancelLimit()
        show(state.copy(phase = Phase.Finishing, level = 0f))
        capture?.finish()
    }

    fun complete(ticket: Long, text: String) {
        if (!owns(ticket) || refining != null) return
        val target = editor ?: return
        val edited = edit(text.trim())
        if (!target.valid()) {
            cancel()
        } else if (edited.isEmpty()) {
            fail("没有听到可识别的语音，请重说")
        } else if (state.sendsText) {
            refine(ticket, target, edited)
        } else {
            insert(target, edited, send)
        }
    }

    private fun insert(target: VoiceEditor, text: String, send: Boolean) {
        if (target.commit(text, send)) reset(State()) else fail("当前输入框无法插入语音文字")
    }

    private fun refine(ticket: Long, target: VoiceEditor, text: String) {
        refining = text
        val inline = target.present(text)
        show(state.copy(phase = Phase.Refining, preview = if (inline) "" else text, level = 0f))
        val stop = refine(text) { result ->
            if (!owns(ticket) || refining == null) return@refine
            if (target.valid()) insert(target, result ?: text, send) else cancel()
        }
        if (owns(ticket)) stopRefining = stop
    }

    /** Inserts the spoken text without waiting for the AI service. */
    fun keepSpokenText() = keepSpokenText(send)

    private fun keepSpokenText(send: Boolean) {
        val text = refining ?: return
        val target = editor ?: return
        if (target.valid()) insert(target, text, send) else cancel()
    }

    /** For when the text field or the keyboard goes away. Finished speech is kept, but never sent. */
    fun leave() = if (refining == null) cancel() else keepSpokenText(send = false)

    fun error(ticket: Long, message: String) {
        if (owns(ticket)) fail(message)
    }

    fun fail(message: String, retry: Retry = Retry.Speak) = reset(State(Phase.Failed, message, retry = retry))

    fun cancel() = reset(State())

    private fun reset(next: State) {
        serial++
        cancelLimit()
        val running = capture
        val stop = stopRefining
        val target = editor
        editor = null
        capture = null
        held = false
        send = false
        erased.clear()
        previousResult = ""
        refining = null
        stopRefining = null
        running?.cancel()
        stop?.invoke()
        target?.cancel()
        if (state != next) show(next)
    }

    companion object {
        const val LIMIT_MS = 60_000L
        private const val MIN_HOLD_AUDIO_MS = 350L
    }
}
