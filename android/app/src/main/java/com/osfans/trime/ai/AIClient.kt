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

    /** The service and model that turned down a request to skip thinking, so that later requests need one try. */
    @Volatile
    private var rejectsSkipping: Pair<String, String>? = null

    /** [skipThinking] asks a reasoning model to answer at once. A service that refuses gets the plain request. */
    suspend fun perform(action: AIAction, text: String, skipThinking: Boolean = false): List<String> {
        AIWire.validate(text)
        return exclusive {
            val credentials = withContext(io) { store.credentials() }
            val service = credentials.endpoint.url to credentials.model
            if (!skipThinking || rejectsSkipping == service) return@exclusive ask(credentials, action, text, false)
            try {
                ask(credentials, action, text, true)
            } catch (failure: AIException) {
                if (failure.error != AIError.RequestRejected) throw failure
                ask(credentials, action, text, false).also { rejectsSkipping = service }
            }
        }
    }

    private suspend fun ask(credentials: AICredentials, action: AIAction, text: String, skipThinking: Boolean): List<String> {
        val body = withContext(io) { wire.body(credentials.model, action, text, skipThinking) }
        val response = transport.send(credentials.endpoint, credentials.key, body)
        return withContext(io) { AIWire.result(action, response) }
    }

    /** Lists the models for settings that may not be saved yet. Sends the key and no text. */
    suspend fun models(address: String, key: String): List<String> = exclusive {
        val (endpoint, usedKey) = withContext(io) { store.enteredCredentials(address, key) }
        try {
            val response = transport.send(endpoint, usedKey, null)
            withContext(io) { AIWire.models(response) }
        } catch (failure: AIException) {
            when (failure.error) {
                AIError.NotFound, AIError.RequestRejected, AIError.InvalidResponse -> fail(AIError.ModelsUnavailable)
                else -> throw failure
            }
        }
    }

    private suspend fun <T> exclusive(block: suspend () -> T): T {
        if (!running.compareAndSet(false, true)) fail(AIError.Busy)
        try {
            return block()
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
