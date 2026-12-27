package com.osfans.trime.data.userdict

import android.system.Os
import com.osfans.trime.data.theme.ThemeYaml
import com.osfans.trime.util.get
import com.osfans.trime.util.string
import kotlinx.serialization.json.JsonPrimitive
import java.io.File
import java.io.IOException
import kotlin.math.abs

/** Runs only on the Rime dispatcher, with the normal engine stopped. */
internal class WanxiangTransfer(
    private val workspace: File,
    private val userDirectory: File,
) {
    private val live = File(userDirectory, WanxiangSnapshot.NAME)
    private val staged = File(workspace, WanxiangSnapshot.NAME)

    fun copyCurrentDatabase() {
        // Force librime to derive sync_dir from this private workspace.
        val installation = File(userDirectory, "installation.yaml")
        val id = if (installation.isFile) {
            ThemeYaml.parser.parseToYamlNode(installation.readText())["installation_id"]?.string
        } else {
            null
        }
        val metadata = if (id.isNullOrEmpty()) {
            "{}"
        } else {
            if (!id.matches(Regex("[a-zA-Z0-9_-]+"))) throw IOException("词库安装标识无效")
            "{\"installation_id\": ${JsonPrimitive(id)}}"
        }
        File(workspace, "installation.yaml").writeText("$metadata\n")
        if (live.exists()) check(live.copyRecursively(staged))
    }

    private fun backup(): File {
        val path = UserDictManager.snapshotDirectory() ?: throw IOException("无法定位临时词库")
        val directory = File(path).canonicalFile
        val sync = File(workspace, "sync").canonicalFile
        check(directory.path.startsWith(sync.path + File.separator))
        val snapshot = File(directory, WanxiangSnapshot.FILE_NAME)
        if (snapshot.exists() && !snapshot.delete()) throw IOException("无法清理临时词库快照")
        if (!UserDictManager.backupUserDict("wanxiang")) throw IOException("无法读取万象词库")
        return snapshot
    }

    fun run(incoming: File?): File {
        if (incoming == null) {
            if (!staged.exists()) throw IOException("还没有可导出的万象词条")
            return backup().also { WanxiangSnapshot.validate(it) }
        }

        // librime can skip an individual failed write. Check all keys and commit
        // counts, including overlapping entries, before installing the staged DB.
        val imported = hashMapOf<String, Int>()
        WanxiangSnapshot.validate(incoming) { key, commits -> imported[key] = commits }
        val expected = hashMapOf<String, Int>()
        if (staged.exists()) {
            WanxiangSnapshot.validate(backup(), bounded = false) { key, commits -> expected[key] = commits }
        }
        for ((key, incomingCount) in imported) {
            val localCount = expected[key] ?: 0
            expected[key] = if (abs(incomingCount) > abs(localCount)) incomingCount else localCount
        }
        if (!UserDictManager.restoreUserDict(incoming.path)) throw IOException("万象词库合并失败")
        return backup().also {
            WanxiangSnapshot.validate(it, bounded = false) { key, commits ->
                if (expected.remove(key) != commits) throw IOException("万象词库写入不完整")
            }
            if (expected.isNotEmpty()) throw IOException("万象词库写入不完整")
        }
    }

    fun install(reopen: () -> Unit) {
        val pending = File(userDirectory, PENDING)
        val rollback = File(userDirectory, ROLLBACK)
        try {
            check(staged.copyRecursively(pending))
            if (live.exists()) Os.rename(live.path, rollback.path)
            try {
                Os.rename(pending.path, live.path)
                reopen()
            } catch (error: Exception) {
                if (live.exists()) Os.rename(live.path, pending.path)
                if (rollback.exists()) Os.rename(rollback.path, live.path)
                throw error
            }
            rollback.deleteRecursively()
        } finally {
            pending.deleteRecursively()
        }
    }

    companion object {
        const val PENDING = ".wanxiang-transfer-pending"
        const val ROLLBACK = ".wanxiang-transfer-rollback"

        /** A process death between the two renames must keep the old database. */
        fun recover(userDirectory: File) {
            val live = File(userDirectory, WanxiangSnapshot.NAME)
            val rollback = File(userDirectory, ROLLBACK)
            if (rollback.exists()) {
                if (live.exists()) rollback.deleteRecursively() else Os.rename(rollback.path, live.path)
            }
            File(userDirectory, PENDING).deleteRecursively()
        }
    }
}
