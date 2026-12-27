package com.osfans.trime.ime.association

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import timber.log.Timber
import java.io.File

/** Loads the shared data and keeps the habits on this device only. Call on the main thread. */
internal object Associations {
    private const val SAVE_DELAY_MS = 3_000L

    // Outlives the keyboard service, so closing the keyboard does not lose the last words.
    private val scope = MainScope()
    private val lock = Mutex()
    private var habits: AssociationHabits? = null
    private var saving: Job? = null

    var session: AssociationSession? = null
        private set

    private fun habitsFile(context: Context) = File(context.noBackupFilesDir, "association/habits.tsv")

    fun load(context: Context) {
        scope.launch {
            lock.withLock {
                if (session != null) return@withLock
                val file = habitsFile(context)
                val (table, saved) = withContext(Dispatchers.IO) {
                    val table = AssociationTable(context.assets.open("association/association.txt").use { it.readBytes() })
                    table to runCatching { AssociationHabits.decode(file.readText()) }.getOrElse { AssociationHabits() }
                }
                habits = saved
                session = AssociationSession(table, saved) { saveSoon(file) }
            }
        }
    }

    private fun saveSoon(file: File) {
        if (saving?.isActive == true) return
        saving = scope.launch {
            delay(SAVE_DELAY_MS)
            // Encoded on the main thread, so typing cannot change it halfway.
            val text = habits?.encode() ?: return@launch
            withContext(Dispatchers.IO) { write(file, text) }
        }
    }

    private fun write(file: File, text: String) {
        runCatching {
            file.parentFile?.mkdirs()
            val pending = File(file.path + ".tmp")
            pending.writeText(text)
            check(pending.renameTo(file))
        }.onFailure { Timber.w("Could not save association habits") }
    }

    suspend fun clear(context: Context): Boolean = lock.withLock {
        saving?.cancelAndJoin()
        habits?.clear()
        session?.reset()
        val file = habitsFile(context)
        withContext(Dispatchers.IO) {
            File(file.path + ".tmp").delete()
            !file.exists() || file.delete()
        }
    }
}
