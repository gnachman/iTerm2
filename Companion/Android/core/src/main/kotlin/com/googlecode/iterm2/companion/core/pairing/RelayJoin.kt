package com.googlecode.iterm2.companion.core.pairing

import com.googlecode.iterm2.companion.core.CanonicalEncoding
import com.googlecode.iterm2.companion.core.Crypto
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer

/**
 * The asymmetric relay-join credential: an Ed25519 key derived from the
 * phone-minted room secret. Mirrors RelayJoin.swift.
 */
object RelayJoin {
    enum class Role(val rawValue: Byte) {
        MAC(1),
        PHONE(2),
    }

    /** Must match the relay's PROTOCOL_VERSION. */
    const val PROTOCOL_VERSION: Byte = 1

    private const val KEY_LABEL = "relay-auth-ed25519"

    fun signingKey(roomSecret: ByteArray): Ed25519PrivateKeyParameters {
        val seed = Crypto.hkdfSha256(roomSecret, KEY_LABEL.toByteArray(Charsets.UTF_8), 32)
        return Ed25519PrivateKeyParameters(seed, 0)
    }

    /** The 32-byte public verifier the relay stores. */
    fun verifier(roomSecret: ByteArray): ByteArray = signingKey(roomSecret).generatePublicKey().encoded

    fun transcript(role: Role, nonce: ByteArray, roomName: String, origin: String): ByteArray =
        CanonicalEncoding.encode(
            "iterm2-relay-join",
            listOf(
                byteArrayOf(PROTOCOL_VERSION),
                byteArrayOf(role.rawValue),
                nonce,
                roomName.toByteArray(Charsets.UTF_8),
                origin.toByteArray(Charsets.UTF_8),
            ),
        )

    fun deleteTranscript(challenge: ByteArray, roomName: String, origin: String): ByteArray =
        CanonicalEncoding.encode(
            "iterm2-relay-delete",
            listOf(
                byteArrayOf(PROTOCOL_VERSION),
                challenge,
                roomName.toByteArray(Charsets.UTF_8),
                origin.toByteArray(Charsets.UTF_8),
            ),
        )

    fun sign(roomSecret: ByteArray, message: ByteArray): ByteArray {
        val signer = Ed25519Signer()
        signer.init(true, signingKey(roomSecret))
        signer.update(message, 0, message.size)
        return signer.generateSignature()
    }

    fun verify(signature: ByteArray, transcript: ByteArray, verifier: ByteArray): Boolean {
        if (verifier.size != Ed25519PublicKeyParameters.KEY_SIZE) return false
        val signer = Ed25519Signer()
        signer.init(false, Ed25519PublicKeyParameters(verifier, 0))
        signer.update(transcript, 0, transcript.size)
        return signer.verifySignature(signature)
    }
}
