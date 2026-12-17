package com.googlecode.iterm2.companion.app.connection

import com.googlecode.iterm2.companion.core.LoopbackTransport
import com.googlecode.iterm2.companion.core.transport.MessageTransport
import com.googlecode.iterm2.companion.core.transport.TransportException
import com.googlecode.iterm2.companion.media.CompanionFrameChannel
import com.googlecode.iterm2.companion.wire.ClientMessage
import com.googlecode.iterm2.companion.wire.CompanionError
import com.googlecode.iterm2.companion.wire.HostEnvelope
import com.googlecode.iterm2.companion.wire.HostMessage
import com.googlecode.iterm2.companion.wire.CompanionNewChatMode
import com.googlecode.iterm2.companion.wire.MalformedPayloadException
import com.googlecode.iterm2.companion.wire.WireCoding
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class CompanionSessionTest {
    private suspend fun LoopbackTransport.reply(requestID: ULong?, payload: HostMessage) =
        send(WireCoding.encodeHost(HostEnvelope(requestID, payload)))

    private suspend fun LoopbackTransport.nextRequest() = WireCoding.decodeClient(receive())

    @Test
    fun correlatesOutOfOrderReplies() = runTest {
        val (phone, mac) = LoopbackTransport.pair()
        val session = CompanionSession(phone)
        session.start(backgroundScope, onEvent = {}, onClose = {})
        val ping = async { session.request(ClientMessage.Ping) }
        val list = async { session.request(ClientMessage.ListChatsAndSessions) }
        val first = mac.nextRequest()
        val second = mac.nextRequest()
        // Answer the second request first.
        mac.reply(second.requestID, HostMessage.ChatsAndSessions(emptyList(), emptyList()))
        mac.reply(first.requestID, HostMessage.Pong)
        assertEquals(HostMessage.Pong, ping.await())
        assertEquals(HostMessage.ChatsAndSessions(emptyList(), emptyList()), list.await())
        session.close()
    }

    @Test
    fun routesUnsolicitedMessagesAndMedia() = runTest {
        val (phone, mac) = LoopbackTransport.pair()
        val session = CompanionSession(phone)
        val event = CompletableDeferred<HostMessage>()
        val mediaSeen = CompletableDeferred<Unit>()
        session.start(backgroundScope, onEvent = { event.complete(it) }, onClose = {}, onMedia = { mediaSeen.complete(Unit) })
        // A garbage media frame is dropped without killing the loop.
        mac.send(CompanionFrameChannel.frameMedia(byteArrayOf(9, 9)))
        // A reply to an unknown request is delivered as an event.
        mac.reply(77u, HostMessage.Unpaired)
        assertEquals(HostMessage.Unpaired, event.await())
        assertTrue(!mediaSeen.isCompleted)
        session.close()
    }

    @Test
    fun remoteCloseFailsWaitersAndFiresOnClose() = runTest {
        val (phone, mac) = LoopbackTransport.pair()
        val session = CompanionSession(phone)
        val closed = CompletableDeferred<Throwable>()
        session.start(backgroundScope, onEvent = {}, onClose = { closed.complete(it) })
        val pending = async { runCatching { session.request(ClientMessage.Ping) } }
        mac.nextRequest()
        assertTrue(session.isOpen)
        mac.close()
        assertTrue(pending.await().exceptionOrNull() is TransportException.Closed)
        assertTrue(closed.await() is TransportException.Closed)
        // A connection attempt checks this after its last reply: the death may beat its continuation.
        assertFalse(session.isOpen)
    }

    /**
     * A transport whose receive cannot be cancelled and fails with an ordinary
     * error once closed, as a blocking socket read does. Cancelling the receive
     * loop then does not stop it from seeing that error.
     */
    private class UncancellableReceiveTransport : MessageTransport {
        private val closed = CompletableDeferred<Unit>()

        override suspend fun send(frame: ByteArray) = Unit

        override suspend fun receive(): ByteArray = withContext(NonCancellable) {
            closed.await()
            throw TransportException.Closed()
        }

        override suspend fun close() {
            closed.complete(Unit)
        }
    }

    @Test
    fun localCloseDoesNotFireOnClose() = runTest {
        val session = CompanionSession(UncancellableReceiveTransport())
        var fired = false
        session.start(backgroundScope, onEvent = {}, onClose = { fired = true })
        // Let the receive loop block in receive(), so closing makes that receive throw.
        runCurrent()
        session.close()
        // Run the receive loop's reaction (backgroundScope work, which advanceUntilIdle skips).
        runCurrent()
        try {
            session.request(ClientMessage.Ping)
            fail("expected Closed")
        } catch (_: TransportException.Closed) {
        }
        assertFalse(fired)
    }

    @Test
    fun aMalformedReplyFailsItsRequestInsteadOfHanging() = runTest {
        val (phone, mac) = LoopbackTransport.pair()
        val client = CompanionClient(CompanionSession(phone))
        client.start(backgroundScope, onEvent = {}, onClose = {})
        val create = async { runCatching { client.createChat("t", CompanionNewChatMode.Orchestrator) } }
        val request = mac.nextRequest()
        // A known case whose body lacks its required entry.
        mac.send("""{"requestID":${request.requestID},"payload":{"chatCreated":{}}}""".encodeToByteArray())
        assertTrue(create.await().exceptionOrNull() is MalformedPayloadException)
        client.close()
    }

    @Test
    fun clientSurfacesMacErrors() = runTest {
        val (phone, mac) = LoopbackTransport.pair()
        val client = CompanionClient(CompanionSession(phone))
        client.start(backgroundScope, onEvent = {}, onClose = {})
        val subscribe = async { runCatching { client.subscribe("nope") } }
        val request = mac.nextRequest()
        val error = CompanionError(CompanionError.Code.UNKNOWN_CHAT, "No such chat")
        mac.reply(request.requestID, HostMessage.Error(error))
        assertEquals(error, (subscribe.await().exceptionOrNull() as CompanionErrorException).error)
        client.close()
    }
}
