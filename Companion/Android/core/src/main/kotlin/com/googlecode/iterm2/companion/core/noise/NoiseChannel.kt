package com.googlecode.iterm2.companion.core.noise

import com.googlecode.iterm2.companion.core.transport.MessageTransport
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream

/**
 * The encrypted transport produced by a completed handshake. Mirrors
 * NoiseChannel.swift: an application frame larger than one Noise message is
 * split into chunks, each prefixed with a continuation byte (1 = more follow,
 * 0 = last).
 */
class NoiseChannel internal constructor(
    private val transport: MessageTransport,
    private val sendCipher: CipherState,
    private val receiveCipher: CipherState,
    /** The handshake transcript digest; the SAS derives from it. */
    val handshakeHash: ByteArray,
    val remoteStaticPublicKey: ByteArray?,
) : MessageTransport {
    // A whole send (encrypt and transmit) is serialized, so the wire order
    // always matches nonce order.
    private val sendMutex = Mutex()
    private val receiveMutex = Mutex()
    private var reassembly = ByteArrayOutputStream()

    override suspend fun send(frame: ByteArray) {
        // Once a frame starts, it finishes even if the caller is cancelled: a frame
        // cut off after a non-final chunk would be glued onto the next one by the
        // peer's reassembly. (Swift gets this by sending from an unstructured Task.)
        withContext(NonCancellable) { sendFrame(frame) }
    }

    private suspend fun sendFrame(frame: ByteArray) {
        sendMutex.withLock {
            val maxChunk = NoiseHandshakeState.MAX_MESSAGE_SIZE - NoiseSuite.TAGLEN - 1
            var offset = 0
            do {
                val end = minOf(offset + maxChunk, frame.size)
                val isLast = end >= frame.size
                val plaintext = ByteArray(1 + end - offset)
                plaintext[0] = if (isLast) 0 else 1
                System.arraycopy(frame, offset, plaintext, 1, end - offset)
                transport.send(sendCipher.encryptWithAd(ByteArray(0), plaintext))
                offset = end
            } while (offset < frame.size)
        }
    }

    override suspend fun receive(): ByteArray {
        receiveMutex.withLock {
            while (true) {
                val ciphertext = transport.receive()
                if (ciphertext.size > NoiseHandshakeState.MAX_MESSAGE_SIZE) {
                    throw TransportException.FrameTooLarge(ciphertext.size, NoiseHandshakeState.MAX_MESSAGE_SIZE)
                }
                val plaintext = try {
                    receiveCipher.decryptWithAd(ByteArray(0), ciphertext)
                } catch (e: NoiseException) {
                    throw TransportException.ConnectionFailed("Noise decrypt failed: ${e.message}")
                }
                if (plaintext.isEmpty()) throw TransportException.MalformedFrame()
                reassembly.write(plaintext, 1, plaintext.size - 1)
                if (plaintext[0].toInt() == 0) {
                    val frame = reassembly.toByteArray()
                    reassembly = ByteArrayOutputStream()
                    return frame
                }
            }
        }
    }

    override suspend fun close() {
        transport.close()
    }
}

/** Drives the XK handshake over a transport. Mirrors NoiseHandshake.swift. */
object NoiseHandshake {
    suspend fun perform(
        role: NoiseRole,
        transport: MessageTransport,
        localKeyPair: NoiseKeyPair,
        remoteStaticPublicKey: ByteArray?,
        prologue: ByteArray,
    ): NoiseChannel {
        val state = NoiseHandshakeState(role, localKeyPair, remoteStaticPublicKey, prologue)
        while (!state.isComplete) {
            if (state.shouldWrite) {
                transport.send(state.writeMessage())
            } else {
                try {
                    state.readMessage(transport.receive())
                } catch (e: NoiseException) {
                    throw TransportException.ConnectionFailed("Noise handshake failed: ${e.message}")
                }
            }
        }
        val (send, receive) = state.split()
        return NoiseChannel(transport, send, receive, state.handshakeHash, state.remoteStaticPublicKey)
    }
}
