package com.googlecode.iterm2.companion.core

import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.params.HKDFParameters
import java.security.MessageDigest

/** Small wrappers matching the CryptoKit calls the Swift side makes. */
object Crypto {
    fun sha256(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(data)

    /**
     * HKDF-SHA256 with no salt, matching CryptoKit's
     * `HKDF<SHA256>.deriveKey(inputKeyMaterial:info:outputByteCount:)`.
     */
    fun hkdfSha256(inputKeyMaterial: ByteArray, info: ByteArray, outputByteCount: Int): ByteArray {
        val generator = HKDFBytesGenerator(SHA256Digest())
        generator.init(HKDFParameters(inputKeyMaterial, null, info))
        val out = ByteArray(outputByteCount)
        generator.generateBytes(out, 0, out.size)
        return out
    }
}
