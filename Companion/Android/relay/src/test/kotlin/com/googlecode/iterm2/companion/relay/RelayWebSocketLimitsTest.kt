package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.TransportException
import mockwebserver3.MockWebServer
import okio.ByteString.Companion.toByteString
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/** The inbound limits that keep an untrusted relay from exhausting memory. */
class RelayWebSocketLimitsTest {
    private lateinit var server: MockWebServer

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.close()
    }

    private fun open(maxBacklog: Int = OkHttpRelayWebSocket.MAX_BACKLOG): Pair<RelayWebSocket, FakeRelaySocket> {
        val relay = server.enqueueRelaySocket()
        val ws = OkHttpRelayWebSocketFactory(maxBacklog = maxBacklog)
            .makeWebSocket(server.origin.replace("http", "ws") + "/", emptyMap(), 5_000)
        ws.resume()
        return ws to relay
    }

    @Test
    fun oversizedMessageClosesTheSocket() = blockingTest {
        val (ws, relay) = open()
        val peer = relay.opened.await()
        peer.send(ByteArray(10).toByteString())
        peer.send(ByteArray(OkHttpRelayWebSocket.MAX_MESSAGE_BYTES + 1).toByteString())
        assertEquals(10, (ws.receive() as RelayWebSocketMessage.Binary).bytes.size)
        try {
            ws.receive()
            fail("expected the oversized message to end the socket")
        } catch (e: TransportException) {
            assertTrue(e.toString(), e is TransportException.ConnectionFailed)
        }
    }

    @Test
    fun backlogOverflowClosesTheSocket() = blockingTest {
        val (ws, relay) = open(maxBacklog = 4)
        val peer = relay.opened.await()
        repeat(10) { peer.send("m$it") }
        // Wait for the client to notice, then drain: at most the backlog was kept.
        relay.clientClose.await()
        var received = 0
        try {
            while (true) {
                ws.receive()
                received += 1
            }
        } catch (e: TransportException) {
            assertTrue(e.toString(), e is TransportException.ConnectionFailed)
        }
        assertTrue("received $received", received <= 4)
    }
}
