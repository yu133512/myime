package com.osfans.trime.data.userdict

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.core.spec.style.StringSpec
import io.kotest.matchers.shouldBe
import java.io.File
import java.io.RandomAccessFile

private fun sample(): ByteArray {
    val path = "shared/dict/sample.userdb.txt"
    return generateSequence(File(System.getProperty("user.dir")).absoluteFile) { it.parentFile }
        .map { File(it, path) }
        .first { it.isFile }
        .readBytes()
}

class WanxiangSnapshotTest :
    StringSpec({
        val fixture = sample()
        val text = fixture.toString(Charsets.UTF_8)

        fun withFile(block: (File) -> Unit) {
            val file = File.createTempFile("wanxiang-test-", ".userdb.txt")
            try {
                block(file)
            } finally {
                file.delete()
            }
        }

        "accepts the shared native sample and counts its entries" {
            withFile { file ->
                WanxiangSnapshot.copyAndValidate(fixture.inputStream(), file) shouldBe 3
                val entries = mutableListOf<String>()
                WanxiangSnapshot.validate(file) { key, _ -> entries.add(key) }
                entries.first() shouldBe "miāo shū fǎ \t喵输法"
                file.readBytes().contentEquals(fixture) shouldBe true
            }
        }

        val invalidText = listOf(
            Triple("wrong type", text.replace("/db_type\tuserdb", "/db_type\ttabledb"), "请选择 Rime 用户词典文件"),
            Triple("wrong name", text.replace("/db_name\twanxiang.userdb", "/db_name\tluna_pinyin.userdb"), "请选择万象用户词典"),
            Triple("empty file", "", "词库文件为空"),
            Triple("bad row", text + "broken row\n", "词库第 10 行格式错误"),
        )

        for ((case, contents, message) in invalidText) {
            "rejects $case" {
                withFile { file ->
                    file.writeText(contents)
                    shouldThrow<WanxiangSnapshot.Invalid> { WanxiangSnapshot.validate(file) }.message shouldBe message
                }
            }
        }

        "rejects malformed UTF-8" {
            withFile { file ->
                file.writeBytes(fixture + byteArrayOf(0xC3.toByte(), 0x28))
                shouldThrow<WanxiangSnapshot.Invalid> { WanxiangSnapshot.validate(file) }
                    .message shouldBe "词库文件必须使用 UTF-8 编码"
            }
        }

        "rejects oversized files and oversized input streams" {
            withFile { source ->
                RandomAccessFile(source, "rw").use { it.setLength(WanxiangSnapshot.MAX_BYTES.toLong() + 1) }
                shouldThrow<WanxiangSnapshot.Invalid> { WanxiangSnapshot.validate(source) }
                    .message shouldBe "词库文件超过 50 MB"
                withFile { staging ->
                    source.inputStream().use { input ->
                        shouldThrow<WanxiangSnapshot.Invalid> { WanxiangSnapshot.copyAndValidate(input, staging) }
                            .message shouldBe "词库文件超过 50 MB"
                    }
                }
            }
        }
    })
