package com.osfans.trime.ai

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import java.net.Inet6Address
import java.net.InetAddress
import java.net.URI
import java.net.URISyntaxException
import java.text.BreakIterator

/** The protocol is shared with iOS, see shared/ai. */
enum class AIAction(val title: String, internal val key: String) {
    Polish("润色", "polish"),
    Correct("纠错", "correct"),
    Translate("翻译", "translate"),
    Reply("回复", "reply"),
    Dictation("语音整理", "dictation"),
    ;

    companion object {
        /** The actions offered as buttons. Dictation only runs after voice input. */
        val buttons = listOf(Polish, Correct, Translate, Reply)
    }
}

enum class AIError(val message: String) {
    NotConfigured("请在 MyIME App 的「AI 助手」中配置 API 地址、Key 和模型名。"),
    InvalidAddress("请输入有效的 API 地址。公网地址须使用 HTTPS，本机或局域网地址可使用 HTTP。"),
    KeyMissing("请先填写 API Key，再获取模型。"),
    ModelsUnavailable("没有获取到模型列表。请检查 API 地址，一般以 /v1 结尾。服务商不提供列表时，请手动填写模型名。"),
    InvalidKey("Key 无效或没有访问权限，请在 App 中检查。"),
    NotFound("接口地址或模型不存在，请在 App 中检查。"),
    RequestRejected("服务拒绝了请求，请检查模型名和 API 地址"),
    RateLimited("已达到服务额度或请求频率限制，请检查服务账户。"),
    Server("AI 服务出错，请稍后重试。"),
    Timeout("请求超时，请重试。"),
    Offline("当前网络不可用，请检查网络连接。"),
    Connection("无法连接到 AI 服务，请检查地址、证书和网络权限。"),
    InvalidResponse("AI 返回的格式不符合要求，请重试。"),
    EmptyResult("AI 没有返回可用内容，请重试。"),
    Truncated("AI 返回的结果被截断，请缩短原文后重试。"),
    InputTooLong("原文超过 6000 字符，请缩短选区或文字后重试。"),
    ResponseTooLarge("AI 返回内容超过 1 MB，请缩短原文后重试。"),
    Redirect("接口要求重定向，请在 App 中填写最终的 API 地址。"),
    Busy("已有 AI 请求正在进行，请等待完成或取消。"),
    SettingsUnavailable("AI 设置无法读取或保存，请在 App 中检查后重试。"),
    KeyUnreadable("已保存的 Key 无法解密，请在 App 中重新填写。"),
    KeyNotSaved("无法安全保存 Key，未写入任何内容，请重试。"),
    InvalidConfig("无法识别这个文件。请选择 MyIME 导出的 AI 配置文件，并确认双方都是最新版本。"),
    Unsupported("AI 助手需要 Android 6.0 或更高版本。"),
}

/** Carries only the category, so that logs and crash reports cannot contain a URL, key or text. */
class AIException(val error: AIError) : Exception(error.name)

internal fun fail(error: AIError): Nothing = throw AIException(error)

internal class AIEndpoint private constructor(
    val base: String,
    val host: String,
    val port: Int,
    private val path: String,
    val secure: Boolean,
) {
    val url get() = base + SUFFIX
    val file get() = path + SUFFIX
    val modelsUrl get() = base + MODELS
    val modelsFile get() = path + MODELS

    companion object {
        private const val SUFFIX = "/chat/completions"
        private const val MODELS = "/models"

        fun parse(address: String): AIEndpoint {
            val value = address.trim()
            val uri = try {
                URI(value)
            } catch (_: URISyntaxException) {
                fail(AIError.InvalidAddress)
            }
            val scheme = uri.scheme?.lowercase()
            val rawHost = uri.host?.lowercase().orEmpty()
            val host = rawHost.removeSurrounding("[", "]").removeSuffix(".")
            if ((scheme != "https" && scheme != "http") || host.isEmpty() ||
                uri.rawUserInfo != null || uri.rawQuery != null || uri.rawFragment != null ||
                (uri.port != -1 && uri.port !in 1..65535) ||
                (scheme == "http" && !isLocal(host))
            ) {
                fail(AIError.InvalidAddress)
            }
            val path = uri.rawPath.orEmpty().trimEnd('/').removeSuffix(SUFFIX).trimEnd('/')
            val port = if (uri.port == -1) "" else ":${uri.port}"
            return AIEndpoint("$scheme://$rawHost$port$path", host, uri.port, path, scheme == "https")
        }

        /** Decides from the text alone. Names are checked again once they are resolved. */
        private fun isLocal(host: String): Boolean {
            if (host == "localhost") return true
            if (host.endsWith(".local")) {
                return host.split('.').all { label ->
                    label.isNotEmpty() && label.all { it in 'a'..'z' || it in '0'..'9' || it == '-' }
                }
            }
            return literal(host)?.let(::isLocal) == true
        }

        /** Never does a DNS lookup. */
        private fun literal(host: String): InetAddress? {
            if (':' in host) {
                val address = host.substringBefore('%')
                if (!address.all { it in '0'..'9' || it in 'a'..'f' || it == ':' || it == '.' }) return null
                return runCatching { InetAddress.getByName(address) }.getOrNull() as? Inet6Address
            }
            val parts = host.split('.')
            if (parts.size != 4) return null
            val bytes = parts.map { part ->
                if (part.length !in 1..3 || !part.all { it in '0'..'9' } || (part.length > 1 && part[0] == '0')) return null
                part.toInt().takeIf { it <= 255 }?.toByte() ?: return null
            }
            return InetAddress.getByAddress(bytes.toByteArray())
        }

        fun isLocal(address: InetAddress): Boolean {
            val b = address.address.map { it.toInt() and 0xFF }
            return if (b.size == 4) {
                b[0] == 127 || b[0] == 10 || (b[0] == 172 && b[1] in 16..31) ||
                    (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
            } else {
                (b.dropLast(1).all { it == 0 } && b[15] == 1) ||
                    b[0] and 0xFE == 0xFC || (b[0] == 0xFE && b[1] and 0xC0 == 0x80)
            }
        }
    }
}

internal class AIWire(promptsJson: String) {
    @Serializable
    private class Prompts(val version: Int, val actions: Map<String, String>)

    @Serializable
    private class Request(val model: String, val messages: List<Message>, val thinking: Thinking? = null) {
        @Serializable
        class Message(val role: String, val content: String)

        @Serializable
        class Thinking(val type: String)
    }

    @Serializable
    private class Response(val choices: List<Choice>) {
        @Serializable
        class Choice(val message: Message? = null, @SerialName("finish_reason") val finishReason: String? = null)

        @Serializable
        class Message(val content: String? = null)
    }

    @Serializable
    private class Models(val data: List<Model>) {
        @Serializable
        class Model(val id: String)
    }

    private val prompts = try {
        json.decodeFromString<Prompts>(promptsJson).takeIf { it.version == 1 }?.actions
    } catch (_: SerializationException) {
        null
    }.orEmpty()

    /** Only [skipThinking] adds a field that not every service knows. */
    fun body(model: String, action: AIAction, text: String, skipThinking: Boolean = false): ByteArray {
        validate(text)
        val prompt = prompts[action.key] ?: fail(AIError.InvalidResponse)
        var index = 0
        var start = "<<<MYIME_TEXT>>>"
        var end = "<<<END_MYIME_TEXT>>>"
        while (start in text || end in text) {
            index++
            start = "<<<MYIME_TEXT_$index>>>"
            end = "<<<END_MYIME_TEXT_$index>>>"
        }
        val request = Request(
            model,
            listOf(
                Request.Message("system", prompt.replace("{start}", start).replace("{end}", end)),
                Request.Message("user", "$start\n$text\n$end"),
            ),
            if (skipThinking) Request.Thinking("disabled") else null,
        )
        return json.encodeToString(request).encodeToByteArray()
    }

    companion object {
        const val INPUT_LIMIT = 6000
        const val RESPONSE_LIMIT = 1_048_576
        private const val MODEL_LIMIT = 200

        private val json = Json { ignoreUnknownKeys = true }
        private val thinking = Regex("(?is)<think\\b[^>]*>.*?(?:</think\\s*>|\\z)")

        /** Counts characters as the user sees them, like iOS. */
        fun isTooLong(text: String): Boolean {
            if (text.length <= INPUT_LIMIT) return false
            val characters = BreakIterator.getCharacterInstance().apply { setText(text) }
            var count = 0
            while (characters.next() != BreakIterator.DONE) if (++count > INPUT_LIMIT) return true
            return false
        }

        fun validate(text: String) {
            if (isTooLong(text)) fail(AIError.InputTooLong)
            if (text.isBlank()) fail(AIError.EmptyResult)
        }

        fun checkStatus(status: Int) {
            when (status) {
                in 200..299 -> return
                in 300..399 -> fail(AIError.Redirect)
                401, 403 -> fail(AIError.InvalidKey)
                404 -> fail(AIError.NotFound)
                400, 422 -> fail(AIError.RequestRejected)
                402, 429 -> fail(AIError.RateLimited)
                in 500..599 -> fail(AIError.Server)
                else -> fail(AIError.InvalidResponse)
            }
        }

        /** The model names from the service, which are shown to the user and saved, so odd ones are dropped. */
        fun models(data: ByteArray): List<String> = decode<Models>(data.decodeToString()).data
            .map { it.id.trim() }
            .filter(::isModelName)
            .distinct()
            .sortedWith(String.CASE_INSENSITIVE_ORDER)
            .ifEmpty { fail(AIError.ModelsUnavailable) }

        fun isModelName(name: String) = name.isNotBlank() && name.length <= MODEL_LIMIT && name.none(Char::isISOControl)

        fun result(action: AIAction, data: ByteArray): List<String> {
            val response = decode<Response>(data.decodeToString())
            val choice = response.choices.firstOrNull() ?: fail(AIError.EmptyResult)
            if (choice.finishReason == "length") fail(AIError.Truncated)
            val text = clean(choice.message?.content ?: fail(AIError.EmptyResult))
            if (text.isEmpty()) fail(AIError.EmptyResult)
            if (action != AIAction.Reply) return listOf(text)

            val replies = decode<List<String>>(text)
            if (replies.isEmpty()) fail(AIError.EmptyResult)
            if (replies.size != 3) fail(AIError.InvalidResponse)
            return replies.map(::clean).onEach { if (it.isEmpty()) fail(AIError.EmptyResult) }
        }

        private inline fun <reified T> decode(text: String): T = try {
            json.decodeFromString<T>(text)
        } catch (_: IllegalArgumentException) {
            fail(AIError.InvalidResponse)
        }

        private fun clean(content: String): String {
            val text = content.replace(thinking, "").trim()
            val lines = text.lines()
            return if (lines.size >= 2 && lines.first().startsWith("```") && lines.last() == "```") {
                lines.subList(1, lines.lastIndex).joinToString("\n").trim()
            } else {
                text
            }
        }
    }
}
