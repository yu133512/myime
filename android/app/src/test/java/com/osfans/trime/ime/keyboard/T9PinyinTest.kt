/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.ime.keyboard

import com.osfans.trime.core.T9Pinyin
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.collections.shouldContain
import io.kotest.matchers.shouldBe

class T9PinyinTest : FunSpec({
    test("prefix syllables are longest first and include other readings of the same digits") {
        T9Pinyin.choices("64426") shouldContain "ni"
        T9Pinyin.choices("94664").take(2) shouldBe listOf("xiong", "zhong")
        T9Pinyin.choices("2") shouldBe listOf("a", "b", "c")
        T9Pinyin.choices("0") shouldBe emptyList()
        T9Pinyin.choices("zzzz") shouldBe emptyList()
        T9Pinyin.choices("64'426") shouldBe T9Pinyin.choices("64")
    }

    test("lock the next syllable and undo locks from the end") {
        T9Pinyin.lock("64426", "ni") shouldBe "ni'426"
        T9Pinyin.choices("ni'426") shouldContain "gan"
        T9Pinyin.lock("ni'426", "gan") shouldBe "ni'gan'"
        T9Pinyin.lock("ni'426", "hao") shouldBe "ni'hao'"
        T9Pinyin.lock("ni'426", "zhong") shouldBe null
        T9Pinyin.choices("ni'gan'") shouldBe emptyList()
        T9Pinyin.delete("ni'gan'") shouldBe "ni'426"
        T9Pinyin.delete("ni'426") shouldBe "64426"
        T9Pinyin.delete("64426") shouldBe "6442"
        T9Pinyin.delete("") shouldBe ""
        T9Pinyin.lock("94664", "zhong") shouldBe "zhong'"
        T9Pinyin.delete("zhong'") shouldBe "94664"
    }

    test("candidate comments disambiguate displayed preedit while preserving cursor offsets") {
        T9Pinyin.display("64 426", "nǐ gǎn") shouldBe "ni gan"
        T9Pinyin.display("64426", "ni'gan") shouldBe "nigan"
        T9Pinyin.display("94664", "zhōng") shouldBe "zhong"
        T9Pinyin.display("ni'426", "ni gan") shouldBe "ni'gan"
        T9Pinyin.display("64 426", "ni") shouldBe "ni gan"
        T9Pinyin.display("94664", "zhong ad") shouldBe "zhong"
        T9Pinyin.display("64", "zhong") shouldBe T9Pinyin.display("64")
        T9Pinyin.display("94664") shouldBe "xiong"
        T9Pinyin.display("99919", "invalid").also { result ->
            result.length shouldBe 5
            result.any(Char::isDigit) shouldBe false
        }
    }
})
