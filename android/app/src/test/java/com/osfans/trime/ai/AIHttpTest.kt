package com.osfans.trime.ai

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.collections.shouldContainExactlyInAnyOrder
import io.kotest.matchers.shouldBe
import io.kotest.matchers.shouldNotBe
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

private const val OK = """{"choices":[{"message":{"content":"好"},"finish_reason":"stop"}]}"""

/** A server on the loopback interface. Every connection is recorded, answered once and closed. */
private class FakeServer(private val answer: (Socket) -> Unit) : AutoCloseable {
    class Request(val line: String, val headers: Map<String, String>, val body: String)

    private val socket = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    val requests: MutableList<Request> = Collections.synchronizedList(mutableListOf())
    val base = "http://127.0.0.1:${socket.localPort}/v1"

    init {
        thread(isDaemon = true) {
            while (!socket.isClosed) {
                val client = runCatching { socket.accept() }.getOrNull() ?: break
                thread(isDaemon = true) {
                    runCatching {
                        client.use {
                            requests += read(it.getInputStream())
                            answer(it)
                        }
                    }
                }
            }
        }
    }

    private fun read(input: InputStream): Request {
        fun line() = buildString {
            while (true) {
                val c = input.read()
                if (c < 0 || c == '\n'.code) break
                if (c != '\r'.code) append(c.toChar())
            }
        }
        val first = line()
        val headers = generateSequence { line().takeIf(String::isNotEmpty) }
            .associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        val body = ByteArray(headers["content-length"]?.toInt() ?: 0)
        var offset = 0
        while (offset < body.size) offset += input.read(body, offset, body.size - offset).also { check(it > 0) }
        return Request(first, headers, body.decodeToString())
    }

    override fun close() = socket.close()
}

private fun Socket.reply(status: Int, body: String = OK, headers: String = "") {
    val bytes = body.encodeToByteArray()
    getOutputStream().apply {
        write("HTTP/1.1 $status X\r\nContent-Length: ${bytes.size}\r\n$headers\r\n".encodeToByteArray())
        write(bytes)
        flush()
    }
}

private suspend fun errorOf(block: suspend () -> Unit) = shouldThrow<AIException> { block() }.error

class AIHttpTest : FunSpec({
    val body = """{"model":"m"}""".encodeToByteArray()

    suspend fun AIHttp.post(base: String) = send(AIEndpoint.parse(base), "sk-test", body)

    test("sends one plain POST that identifies neither the app version nor the device") {
        FakeServer { it.reply(200) }.use { server ->
            AIHttp().post(server.base).decodeToString() shouldBe OK
            val request = server.requests.single()
            request.line shouldBe "POST /v1/chat/completions HTTP/1.1"
            request.body shouldBe body.decodeToString()
            request.headers["authorization"] shouldBe "Bearer sk-test"
            request.headers["user-agent"] shouldBe "MyIME"
            request.headers.keys shouldContainExactlyInAnyOrder
                listOf("content-type", "accept", "authorization", "connection", "user-agent", "host", "content-length") +
                request.headers.keys.filter { it == "cache-control" || it == "pragma" }
        }
    }

    test("gets the models without a body") {
        FakeServer { it.reply(200) }.use { server ->
            AIHttp().send(AIEndpoint.parse(server.base), "sk-test", null).decodeToString() shouldBe OK
            val request = server.requests.single()
            request.line shouldBe "GET /v1/models HTTP/1.1"
            request.headers["authorization"] shouldBe "Bearer sk-test"
            request.headers["user-agent"] shouldBe "MyIME"
            listOf("content-type", "content-length").none { it in request.headers } shouldBe true
        }
    }

    test("lists models for unsaved settings and only sends a saved key to its own host") {
        val directory = createTemporaryDirectory()
        val store = AISettingsStore(directory, MemoryMasterKey())
        val sent = mutableListOf<Pair<String, String>>()
        var answer: () -> ByteArray = { """{"data":[{"id":"b"},{"id":"A"}]}""".encodeToByteArray() }
        val client = AIClient(
            store,
            { endpoint, key, data ->
                data shouldBe null
                sent += endpoint.modelsUrl to key
                answer()
            },
        ) { error("no prompt is needed") }

        errorOf { client.models("https://a.example/v1", "") } shouldBe AIError.KeyMissing
        errorOf { client.models("", "sk") } shouldBe AIError.InvalidAddress
        errorOf { client.models("https://a.example/v1", "sk 中文") } shouldBe AIError.InvalidKey
        client.models(" https://a.example/v1/ ", " sk-new ") shouldBe listOf("A", "b")
        store.status().settings shouldBe null

        store.save(AISettings("https://a.example/v1", "m"), "sk-saved")
        client.models("https://a.example/v2", "") shouldBe listOf("A", "b")
        errorOf { client.models("https://b.example/v1", "") } shouldBe AIError.KeyMissing
        sent shouldBe listOf("https://a.example/v1/models" to "sk-new", "https://a.example/v2/models" to "sk-saved")

        for (error in listOf(AIError.NotFound, AIError.RequestRejected, AIError.InvalidResponse)) {
            answer = { fail(error) }
            errorOf { client.models("https://a.example/v1", "") } shouldBe AIError.ModelsUnavailable
        }
        answer = { fail(AIError.InvalidKey) }
        errorOf { client.models("https://a.example/v1", "") } shouldBe AIError.InvalidKey
        answer = { "<html>".encodeToByteArray() }
        errorOf { client.models("https://a.example/v1", "") } shouldBe AIError.ModelsUnavailable
        directory.deleteRecursively()
    }

    test("maps every status and never retries") {
        mapOf(
            302 to AIError.Redirect, 307 to AIError.Redirect, 308 to AIError.Redirect,
            401 to AIError.InvalidKey, 403 to AIError.InvalidKey, 404 to AIError.NotFound,
            400 to AIError.RequestRejected, 422 to AIError.RequestRejected,
            402 to AIError.RateLimited, 429 to AIError.RateLimited,
            408 to AIError.InvalidResponse, 500 to AIError.Server, 503 to AIError.Server,
        ).forEach { (status, error) ->
            FakeServer { it.reply(status, "secret server text", "Location: http://127.0.0.1:1/x\r\n") }.use { server ->
                errorOf { AIHttp().post(server.base) } shouldBe error
                server.requests.size shouldBe 1
            }
        }
    }

    test("does not store or send cookies") {
        FakeServer { it.reply(200, headers = "Set-Cookie: a=b\r\n") }.use { server ->
            repeat(2) { AIHttp().post(server.base) }
            server.requests.all { "cookie" !in it.headers } shouldBe true
        }
    }

    test("rejects responses over 1 MB with and without a declared length") {
        val limit = AIWire.RESPONSE_LIMIT
        FakeServer { it.reply(200, "a".repeat(limit)) }.use { AIHttp().post(it.base).size shouldBe limit }
        FakeServer { it.reply(200, "a".repeat(limit + 1)) }.use {
            errorOf { AIHttp().post(it.base) } shouldBe AIError.ResponseTooLarge
        }
        FakeServer {
            it.getOutputStream().write("HTTP/1.1 200 OK\r\n\r\n".encodeToByteArray() + ByteArray(limit + 1))
        }.use { errorOf { AIHttp().post(it.base) } shouldBe AIError.ResponseTooLarge }
    }

    test("limits the total time even when data keeps arriving") {
        FakeServer { client ->
            client.getOutputStream().write("HTTP/1.1 200 OK\r\n\r\n".encodeToByteArray())
            while (true) {
                client.getOutputStream().write(32)
                Thread.sleep(50)
            }
        }.use { server ->
            val started = System.nanoTime()
            errorOf { AIHttp(timeoutMs = 400).post(server.base) } shouldBe AIError.Timeout
            (TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started) < 3000) shouldBe true
            server.requests.size shouldBe 1
        }
    }

    test("cancelling closes the connection") {
        val received = CompletableDeferred<Unit>()
        val closed = CountDownLatch(1)
        FakeServer { client ->
            received.complete(Unit)
            runCatching { client.getInputStream().read() }
            closed.countDown()
        }.use { server ->
            coroutineScope {
                val job = launch(Dispatchers.Default) { AIHttp().post(server.base) }
                received.await()
                job.cancelAndJoin()
            }
            closed.await(5, TimeUnit.SECONDS) shouldBe true
        }
    }

    test("reports connection failures, and being offline") {
        val port = ServerSocket(0).use { it.localPort }
        errorOf { AIHttp().post("http://127.0.0.1:$port") } shouldBe AIError.Connection
        errorOf { AIHttp(isOnline = { false }).post("http://127.0.0.1:$port") } shouldBe AIError.Offline
        FakeServer { }.use { errorOf { AIHttp().post(it.base) } shouldNotBe null }
    }

    test("refuses plain HTTP when a local name resolves to a public address") {
        FakeServer { it.reply(200) }.use { server ->
            val base = server.base.replace("127.0.0.1", "box.local")
            val local = InetAddress.getByName("127.0.0.1")
            val public = InetAddress.getByAddress("box.local", byteArrayOf(8, 8, 8, 8))
            errorOf { AIHttp(resolve = { listOf(local, public) }).post(base) } shouldBe AIError.InvalidAddress
            errorOf { AIHttp(resolve = { emptyList() }).post(base) } shouldBe AIError.InvalidAddress
            server.requests.size shouldBe 0
            AIHttp(resolve = { listOf(local) }).post(base).decodeToString() shouldBe OK
        }
    }

    test("a service that refuses to skip thinking gets the plain request, and is remembered") {
        val directory = createTemporaryDirectory()
        val store = AISettingsStore(directory, MemoryMasterKey())
        store.save(AISettings("https://example.com/v1", "m"), "sk")
        val skipped = mutableListOf<Boolean>()
        var refusal: AIError? = null
        var refusesAll = false
        val client = AIClient(store, { _, _, data ->
            val skips = "\"thinking\":{\"type\":\"disabled\"}" in data!!.decodeToString()
            skipped += skips
            refusal?.let { if (skips || refusesAll) fail(it) }
            OK.encodeToByteArray()
        }) { sharedPrompts() }
        suspend fun sent(skipThinking: Boolean = true): List<Boolean> {
            skipped.clear()
            client.perform(AIAction.Dictation, "你号", skipThinking) shouldBe listOf("好")
            return skipped.toList()
        }

        sent(skipThinking = false) shouldBe listOf(false)
        sent() shouldBe listOf(true)

        // Other problems are not retried, and a request that fails either way proves nothing.
        refusal = AIError.RateLimited
        skipped.clear()
        errorOf { client.perform(AIAction.Dictation, "你号", true) } shouldBe AIError.RateLimited
        skipped shouldBe listOf(true)
        refusal = AIError.RequestRejected
        refusesAll = true
        repeat(2) {
            skipped.clear()
            errorOf { client.perform(AIAction.Dictation, "你号", true) } shouldBe AIError.RequestRejected
            skipped shouldBe listOf(true, false)
        }

        refusesAll = false
        sent() shouldBe listOf(true, false)
        sent() shouldBe listOf(false)
        store.save(AISettings("https://example.com/v1", "other"), "")
        sent() shouldBe listOf(true, false)
        directory.deleteRecursively()
    }

    test("the client runs one request at a time and recovers") {
        val gate = CompletableDeferred<ByteArray>()
        val sent = mutableListOf<String>()
        val directory = createTemporaryDirectory()
        val store = AISettingsStore(directory, MemoryMasterKey())
        store.save(AISettings("https://example.com/v1", "m"), "sk")
        val client = AIClient(store, { _, _, data -> sent += data!!.decodeToString(); gate.await() }) { sharedPrompts() }
        runBlocking {
            val first = async(Dispatchers.Default) { client.perform(AIAction.Polish, "一") }
            while (sent.isEmpty()) Thread.sleep(5)
            errorOf { client.perform(AIAction.Polish, "二") } shouldBe AIError.Busy
            gate.complete(OK.encodeToByteArray())
            first.await() shouldBe listOf("好")
            client.perform(AIAction.Polish, "三") shouldBe listOf("好")
        }
        sent.size shouldBe 2
        directory.deleteRecursively()
    }
})
