/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.ime.core

import android.text.InputType
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import com.osfans.trime.data.db.ClipboardPolicy

internal object PreparationKeyPolicy {
    fun allowCharacters(inputType: Int, imeOptions: Int, ascii: Boolean, physical: Boolean): Boolean =
        physical || ascii || imeOptions and EditorInfo.IME_FLAG_FORCE_ASCII != 0 ||
            ClipboardPolicy.skip(false, inputType)

    fun allowKey(keyCode: Int, allowCharacters: Boolean): Boolean =
        allowCharacters || keyCode in setOf(KeyEvent.KEYCODE_DEL, KeyEvent.KEYCODE_FORWARD_DEL, KeyEvent.KEYCODE_SPACE,
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER, KeyEvent.KEYCODE_LANGUAGE_SWITCH)

    fun numericEditor(inputType: Int): Boolean = when (inputType and InputType.TYPE_MASK_CLASS) {
        InputType.TYPE_CLASS_NUMBER, InputType.TYPE_CLASS_PHONE, InputType.TYPE_CLASS_DATETIME -> true
        else -> false
    }
}
