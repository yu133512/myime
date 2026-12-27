package com.osfans.trime.ai

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe

/** The same files are used by AIConfigFileTests on iOS. */
class AIConfigFileTest : FunSpec({
    fun file(
        format: String = "myime-ai-config",
        version: Int = 1,
        address: String = "https://api.example.com/v1",
        model: String = "model-a",
        rest: String = "",
    ) = """{"format":"$format","version":$version,"address":"$address","model":"$model"$rest}""".encodeToByteArray()

    fun errorOf(data: ByteArray) = shouldThrow<AIException> { AIConfigFile.decode(data) }.error

    test("writes the shared format") {
        AIConfigFile.of(AISettings("https://api.example.com/v1", "model-a"), "sk-1").encode().decodeToString() shouldBe
            """{"format":"myime-ai-config","version":1,"address":"https://api.example.com/v1","model":"model-a","key":"sk-1"}"""
        AIConfigFile.of(AISettings("https://api.example.com/v1", "model-a"), null).encode().toList() shouldBe file().toList()
    }

    test("reads files from iOS and cleans up the values") {
        val foreign = "\uFEFF" + """
            {
              "key" : " sk-1 ",
              "address" : "https:\/\/api.example.com\/v1\/chat\/completions",
              "format" : "myime-ai-config",
              "model" : " model-a ",
              "new" : [],
              "version" : 1
            }
        """
        AIConfigFile.decode(foreign.encodeToByteArray()).run {
            settings shouldBe AISettings("https://api.example.com/v1", "model-a")
            key shouldBe "sk-1"
        }
        AIConfigFile.decode(file(rest = ""","key":"  """")).key shouldBe null
        AIConfigFile.decode(file(address = "http://192.168.1.2:8080")).settings.address shouldBe "http://192.168.1.2:8080"
    }

    test("rejects other files and unsafe values") {
        for (data in listOf(
            byteArrayOf(), "你好".encodeToByteArray(), "[]".encodeToByteArray(), "{}".encodeToByteArray(),
            file(format = "other"), file(version = 2), file(model = " "), file(model = "a\\nb"), file(model = "m".repeat(201)),
            file(rest = ""","key":1"""),
        )) {
            errorOf(data) shouldBe AIError.InvalidConfig
        }
        errorOf(file(address = "http://example.com")) shouldBe AIError.InvalidAddress
        errorOf(file(address = "https://user@example.com")) shouldBe AIError.InvalidAddress
        errorOf(file(rest = ""","key":"sk 中文"""")) shouldBe AIError.InvalidKey
    }

    test("stops reading a large file") {
        val large = file() + ByteArray(AIConfigFile.SIZE_LIMIT) { ' '.code.toByte() }
        shouldThrow<AIException> { AIConfigFile.read(large.inputStream()) }.error shouldBe AIError.InvalidConfig
        AIConfigFile.read(large.copyOf(AIConfigFile.SIZE_LIMIT).inputStream()).settings.model shouldBe "model-a"
    }
})
