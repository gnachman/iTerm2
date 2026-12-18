package com.googlecode.iterm2.companion.core.push

import com.googlecode.iterm2.companion.core.Crypto
import org.bouncycastle.crypto.InvalidCipherTextException
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.KeyParameter
import java.util.Base64

/**
 * Port of CompanionPushNonceCrypto: the one-time nonce a wakeup push carries, sealed by the
 * Mac under the room secret. The phone opens it and echoes it in syncSince, so the Mac knows
 * the connection is its own push being answered rather than the user opening the app.
 */
object PushNonceCrypto {
    private const val NONCE_SIZE = 12
    private const val TAG_BITS = 128

    private fun key(roomSecret: ByteArray) = Crypto.hkdfSha256(roomSecret, "companion-push-nonce".toByteArray(), 32)

    /** The nonce in [sealedBase64] (CryptoKit's combined form: nonce, ciphertext, tag), or null if it doesn't open. */
    fun open(sealedBase64: String, roomSecret: ByteArray): String? {
        val combined = try {
            Base64.getDecoder().decode(sealedBase64)
        } catch (e: IllegalArgumentException) {
            return null
        }
        if (combined.size < NONCE_SIZE + TAG_BITS / 8) return null
        val cipher = ChaCha20Poly1305()
        cipher.init(false, AEADParameters(KeyParameter(key(roomSecret)), TAG_BITS, combined.copyOfRange(0, NONCE_SIZE)))
        val out = ByteArray(cipher.getOutputSize(combined.size - NONCE_SIZE))
        return try {
            val n = cipher.processBytes(combined, NONCE_SIZE, combined.size - NONCE_SIZE, out, 0)
            cipher.doFinal(out, n)
            String(out, Charsets.UTF_8)
        } catch (e: InvalidCipherTextException) {
            null
        }
    }
}
