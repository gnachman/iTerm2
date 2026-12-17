package com.googlecode.iterm2.companion.core.pairing

import com.googlecode.iterm2.companion.core.Crypto

/**
 * The Short Authentication String shown during pairing, derived from the Noise
 * handshake hash. Mirrors PairingSAS.swift.
 */
object PairingSAS {
    private const val LABEL = "iterm2-sas-v1"
    const val DIGITS = 6

    fun code(handshakeHash: ByteArray): String {
        val derived = Crypto.hkdfSha256(handshakeHash, LABEL.toByteArray(Charsets.UTF_8), 8)
        var value = 0UL
        for (b in derived) {
            value = (value shl 8) or (b.toUByte().toULong())
        }
        val code = value % 1_000_000UL
        return code.toString().padStart(DIGITS, '0')
    }
}
