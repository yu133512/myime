package com.osfans.trime.ime.core

import android.text.InputType

/**
 * Voice and AI text may go into any editor except raw-key and password ones.
 * Some editors, including Google Contacts, set a variation without a class.
 */
internal fun allowsAssist(type: Int): Boolean {
    if (type == InputType.TYPE_NULL) return false
    val variation = type and InputType.TYPE_MASK_VARIATION
    return when (type and InputType.TYPE_MASK_CLASS) {
        InputType.TYPE_CLASS_NUMBER -> variation != InputType.TYPE_NUMBER_VARIATION_PASSWORD
        InputType.TYPE_CLASS_PHONE, InputType.TYPE_CLASS_DATETIME -> true
        else -> variation != InputType.TYPE_TEXT_VARIATION_PASSWORD &&
            variation != InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD &&
            variation != InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
    }
}
