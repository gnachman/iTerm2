package com.googlecode.iterm2.companion.core.noise

/** The initiator (phone, which scanned the QR) or the responder (Mac). */
enum class NoiseRole { INITIATOR, RESPONDER }

/**
 * A Noise_XK_25519_ChaChaPoly_BLAKE2s handshake state machine.
 *
 * ```
 * <- s
 * ...
 * -> e, es
 * <- e, ee
 * -> s, se
 * ```
 *
 * Payloads are supported for test vectors; the companion sends none.
 */
class NoiseHandshakeState(
    val role: NoiseRole,
    private val localStatic: NoiseKeyPair,
    remoteStatic: ByteArray?,
    prologue: ByteArray,
    /** Test hook: a fixed ephemeral, as in published test vectors. */
    private val fixedEphemeral: NoiseKeyPair? = null,
) {
    private var chainingKey: ByteArray
    private var h: ByteArray
    private var cipher = CipherState(null)
    private var ephemeral: NoiseKeyPair? = null
    private var remoteEphemeral: ByteArray? = null
    private var messageIndex = 0

    /** The responder's static (known in advance by the initiator, learned in message 3 by the responder). */
    var remoteStaticPublicKey: ByteArray? = remoteStatic
        private set

    init {
        val name = PROTOCOL_NAME.toByteArray(Charsets.US_ASCII)
        h = if (name.size <= NoiseSuite.HASHLEN) name.copyOf(NoiseSuite.HASHLEN) else NoiseSuite.hash(name)
        chainingKey = h.copyOf()
        mixHash(prologue)
        // Pre-message "<- s": both sides hash the responder's static.
        val responderStatic = when (role) {
            NoiseRole.INITIATOR -> remoteStatic ?: throw NoiseException("missing remote static public key")
            NoiseRole.RESPONDER -> localStatic.publicKey
        }
        mixHash(responderStatic)
    }

    /** True once all three messages have been processed. */
    val isComplete: Boolean get() = messageIndex == 3

    /** Whether it is this side's turn to write. */
    val shouldWrite: Boolean
        get() = when (role) {
            NoiseRole.INITIATOR -> messageIndex == 0 || messageIndex == 2
            NoiseRole.RESPONDER -> messageIndex == 1
        }

    /** The handshake hash, valid once [isComplete]. */
    val handshakeHash: ByteArray get() = h.copyOf()

    private fun mixHash(data: ByteArray) {
        h = NoiseSuite.hash(h, data)
    }

    private fun mixKey(inputKeyMaterial: ByteArray) {
        val (ck, tempK) = NoiseSuite.hkdf2(chainingKey, inputKeyMaterial)
        chainingKey = ck
        cipher = CipherState(tempK)
    }

    private fun encryptAndHash(plaintext: ByteArray): ByteArray {
        val ciphertext = cipher.encryptWithAd(h, plaintext)
        mixHash(ciphertext)
        return ciphertext
    }

    private fun decryptAndHash(ciphertext: ByteArray): ByteArray {
        val plaintext = cipher.decryptWithAd(h, ciphertext)
        mixHash(ciphertext)
        return plaintext
    }

    private fun newEphemeral(): NoiseKeyPair {
        val e = fixedEphemeral ?: NoiseKeyPair.generate()
        ephemeral = e
        mixHash(e.publicKey)
        return e
    }

    fun writeMessage(payload: ByteArray = ByteArray(0)): ByteArray {
        if (!shouldWrite || isComplete) throw NoiseException("not this side's turn to write")
        val out = java.io.ByteArrayOutputStream()
        when (messageIndex) {
            0 -> {
                val e = newEphemeral()
                out.write(e.publicKey)
                mixKey(NoiseSuite.dh(e.privateKey, remoteStaticPublicKey!!))
            }
            1 -> {
                val e = newEphemeral()
                out.write(e.publicKey)
                mixKey(NoiseSuite.dh(e.privateKey, remoteEphemeral!!))
            }
            2 -> {
                out.write(encryptAndHash(localStatic.publicKey))
                mixKey(NoiseSuite.dh(localStatic.privateKey, remoteEphemeral!!))
            }
        }
        out.write(encryptAndHash(payload))
        messageIndex += 1
        return out.toByteArray()
    }

    fun readMessage(message: ByteArray): ByteArray {
        if (shouldWrite || isComplete) throw NoiseException("not this side's turn to read")
        var offset = 0
        fun take(count: Int): ByteArray {
            if (message.size - offset < count) throw NoiseException("handshake message too short")
            val slice = message.copyOfRange(offset, offset + count)
            offset += count
            return slice
        }
        when (messageIndex) {
            0 -> {
                val re = take(NoiseSuite.DHLEN)
                remoteEphemeral = re
                mixHash(re)
                mixKey(NoiseSuite.dh(localStatic.privateKey, re))
            }
            1 -> {
                val re = take(NoiseSuite.DHLEN)
                remoteEphemeral = re
                mixHash(re)
                mixKey(NoiseSuite.dh(ephemeral!!.privateKey, re))
            }
            2 -> {
                val rs = decryptAndHash(take(NoiseSuite.DHLEN + NoiseSuite.TAGLEN))
                remoteStaticPublicKey = rs
                mixKey(NoiseSuite.dh(ephemeral!!.privateKey, rs))
            }
        }
        val payload = decryptAndHash(message.copyOfRange(offset, message.size))
        messageIndex += 1
        return payload
    }

    /** Splits into (send, receive) cipher states for this role. */
    fun split(): Pair<CipherState, CipherState> {
        if (!isComplete) throw NoiseException("handshake is not complete")
        val (k1, k2) = NoiseSuite.hkdf2(chainingKey, ByteArray(0))
        val c1 = CipherState(k1)
        val c2 = CipherState(k2)
        return if (role == NoiseRole.INITIATOR) c1 to c2 else c2 to c1
    }

    companion object {
        const val PROTOCOL_NAME = "Noise_XK_25519_ChaChaPoly_BLAKE2s"

        /** Noise messages are capped at this many bytes. */
        const val MAX_MESSAGE_SIZE = 65535
    }
}
