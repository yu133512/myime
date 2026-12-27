package com.osfans.trime.data.db

import io.kotest.core.spec.style.StringSpec
import io.kotest.matchers.shouldBe

class ClipboardRulesTest :
    StringSpec({
        "an invalid line is left out and the others keep working" {
            val rules = ClipboardRules { "code[\n\\d{6}\n" }
            rules.matches("123456") shouldBe true
            rules.matches("code 123456") shouldBe false
            rules.matches("code[") shouldBe false
        }

        "no rules match nothing" {
            for (empty in listOf("", "\n", "  \n\n")) {
                val rules = ClipboardRules { empty }
                rules.matches("") shouldBe false
                rules.matches("text") shouldBe false
                rules.sameContent("text", "other") shouldBe false
            }
        }

        "a changed setting applies at once" {
            var setting = "a+"
            val rules = ClipboardRules { setting }
            rules.matches("aaa") shouldBe true
            setting = "b+"
            rules.matches("aaa") shouldBe false
            rules.matches("bbb") shouldBe true
        }

        "text that differs only in the covered parts counts as the same" {
            val rules = ClipboardRules { "\\s\n\\d+" }
            rules.sameContent("order 12", "order 34") shouldBe true
            rules.sameContent("order 12", "refund 12") shouldBe false
            rules.sameContent("order 12", null) shouldBe false
            // The very same text only moves to the top of the history.
            rules.sameContent("order 12", "order 12") shouldBe false
        }

        "settings name the first line that is not a regular expression" {
            ClipboardRules.invalidLine("") shouldBe null
            ClipboardRules.invalidLine("\\d+\n\nabc") shouldBe null
            ClipboardRules.invalidLine("\\d+\n\ncode[") shouldBe 3
        }
    })
