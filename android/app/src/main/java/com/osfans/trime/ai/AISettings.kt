package com.osfans.trime.ai

import android.annotation.SuppressLint
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.annotation.RequiresApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

@Serializable
data class AISettings(val address: String, val model: String)

class AISettingsStatus(val settings: AISettings?, val hasKey: Boolean)

internal class AICredentials(val endpoint: AIEndpoint, val model: String, val key: String)

/** Supplies the key that protects the API key. It never leaves the implementation. */
internal interface AIMasterKey {
    /** Null when there is none, for example after the system credentials were cleared. */
    fun get(): SecretKey?
    fun create(): SecretKey
}

@RequiresApi(23)
internal object AndroidMasterKey : AIMasterKey {
    private const val STORE = "AndroidKeyStore"
    private const val ALIAS = "myime-ai"

    override fun get(): SecretKey? = KeyStore.getInstance(STORE).run {
        load(null)
        getKey(ALIAS, null) as? SecretKey
    }

    override fun create(): SecretKey = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
        init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        generateKey()
    }
}

/**
 * Keeps the address and model as plain JSON and the API key encrypted with AES-GCM.
 * [directory] must be excluded from backups. Does file and keystore work, so call it off the main thread.
 */
internal class AISettingsStore(private val directory: File, private val master: AIMasterKey?) {
    private val settingsFile = File(directory, "settings.json")
    private val keyFile = File(directory, "key.bin")

    @Synchronized
    fun status(): AISettingsStatus {
        val settings = load() ?: return AISettingsStatus(null, false)
        return AISettingsStatus(settings, readKey(AIEndpoint.parse(settings.address).host) != null)
    }

    /** Returns true when the host changed, which removes the old key: the user has to enter a new one. */
    @Synchronized
    fun save(settings: AISettings, key: String): Boolean {
        if (master == null) fail(AIError.Unsupported)
        val endpoint = AIEndpoint.parse(settings.address)
        val model = settings.model.trim()
        if (model.isEmpty()) fail(AIError.NotConfigured)
        val oldHost = load()?.let { AIEndpoint.parse(it.address).host }
        val changedHost = oldHost != null && oldHost != endpoint.host
        val newKey = key.trim()
        if (!changedHost && newKey.isNotEmpty()) validateKey(newKey)
        if (changedHost) deleteKey()

        write(settingsFile, Json.encodeToString(AISettings(endpoint.base, model)).encodeToByteArray())
        if (!changedHost && newKey.isNotEmpty()) writeKey(newKey, endpoint.host)
        return changedHost
    }

    @Synchronized
    fun deleteKey() {
        if (keyFile.exists() && !keyFile.delete()) fail(AIError.SettingsUnavailable)
    }

    /** For sharing the saved settings with another person. */
    @Synchronized
    fun export(includeKey: Boolean): AIConfigFile {
        val credentials = if (includeKey) credentials() else null
        return AIConfigFile.of(load() ?: fail(AIError.NotConfigured), credentials?.key)
    }

    /** Replaces the saved settings. Returns true when a key is still missing. */
    @Synchronized
    fun import(file: AIConfigFile): Boolean {
        val key = file.key.orEmpty()
        if (save(file.settings, key) && key.isNotEmpty()) save(file.settings, key)
        return !status().hasKey
    }

    @Synchronized
    fun credentials(): AICredentials {
        if (master == null) fail(AIError.Unsupported)
        val settings = load()?.takeIf { it.model.isNotEmpty() } ?: fail(AIError.NotConfigured)
        val endpoint = AIEndpoint.parse(settings.address)
        val key = readKey(endpoint.host) ?: fail(AIError.NotConfigured)
        validateKey(key)
        return AICredentials(endpoint, settings.model, key)
    }

    /** For fields that are not saved yet. The saved key only stands in for an empty one on its own host. */
    @Synchronized
    fun enteredCredentials(address: String, key: String): Pair<AIEndpoint, String> {
        if (master == null) fail(AIError.Unsupported)
        val endpoint = AIEndpoint.parse(address)
        val usedKey = key.trim().ifEmpty {
            val savedHost = load()?.let { AIEndpoint.parse(it.address).host }
            (if (savedHost == endpoint.host) readKey(endpoint.host) else null) ?: fail(AIError.KeyMissing)
        }
        validateKey(usedKey)
        return endpoint to usedKey
    }

    private fun load(): AISettings? = try {
        if (settingsFile.exists()) Json.decodeFromString<AISettings>(settingsFile.readText()) else null
    } catch (_: IOException) {
        fail(AIError.SettingsUnavailable)
    } catch (_: IllegalArgumentException) {
        fail(AIError.SettingsUnavailable)
    }

    /** File layout: IV length, IV, ciphertext with tag. The host is authenticated with it. */
    private fun writeKey(key: String, host: String) {
        try {
            val (iv, encrypted) = try {
                encrypt(checkNotNull(master).get() ?: master.create(), key, host)
            } catch (_: GeneralSecurityException) {
                // The stored key exists but is no longer usable; the old API key is lost either way.
                encrypt(checkNotNull(master).create(), key, host)
            }
            write(keyFile, byteArrayOf(iv.size.toByte()) + iv + encrypted)
            if (readKey(host) != key) throw IOException()
        } catch (_: Exception) {
            // Leave nothing unverified behind, and never fall back to plain text.
            keyFile.delete()
            fail(AIError.KeyNotSaved)
        }
    }

    private fun encrypt(secret: SecretKey, key: String, host: String): Pair<ByteArray, ByteArray> {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secret)
        cipher.updateAAD(host.encodeToByteArray())
        return cipher.iv to cipher.doFinal(key.encodeToByteArray())
    }

    private fun readKey(host: String): String? {
        if (!keyFile.exists()) return null
        return try {
            val data = keyFile.readBytes()
            val end = 1 + data[0]
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE,
                master?.get() ?: fail(AIError.KeyUnreadable),
                GCMParameterSpec(128, data, 1, data[0].toInt()),
            )
            cipher.updateAAD(host.encodeToByteArray())
            cipher.doFinal(data, end, data.size - end).decodeToString()
        } catch (_: Exception) {
            fail(AIError.KeyUnreadable)
        }
    }

    private fun write(file: File, data: ByteArray) {
        val temporary = File(directory, file.name + ".tmp")
        try {
            if (!directory.isDirectory && !directory.mkdirs()) throw IOException()
            FileOutputStream(temporary).use {
                it.write(data)
                it.fd.sync()
            }
            if (!temporary.renameTo(file) && !(file.delete() && temporary.renameTo(file))) throw IOException()
        } catch (_: IOException) {
            temporary.delete()
            fail(AIError.SettingsUnavailable)
        }
    }

    companion object {
        fun validateKey(key: String) {
            if (!key.all { it.code in 33..126 }) fail(AIError.InvalidKey)
        }

        private const val TRANSFORMATION = "AES/GCM/NoPadding"

        /** The system keystore offers AES from Android 6.0 on. */
        @SuppressLint("ObsoleteSdkInt")
        val systemMasterKey: AIMasterKey? = if (Build.VERSION.SDK_INT >= 23) AndroidMasterKey else null
    }
}
