package com.osfans.trime.ai

import android.content.Context
import android.net.ConnectivityManager
import android.os.Build
import com.osfans.trime.util.appContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.CoroutineContext

/** Sends one request at a time, and only when a caller acts on a tap by the user. */
internal class AIClient(
    val store: AISettingsStore,
    private val transport: AITransport,
    private val io: CoroutineContext = Dispatchers.IO,
    prompts: () -> String,
) {
    private val wire by lazy { AIWire(prompts()) }
    private val running = AtomicBoolean()

    suspend fun perform(action: AIAction, text: String): List<String> {
        AIWire.validate(text)
        if (!running.compareAndSet(false, true)) fail(AIError.Busy)
        try {
            val (credentials, body) = withContext(io) {
                store.credentials().let { it to wire.body(it.model, action, text) }
            }
            val response = transport.send(credentials.endpoint, credentials.key, body)
            return withContext(io) { AIWire.result(action, response) }
        } finally {
            running.set(false)
        }
    }

    /** Null when requests can be sent. */
    suspend fun configurationError(): AIError? = withContext(io) {
        try {
            store.credentials()
            null
        } catch (failure: AIException) {
            failure.error
        }
    }

    companion object {
        const val TEST_TEXT = "你好！"

        val shared by lazy {
            val context = appContext
            AIClient(
                AISettingsStore(File(context.noBackupFilesDir, "ai"), AISettingsStore.systemMasterKey),
                AIHttp(isOnline = { isOnline(context) }),
            ) { context.assets.open("ai/prompts.json").use { it.readBytes().decodeToString() } }
        }

        @Suppress("DEPRECATION")
        private fun isOnline(context: Context): Boolean {
            val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            return if (Build.VERSION.SDK_INT >= 23) manager.activeNetwork != null else manager.activeNetworkInfo != null
        }
    }
}
