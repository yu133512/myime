package com.osfans.trime.ai

import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.InputStream

/**
 * The AI settings as a file for another MyIME user, on Android or iOS (see shared/ai/README.md).
 * The key is plain text in it, so it is only included when the user asks for that.
 */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
internal class AIConfigFile private constructor(
    @EncodeDefault private val format: String = FORMAT,
    @EncodeDefault private val version: Int = VERSION,
    val address: String,
    val model: String,
    val key: String? = null,
) {
    val settings get() = AISettings(address, model)

    fun encode(): ByteArray = json.encodeToString(this).encodeToByteArray()

    companion object {
        const val NAME = "MyIME-AI配置.json"
        const val SIZE_LIMIT = 16 * 1024
        private const val FORMAT = "myime-ai-config"
        private const val VERSION = 1
        private const val MODEL_LIMIT = 200
        private val json = Json { ignoreUnknownKeys = true }

        fun of(settings: AISettings, key: String?) =
            AIConfigFile(address = settings.address, model = settings.model, key = key)

        fun read(input: InputStream): AIConfigFile {
            val data = ByteArray(SIZE_LIMIT + 1)
            var size = 0
            while (size < data.size) {
                val count = input.read(data, size, data.size - size)
                if (count < 0) break
                size += count
            }
            if (size > SIZE_LIMIT) fail(AIError.InvalidConfig)
            return decode(data.copyOf(size))
        }

        /** Everything in the file comes from someone else, so it is checked before it is shown or saved. */
        fun decode(data: ByteArray): AIConfigFile {
            val file = try {
                json.decodeFromString<AIConfigFile>(data.decodeToString().removePrefix("\uFEFF"))
            } catch (_: IllegalArgumentException) {
                fail(AIError.InvalidConfig)
            }
            val model = file.model.trim()
            val key = file.key?.trim()?.takeIf(String::isNotEmpty)
            if (file.format != FORMAT || file.version != VERSION ||
                model.isEmpty() || model.length > MODEL_LIMIT || model.any(Char::isISOControl)
            ) {
                fail(AIError.InvalidConfig)
            }
            key?.let(AISettingsStore::validateKey)
            return AIConfigFile(address = AIEndpoint.parse(file.address).base, model = model, key = key)
        }
    }
}
