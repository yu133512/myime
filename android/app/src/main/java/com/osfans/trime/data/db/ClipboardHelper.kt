/*
 * SPDX-FileCopyrightText: 2015 - 2025 Rime community
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

package com.osfans.trime.data.db

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import androidx.annotation.Keep
import androidx.room.Room
import androidx.room.withTransaction
import com.osfans.trime.data.prefs.AppPrefs
import com.osfans.trime.data.prefs.PreferenceDelegate
import com.osfans.trime.util.WeakHashSet
import com.osfans.trime.util.matchesAny
import com.osfans.trime.util.removeRegexSet
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import splitties.systemservices.clipboardManager
import timber.log.Timber
import java.util.concurrent.atomic.AtomicLong

object ClipboardHelper :
    ClipboardManager.OnPrimaryClipChangedListener,
    CoroutineScope by CoroutineScope(SupervisorJob() + Dispatchers.Default) {
    private lateinit var clbDb: Database
    private lateinit var clbDao: DatabaseDao

    fun interface OnClipboardUpdateListener {
        fun onUpdate(bean: DatabaseBean?)
    }

    private val mutex = Mutex()

    var itemCount: Int = 0
        private set

    private suspend fun updateItemCount() {
        itemCount = clbDao.itemCount()
    }

    private val onUpdateListeners = WeakHashSet<OnClipboardUpdateListener>()

    @Synchronized
    fun addOnUpdateListener(listener: OnClipboardUpdateListener) {
        onUpdateListeners.add(listener)
    }

    @Synchronized
    fun removeOnUpdateListener(listener: OnClipboardUpdateListener) {
        onUpdateListeners.remove(listener)
    }

    private val clipPref = AppPrefs.defaultInstance().clipboard

    private val enabledPref = clipPref.clipboardListening

    @Keep
    private val enabledListener = PreferenceDelegate.OnChangeListener<Boolean> { _, value ->
        if (value) {
            clipboardManager.addPrimaryClipChangedListener(this)
        } else {
            clipboardManager.removePrimaryClipChangedListener(this)
        }
    }

    private val limitPref = clipPref.clipboardLimit

    @Keep
    private val limitListener = PreferenceDelegate.OnChangeListener<Int> { _, _ ->
        launch { removeOutdated() }
    }

    private val compareRules: Set<Regex> by lazy {
        val rules by clipPref.clipboardCompareRules
        rules
            .split('\n')
            .map { Regex(it.trim()) }
            .toSet()
    }

    private val outputRules: Set<Regex> by lazy {
        val rules by clipPref.clipboardOutputRules
        rules
            .split('\n')
            .map { Regex(it) }
            .toSet()
    }

    @Volatile
    private var passwordEditor = false
    private val suggestionGeneration = AtomicLong()

    fun setInputType(inputType: Int) {
        if (ClipboardPolicy.skip(sensitive = false, inputType = inputType)) {
            passwordEditor = true
            invalidateSuggestion()
        } else {
            passwordEditor = false
        }
        launch { mutex.withLock { pruneExpired() } }
    }

    private val retention = clipPref.clipboardRetention

    @Keep
    private val retentionListener = PreferenceDelegate.OnChangeListener<AppPrefs.Clipboard.Retention> { _, _ ->
        launch { mutex.withLock { pruneExpired() } }
    }

    @Volatile
    var lastBean: DatabaseBean? = null
        private set

    private fun invalidateSuggestion() {
        suggestionGeneration.incrementAndGet()
        updateLastBean(null)
    }

    @Synchronized
    private fun updateLastBean(bean: DatabaseBean?, generation: Long = suggestionGeneration.get()) {
        if (bean != null && (passwordEditor || generation != suggestionGeneration.get())) return
        lastBean = bean
        onUpdateListeners.forEach { it.onUpdate(bean) }
    }

    fun init(context: Context) {
        clipboardManager.addPrimaryClipChangedListener(this)
        clbDb =
            Room
                .databaseBuilder(context, Database::class.java, "clipboard.db")
                .addMigrations(Database.MIGRATION_3_4)
                .build()
        clbDao = clbDb.databaseDao()
        enabledListener.onChange(enabledPref.key, enabledPref.getValue())
        enabledPref.registerOnChangeListener(enabledListener)
        limitListener.onChange(limitPref.key, limitPref.getValue())
        limitPref.registerOnChangeListener(limitListener)
        retention.registerOnChangeListener(retentionListener)
        launch {
            while (isActive) {
                mutex.withLock { pruneExpired() }
                delay(60_000)
            }
        }
    }

    suspend fun get(id: Int) = clbDao.get(id)

    suspend fun haveUnpinned() = clbDao.haveUnpinned()

    fun allBeans() = clbDao.allBeans()

    /** Newest first. Empty while recording is turned off. */
    suspend fun recentTexts(limit: Int): List<String> {
        if (!enabledPref.getValue()) return emptyList()
        return mutex.withLock {
            pruneExpired()
            clbDao.recentTexts(limit)
        }
    }

    // Android 6 cannot mark a clip as sensitive, so our own copies are recognized by their text.
    @Volatile
    private var unrecordedText: String? = null

    /** Copies text that must stay out of the clipboard history. */
    fun copyUnrecorded(text: String) {
        val clip = ClipData.newPlainText("", text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            clip.description.extras = PersistableBundle().apply { putBoolean(ClipboardPolicy.SENSITIVE, true) }
        } else {
            unrecordedText = text
        }
        clipboardManager.setPrimaryClip(clip)
    }

    suspend fun pin(id: Int) = mutex.withLock {
        clbDao.updatePinned(id, true)
        lastBean?.takeIf { it.id == id }?.let { updateLastBean(it.copy(pinned = true)) }
    }

    suspend fun unpin(id: Int) = mutex.withLock {
        clbDao.updatePinned(id, false)
        lastBean?.takeIf { it.id == id }?.let { updateLastBean(it.copy(pinned = false)) }
        pruneExpired()
    }

    suspend fun updateText(
        id: Int,
        text: String,
    ) {
        lastBean?.let {
            if (id == it.id) updateLastBean(it.copy(text = text))
        }
        clbDao.updateText(id, text)
    }

    suspend fun delete(id: Int) {
        clbDao.delete(id)
        updateItemCount()
    }

    suspend fun deleteAll(skipUnpinned: Boolean = true) {
        if (skipUnpinned) {
            clbDao.deleteAllUnpinned()
        } else {
            clbDao.deleteAll()
        }
        updateItemCount()
    }

    private var lastClipTimestamp = -1L
    private var lastClipHash = 0

    /**
     * 此方法设置监听剪贴板变化，如有新的剪贴内容，就启动选定的剪贴板管理器
     *
     * - [compareRules] 比较规则。每次通知剪贴板管理器，都会保存 ClipBoardCompare 处理过的 string。
     * 如果两次处理过的内容不变，则不通知。
     *
     * - [outputRules] 输出规则。如果剪贴板内容与规则匹配，则不通知剪贴板管理器。
     */
    private fun ClipDescription.isSensitive(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && extras?.getBoolean(ClipboardPolicy.SENSITIVE) == true

    override fun onPrimaryClipChanged() {
        val description = clipboardManager.primaryClipDescription ?: return
        if (passwordEditor || ClipboardPolicy.skip(description.isSensitive(), 0)) {
            invalidateSuggestion()
            return
        }
        val clip = clipboardManager.primaryClip ?: return
        if (clip.description.isSensitive() ||
            (unrecordedText != null && clip.getItemAt(0).text?.toString() == unrecordedText)
        ) {
            invalidateSuggestion()
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val timestamp = clip.description.timestamp
            if (timestamp == lastClipTimestamp) return
            lastClipTimestamp = timestamp
        } else {
            val timestamp = System.currentTimeMillis()
            val hash = clip.hashCode()
            if (timestamp - lastClipTimestamp < 100L && hash == lastClipHash) return
            lastClipTimestamp = timestamp
            lastClipHash = hash
        }
        val generation = suggestionGeneration.get()
        launch {
            mutex.withLock {
                pruneExpired()
                if (passwordEditor || generation != suggestionGeneration.get()) return@withLock
                val bean = DatabaseBean.fromClipData(clip) ?: return@withLock
                if (bean.text.isNullOrBlank()) return@withLock
                if (bean.text.matchesAny(outputRules) ||
                    bean.text.removeRegexSet(compareRules).isEmpty()
                ) {
                    return@withLock
                }
                try {
                    clbDao.find(bean.text)?.let {
                        updateLastBean(it.copy(time = bean.time))
                        clbDao.updateTime(it.id, bean.time)
                        return@withLock
                    }
                    val insertedBean =
                        clbDb.withTransaction {
                            val rowId = clbDao.insert(bean)
                            removeOutdated()
                            updateItemCount()
                            clbDao.get(rowId) ?: bean
                        }
                    updateLastBean(insertedBean, generation)
                    updateItemCount()
                } catch (_: Exception) {
                    Timber.w("Failed to update clipboard database")
                }
            }
        }
    }

    private suspend fun pruneExpired() {
        val days = retention.getValue().days
        ClipboardPolicy.cutoff(days, System.currentTimeMillis())?.let { cutoff ->
            clbDao.deletedUnpinnedEarlierThan(cutoff)
            lastBean?.let {
                if (ClipboardPolicy.isExpired(it.pinned, it.time, cutoff)) updateLastBean(null)
            }
        }
        updateItemCount()
    }

    private suspend fun removeOutdated() {
        val limit = limitPref.getValue()
        val unpinned = clbDao.getAllUnpinned()
        if (unpinned.size > limit) {
            val outdated =
                unpinned
                    .sortedBy { it.id }
                    .getOrNull(unpinned.size - limit)
            clbDao.deletedUnpinnedEarlierThan(outdated?.time ?: System.currentTimeMillis())
        }
    }
}
