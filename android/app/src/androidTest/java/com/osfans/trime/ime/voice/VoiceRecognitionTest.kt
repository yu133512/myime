package com.osfans.trime.ime.voice

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class VoiceRecognitionTest {
    @Test
    fun pinnedModelRecognizesTheSameWavFixturesAsIos() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        SherpaVoiceRecognizer(instrumentation.targetContext.assets).use { engine ->
            for (name in listOf("0", "1")) {
                val wav = instrumentation.context.assets.open("voice/$name.wav").use { it.readBytes() }
                val samples = pcm16(wav)
                val text = engine.open().use { stream ->
                    for (offset in samples.indices step 1_600) {
                        stream.accept(samples.copyOfRange(offset, minOf(offset + 1_600, samples.size)))
                    }
                    stream.finish()
                }
                assertTrue("No text for sample $name", text.isNotEmpty())
                val characters = text.filterNot {
                    it.isWhitespace() || Character.getType(it) in punctuation
                }
                assertTrue("Sample $name should contain mostly Han characters",
                    characters.count { it in '\u4E00'..'\u9FFF' } * 2 > characters.length)
            }
        }
    }

    private fun pcm16(wav: ByteArray): FloatArray {
        val buffer = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN)
        require(wav.decodeToString(0, 4) == "RIFF" && wav.decodeToString(8, 12) == "WAVE")
        buffer.position(12)
        var formatChecked = false
        while (buffer.remaining() >= 8) {
            val offset = buffer.position()
            val name = wav.decodeToString(offset, offset + 4)
            buffer.position(offset + 4)
            val length = buffer.int
            val start = buffer.position()
            require(length >= 0 && length <= buffer.remaining())
            if (name == "fmt ") {
                require(length >= 16 && buffer.short.toInt() == 1 && buffer.short.toInt() == 1)
                require(buffer.int == StreamingResampler.OUTPUT_RATE)
                require(buffer.getShort(start + 14).toInt() == 16)
                formatChecked = true
            } else if (name == "data") {
                require(formatChecked && length % 2 == 0)
                return FloatArray(length / 2) { buffer.short / 32768f }
            }
            buffer.position(start + length + length % 2)
        }
        error("WAV has no data chunk")
    }

    private val punctuation = setOf(
        Character.CONNECTOR_PUNCTUATION.toInt(), Character.DASH_PUNCTUATION.toInt(),
        Character.START_PUNCTUATION.toInt(), Character.END_PUNCTUATION.toInt(),
        Character.INITIAL_QUOTE_PUNCTUATION.toInt(), Character.FINAL_QUOTE_PUNCTUATION.toInt(),
        Character.OTHER_PUNCTUATION.toInt(),
    )
}
