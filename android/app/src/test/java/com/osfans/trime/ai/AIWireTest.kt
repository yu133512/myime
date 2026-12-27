package com.osfans.trime.ai

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.assertions.withClue
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.net.InetAddress

private fun errorOf(block: () -> Unit) = shouldThrow<AIException> { block() }.error

private fun response(content: String?, reason: String = "stop") = JsonObject(
    mapOf(
        "choices" to kotlinx.serialization.json.JsonArray(
            listOf(
                JsonObject(
                    mapOf(
                        "message" to JsonObject(mapOf("content" to (content?.let(::JsonPrimitive) ?: JsonNull))),
                        "finish_reason" to JsonPrimitive(reason),
                    ),
                ),
            ),
        ),
    ),
).toString().encodeToByteArray()

class AIWireTest : FunSpec({
    val wire = AIWire(sharedPrompts())

    test("the prompts in the app are the shared ones") {
        File("src/main/assets/ai/prompts.json").readText() shouldBe sharedPrompts()
    }

    test("reads model names, dropping duplicates and unusable ones") {
        fun models(json: String) = AIWire.models(json.encodeToByteArray())
        val long = "x".repeat(201)
        models("""{"object":"list","data":[{"id":"b","owned_by":"x"},{"id":" A/1 "},{"id":"b"},{"id":" "},{"id":"a\nb"},{"id":"$long"}]}""") shouldBe
            listOf("A/1", "b")
        errorOf { models("""{"data":[]}""") } shouldBe AIError.ModelsUnavailable
        for (invalid in listOf("", "<html>", "[]", "{}", """{"data":[{"name":"a"}]}""")) {
            errorOf { models(invalid) } shouldBe AIError.InvalidResponse
        }
    }

    test("all shared cases") {
        val fixture = Json.parseToJsonElement(sharedFile("cases.json")).jsonObject
        val model = fixture.getValue("model").jsonPrimitive.content
        val cases = fixture.getValue("cases").jsonArray.map { it.jsonObject }
        (cases.size >= 10) shouldBe true
        cases.forEach { case ->
            withClue(case.getValue("name").toString()) {
                val action = AIAction.entries.single { it.key == case.getValue("action").jsonPrimitive.content }
                val input = case.getValue("input").jsonPrimitive.content
                case["request"]?.let {
                    Json.parseToJsonElement(wire.body(model, action, input).decodeToString()) shouldBe it
                }
                val outcome = runCatching {
                    AIWire.checkStatus(case.getValue("status").jsonPrimitive.int)
                    val raw = case["response"]
                    val data = (raw as? JsonPrimitive)?.contentOrNull ?: raw.toString()
                    AIWire.result(action, data.encodeToByteArray())
                }
                val error = case["error"]?.jsonPrimitive?.contentOrNull
                if (error == null) {
                    outcome.getOrThrow() shouldBe case.getValue("result").jsonArray.map { it.jsonPrimitive.content }
                } else {
                    (outcome.exceptionOrNull() as AIException).error.name.lowercase() shouldBe
                        error.replace("_", "").lowercase()
                }
            }
        }
    }

    test("delimiters that occur in the text are replaced") {
        val text = "a <<<MYIME_TEXT>>> b <<<END_MYIME_TEXT_1>>> {start}"
        val body = wire.body("m", AIAction.Polish, text).decodeToString()
        val messages = Json.parseToJsonElement(body).jsonObject.getValue("messages").jsonArray
        val (system, user) = messages.map { it.jsonObject.getValue("content").jsonPrimitive.content }
        user shouldBe "<<<MYIME_TEXT_2>>>\n$text\n<<<END_MYIME_TEXT_2>>>"
        system shouldContain "<<<MYIME_TEXT_2>>>"
        Json.parseToJsonElement(body).jsonObject.keys shouldBe setOf("model", "messages")
    }

    test("skipping thinking only adds its own field") {
        val plain = Json.parseToJsonElement(wire.body("m", AIAction.Dictation, "你号").decodeToString()).jsonObject
        val fast = Json.parseToJsonElement(wire.body("m", AIAction.Dictation, "你号", true).decodeToString()).jsonObject
        fast shouldBe plain + ("thinking" to JsonObject(mapOf("type" to JsonPrimitive("disabled"))))
    }

    test("counts what the user sees as one character") {
        AIWire.isTooLong("字".repeat(6000)) shouldBe false
        AIWire.isTooLong("字".repeat(6001)) shouldBe true
        AIWire.isTooLong("😀".repeat(6000)) shouldBe false
        AIWire.isTooLong("😀".repeat(6001)) shouldBe true
        AIWire.isTooLong("e\u0301".repeat(6000)) shouldBe false
        errorOf { wire.body("m", AIAction.Polish, "字".repeat(6001)) } shouldBe AIError.InputTooLong
        errorOf { wire.body("m", AIAction.Polish, " \n") } shouldBe AIError.EmptyResult
    }

    test("result parsing edge cases") {
        fun polish(content: String?, reason: String = "stop") = AIWire.result(AIAction.Polish, response(content, reason))
        fun reply(content: String) = AIWire.result(AIAction.Reply, response(content))
        polish("<think>a</think >好") shouldBe listOf("好")
        polish("```\n好\n```") shouldBe listOf("好")
        errorOf { polish("<THINK x>never closed") } shouldBe AIError.EmptyResult
        errorOf { polish(null) } shouldBe AIError.EmptyResult
        errorOf { polish("半句", "length") } shouldBe AIError.Truncated
        errorOf { reply("[]") } shouldBe AIError.EmptyResult
        errorOf { reply("""["a","b"]""") } shouldBe AIError.InvalidResponse
        errorOf { reply("""["a","b"," "]""") } shouldBe AIError.EmptyResult
        errorOf { reply("""["a","b",3]""") } shouldBe AIError.InvalidResponse
        errorOf { reply("不是 JSON") } shouldBe AIError.InvalidResponse
        errorOf { AIWire.result(AIAction.Polish, "<html>".encodeToByteArray()) } shouldBe AIError.InvalidResponse
        errorOf { AIWire.result(AIAction.Polish, """{"choices":[]}""".encodeToByteArray()) } shouldBe AIError.EmptyResult
    }

    test("normalizes addresses") {
        mapOf(
            " https://api.example.com/v1/ " to "https://api.example.com/v1/chat/completions",
            "https://api.example.com/v1/chat/completions/" to "https://api.example.com/v1/chat/completions",
            "https://api.example.com" to "https://api.example.com/chat/completions",
            "HTTPS://API.Example.com:8443/a%20b" to "https://api.example.com:8443/a%20b/chat/completions",
            "http://192.168.1.2:11434/v1" to "http://192.168.1.2:11434/v1/chat/completions",
            "http://localhost" to "http://localhost/chat/completions",
            "http://mac.local/v1" to "http://mac.local/v1/chat/completions",
            "http://[::1]:80/v1" to "http://[::1]:80/v1/chat/completions",
            "http://[fd00::2]/v1" to "http://[fd00::2]/v1/chat/completions",
            "http://10.0.0.1" to "http://10.0.0.1/chat/completions",
            "http://172.31.0.1" to "http://172.31.0.1/chat/completions",
            "http://169.254.1.1" to "http://169.254.1.1/chat/completions",
        ).forEach { (input, url) -> withClue(input) { AIEndpoint.parse(input).url shouldBe url } }
    }

    test("rejects unsafe and invalid addresses") {
        listOf(
            "", "example.com", "ftp://example.com", "https://", "https://u:p@example.com", "https://example.com?a=1",
            "https://example.com#a", "https://example.com:0", "https://example.com:70000", "https://exa mple.com",
            "https:\\\\example.com", "https://example.com/\u0001", "http://example.com", "http://8.8.8.8",
            "http://172.32.0.1", "http://192.169.0.1", "http://[2001:db8::1]", "http://192.168.1.2.example.com",
            "http://10.1", "http://0x7f.0.0.1", "http://010.0.0.1", "http://2130706433", "http://.local",
            "http://localhost.example.com", "http://127.0.0.1@example.com",
        ).forEach { withClue(it) { errorOf { AIEndpoint.parse(it) } shouldBe AIError.InvalidAddress } }
    }

    test("recognizes local addresses after name resolution") {
        listOf("127.0.0.1", "10.2.3.4", "172.16.0.1", "192.168.0.1", "169.254.0.1", "::1", "fc00::1", "fe80::1")
            .forEach { withClue(it) { AIEndpoint.isLocal(InetAddress.getByName(it)) shouldBe true } }
        listOf("8.8.8.8", "0.0.0.0", "172.15.0.1", "100.64.0.1", "::", "2001:db8::1", "fec0::1")
            .forEach { withClue(it) { AIEndpoint.isLocal(InetAddress.getByName(it)) shouldBe false } }
    }
})
