/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.core

sealed interface DictionaryPreparation {
    data object Ready : DictionaryPreparation
    data object Preparing : DictionaryPreparation
    data class Failed(val reason: String? = null) : DictionaryPreparation
}
