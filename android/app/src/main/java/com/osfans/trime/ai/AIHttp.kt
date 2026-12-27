package com.osfans.trime.ai

import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.InetAddress
import java.net.ProtocolException
import java.net.Proxy
import java.net.SocketTimeoutException
import java.net.URL
import kotlin.concurrent.thread
import kotlin.coroutines.resumeWithException

internal fun interface AITransport {
    /** Posts [body] for a completion, or gets the list of models when it is null. */
    suspend fun send(endpoint: AIEndpoint, key: String, body: ByteArray?): ByteArray
}

/**
 * The only networking code in the app (enforced by scripts/tests/check_step1.py).
 * One request, no redirects, cookies, cache or retries.
 */
internal class AIHttp(
    private val timeoutMs: Long = 45_000,
    private val resolve: (String) -> List<InetAddress> = { InetAddress.getAllByName(it).toList() },
    private val isOnline: () -> Boolean = { true },
) : AITransport {
    override suspend fun send(endpoint: AIEndpoint, key: String, body: ByteArray?): ByteArray =
        withTimeoutOrNull(timeoutMs) {
            suspendCancellableCoroutine { continuation ->
                val call = Call(endpoint, key, body)
                continuation.invokeOnCancellation { call.cancel() }
                // A blocked name lookup cannot be interrupted, so a cancelled call finishes on its own thread.
                thread(name = "ai-request", isDaemon = true) {
                    val result = runCatching { call.run() }
                    if (continuation.isActive) {
                        result.fold(
                            { continuation.resumeWith(Result.success(it)) },
                            { continuation.resumeWithException(classify(it)) },
                        )
                    }
                }
            }
        } ?: fail(AIError.Timeout)

    private fun classify(failure: Throwable): AIException = when {
        failure is AIException -> failure
        failure is SocketTimeoutException -> AIException(AIError.Timeout)
        failure is OutOfMemoryError -> AIException(AIError.ResponseTooLarge)
        !isOnline() -> AIException(AIError.Offline)
        failure is ProtocolException -> AIException(AIError.InvalidResponse)
        else -> AIException(AIError.Connection)
    }

    private inner class Call(private val endpoint: AIEndpoint, private val key: String, private val body: ByteArray?) {
        private var connection: HttpURLConnection? = null
        private var cancelled = false

        fun run(): ByteArray {
            val opened = open()
            synchronized(this) {
                if (cancelled) throw IOException()
                connection = opened
            }
            try {
                if (body != null) opened.outputStream.use { it.write(body) }
                AIWire.checkStatus(opened.responseCode)
                if (opened.contentLength > AIWire.RESPONSE_LIMIT) fail(AIError.ResponseTooLarge)
                return opened.inputStream.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (output.size() + count > AIWire.RESPONSE_LIMIT) fail(AIError.ResponseTooLarge)
                        output.write(buffer, 0, count)
                    }
                    output.toByteArray()
                }
            } finally {
                opened.disconnect()
            }
        }

        fun cancel() {
            val running = synchronized(this) {
                cancelled = true
                connection
            } ?: return
            // Closing a socket counts as network use, which is not allowed on the main thread.
            thread(name = "ai-cancel", isDaemon = true) { runCatching { running.disconnect() } }
        }

        private fun open(): HttpURLConnection {
            val connection = if (endpoint.secure) {
                URL(if (body == null) endpoint.modelsUrl else endpoint.url).openConnection() as HttpURLConnection
            } else {
                // Connect to the address that was checked. A name could resolve elsewhere the next time,
                // and a proxy would carry the unencrypted text outside the local network.
                val addresses = resolve(endpoint.host)
                if (addresses.isEmpty() || !addresses.all(AIEndpoint::isLocal)) fail(AIError.InvalidAddress)
                val address = addresses.firstOrNull { it is Inet4Address } ?: addresses.first()
                val url = URL("http", address.hostAddress, endpoint.port, if (body == null) endpoint.modelsFile else endpoint.file)
                (url.openConnection(Proxy.NO_PROXY) as HttpURLConnection).apply {
                    setRequestProperty("Host", endpoint.base.substringAfter("://").substringBefore('/'))
                }
            }
            return connection.apply {
                useCaches = false
                instanceFollowRedirects = false
                connectTimeout = timeoutMs.toInt()
                readTimeout = timeoutMs.toInt()
                if (body != null) {
                    requestMethod = "POST"
                    doOutput = true
                    // A streamed body cannot be sent twice, which rules out silent retries.
                    setFixedLengthStreamingMode(body.size)
                    setRequestProperty("Content-Type", "application/json")
                }
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Authorization", "Bearer $key")
                setRequestProperty("Connection", "close")
                // The default names the device model and system build.
                setRequestProperty("User-Agent", "MyIME")
            }
        }
    }
}
