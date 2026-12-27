package com.osfans.trime.ime.voice

import android.content.res.AssetManager
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.OnlineModelConfig
import com.k2fsa.sherpa.onnx.OnlineRecognizer
import com.k2fsa.sherpa.onnx.OnlineRecognizerConfig
import com.k2fsa.sherpa.onnx.OnlineZipformer2CtcModelConfig

/** Construct, decode and release on the same worker. */
internal class SherpaVoiceRecognizer(assets: AssetManager) : AutoCloseable {
    private val engine = OnlineRecognizer(
        assets,
        OnlineRecognizerConfig(
            featConfig = FeatureConfig(sampleRate = StreamingResampler.OUTPUT_RATE, featureDim = 80, dither = 0f),
            modelConfig = OnlineModelConfig(
                zipformer2Ctc = OnlineZipformer2CtcModelConfig(model = "voice/model.int8.onnx"),
                tokens = "voice/tokens.txt",
                numThreads = 2,
                provider = "cpu",
                debug = false,
            ),
            enableEndpoint = false,
            decodingMethod = "greedy_search",
        ),
    )

    fun open() = Stream()

    inner class Stream : AutoCloseable {
        private val stream = engine.createStream()
        private var hasAudio = false

        fun accept(samples: FloatArray, stopped: () -> Boolean = { false }): String {
            if (samples.isNotEmpty()) {
                hasAudio = true
                stream.acceptWaveform(samples, StreamingResampler.OUTPUT_RATE)
            }
            return if (hasAudio) decode(stopped) else ""
        }

        fun finish(stopped: () -> Boolean = { false }): String {
            if (!hasAudio || stopped()) return ""
            // Match iOS: the CTC decoder only decodes complete chunks.
            stream.acceptWaveform(FloatArray(9_600), StreamingResampler.OUTPUT_RATE)
            stream.inputFinished()
            return decode(stopped)
        }

        private fun decode(stopped: () -> Boolean): String {
            while (!stopped() && engine.isReady(stream)) engine.decode(stream)
            return if (stopped()) "" else engine.getResult(stream).text.trim()
        }

        override fun close() = stream.release()
    }

    override fun close() = engine.release()
}
