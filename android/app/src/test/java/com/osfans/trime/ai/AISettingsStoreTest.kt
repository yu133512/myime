package com.osfans.trime.ai

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe
import io.kotest.matchers.shouldNotBe
import java.io.File
import java.security.GeneralSecurityException
import javax.crypto.SecretKey

private const val KEY = "sk-test-0123456789"

class AISettingsStoreTest : FunSpec({
    lateinit var directory: File
    lateinit var master: MemoryMasterKey
    lateinit var store: AISettingsStore
    val settings = AISettings("https://api.example.com/v1", "model-a")
    fun keyFile() = File(directory, "key.bin")

    fun errorOf(block: () -> Unit) = shouldThrow<AIException> { block() }.error

    beforeTest {
        directory = createTemporaryDirectory()
        master = MemoryMasterKey()
        store = AISettingsStore(File(directory, "."), master)
    }
    afterTest { directory.deleteRecursively() }

    test("round trip, without the key in any file") {
        errorOf { store.credentials() } shouldBe AIError.NotConfigured
        store.save(settings.copy(address = " https://api.example.com/v1/chat/completions "), " $KEY ") shouldBe false
        store.credentials().run {
            key shouldBe KEY
            model shouldBe "model-a"
            endpoint.url shouldBe "https://api.example.com/v1/chat/completions"
        }
        store.status().run {
            hasKey shouldBe true
            this.settings shouldBe settings
        }
        directory.walk().filter(File::isFile).forEach {
            (KEY in it.readBytes().toString(Charsets.ISO_8859_1)) shouldBe false
        }
        directory.list()!!.toSet() shouldBe setOf("key.bin", "settings.json")
    }

    test("uses a new IV every time") {
        store.save(settings, KEY)
        val first = keyFile().readBytes()
        store.save(settings, KEY)
        val second = keyFile().readBytes()
        first[0].toInt() shouldBe 12
        first.copyOfRange(1, 13).toList() shouldNotBe second.copyOfRange(1, 13).toList()
        store.credentials().key shouldBe KEY
    }

    test("an empty key field keeps the saved key") {
        store.save(settings, KEY)
        store.save(settings.copy(model = "model-b"), "")
        store.credentials().run { model to key } shouldBe ("model-b" to KEY)
    }

    test("changing the host drops the old key and ignores the entered one") {
        store.save(settings, KEY)
        store.save(settings.copy(address = "https://other.example.com"), "sk-new") shouldBe true
        keyFile().exists() shouldBe false
        errorOf { store.credentials() } shouldBe AIError.NotConfigured
        store.save(settings.copy(address = "https://other.example.com"), "sk-new") shouldBe false
        store.credentials().key shouldBe "sk-new"
    }

    test("rejects tampering, a lost master key and a key from another host") {
        store.save(settings, KEY)
        val original = keyFile().readBytes()
        keyFile().writeBytes(original.copyOf().also { it[it.lastIndex] = (it.last() + 1).toByte() })
        errorOf { store.credentials() } shouldBe AIError.KeyUnreadable
        keyFile().writeBytes(byteArrayOf())
        errorOf { store.status() } shouldBe AIError.KeyUnreadable
        keyFile().writeBytes(original)
        File(directory, "settings.json").run { writeText(readText().replace("api.", "evil.")) }
        errorOf { store.credentials() } shouldBe AIError.KeyUnreadable
        store.save(settings, KEY) shouldBe true
        store.save(settings, KEY)
        master.key = null
        errorOf { store.credentials() } shouldBe AIError.KeyUnreadable
        store.save(settings, "sk-again")
        store.credentials().key shouldBe "sk-again"
    }

    test("never stores a key it cannot encrypt") {
        val broken = AISettingsStore(
            directory,
            object : AIMasterKey {
                override fun get(): SecretKey? = null
                override fun create(): SecretKey = throw GeneralSecurityException()
            },
        )
        errorOf { broken.save(settings, KEY) } shouldBe AIError.KeyNotSaved
        directory.walk().filter(File::isFile).none { KEY in it.readText() } shouldBe true
        broken.status().hasKey shouldBe false
        errorOf { AISettingsStore(directory, null).save(settings, KEY) } shouldBe AIError.Unsupported
        errorOf { AISettingsStore(directory, null).credentials() } shouldBe AIError.Unsupported
    }

    test("invalid input changes nothing") {
        store.save(settings, KEY)
        errorOf { store.save(settings, "sk 中文") } shouldBe AIError.InvalidKey
        errorOf { store.save(settings.copy(model = " "), "") } shouldBe AIError.NotConfigured
        errorOf { store.save(settings.copy(address = "http://example.com"), "") } shouldBe AIError.InvalidAddress
        store.credentials().key shouldBe KEY
    }

    test("shares the settings, with the key only on request") {
        errorOf { store.export(includeKey = false) } shouldBe AIError.NotConfigured
        store.save(settings, "")
        errorOf { store.export(includeKey = true) } shouldBe AIError.NotConfigured
        store.save(settings, KEY)
        (KEY in store.export(includeKey = false).encode().decodeToString()) shouldBe false
        AIConfigFile.decode(store.export(includeKey = true).encode()).key shouldBe KEY
    }

    test("importing replaces the settings and never keeps the key of another host") {
        store.save(settings, KEY)
        val other = AISettings("https://other.example.com/v1", "model-b")
        store.import(AIConfigFile.of(other, "sk-other")) shouldBe false
        store.credentials().run { listOf(endpoint.base, model, key) } shouldBe listOf(other.address, "model-b", "sk-other")
        store.import(AIConfigFile.of(other.copy(model = "model-c"), null)) shouldBe false
        store.credentials().run { model to key } shouldBe ("model-c" to "sk-other")
        store.import(AIConfigFile.of(settings, null)) shouldBe true
        store.status().run { this.settings to hasKey } shouldBe (settings to false)
    }

    test("damaged settings are reported and the key can be deleted") {
        store.save(settings, KEY)
        store.deleteKey()
        store.status().hasKey shouldBe false
        File(directory, "settings.json").writeText("{")
        errorOf { store.status() } shouldBe AIError.SettingsUnavailable
    }
})
