/*
 * SPDX-FileCopyrightText: 2015 - 2025 Rime community
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

package com.osfans.trime.ui.main.settings

import androidx.appcompat.app.AlertDialog
import androidx.lifecycle.lifecycleScope
import androidx.preference.Preference
import androidx.preference.PreferenceScreen
import com.osfans.trime.R
import com.osfans.trime.data.prefs.AppPrefs
import com.osfans.trime.data.prefs.PreferenceDelegateFragment
import com.osfans.trime.ime.association.Associations
import com.osfans.trime.util.toast
import kotlinx.coroutines.launch

class KeyboardSettingsFragment : PreferenceDelegateFragment(AppPrefs.defaultInstance().keyboard) {

    override fun onPreferenceUiCreated(screen: PreferenceScreen) {
        addClearAssociation(screen)
        screen.findPreference<Preference>("custom_sound_effect_name")?.apply {
            setOnPreferenceClickListener {
                lifecycleScope.launch {
                    SoundEffectPickerDialog.build(lifecycleScope, requireContext())
                        .show()
                }
                true
            }
        }
    }

    private fun addClearAssociation(screen: PreferenceScreen) {
        val switch = screen.findPreference<Preference>(AppPrefs.Keyboard.ASSOCIATION) ?: return
        // Leave a gap right after the switch for the button that belongs to it.
        for (index in 0 until screen.preferenceCount) screen.getPreference(index).apply { order = index * 2 }
        screen.addPreference(
            Preference(screen.context).apply {
                order = switch.order + 1
                isIconSpaceReserved = false
                setTitle(R.string.association_clear)
                setSummary(R.string.association_clear_summary)
                setOnPreferenceClickListener {
                    AlertDialog.Builder(requireContext())
                        .setTitle(R.string.association_clear)
                        .setMessage(R.string.association_clear_summary)
                        .setNegativeButton(android.R.string.cancel, null)
                        .setPositiveButton(android.R.string.ok) { _, _ ->
                            lifecycleScope.launch {
                                val cleared = Associations.clear(requireContext().applicationContext)
                                context?.toast(if (cleared) R.string.association_cleared else R.string.association_clear_failed)
                            }
                        }
                        .show()
                    true
                }
            },
        )
    }
}
