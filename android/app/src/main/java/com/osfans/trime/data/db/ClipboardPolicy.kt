package com.osfans.trime.data.db

import android.text.InputType

internal object ClipboardPolicy {
    const val SENSITIVE = "android.content.extra.IS_SENSITIVE"

    fun skip(sensitive: Boolean, inputType: Int): Boolean {
        if (sensitive) return true
        val variation = inputType and InputType.TYPE_MASK_VARIATION
        return when (inputType and InputType.TYPE_MASK_CLASS) {
            InputType.TYPE_CLASS_TEXT -> variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD ||
                variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
            InputType.TYPE_CLASS_NUMBER -> variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
            else -> false
        }
    }

    fun cutoff(days: Int?, now: Long): Long? = days?.let { now - it * 86_400_000L }

    /** The entries over [limit], least recently copied first to go. Copying an old entry again makes it recent. */
    fun overflow(unpinned: List<DatabaseBean>, limit: Int): List<DatabaseBean> =
        unpinned.sortedWith(compareByDescending(DatabaseBean::time).thenByDescending(DatabaseBean::id)).drop(limit)

    fun isExpired(pinned: Boolean, timestamp: Long, cutoff: Long): Boolean = !pinned && timestamp < cutoff
}
