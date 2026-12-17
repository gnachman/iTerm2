package com.googlecode.iterm2.companion.app.identity

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Where [PhoneIdentity] keeps its items. */
interface SecretStorage {
    /** The item, or null when there is none. Throws [UnreadableSecretException] when it exists but can't be read. */
    fun load(account: String): ByteArray?

    fun store(account: String, value: ByteArray)

    fun delete(account: String)
}

/** A stored item exists but could not be decrypted (a Keystore failure or an invalidated key). */
class UnreadableSecretException(val account: String, cause: Throwable) :
    Exception("This phone’s saved $account couldn’t be read", cause)

/**
 * Small secrets (keys, the room secret, the stored pairing) encrypted with an
 * AES-GCM key that lives in the Android Keystore and never leaves it. The iOS
 * app keeps the same items in the Keychain with
 * kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly; like that, these items are
 * bound to this device and are excluded from backup (allowBackup is false).
 */
class SecureStore(context: Context) : SecretStorage {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("secure-store", Context.MODE_PRIVATE)

    @Synchronized
    override fun load(account: String): ByteArray? {
        val stored = prefs.getString(account, null) ?: return null
        return try {
            val blob = Base64.decode(stored, Base64.NO_WRAP)
            val iv = blob.copyOfRange(0, IV_LENGTH)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, iv))
            cipher.updateAAD(account.toByteArray(Charsets.UTF_8))
            cipher.doFinal(blob, IV_LENGTH, blob.size - IV_LENGTH)
        } catch (e: Exception) {
            // Present but unreadable is not absent: a caller that minted a
            // replacement would destroy the original for good.
            BuddyLog.log("SecureStore: could not decrypt $account: $e")
            throw UnreadableSecretException(account, e)
        }
    }

    @Synchronized
    override fun store(account: String, value: ByteArray) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(account.toByteArray(Charsets.UTF_8))
        val sealed = cipher.iv + cipher.doFinal(value)
        check(cipher.iv.size == IV_LENGTH)
        // Not the KTX edit {}: it discards commit()'s result, which says whether the write reached disk.
        @Suppress("UseKtx")
        val written = prefs.edit().putString(account, Base64.encodeToString(sealed, Base64.NO_WRAP)).commit()
        if (!written) {
            throw IllegalStateException("Could not store $account")
        }
    }

    @Synchronized
    override fun delete(account: String) {
        // Synchronous on purpose: an unpair must not leave a key behind if the process dies.
        prefs.edit(commit = true) { remove(account) }
    }

    private fun key(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private companion object {
        const val ANDROID_KEYSTORE = "AndroidKeyStore"
        const val KEY_ALIAS = "iterm2-buddy-secure-store"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_LENGTH = 12
        const val TAG_BITS = 128
    }
}
