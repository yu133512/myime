package com.osfans.trime.ime.voice

import android.content.Context
import android.os.Handler
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/** Audio and JNI work stay off the IME thread. A run owns exactly one recording and stream. */
internal class VoicePipeline(private val context: Context, private val main: Handler) {
    private val worker = ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
    private val pending = AtomicInteger()
    private var engine: SherpaVoiceRecognizer? = null
    private var idle: ScheduledFuture<*>? = null
    @Volatile private var closed = false

    fun start(ticket: Long, session: VoiceSession): VoiceSession.Capture {
        val run = Run()
        pending.incrementAndGet()
        worker.execute {
            idle?.cancel(false)
            try {
                if (!run.stopping.get()) recognize(run, ticket, session)
            } catch (failure: VoiceAudioError) {
                main.post { session.error(ticket, failure.message.orEmpty()) }
            } catch (_: SecurityException) {
                main.post { session.error(ticket, "麦克风权限不可用，请重新授权") }
            } catch (_: Exception) {
                main.post { session.error(ticket, "无法启动录音或离线识别，请重说") }
            } catch (_: LinkageError) {
                main.post { session.error(ticket, "无法加载离线语音引擎") }
            } catch (_: OutOfMemoryError) {
                releaseEngine()
                main.post { session.error(ticket, "内存不足，无法加载离线语音模型") }
            } finally {
                pending.decrementAndGet()
                if (!closed) idle = worker.schedule(::releaseEngine, 60, TimeUnit.SECONDS)
            }
        }
        return run
    }

    private fun recognize(run: Run, ticket: Long, session: VoiceSession) {
        val recognizer = engine ?: SherpaVoiceRecognizer(context.assets).also { engine = it }
        if (run.stopping.get()) return
        recognizer.open().use { stream ->
            val interrupted = {
                if (run.interrupt()) {
                    main.post { session.error(ticket, "录音被通话、麦克风开关或其他应用中断，请重说") }
                }
                Unit
            }
            VoiceAudioFocus(context, main, interrupted).use { focus ->
                if (run.stopping.get()) return
                focus.acquire()
                run.recorder.capture(
                    main = main,
                    interrupted = interrupted,
                    ready = { main.post { session.listening(ticket) } },
                    chunk = { audio, level ->
                        if (!run.stopping.get()) {
                            focus.checkCall()
                            val text = stream.accept(audio, run.stopping::get)
                            if (!run.stopping.get()) main.post { session.partial(ticket, text, level) }
                        }
                    },
                )
                run.stopping.set(true)
            }
            if (run.cancelled.get()) return
            val text = stream.finish(run.cancelled::get)
            if (!run.cancelled.get()) main.post { session.complete(ticket, text) }
        }
    }

    fun trimIdle() {
        if (!closed && pending.get() == 0) worker.execute {
            if (pending.get() == 0) {
                idle?.cancel(false)
                releaseEngine()
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        worker.setExecuteExistingDelayedTasksAfterShutdownPolicy(false)
        worker.execute(::releaseEngine)
        worker.execute { worker.shutdown() }
    }

    private fun releaseEngine() {
        engine?.close()
        engine = null
    }

    private class Run : VoiceSession.Capture {
        val recorder = VoiceRecorder()
        val stopping = AtomicBoolean()
        val cancelled = AtomicBoolean()

        fun interrupt(): Boolean {
            if (!stopping.compareAndSet(false, true)) return false
            cancelled.set(true)
            recorder.stop()
            return true
        }

        override fun finish() {
            stopping.set(true)
            recorder.stop()
        }

        override fun cancel() {
            cancelled.set(true)
            finish()
        }
    }
}
