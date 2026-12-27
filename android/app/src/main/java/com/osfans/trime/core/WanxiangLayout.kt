/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.core

internal object WanxiangLayout {
    const val NINE = "t9"
    const val FULL = "wanxiang"
    const val PREFERENCE = "wanxiang_keyboard_schema"

    fun isSupported(id: String?) = id == NINE || id == FULL

    fun restore(saved: String?, enabled: List<String>): String? =
        saved?.takeIf { isSupported(it) && it in enabled }

    fun keyboard(schema: String, ascii: Boolean): String =
        if (schema == NINE && ascii) FULL else schema
}
