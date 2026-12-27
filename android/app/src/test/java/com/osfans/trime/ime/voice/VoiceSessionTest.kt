package com.osfans.trime.ime.voice

import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe

class VoiceSessionTest : FunSpec({
    test("start, stream partials, finish and ignore repeated completions") {
        val fixture = Fixture()
        val ticket = fixture.begin()
        fixture.session.state.phase shouldBe VoiceSession.Phase.Preparing
        fixture.session.listening(ticket)
        fixture.session.partial(ticket, "你", .5f)
        fixture.session.partial(ticket, "你好", .6f)
        fixture.session.state.preview shouldBe ""
        fixture.session.state.level shouldBe .6f
        fixture.composed shouldBe listOf("你", "你好")
        fixture.session.finish()
        fixture.session.state.phase shouldBe VoiceSession.Phase.Finishing
        fixture.capture.finished shouldBe true
        fixture.session.complete(ticket, "你好")
        fixture.session.complete(ticket, "迟到")
        fixture.inserted shouldBe listOf("你好")
        fixture.enters shouldBe 0
        fixture.session.state.phase shouldBe VoiceSession.Phase.Keyboard
    }

    test("send invokes enter after exactly one successful commit") {
        val fixture = Fixture()
        val ticket = fixture.listen()
        fixture.session.finish(send = true)
        fixture.session.complete(ticket, "你好")
        fixture.events shouldBe listOf("commit:你好", "enter")
    }

    test("cancel clears composing text and invalidates late recognizer callbacks") {
        val fixture = Fixture()
        val old = fixture.listen()
        fixture.session.partial(old, "测试", 0f)
        fixture.session.cancel()
        fixture.capture.cancelled shouldBe true
        fixture.composed shouldBe listOf("测试", "")
        val current = fixture.listen()
        fixture.session.partial(old, "迟到", 0f)
        fixture.session.complete(old, "迟到")
        fixture.session.owns(current) shouldBe true
        fixture.inserted shouldBe emptyList()
    }

    test("sixty second deadline finishes even in silence") {
        val fixture = Fixture()
        val ticket = fixture.listen()
        fixture.deadline shouldBe 60_000L
        fixture.session.partial(ticket, "", 0f)
        fixture.session.state.phase shouldBe VoiceSession.Phase.Listening
        fixture.now = 60_000
        fixture.session.limit(ticket)
        fixture.capture.finished shouldBe true
        fixture.session.complete(ticket, "")
        fixture.session.state.phase shouldBe VoiceSession.Phase.Failed
        fixture.inserted shouldBe emptyList()
    }

    test("connection change discards the result and stops capture") {
        val fixture = Fixture()
        val ticket = fixture.listen()
        fixture.session.partial(ticket, "旧", 0f)
        fixture.current = false
        fixture.session.complete(ticket, "旧输入框")
        fixture.capture.cancelled shouldBe true
        fixture.composed shouldBe listOf("旧")
        fixture.inserted shouldBe emptyList()
    }

    test("when composing is rejected, use the preview and commit once") {
        val fixture = Fixture()
        fixture.inline = false
        val ticket = fixture.listen()
        fixture.session.partial(ticket, "你", 0f)
        fixture.session.partial(ticket, "你好", 0f)
        fixture.session.state.preview shouldBe "你好"
        fixture.session.finish()
        fixture.session.complete(ticket, "你好")
        fixture.composed shouldBe listOf("你")
        fixture.inserted shouldBe listOf("你好")
    }

    test("delete removes a recognized character without deleting newly recognized speech") {
        val fixture = Fixture()
        val ticket = fixture.listen()
        fixture.session.partial(ticket, "你好错", 0f)
        fixture.session.delete()
        fixture.session.partial(ticket, "你好错世界", 0f)
        fixture.session.finish()
        fixture.session.complete(ticket, "你好错世界")
        fixture.inserted shouldBe listOf("你好世界")
    }

    test("editor rejection prevents send") {
        val fixture = Fixture()
        fixture.acceptInsert = false
        val ticket = fixture.listen()
        fixture.session.finish(send = true)
        fixture.session.complete(ticket, "失败")
        fixture.session.state.phase shouldBe VoiceSession.Phase.Failed
        fixture.enters shouldBe 0
    }

    test("permission denial and audio focus loss expose the appropriate retry actions") {
        val fixture = Fixture()
        fixture.session.fail("麦克风权限未授权", VoiceSession.Retry.Permission)
        fixture.session.state.retry shouldBe VoiceSession.Retry.Permission
        fixture.session.fail("请在系统设置中允许使用麦克风", VoiceSession.Retry.Settings)
        fixture.session.state.retry shouldBe VoiceSession.Retry.Settings
        val ticket = fixture.listen()
        fixture.session.partial(ticket, "未提交", 0f)
        fixture.session.error(ticket, "录音被通话或其他应用中断，请重说")
        fixture.session.state.retry shouldBe VoiceSession.Retry.Speak
        fixture.capture.cancelled shouldBe true
        fixture.composed.last() shouldBe ""
        fixture.inserted shouldBe emptyList()
    }

    test("early hold release keeps listening, long hold release finalizes") {
        val fixture = Fixture()
        val first = fixture.begin(hold = true)
        fixture.session.releaseHold()
        fixture.session.listening(first)
        fixture.capture.finished shouldBe false
        fixture.session.cancel()
        fixture.listen(hold = true)
        fixture.now = 350
        fixture.session.releaseHold()
        fixture.capture.finished shouldBe true
    }

    test("AI cleanup shows the spoken text, then replaces it once") {
        val fixture = Fixture()
        val ticket = fixture.listen()
        fixture.session.allowRefinement(ticket)
        fixture.session.state.sendsText shouldBe true
        fixture.session.partial(ticket, "你号", 0f)
        fixture.session.finish(send = true)
        fixture.session.complete(ticket, "你号")
        fixture.session.state.phase shouldBe VoiceSession.Phase.Refining
        fixture.refined shouldBe listOf("你号")
        fixture.events shouldBe emptyList()
        fixture.session.complete(ticket, "迟到")
        fixture.answer("你好。")
        fixture.answer("迟到")
        fixture.events shouldBe listOf("commit:你好。", "enter")
        fixture.session.state shouldBe VoiceSession.State()
    }

    test("the spoken text is kept when the AI cleanup fails or is skipped") {
        val failed = Fixture().apply { refine("你号") }
        failed.answer(null)
        failed.inserted shouldBe listOf("你号")

        val skipped = Fixture().apply { refine("你号", send = true) }
        skipped.session.keepSpokenText()
        skipped.stopped shouldBe true
        skipped.answer("你好")
        skipped.events shouldBe listOf("commit:你号", "enter")
    }

    test("leaving during the AI cleanup keeps the text without sending it, cancelling drops it") {
        val left = Fixture().apply { refine("你号", send = true) }
        left.session.leave()
        left.stopped shouldBe true
        left.events shouldBe listOf("commit:你号")

        val cancelled = Fixture().apply { refine("你号") }
        cancelled.session.cancel()
        cancelled.stopped shouldBe true
        cancelled.answer("你好")
        cancelled.inserted shouldBe emptyList()
        cancelled.composed.last() shouldBe ""

        val moved = Fixture().apply { refine("你号") }
        moved.current = false
        moved.answer("你好")
        moved.inserted shouldBe emptyList()
        moved.session.active shouldBe false
    }

    test("nothing goes to the AI service unless it was allowed for this recording") {
        val fixture = Fixture()
        fixture.session.allowRefinement(fixture.listen())
        fixture.session.leave()
        fixture.inserted shouldBe emptyList()
        val ticket = fixture.listen()
        fixture.session.state.sendsText shouldBe false
        fixture.session.finish()
        fixture.session.complete(ticket, "你好")
        fixture.refined shouldBe emptyList()
        fixture.inserted shouldBe listOf("你好")
    }

    test("space swipe and tap retain normal handling") {
        val gesture = SpaceVoiceGesture(8)
        var starts = 0
        gesture.down(0f, 0f)
        gesture.move(9f, 0f)
        gesture.move(0f, 0f)
        gesture.timeout { starts++; true }
        gesture.end() shouldBe false
        gesture.down(0f, 0f)
        gesture.end() shouldBe false
        gesture.down(0f, 0f)
        gesture.move(4f, 4f)
        gesture.timeout { starts++; true }
        gesture.end() shouldBe true
        starts shouldBe 1
    }

    test("resampling is invariant to chunk boundaries across sample rates") {
        for (rate in listOf(8000, 16_000, 22_050, 44_100, 48_000)) {
            val audio = ShortArray(rate * 10) { ((it * 17) % Short.MAX_VALUE).toShort() }
            val reference = StreamingResampler(rate).convert(audio, audio.size)
            val streaming = StreamingResampler(rate)
            val chunked = audio.asList().chunked(317).flatMap { chunk ->
                streaming.convert(chunk.toShortArray(), chunk.size).asList()
            }
            (kotlin.math.abs(reference.size - 160_000) <= 2) shouldBe true
            chunked shouldBe reference.asList()
        }
    }
})

private class Fixture {
    val composed = mutableListOf<String>()
    val inserted = mutableListOf<String>()
    val events = mutableListOf<String>()
    var enters = 0
    var now = 0L
    var deadline: Long? = null
    var current = true
    var inline = true
    var acceptInsert = true
    var capture = FakeCapture()
    val refined = mutableListOf<String>()
    var stopped = false
    var answer: (String?) -> Unit = {}

    val session = VoiceSession(
        scheduleLimit = { deadline = now + VoiceSession.LIMIT_MS },
        cancelLimit = { deadline = null },
        now = { now },
        render = {},
        refine = refine@{ text, done ->
            refined += text
            answer = done
            return@refine { stopped = true }
        },
    )

    fun refine(text: String, send: Boolean = false) {
        val ticket = listen()
        session.allowRefinement(ticket)
        session.finish(send)
        session.complete(ticket, text)
    }

    fun begin(hold: Boolean = false): Long {
        val ticket = session.begin(
            VoiceEditor(
                current = { current },
                compose = { composed += it; inline },
                finishComposition = {},
                insert = { inserted += it; events += "commit:$it"; acceptInsert },
                enter = { enters++; events += "enter" },
            ),
            hold,
        )
        capture = FakeCapture()
        session.attach(ticket, capture)
        return ticket
    }

    fun listen(hold: Boolean = false): Long = begin(hold).also(session::listening)
}

private class FakeCapture : VoiceSession.Capture {
    var finished = false
    var cancelled = false
    override fun finish() { finished = true }
    override fun cancel() { cancelled = true }
}
