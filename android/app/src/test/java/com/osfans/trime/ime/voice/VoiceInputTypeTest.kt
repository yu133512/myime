package com.osfans.trime.ime.voice

import android.text.InputType
import io.kotest.core.spec.style.StringSpec
import io.kotest.matchers.shouldBe

class VoiceInputTypeTest : StringSpec({
    "raw key and password editors reject voice" {
        for (type in listOf(
            InputType.TYPE_NULL,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
            InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD,
            InputType.TYPE_TEXT_VARIATION_PASSWORD,
        )) allowsVoice(type) shouldBe false
    }

    "ordinary editors accept voice" {
        for (type in listOf(
            InputType.TYPE_CLASS_TEXT,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_EDIT_TEXT,
            InputType.TYPE_CLASS_NUMBER,
            InputType.TYPE_CLASS_PHONE,
            0x2060, // Google Contacts name fields: person name and capital words, without a class.
        )) allowsVoice(type) shouldBe true
    }
})
