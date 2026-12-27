/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.ime.core

import android.text.InputType
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import com.osfans.trime.core.WanxiangLayout
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe

class WanxiangInputPolicyTest : FunSpec({
    test("restore an enabled layout and keep its schema while displaying English keys") {
        val enabled = listOf("wanxiang", "t9", "luna_pinyin")
        WanxiangLayout.restore("t9", enabled) shouldBe "t9"
        WanxiangLayout.restore("wanxiang", enabled) shouldBe "wanxiang"
        WanxiangLayout.restore("t9", listOf("wanxiang")) shouldBe null
        WanxiangLayout.restore("luna_pinyin", enabled) shouldBe null
        val schema = checkNotNull(WanxiangLayout.restore("t9", enabled))
        WanxiangLayout.keyboard(schema, ascii = true) shouldBe "wanxiang"
        WanxiangLayout.keyboard(schema, ascii = false) shouldBe "t9"
    }

    test("preparing Chinese input drops character keys and keeps editing keys") {
        val allow = PreparationKeyPolicy.allowCharacters(InputType.TYPE_CLASS_TEXT, 0, ascii = false, physical = false)
        PreparationKeyPolicy.allowKey(KeyEvent.KEYCODE_A, allow) shouldBe false
        PreparationKeyPolicy.allowKey(KeyEvent.KEYCODE_2, allow) shouldBe false
        PreparationKeyPolicy.allowKey(KeyEvent.KEYCODE_DEL, allow) shouldBe true
        PreparationKeyPolicy.allowKey(KeyEvent.KEYCODE_SPACE, allow) shouldBe true
        PreparationKeyPolicy.allowKey(KeyEvent.KEYCODE_ENTER, allow) shouldBe true
        PreparationKeyPolicy.allowKey(KeyEvent.KEYCODE_LANGUAGE_SWITCH, allow) shouldBe true
    }

    test("ASCII, password and hardware input bypass the preparation filter") {
        val text = InputType.TYPE_CLASS_TEXT
        PreparationKeyPolicy.allowCharacters(text, 0, ascii = true, physical = false) shouldBe true
        PreparationKeyPolicy.allowCharacters(text, 0, ascii = false, physical = true) shouldBe true
        PreparationKeyPolicy.allowCharacters(text, EditorInfo.IME_FLAG_FORCE_ASCII, ascii = false, physical = false) shouldBe true
        PreparationKeyPolicy.allowCharacters(text or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD, 0, ascii = false, physical = false) shouldBe true
        val pin = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD
        PreparationKeyPolicy.allowCharacters(pin, 0, ascii = false, physical = false) shouldBe true
        PreparationKeyPolicy.allowCharacters(InputType.TYPE_CLASS_NUMBER, 0, ascii = false, physical = false) shouldBe false
    }
})
