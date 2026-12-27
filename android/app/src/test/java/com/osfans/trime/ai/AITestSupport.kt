package com.osfans.trime.ai

import java.io.File
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** Tests run in android/app; the protocol files are shared with iOS. */
internal fun sharedFile(name: String) = File("../../shared/ai/$name").readText()

internal fun sharedPrompts() = sharedFile("prompts.json")

internal fun createTemporaryDirectory(): File = kotlin.io.path.createTempDirectory("myime-ai").toFile()

internal class MemoryMasterKey : AIMasterKey {
    var key: SecretKey? = null
    override fun get() = key
    override fun create(): SecretKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey().also { key = it }
}
