package com.osfans.trime.ime.ai

import com.osfans.trime.ai.AIAction
import com.osfans.trime.ai.AIError
import com.osfans.trime.ai.AIException
import com.osfans.trime.ime.ai.AIState.Phase
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers

private class Field(var before: String = "", var after: String = "", var selection: String = "") : AIField {
    var current = true
    var readable = true
    var accepts = true
    var canCollapse = true
    var edits = 0
    val content get() = before + selection + after

    override fun isCurrent() = current
    override fun hasSelection() = selection.isNotEmpty()
    override fun selectedText() = selection.takeIf { readable && it.isNotEmpty() }
    override fun textBeforeCursor(length: Int) = if (readable) before.takeLast(length) else null
    override fun collapseSelection(): Boolean {
        if (!canCollapse) return false
        before += selection
        selection = ""
        return true
    }

    override fun edit(delete: Int, text: String): Boolean {
        edits++
        if (!accepts) return false
        before = before.dropLast(delete) + text
        selection = ""
        return true
    }
}

private class Fixture(val field: Field, var messages: List<String> = emptyList(), var problem: AIError? = null) {
    val sent = mutableListOf<Pair<AIAction, String>>()
    val copied = mutableListOf<String>()
    var answers = CompletableDeferred<List<String>>()
    val session = AISession(
        CoroutineScope(Dispatchers.Unconfined),
        configuration = { problem },
        perform = { action, text -> sent += action to text; answers.await() },
        recentMessages = { messages },
        copy = { copied += it },
        render = {},
    )
    val state get() = session.state

    fun open(action: AIAction = AIAction.Polish, confirm: Boolean = false) = apply {
        session.open(action, AIEditor(field), confirm)
    }

    fun answer(vararg results: String) = apply {
        session.start()
        answers.complete(results.toList())
    }
}

class AISessionTest : FunSpec({
    test("prefers the selection, and sends exactly what is shown only after start") {
        val fixture = Fixture(Field("前面", "后面", "选中")).open()
        fixture.state.source shouldBe AISource.Selection("选中")
        fixture.sent shouldBe emptyList()
        fixture.answer("结果")
        fixture.sent shouldBe listOf(AIAction.Polish to "选中")
        fixture.state.run { phase to replaceable } shouldBe (Phase.Result to true)
        fixture.field.content shouldBe "前面选中后面"
        fixture.session.replace()
        fixture.field.content shouldBe "前面结果后面"
        fixture.state.phase shouldBe Phase.Closed
    }

    test("replaces text before the cursor including emoji and combining characters") {
        val original = "你好👨‍👩‍👧e\u0301😀"
        val fixture = Fixture(Field(original, "尾")).open().answer("新👍")
        fixture.sent.single().second shouldBe original
        fixture.session.replace()
        fixture.field.content shouldBe "新👍尾"
    }

    test("does not replace after the text or selection changed") {
        for (change in listOf<Field.() -> Unit>(
            { before = "改了" }, { before += "多" }, { selection = "选" }, { readable = false },
        )) {
            val fixture = Fixture(Field("原文")).open().answer("结果")
            fixture.field.change()
            val content = fixture.field.content
            fixture.session.replace()
            fixture.field.content shouldBe content
            fixture.field.edits shouldBe 0
            fixture.state.run { phase to replaceable } shouldBe (Phase.Result to false)
        }
        val fixture = Fixture(Field(selection = "甲")).open().answer("结果")
        fixture.field.selection = "乙"
        fixture.session.refresh()
        fixture.state.replaceable shouldBe false
        fixture.field.selection = "甲"
        fixture.session.refresh()
        fixture.state.replaceable shouldBe true
    }

    test("inserting keeps the selected text") {
        val fixture = Fixture(Field("前", "后", "选中")).open().answer("结果")
        fixture.field.canCollapse = false
        fixture.session.insert("结果")
        fixture.field.content shouldBe "前选中后"
        fixture.state.message shouldBe "请先取消文字选中，再插入。"
        fixture.field.canCollapse = true
        fixture.session.insert("别的文字")
        fixture.field.edits shouldBe 0
        fixture.session.insert("结果")
        fixture.field.content shouldBe "前选中结果后"
    }

    test("a lost or failing connection keeps the result for copying") {
        val fixture = Fixture(Field("原文")).open().answer("结果")
        fixture.field.accepts = false
        fixture.session.replace()
        fixture.state.phase shouldBe Phase.Result
        fixture.field.current = false
        fixture.session.insert("结果")
        fixture.field.edits shouldBe 1
        fixture.session.copyResult()
        fixture.copied shouldBe listOf("结果")
    }

    test("late results are discarded after closing, cancelling or switching") {
        for (leave in listOf<AISession.() -> Unit>({ close() }, { cancel() }, { select(AIAction.Translate) })) {
            val fixture = Fixture(Field("原文")).open()
            fixture.session.start()
            fixture.state.phase shouldBe Phase.Working
            fixture.session.leave()
            val left = fixture.state
            fixture.answers.complete(listOf("迟到"))
            fixture.state shouldBe left
            left.results shouldBe emptyList()
        }
    }

    test("replies come from the selection or from a message the user picks") {
        val selected = Fixture(Field(selection = "在吗"), listOf("历史")).open(AIAction.Reply)
        selected.state.source shouldBe AISource.Selection("在吗")

        val fixture = Fixture(Field("我正在写的内容"), listOf("晚上吃饭吗", "旧消息")).open(AIAction.Reply)
        fixture.state.run { phase to messages } shouldBe (Phase.Messages to listOf("晚上吃饭吗", "旧消息"))
        fixture.session.start()
        fixture.session.choose("不在列表里")
        fixture.sent shouldBe emptyList()
        fixture.session.choose("晚上吃饭吗")
        fixture.session.refresh()
        fixture.answer("好", "行", "改天")
        fixture.sent shouldBe listOf(AIAction.Reply to "晚上吃饭吗")
        fixture.state.replaceable shouldBe false
        fixture.session.insert("行")
        fixture.field.content shouldBe "我正在写的内容行"
    }

    test("explains when there is nothing to work on") {
        Fixture(Field(" \n")).open().state.phase shouldBe Phase.Empty
        Fixture(Field("文字").apply { readable = false }).open().state.phase shouldBe Phase.Empty
        val fixture = Fixture(Field()).open(AIAction.Reply)
        fixture.state.message shouldBe "请先复制对方的消息，或在输入框选中文字。"
        fixture.field.selection = "新选中"
        fixture.session.refresh()
        fixture.state.source shouldBe AISource.Selection("新选中")
    }

    test("reads nothing in a private field before the user agrees") {
        val fixture = Fixture(Field("私密")).open(confirm = true)
        fixture.session.refresh()
        fixture.session.select(AIAction.Correct)
        fixture.session.start()
        fixture.state shouldBe AIState(Phase.Confirm, AIAction.Correct)
        fixture.session.confirm()
        fixture.state.source shouldBe AISource.BeforeCursor("私密")
        fixture.sent shouldBe emptyList()
    }

    test("missing settings block the panel, and failures keep the text for another try") {
        val blocked = Fixture(Field("原文"), problem = AIError.NotConfigured).open()
        blocked.state.run { phase to needsSettings } shouldBe (Phase.Blocked to true)
        blocked.session.start()
        blocked.sent shouldBe emptyList()

        val fixture = Fixture(Field("原文")).open()
        fixture.session.start()
        fixture.answers.completeExceptionally(AIException(AIError.InvalidKey))
        fixture.state.run { Triple(phase, message, needsSettings) } shouldBe
            Triple(Phase.Failed, AIError.InvalidKey.message, true)
        fixture.answers = CompletableDeferred(listOf("结果"))
        fixture.session.start()
        fixture.state.results shouldBe listOf("结果")
        fixture.sent.size shouldBe 2
    }

    test("a very long text is read far enough to be recognized as too long") {
        val fixture = Fixture(Field("😀".repeat(7000))).open()
        com.osfans.trime.ai.AIWire.isTooLong(fixture.state.source!!.text) shouldBe true
    }
})
