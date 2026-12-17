package com.googlecode.iterm2.companion.core.noise

import com.googlecode.iterm2.companion.core.LoopbackTransport
import com.googlecode.iterm2.companion.core.transport.MessageTransport
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import kotlin.random.Random

class NoiseChannelTest {
    /** Passes sends through, except that once [armed] the second send waits for [release]. */
    private class GatedTransport(private val inner: MessageTransport) : MessageTransport by inner {
        var armed = false
        private var sendsWhileArmed = 0
        val firstChunkSent = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()

        override suspend fun send(frame: ByteArray) {
            if (armed) {
                sendsWhileArmed += 1
                if (sendsWhileArmed == 1) firstChunkSent.complete(Unit) else release.await()
            }
            inner.send(frame)
        }
    }

    private fun handshake(
        wrap: (LoopbackTransport) -> MessageTransport = { it },
    ): Triple<NoiseChannel, NoiseChannel, LoopbackTransport> = runBlocking {
        val (raw, b) = LoopbackTransport.pair()
        val a = wrap(raw)
        val phone = NoiseKeyPair.generate()
        val mac = NoiseKeyPair.generate()
        val prologue = "iterm2-companion/v1/pid:test".toByteArray()
        val responder = async {
            NoiseHandshake.perform(NoiseRole.RESPONDER, b, mac, null, prologue)
        }
        val initiator = NoiseHandshake.perform(NoiseRole.INITIATOR, a, phone, mac.publicKey, prologue)
        val r = responder.await()
        assertArrayEquals(initiator.handshakeHash, r.handshakeHash)
        assertArrayEquals(phone.publicKey, r.remoteStaticPublicKey)
        Triple(initiator, r, raw)
    }

    @Test
    fun smallFrameRoundTrips() = runBlocking {
        val (phone, mac, _) = handshake()
        phone.send("hello".toByteArray())
        assertEquals("hello", mac.receive().decodeToString())
        mac.send(ByteArray(0))
        assertEquals(0, phone.receive().size)
    }

    @Test
    fun largeFrameIsChunked() = runBlocking {
        val (phone, mac, wire) = handshake()
        val frame = Random(1).nextBytes(200_000)
        val before = wire.sent.size
        phone.send(frame)
        assertArrayEquals(frame, mac.receive())
        val chunks = wire.sent.drop(before)
        assertEquals(4, chunks.size)
        assertTrue(chunks.all { it.size <= NoiseHandshakeState.MAX_MESSAGE_SIZE })
    }

    @Test
    fun oversizedCiphertextIsRejectedBeforeDecrypting() = runBlocking {
        val (_, mac, wire) = handshake()
        wire.send(ByteArray(NoiseHandshakeState.MAX_MESSAGE_SIZE + 1))
        try {
            mac.receive()
            fail("expected FrameTooLarge")
        } catch (e: TransportException.FrameTooLarge) {
            assertEquals(NoiseHandshakeState.MAX_MESSAGE_SIZE + 1, e.size)
        }
    }

    @Test
    fun cancellingAMultiChunkSendStillFinishesTheFrame() = runBlocking {
        var gate: GatedTransport? = null
        val (phone, mac, _) = handshake { GatedTransport(it).also { g -> gate = g } }
        val g = gate!!
        g.armed = true
        val frame = Random(2).nextBytes(200_000)
        val sender = launch { phone.send(frame) }
        g.firstChunkSent.await()
        sender.cancel()
        g.release.complete(Unit)
        sender.join()
        g.armed = false
        phone.send("next".toByteArray())
        assertArrayEquals(frame, mac.receive())
        assertEquals("next", mac.receive().decodeToString())
    }
}
