package com.osfans.trime.data.db

import android.text.InputType
import com.osfans.trime.data.prefs.AppPrefs
import io.kotest.core.spec.style.StringSpec
import io.kotest.matchers.shouldBe

class ClipboardPolicyTest :
    StringSpec({
        "sensitive clipboard descriptions are skipped even in an ordinary editor" {
            ClipboardPolicy.SENSITIVE shouldBe "android.content.extra.IS_SENSITIVE"
            ClipboardPolicy.skip(sensitive = true, inputType = InputType.TYPE_CLASS_TEXT) shouldBe true
            ClipboardPolicy.skip(sensitive = false, inputType = InputType.TYPE_CLASS_TEXT) shouldBe false
        }

        "all Android password editor variations are skipped without a sensitivity flag" {
            val passwordInputs = listOf(
                InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD,
                InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
                InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
                InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD,
            )
            for (type in passwordInputs) {
                ClipboardPolicy.skip(sensitive = false, inputType = type or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS) shouldBe true
            }
            ClipboardPolicy.skip(sensitive = false, inputType = InputType.TYPE_CLASS_NUMBER) shouldBe false
        }

        "1, 7 and 30 days expire only older unpinned entries, while forever has no cutoff" {
            val day = 86_400_000L
            val now = 45 * day
            val choices = AppPrefs.Clipboard.Retention.entries
            choices.map { it.days } shouldBe listOf(1, 7, 30, null)
            for (choice in choices) {
                val cutoff = ClipboardPolicy.cutoff(choice.days, now)
                cutoff shouldBe choice.days?.let { now - it * day }
                if (cutoff != null) {
                    ClipboardPolicy.isExpired(pinned = false, timestamp = cutoff - 1, cutoff = cutoff) shouldBe true
                    ClipboardPolicy.isExpired(pinned = false, timestamp = cutoff, cutoff = cutoff) shouldBe false
                    ClipboardPolicy.isExpired(pinned = true, timestamp = cutoff - 1, cutoff = cutoff) shouldBe false
                }
            }
        }
    })
