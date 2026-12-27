/*
 * SPDX-FileCopyrightText: 2015 - 2025 Rime community
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

package com.osfans.trime.ui.main.settings.userdict

import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.net.Uri
import android.widget.Button
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.activityViewModels
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import com.osfans.trime.R
import com.osfans.trime.data.userdict.UserDictManager
import com.osfans.trime.data.userdict.WanxiangSnapshot
import com.osfans.trime.ui.main.MainViewModel
import com.osfans.trime.util.importErrorDialog
import com.osfans.trime.util.item
import com.osfans.trime.util.toast
import io.github.whiredplanck.storageaccess.StorageAccess
import io.github.whiredplanck.storageaccess.StorageDocument
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

class UserDictionaryFragment : Fragment() {
    private val storageAccess = StorageAccess(this)
    private val viewModel: MainViewModel by activityViewModels()

    private var transferInProgress = false

    private val exportDictionary = registerForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        uri?.let { transfer(it, importing = false) }
    }

    private val importDictionary = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        uri?.let { transfer(it, importing = true) }
    }

    private fun transfer(uri: Uri, importing: Boolean) {
        if (transferInProgress) return
        transferInProgress = true
        val context = requireContext()
        viewLifecycleOwner.lifecycleScope.launch {
            try {
                val count = withContext(Dispatchers.IO) {
                    val workspace = File(context.cacheDir, "wanxiang-${UUID.randomUUID()}")
                    if (!workspace.mkdir()) throw IOException()
                    try {
                        val resolver = context.contentResolver
                        if (importing) {
                            val source = File(workspace, WanxiangSnapshot.FILE_NAME)
                            val count = resolver.openInputStream(uri)?.use {
                                WanxiangSnapshot.copyAndValidate(it, source)
                            } ?: throw IOException()
                            viewModel.rime.runOnReady { transferWanxiangDictionary(workspace, source) }
                            count
                        } else {
                            val snapshot = viewModel.rime.runOnReady { transferWanxiangDictionary(workspace, null) }
                            val output = resolver.openOutputStream(uri, "wt") ?: throw IOException()
                            output.use { dest -> snapshot.inputStream().use { it.copyTo(dest) } }
                            null
                        }
                    } finally {
                        workspace.deleteRecursively()
                    }
                }
                if (count != null) refreshUserDictionaries()
                ui.showSnackBar(if (count == null) "词库已导出" else "已合并文件中的 $count 条词条")
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (invalid: WanxiangSnapshot.Invalid) {
                ui.showSnackBar(invalid.message.orEmpty())
            } catch (_: Exception) {
                ui.showSnackBar(if (importing) "导入失败，无法合并万象词库" else "导出失败，请确认万象词库已有词条并重试")
            } finally {
                transferInProgress = false
            }
        }
    }

    private suspend fun refreshUserDictionaries() {
        val entries = viewModel.rime.runOnReady { accessUserDictionary { UserDictManager.getUserDictList() } }
        ui.adapter.submitList(entries.toList())
    }

    private var popupMenu: PopupMenu? = null

    private var beingImported: String? = null

    private var beingExported: String? = null

    private val ui: UserDictListUi by lazy {
        UserDictListUi(
            requireContext(),
            emptyArray(),
        ) { dictName ->
            setOnClickListener {
                val popup = PopupMenu(requireContext(), this)
                val menu = popup.menu
                menu.item(R.string.backup) {
                    lifecycleScope.launch {
                        val success = viewModel.rime.runOnReady {
                            accessUserDictionary { UserDictManager.backupUserDict(dictName) }
                        }
                        if (success) {
                            ui.showSnackBar(
                                requireContext().getString(
                                    R.string.backed_up_x_to_sync_dir,
                                    dictName,
                                ),
                            )
                        }
                    }
                }
                menu.item(R.string.import_) {
                    beingImported = dictName
                    lifecycleScope.launch {
                        val picked = storageAccess.pickFile(mimeTypes = arrayOf("text/palin"))
                            ?: return@launch
                        importFromDoc(picked)
                    }
                }
                menu.item(R.string.export) {
                    beingExported = dictName
                    val ctx = requireContext()
                    lifecycleScope.launch {
                        try {
                            val doc = storageAccess.createFile(
                                filename = "$dictName.txt",
                                mimeType = "text/plain",
                            ) ?: return@launch
                            val count = withContext(Dispatchers.IO) {
                                StorageAccess.writeFile(doc.uri) {
                                    it.buffered().use { outs ->
                                        viewModel.rime.runOnReady {
                                            accessUserDictionary { UserDictManager.exportUserDict(outs, dictName, doc.name) }
                                        }
                                    }
                                }
                            }.getOrThrow()
                            ui.showSnackBar(ctx.getString(R.string.exported_n_entries, count))
                        } catch (e: Throwable) {
                            ctx.toast(e)
                        }
                    }
                }
                popup.setOnDismissListener {
                    if (it === popupMenu) popupMenu = null
                }
                popupMenu?.dismiss()
                popupMenu = popup
                popup.show()
            }
        }.apply {
            fab.setOnClickListener {
                lifecycleScope.launch {
                    val picked = storageAccess.pickFile(mimeTypes = arrayOf("text/plain"))
                        ?: return@launch
                    importFromDoc(picked, merge = true)
                }
            }
        }
    }

    override fun onCreateView(
        inflater: LayoutInflater,
        container: ViewGroup?,
        savedInstanceState: Bundle?,
    ): View = LinearLayout(requireContext()).apply {
        orientation = LinearLayout.VERTICAL
        val padding = (16 * resources.displayMetrics.density).toInt()
        addView(TextView(context).apply {
            setPadding(padding, padding, padding, padding / 2)
            text = "词库同步文件是未加密的文本，包含你打字学到的词，只发给自己。"
        })
        addView(Button(context).apply {
            text = "导出词库"
            setOnClickListener {
                if (!transferInProgress) {
                    val date = SimpleDateFormat("yyyyMMdd", Locale.ROOT).format(Date())
                    exportDictionary.launch("MyIME-词库-$date.txt")
                }
            }
        })
        addView(Button(context).apply {
            text = "导入词库"
            setOnClickListener {
                if (!transferInProgress) importDictionary.launch(arrayOf("*/*"))
            }
        })
        addView(ui.root, LinearLayout.LayoutParams(-1, 0, 1f))
    }

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)
        viewLifecycleOwner.lifecycleScope.launch { refreshUserDictionaries() }
    }

    private fun importFromDoc(doc: StorageDocument, merge: Boolean = false) {
        val ctx = requireContext()
        lifecycleScope.launch {
            try {
                if (merge) {
                    val result = StorageAccess.readFile(doc.uri) { ins ->
                        viewModel.rime.runOnReady {
                            accessUserDictionary { UserDictManager.restoreUserDict(ins, doc.name) }
                        }
                    }
                    if (result.isSuccess) {
                        ui.showSnackBar(ctx.getString(R.string.restored_from_x, doc.name))
                        refreshUserDictionaries()
                    }
                } else {
                    val dictName = beingImported ?: return@launch
                    beingImported = null
                    val count = StorageAccess.readFile(doc.uri) { ins ->
                        viewModel.rime.runOnReady {
                            accessUserDictionary { UserDictManager.importUserDict(ins, dictName, doc.name) }
                        }.getOrThrow()
                    }
                    ui.showSnackBar(ctx.getString(R.string.import_n_entries, count))
                }
            } catch (e: Exception) {
                ctx.importErrorDialog(e)
            }
        }
    }
}
