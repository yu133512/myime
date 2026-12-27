package com.osfans.trime.ime.voice

import android.Manifest
import android.app.Activity
import androidx.appcompat.app.AlertDialog
import android.os.Build
import android.os.Bundle
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat

/** The input method window cannot own a runtime permission dialog. */
class VoicePermissionActivity : Activity() {
    private var requesting = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < 23 || hasMicrophonePermission(this)) {
            complete(null)
            return
        }
        requesting = savedInstanceState?.getBoolean("requesting") == true
        if (requesting) return
        AlertDialog.Builder(this)
            .setMessage("语音输入需要麦克风权限。录音只用于本机识别，不上传。授权后请回到原输入框，再点一次说话。")
            .setPositiveButton("继续") { _, _ ->
                requesting = true
                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST)
            }
            .setNegativeButton("取消") { _, _ -> complete(VoiceSession.Retry.Permission) }
            .setOnCancelListener { complete(VoiceSession.Retry.Permission) }
            .show()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("requesting", requesting)
        super.onSaveInstanceState(outState)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST) return
        val result = when {
            hasMicrophonePermission(this) -> null
            grantResults.isEmpty() || shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO) ->
                VoiceSession.Retry.Permission
            else -> VoiceSession.Retry.Settings
        }
        complete(result)
    }

    private fun complete(result: VoiceSession.Retry?) {
        onCompleted?.invoke(intent.getLongExtra(EXTRA_REQUEST, 0L), result)
        finish()
    }

    companion object {
        internal const val EXTRA_REQUEST = "voice_permission_request"
        internal var onCompleted: ((Long, VoiceSession.Retry?) -> Unit)? = null
        private const val REQUEST = 1
    }
}

internal fun hasMicrophonePermission(context: android.content.Context): Boolean =
    ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
