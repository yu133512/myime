package com.osfans.trime.ai

import com.osfans.trime.data.prefs.AppPrefs
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Cleans up dictated text with the user's own AI service. Every problem returns null,
 * so the caller keeps the spoken text. Behaves like VoiceRefinement on iOS.
 */
internal object VoiceRefinement {
    private const val TIMEOUT_MS = 8_000L
    private val lineBreaks = Regex("[\\n\\r\\u000B\\u000C\\u0085\\u2028\\u2029]+")

    /** Without a saved key, voice input stays entirely on the device. */
    suspend fun isAvailable(): Boolean =
        AppPrefs.defaultInstance().internal.voiceAIRefinement.getValue() &&
            AIClient.shared.configurationError() == null

    suspend fun refine(text: String): String? =
        refine(text, TIMEOUT_MS) {
            val skipThinking = AppPrefs.defaultInstance().internal.voiceAISkipThinking.getValue()
            AIClient.shared.perform(AIAction.Dictation, it, skipThinking).firstOrNull()
        }

    suspend fun refine(text: String, timeoutMs: Long, perform: suspend (String) -> String?): String? {
        val result = try {
            withTimeoutOrNull(timeoutMs) { perform(text) }
        } catch (_: AIException) {
            null
        }
        return result?.let { accept(it, text) }
    }

    /**
     * The result is inserted without a preview. A line break could send a message, and
     * a very different length means that the model answered or summarized the text.
     */
    fun accept(result: String, text: String): String? {
        val line = result.split(lineBreaks).joinToString("") { it.trim() }
        val before = text.codePointCount(0, text.length)
        val after = line.codePointCount(0, line.length)
        return line.takeIf { after > 0 && after * 3 >= before && after <= before * 2 + 4 }
    }
}
