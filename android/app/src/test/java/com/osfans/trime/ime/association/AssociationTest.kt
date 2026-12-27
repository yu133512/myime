package com.osfans.trime.ime.association

import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.collections.shouldBeEmpty
import io.kotest.matchers.collections.shouldNotContain
import io.kotest.matchers.collections.shouldStartWith
import io.kotest.matchers.ints.shouldBeLessThanOrEqual
import io.kotest.matchers.shouldBe
import java.io.File

private const val SAMPLE = "今天\t的 是 我们 晚上\n吃\t饭 药\n我们\t的 可以\n晚上\t睡觉 吃\n"

class AssociationTest : FunSpec({
    fun sample(habits: AssociationHabits = AssociationHabits()) = AssociationSession(AssociationTable(SAMPLE.encodeToByteArray()), habits)

    fun AssociationSession.type(vararg words: String, learn: Boolean = true) = words.forEach { committed(it, learn) }

    test("every line of the data in the app can be found") {
        val bytes = File("src/main/assets/association/association.txt").readBytes()
        val table = AssociationTable(bytes)
        val lines = bytes.decodeToString().trimEnd('\n').split('\n')
        lines.size shouldBe 69413
        for (line in lines) {
            val (context, next) = line.split('\t')
            check(table.next(context) == next.split(' ')) { context }
        }
        for (missing in listOf("", "今", "今天今", "龘龘", "a", "\uffff")) check(table.next(missing).size <= 12)
        ("今天今" in table) shouldBe false
    }

    test("an empty table finds nothing") {
        AssociationTable(ByteArray(0)).next("今天").shouldBeEmpty()
    }

    test("suggests after a word and continues with the chosen one") {
        val session = sample()
        session.type("今天")
        session.suggestions shouldBe listOf("的", "是", "我们", "晚上")
        session.type("我们")
        session.context shouldBe "今天我们"
        session.suggestions shouldBe listOf("的", "可以")
    }

    test("a longer context wins and one character is only a fallback") {
        val session = sample()
        session.type("晚上")
        session.suggestions shouldBe listOf("睡觉", "吃")
        session.type("去吃")
        session.suggestions shouldBe listOf("饭", "药")
    }

    test("a word used once goes behind the three most common ones, twice puts it first") {
        val session = sample()
        session.type("今天", "加班")
        session.reset()
        session.type("今天")
        session.suggestions shouldBe listOf("的", "是", "我们", "加班", "晚上")
        session.type("加班")
        session.reset()
        session.type("今天")
        session.suggestions shouldStartWith listOf("加班", "的", "是", "我们")
    }

    test("words typed in one go are learned too") {
        val session = sample()
        repeat(2) {
            session.reset()
            session.type("今天晚上吃饭")
        }
        session.reset()
        session.type("今天")
        session.suggestions.first() shouldBe "晚上"
    }

    test("nothing is learned when the field asks for privacy") {
        val habits = AssociationHabits()
        val session = sample(habits)
        session.type("今天", "加班", learn = false)
        habits.size shouldBe 0
        session.reset()
        session.type("今天", learn = false)
        session.suggestions shouldNotContain "加班"
    }

    test("punctuation, letters and reset end the context") {
        val habits = AssociationHabits()
        val session = sample(habits)
        for (other in listOf("，", "ok", "8", "\n")) {
            session.type("今天", other)
            session.context shouldBe ""
            session.suggestions.shouldBeEmpty()
        }
        habits.size shouldBe 0
        session.type("今天", "，加班")
        session.context shouldBe "加班"
        session.type("今天")
        session.reset()
        session.type("加班")
        habits.next("今天").shouldBeEmpty()
    }

    test("hiding the row keeps learning") {
        val habits = AssociationHabits()
        val session = sample(habits)
        session.type("今天")
        session.hide()
        session.suggestions.shouldBeEmpty()
        session.type("加班")
        habits.next("今天").map { it.next } shouldBe listOf("加班")
    }

    test("habits survive saving and skip damaged lines") {
        val habits = AssociationHabits()
        habits.record("今天", "加班")
        habits.record("今天", "休息")
        habits.record("今天", "休息")
        habits.record("明天", "开会")
        val saved = habits.encode()
        val loaded = AssociationHabits.decode("坏行\n今天\t加班\n今天\t加班\tx\n\t空\t1\n今天\t多\t99\n$saved")
        loaded.encode() shouldBe saved
        loaded.next("今天").map { it.next to it.count } shouldBe listOf("休息" to 2, "加班" to 1)
    }

    test("the least used habits are dropped when there are too many") {
        val habits = AssociationHabits()
        repeat(3) { habits.record("今天", "加班") }
        repeat(AssociationHabits.LIMIT * 2) { habits.record("前$it", "后") }
        habits.size shouldBeLessThanOrEqual AssociationHabits.LIMIT
        habits.next("今天").single().next shouldBe "加班"
        habits.next("前0").shouldBeEmpty()
        habits.encode().lines().size - 1 shouldBe habits.size
    }

    test("a new favourite overtakes an old one") {
        val habits = AssociationHabits()
        repeat(200) { habits.record("今天", "上班") }
        repeat(30) { habits.record("今天", "休息") }
        habits.next("今天").first().next shouldBe "休息"
        habits.clear()
        habits.size shouldBe 0
        habits.encode() shouldBe ""
    }
})
