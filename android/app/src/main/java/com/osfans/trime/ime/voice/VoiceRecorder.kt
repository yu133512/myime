package com.osfans.trime.ime.voice

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRecordingConfiguration
import java.util.concurrent.Executor
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import androidx.annotation.RequiresApi
import kotlin.math.sqrt

internal class VoiceAudioError(message: String) : RuntimeException(message)

internal class VoiceRecorder {
    private var record: AudioRecord? = null
    private var stopped = false

    @Synchronized
    fun stop() {
        stopped = true
        record?.let { if (it.recordingState == AudioRecord.RECORDSTATE_RECORDING) runCatching { it.stop() } }
    }

    @SuppressLint("MissingPermission")
    fun capture(
        main: Handler,
        interrupted: () -> Unit,
        ready: () -> Unit,
        chunk: (FloatArray, Float) -> Unit,
    ) {
        val input = open()
        var stopObserving: (() -> Unit)? = null
        try {
            if (Build.VERSION.SDK_INT >= 29) stopObserving = observeRecording(input, main, interrupted)
            synchronized(this) {
                if (stopped) return
                record = input
                input.startRecording()
                if (input.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                    throw VoiceAudioError("无法开始录音，请检查系统麦克风开关")
                }
            }
            if (Build.VERSION.SDK_INT >= 29 && input.activeRecordingConfiguration?.isClientSilenced == true) {
                interrupted()
                return
            }
            ready()
            val resampler = StreamingResampler(input.sampleRate)
            val buffer = ShortArray(input.sampleRate / 25)
            var remaining = input.sampleRate * (VoiceSession.LIMIT_MS / 1000).toInt()
            while (remaining > 0 && running()) {
                val count = input.read(buffer, 0, minOf(buffer.size, remaining))
                if (!running()) break
                if (count <= 0) throw VoiceAudioError("录音已中断，请检查麦克风后重说")
                remaining -= count
                var energy = 0.0
                for (i in 0 until count) {
                    val sample = buffer[i] / 32768.0
                    energy += sample * sample
                }
                val level = (sqrt(energy / count) * 5).toFloat().coerceIn(0f, 1f)
                chunk(resampler.convert(buffer, count), level)
            }
        } finally {
            try {
                stopObserving?.invoke()
            } finally {
                synchronized(this) {
                    stop()
                    record = null
                    input.release()
                }
            }
        }
    }

    @RequiresApi(29)
    private fun observeRecording(input: AudioRecord, main: Handler, interrupted: () -> Unit): () -> Unit {
        val callback = object : AudioManager.AudioRecordingCallback() {
            override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>) {
                if (isSilenced(input)) interrupted()
            }
        }
        input.registerAudioRecordingCallback(Executor { main.post(it) }, callback)
        return { input.unregisterAudioRecordingCallback(callback) }
    }

    @RequiresApi(29)
    @Synchronized
    private fun isSilenced(input: AudioRecord) =
        !stopped && input === record && input.activeRecordingConfiguration?.isClientSilenced == true

    @Synchronized
    private fun running() = !stopped

    @SuppressLint("MissingPermission")
    private fun open(): AudioRecord {
        val channel = AudioFormat.CHANNEL_IN_MONO
        val format = AudioFormat.ENCODING_PCM_16BIT
        for (source in listOf(MediaRecorder.AudioSource.VOICE_RECOGNITION, MediaRecorder.AudioSource.MIC)) {
            for (rate in listOf(16_000, 48_000, 44_100, 32_000, 22_050, 8_000)) {
                if (!running()) throw VoiceAudioError("录音已结束")
                val minimum = AudioRecord.getMinBufferSize(rate, channel, format)
                if (minimum <= 0) continue
                val input = try {
                    AudioRecord(source, rate, channel, format, maxOf(minimum * 2, rate / 5))
                } catch (_: IllegalArgumentException) {
                    continue
                }
                if (input.state == AudioRecord.STATE_INITIALIZED) return input
                input.release()
            }
        }
        throw VoiceAudioError("麦克风不可用，或正在被其他应用占用")
    }
}

internal class VoiceAudioFocus(
    context: Context,
    private val main: Handler,
    onLoss: () -> Unit,
) : AutoCloseable {
    private val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0) onLoss()
    }
    private var abandon: (() -> Unit)? = null

    @Suppress("DEPRECATION")
    fun acquire() {
        checkCall()
        val result = if (Build.VERSION.SDK_INT >= 26) {
            acquireModern()
        } else {
            abandon = { manager.abandonAudioFocus(listener) }
            manager.requestAudioFocus(listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
        }
        // Android 15+ can deny playback focus to a visible IME in another app.
        // In that case capture still observes mic silencing and call mode.
        if (result != AudioManager.AUDIOFOCUS_REQUEST_GRANTED && Build.VERSION.SDK_INT < 35) {
            throw VoiceAudioError("无法获取音频焦点，请结束通话或关闭占用音频的应用后重说")
        }
    }

    fun checkCall() {
        when (manager.mode) {
            AudioManager.MODE_RINGTONE, AudioManager.MODE_IN_CALL, AudioManager.MODE_IN_COMMUNICATION ->
                throw VoiceAudioError("录音被通话或其他通信应用中断，请在结束后重说")
        }
    }

    @RequiresApi(26)
    private fun acquireModern(): Int {
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
            .setAudioAttributes(attributes)
            .setOnAudioFocusChangeListener(listener, main)
            .setWillPauseWhenDucked(true)
            .build()
        abandon = { manager.abandonAudioFocusRequest(request) }
        return manager.requestAudioFocus(request)
    }

    override fun close() {
        abandon?.invoke()
        abandon = null
    }
}
