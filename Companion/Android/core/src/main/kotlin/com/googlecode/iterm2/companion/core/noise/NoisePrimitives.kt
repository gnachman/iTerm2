package com.googlecode.iterm2.companion.core.noise

import org.bouncycastle.crypto.digests.Blake2sDigest
import org.bouncycastle.crypto.macs.HMac
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.math.ec.rfc7748.X25519
import java.security.SecureRandom

/** Thrown when a Noise operation fails (bad MAC, bad DH, protocol misuse). */
class NoiseException(message: String) : Exception(message)

/** An X25519 static keypair. Mirrors NoiseKeyPair.swift. */
class NoiseKeyPair(val privateKey: ByteArray, val publicKey: ByteArray) {
    companion object {
        private val random = SecureRandom()

        fun generate(): NoiseKeyPair {
            val priv = ByteArray(X25519.SCALAR_SIZE)
            X25519.generatePrivateKey(random, priv)
            return fromPrivateKey(priv)
        }

        fun fromPrivateKey(privateKey: ByteArray): NoiseKeyPair {
            require(privateKey.size == X25519.SCALAR_SIZE) { "X25519 private key must be 32 bytes" }
            val pub = ByteArray(X25519.POINT_SIZE)
            X25519.generatePublicKey(privateKey, 0, pub, 0)
            return NoiseKeyPair(privateKey.copyOf(), pub)
        }
    }
}

/** The 25519 / ChaChaPoly / BLAKE2s primitives of the companion's Noise suite. */
internal object NoiseSuite {
    const val DHLEN = 32
    const val HASHLEN = 32
    const val TAGLEN = 16

    fun dh(privateKey: ByteArray, publicKey: ByteArray): ByteArray {
        if (publicKey.size != DHLEN) throw NoiseException("bad public key length")
        val out = ByteArray(DHLEN)
        // X25519 rejects a low-order point (an all-zero shared secret).
        if (!X25519.calculateAgreement(privateKey, 0, publicKey, 0, out, 0)) {
            throw NoiseException("DH produced a low-order result")
        }
        return out
    }

    fun hash(vararg parts: ByteArray): ByteArray {
        val digest = Blake2sDigest(256)
        for (p in parts) digest.update(p, 0, p.size)
        val out = ByteArray(HASHLEN)
        digest.doFinal(out, 0)
        return out
    }

    private fun hmac(key: ByteArray, vararg parts: ByteArray): ByteArray {
        val mac = HMac(Blake2sDigest(256))
        mac.init(KeyParameter(key))
        for (p in parts) mac.update(p, 0, p.size)
        val out = ByteArray(HASHLEN)
        mac.doFinal(out, 0)
        return out
    }

    /** The Noise HKDF, returning two outputs. */
    fun hkdf2(chainingKey: ByteArray, inputKeyMaterial: ByteArray): Pair<ByteArray, ByteArray> {
        val tempKey = hmac(chainingKey, inputKeyMaterial)
        val out1 = hmac(tempKey, byteArrayOf(1))
        val out2 = hmac(tempKey, out1, byteArrayOf(2))
        return out1 to out2
    }

    private fun nonce(n: Long): ByteArray {
        val out = ByteArray(12)
        for (i in 0 until 8) {
            out[4 + i] = (n ushr (8 * i)).toByte()
        }
        return out
    }

    fun encrypt(key: ByteArray, n: Long, ad: ByteArray, plaintext: ByteArray): ByteArray {
        val cipher = ChaCha20Poly1305()
        cipher.init(true, AEADParameters(KeyParameter(key), TAGLEN * 8, nonce(n), ad))
        val out = ByteArray(cipher.getOutputSize(plaintext.size))
        val len = cipher.processBytes(plaintext, 0, plaintext.size, out, 0)
        cipher.doFinal(out, len)
        return out
    }

    fun decrypt(key: ByteArray, n: Long, ad: ByteArray, ciphertext: ByteArray): ByteArray {
        if (ciphertext.size < TAGLEN) throw NoiseException("ciphertext shorter than its tag")
        val cipher = ChaCha20Poly1305()
        cipher.init(false, AEADParameters(KeyParameter(key), TAGLEN * 8, nonce(n), ad))
        val out = ByteArray(cipher.getOutputSize(ciphertext.size))
        try {
            val len = cipher.processBytes(ciphertext, 0, ciphertext.size, out, 0)
            cipher.doFinal(out, len)
        } catch (e: org.bouncycastle.crypto.InvalidCipherTextException) {
            throw NoiseException("decryption failed: ${e.message}")
        }
        return out
    }

}

/** A Noise CipherState: a key and a 64-bit nonce counter. */
class CipherState internal constructor(private var key: ByteArray?) {
    private var nonce = 0L

    val hasKey: Boolean get() = key != null

    fun encryptWithAd(ad: ByteArray, plaintext: ByteArray): ByteArray {
        val k = key ?: return plaintext
        if (nonce == -1L) throw NoiseException("nonce exhausted")
        val out = NoiseSuite.encrypt(k, nonce, ad, plaintext)
        nonce += 1
        return out
    }

    fun decryptWithAd(ad: ByteArray, ciphertext: ByteArray): ByteArray {
        val k = key ?: return ciphertext
        if (nonce == -1L) throw NoiseException("nonce exhausted")
        val out = NoiseSuite.decrypt(k, nonce, ad, ciphertext)
        nonce += 1
        return out
    }
}
