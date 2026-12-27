package com.osfans.trime.ime.ai

import com.osfans.trime.ai.AIAction
import com.osfans.trime.ai.AIError
import com.osfans.trime.ai.AIException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch

internal data class AIState(
    val phase: Phase = Phase.Closed,
    val action: AIAction = AIAction.Polish,
    val source: AISource? = null,
    val messages: List<String> = emptyList(),
    val results: List<String> = emptyList(),
    val replaceable: Boolean = false,
    val message: String = "",
    val needsSettings: Boolean = false,
) {
    enum class Phase { Closed, Checking, Confirm, Blocked, Empty, Messages, Ready, Working, Result, Failed }
}

/**
 * The state of the AI panel. The service owns it, so that a request and its result survive a rebuild
 * of the keyboard. Only [start] sends anything. Everything runs on the main thread.
 */
internal class AISession(
    private val scope: CoroutineScope,
    private val configuration: suspend () -> AIError?,
    private val perform: suspend (AIAction, String) -> List<String>,
    private val recentMessages: suspend () -> List<String>,
    private val copy: (String) -> Unit,
    private val render: (AIState) -> Unit,
) {
    var state = AIState()
        private set
    val active get() = state.phase != AIState.Phase.Closed

    private var editor: AIEditor? = null
    private var job: Job? = null

    fun open(action: AIAction, editor: AIEditor, confirm: Boolean) {
        job?.cancel()
        this.editor = editor
        show(AIState(if (confirm) AIState.Phase.Confirm else AIState.Phase.Checking, action))
        if (!confirm) check()
    }

    fun confirm() {
        if (state.phase != AIState.Phase.Confirm) return
        show(AIState(AIState.Phase.Checking, state.action))
        check()
    }

    private fun check() {
        job = scope.launch {
            val error = configuration()
            if (error == null) {
                load()
            } else {
                show(
                    AIState(
                        AIState.Phase.Blocked, state.action,
                        message = error.message, needsSettings = error != AIError.Unsupported,
                    ),
                )
            }
        }
    }

    fun select(action: AIAction) {
        if (!active || action == state.action) return
        when (state.phase) {
            AIState.Phase.Checking, AIState.Phase.Confirm, AIState.Phase.Blocked -> show(state.copy(action = action))
            else -> {
                job?.cancel()
                show(state.copy(action = action))
                load()
            }
        }
    }

    private fun load() {
        val source = editor?.read(state.action)
        when {
            source != null -> show(AIState(AIState.Phase.Ready, state.action, source))
            state.action == AIAction.Reply -> pickMessage()
            else -> show(AIState(AIState.Phase.Empty, state.action, message = NO_TEXT))
        }
    }

    /** Lists clipboard history for the user to choose from. Nothing is chosen or sent automatically. */
    fun pickMessage() {
        if (!active) return
        job?.cancel()
        job = scope.launch {
            val messages = recentMessages()
            show(
                if (messages.isEmpty()) {
                    AIState(AIState.Phase.Empty, state.action, message = NO_MESSAGE)
                } else {
                    AIState(AIState.Phase.Messages, state.action, messages = messages)
                },
            )
        }
    }

    fun choose(message: String) {
        if (state.phase != AIState.Phase.Messages || message !in state.messages) return
        show(AIState(AIState.Phase.Ready, state.action, AISource.Message(message)))
    }

    /** Follows changes made in the text field while the panel is open. */
    fun refresh() {
        val source = state.source
        when (state.phase) {
            AIState.Phase.Ready -> if (source !is AISource.Message) load()
            AIState.Phase.Empty, AIState.Phase.Messages -> editor?.read(state.action)?.let {
                job?.cancel()
                show(AIState(AIState.Phase.Ready, state.action, it))
            }
            AIState.Phase.Result -> show(state.copy(replaceable = canReplace(source)))
            else -> {}
        }
    }

    /** Sends the text on screen, and only that. */
    fun start() {
        val source = state.source ?: return
        if (state.phase != AIState.Phase.Ready && state.phase != AIState.Phase.Result && state.phase != AIState.Phase.Failed) return
        val action = state.action
        job?.cancel()
        show(AIState(AIState.Phase.Working, action, source))
        job = scope.launch {
            val next = try {
                val results = perform(action, source.text)
                AIState(AIState.Phase.Result, action, source, results = results, replaceable = canReplace(source))
            } catch (failure: AIException) {
                AIState(
                    AIState.Phase.Failed, action, source,
                    message = failure.error.message, needsSettings = failure.error in SETTINGS_ERRORS,
                )
            }
            ensureActive()
            show(next)
        }
    }

    fun cancel() {
        if (state.phase != AIState.Phase.Working) return
        job?.cancel()
        show(AIState(AIState.Phase.Ready, state.action, state.source))
        refresh()
    }

    fun replace() {
        val source = state.source ?: return
        val result = state.results.firstOrNull() ?: return
        finish(editor?.replace(source, result))
    }

    fun insert(result: String) {
        if (result in state.results) finish(editor?.insert(result))
    }

    fun copyResult() {
        copy(state.results.firstOrNull() ?: return)
        show(state.copy(message = "已复制"))
    }

    private fun finish(outcome: AIEditor.Outcome?) = when (outcome) {
        AIEditor.Outcome.SourceChanged -> show(state.copy(replaceable = false, message = ""))
        AIEditor.Outcome.SelectionActive -> show(state.copy(message = "请先取消文字选中，再插入。"))
        AIEditor.Outcome.Unavailable -> show(state.copy(message = "无法写入当前输入框，可以复制结果。"))
        AIEditor.Outcome.Applied, null -> close()
    }

    private fun canReplace(source: AISource?) = source != null && editor?.canReplace(source) == true

    fun close() {
        job?.cancel()
        job = null
        editor = null
        if (active) show(AIState())
    }

    private fun show(next: AIState) {
        if (next == state) return
        state = next
        render(next)
    }

    private companion object {
        const val NO_TEXT = "请选中文字，或在光标前输入要处理的文字。"
        const val NO_MESSAGE = "请先复制对方的消息，或在输入框选中文字。"
        val SETTINGS_ERRORS = setOf(
            AIError.NotConfigured, AIError.InvalidAddress, AIError.InvalidKey, AIError.NotFound,
            AIError.RequestRejected, AIError.Redirect, AIError.SettingsUnavailable, AIError.KeyUnreadable,
        )
    }
}
