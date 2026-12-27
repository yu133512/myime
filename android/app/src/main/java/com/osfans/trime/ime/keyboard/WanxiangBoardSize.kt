/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.ime.keyboard

/** The size of the nine-key and 26-key boards, chosen by the user as a percentage. */
internal class WanxiangBoardSize(percent: Int, screenHeightDp: Int) {
    /** In dp. An enlarged board leaves the app at least half of the screen, so landscape stays as it is. */
    val height = (BASE * percent / 100).coerceAtMost(maxOf(BASE * minOf(percent, 100) / 100, screenHeightDp * 9 / 20))

    /** Labels grow half as much as the keys, because the keys only get taller, not wider. */
    val textScale = (1 + height.toFloat() / BASE) / 2

    companion object {
        const val DEFAULT_PERCENT = 120
        private const val BASE = 4 * 50 + 6
    }
}
