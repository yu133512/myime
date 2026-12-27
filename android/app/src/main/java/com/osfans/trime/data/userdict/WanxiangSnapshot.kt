package com.osfans.trime.data.userdict

import java.io.File
import java.io.InputStream
import java.io.InputStreamReader
import java.io.IOException
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

internal object WanxiangSnapshot {
    const val NAME = "wanxiang.userdb"
    const val FILE_NAME = "$NAME.txt"
    const val MAX_BYTES = 50 * 1024 * 1024
    private val values = Regex("""c=([+-]?\d+) d=([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?) t=(\d+)""")

    class Invalid(message: String) : IOException(message)

    fun copyAndValidate(input: InputStream, file: File): Int {
        file.outputStream().buffered().use { output ->
            val buffer = ByteArray(32 * 1024)
            var size = 0
            while (true) {
                val read = input.read(buffer)
                if (read == -1) break
                size += read
                if (size > MAX_BYTES) throw Invalid("词库文件超过 50 MB")
                output.write(buffer, 0, read)
            }
        }
        return validate(file)
    }

    fun validate(file: File, bounded: Boolean = true, onEntry: (String, Int) -> Unit = { _, _ -> }): Int {
        if (bounded && file.length() > MAX_BYTES) throw Invalid("词库文件超过 50 MB")
        if (file.length() == 0L) throw Invalid("词库文件为空")
        val decoder = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
        val metadata = mutableMapOf<String, String>()
        var entryCount = 0
        var comments = true
        try {
            InputStreamReader(file.inputStream(), decoder).buffered().useLines { lines ->
                lines.forEachIndexed { index, line ->
                    fun badLine(): Nothing = throw Invalid("词库第 ${index + 1} 行格式错误")
                    if (line.any { it < ' ' && it != '\t' || it == '\u007f' }) badLine()
                    when {
                        line.isBlank() -> Unit
                        comments && line == "# no comment" -> comments = false
                        comments && line.startsWith("#@") -> {
                            val fields = line.substring(2).split('\t')
                            if (entryCount != 0 || fields.size != 2 || !fields[0].startsWith("/") ||
                                fields[1].isBlank() || metadata.put(fields[0], fields[1]) != null
                            ) badLine()
                            if (fields[0] == "/tick" && fields[1].toULongOrNull() == null) badLine()
                        }
                        comments && line.startsWith("#") -> Unit
                        else -> {
                            val fields = line.split('\t')
                            if (fields.size != 3 || fields[0].isBlank() || fields[1].isBlank()) badLine()
                            val (commits, decay, tick) = values.matchEntire(fields[2].trimEnd())?.destructured ?: badLine()
                            val count = commits.toIntOrNull() ?: badLine()
                            if (count == Int.MIN_VALUE || decay.toDoubleOrNull()?.isFinite() != true ||
                                tick.toULongOrNull() == null
                            ) badLine()
                            val code = if (fields[0].endsWith(' ')) fields[0] else fields[0] + " "
                            onEntry(code + "\t" + fields[1], count)
                            entryCount++
                        }
                    }
                }
            }
        } catch (_: CharacterCodingException) {
            throw Invalid("词库文件必须使用 UTF-8 编码")
        }
        if (metadata["/db_type"] != "userdb") throw Invalid("请选择 Rime 用户词典文件")
        if (metadata["/db_name"] !in setOf("wanxiang", NAME)) throw Invalid("请选择万象用户词典")
        if (metadata["/user_id"] == null) throw Invalid("词库缺少用户标识")
        return entryCount
    }
}
