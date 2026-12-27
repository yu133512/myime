package com.osfans.trime.ai

import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class VoiceRefinementTest : FunSpec({
    test("dictation has its own prompt and is not offered as a button") {
        (AIAction.Dictation in AIAction.buttons) shouldBe false
        AIAction.buttons.toSet() shouldBe AIAction.entries.toSet() - AIAction.Dictation
        val body = AIWire(sharedPrompts()).body("model-a", AIAction.Dictation, "你号")
        val system = Json.parseToJsonElement(body.decodeToString()).jsonObject.getValue("messages").jsonArray[0]
            .jsonObject.getValue("content").jsonPrimitive.content
        ("同音字" in system) shouldBe true
    }

    test("keeps the result on one line and rejects a very different length") {
        VoiceRefinement.accept(" 你好，\n 世界。\r\n", "你好世界") shouldBe "你好，世界。"
        VoiceRefinement.accept("你好\u2028世界", "你好世界") shouldBe "你好世界"
        VoiceRefinement.accept(" \n ", "你好") shouldBe null
        VoiceRefinement.accept("好", "你好你好") shouldBe null
        VoiceRefinement.accept("好".repeat(8), "你好") shouldBe "好".repeat(8)
        VoiceRefinement.accept("好".repeat(9), "你好") shouldBe null
        VoiceRefinement.accept("😀".repeat(8), "你好") shouldBe "😀".repeat(8)
    }

    test("every problem returns nothing") {
        VoiceRefinement.refine("你号", 1000) { "$it。" } shouldBe "你号。"
        VoiceRefinement.refine("你号", 1000) { throw AIException(AIError.Offline) } shouldBe null
        VoiceRefinement.refine("你号", 1000) { null } shouldBe null
        VoiceRefinement.refine("你号", 20) { delay(5_000); "你好" } shouldBe null
    }

    test("cancelling stops the request and reports nothing") {
        val started = CompletableDeferred<Unit>()
        var reported = false
        val job = launch {
            VoiceRefinement.refine("你号", 5_000) { started.complete(Unit); delay(5_000); "你好" }
            reported = true
        }
        started.await()
        job.cancel()
        job.join()
        reported shouldBe false
    }
})
