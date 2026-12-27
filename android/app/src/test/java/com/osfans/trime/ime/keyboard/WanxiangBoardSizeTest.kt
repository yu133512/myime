package com.osfans.trime.ime.keyboard

import io.kotest.core.spec.style.FunSpec
import io.kotest.matchers.floats.plusOrMinus
import io.kotest.matchers.shouldBe

class WanxiangBoardSizeTest : FunSpec({
    test("follows the chosen size on a tall screen") {
        WanxiangBoardSize(100, 900).height shouldBe 206
        WanxiangBoardSize(120, 900).height shouldBe 247
        WanxiangBoardSize(160, 900).height shouldBe 329
        WanxiangBoardSize(80, 900).height shouldBe 164
        WanxiangBoardSize(120, 900).textScale shouldBe (1.1f plusOrMinus .01f)
    }

    test("leaves room for the app on a short screen, without shrinking below the chosen size") {
        WanxiangBoardSize(160, 640).height shouldBe 288
        WanxiangBoardSize(120, 411).height shouldBe 206
        WanxiangBoardSize(120, 360).textScale shouldBe 1f
        WanxiangBoardSize(80, 360).height shouldBe 164
    }
})
