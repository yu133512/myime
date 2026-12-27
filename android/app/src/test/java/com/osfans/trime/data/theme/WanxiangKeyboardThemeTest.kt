/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.data.theme

import com.osfans.trime.data.theme.model.KeyActionToken
import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.shouldBe

class WanxiangKeyboardThemeTest : FunSpec({
    test("the default theme resolves both layouts with the expected simplified keys") {
        val theme = ThemeTestSupport.decodeBuiltinTheme("trime.yaml")
        val t9 = theme.presetKeyboards.getValue("t9")
        val full = theme.presetKeyboards.getValue("wanxiang")
        t9.wanxiangLayout shouldBe true
        full.wanxiangLayout shouldBe true
        t9.keys.map { it.label } shouldBe listOf(
            "@#", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ",
            "⌫", "重输", "符号", "123", "空格", "中英", "换行",
        )
        t9.keys.take(9).map { (it.click as KeyActionToken.Plain).token } shouldBe (1..9).map(Int::toString)
        t9.keys.take(9).map { it.click } shouldBe t9.keys.take(9).map { it.longClick }
        full.keys.take(26).map { (it.click as KeyActionToken.Plain).token }.joinToString("") shouldBe
            "qwertyuiopasdfghjklzxcvbnm"
        full.keys.take(10).map { (it.longClick as KeyActionToken.Plain).token }.joinToString("") shouldBe "1234567890"
        full.keys.drop(26) shouldBe t9.keys.drop(11)
        full.keys.size shouldBe 31
        theme.presetKeyboards.getValue("qwerty0").wanxiangLayout shouldBe false
    }

    test("the default colors follow the system and define the same roles by day and night") {
        val schemes = ThemeTestSupport.decodeBuiltinTheme("trime.yaml").presetColorSchemes
        fun active(night: Boolean) = ColorSchemeResolver.resolve(schemes, "default", true, night)
        val light = active(night = false)
        val dark = active(night = true)
        light shouldBe schemes.getValue("default")
        dark shouldBe schemes.getValue("default_dark")
        dark.keys - "light_scheme" shouldBe light.keys - "dark_scheme"
        // The toolbar, keyboard and navigation bar share one background.
        for (scheme in listOf(light, dark)) {
            setOf(scheme["back_color"], scheme["keyboard_back_color"], scheme["wanxiang_board"]).size shouldBe 1
        }
    }
})
