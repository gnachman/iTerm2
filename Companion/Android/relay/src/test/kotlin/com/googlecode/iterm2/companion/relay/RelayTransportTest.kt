package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.RelayAdmission
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * The transport's close semantics with scripted sockets, on virtual time, so
 * nothing depends on the machine's speed. Ports RelayTransportTests,
 * RelayKeepaliveTests, RelayKeepaliveTeardownTests, and
 * RelayReceiveCancellationTests.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class RelayTransportTest {
    private suspend fun receiveError(transport: RelayTransport): Throwable? =
        try {
            transport.receive()
            null
        } catch (e: TransportException) {
            e
        }

    @Test
    fun admissionRunsTheHandshakeOverTheSocket() = runTest {
        val ws = ScriptedWebSocket(listOf(challengeReply(), okReply("tok")))
        val result = RelayAdmissionClient.admit(ws, RelayAdmission.Role.MAC) { RelayAdmission.Proof() }
        assertTrue(result.ok)
        assertEquals("tok", result.registrationToken)
        assertTrue(ws.resumed.get())
        assertEquals("""{"v":1,"role":"mac"}""", (ws.sent.receive() as RelayWebSocketMessage.Text).text)
        assertEquals("{}", (ws.sent.receive() as RelayWebSocketMessage.Text).text)
        assertFalse(ws.wasCancelled)
    }

    @Test
    fun admissionCancelsTheSocketWhenRefused() = runTest {
        val ws = ScriptedWebSocket(listOf(challengeReply(), RelayWebSocketMessage.Text("""{"ok":false,"error":"bad signature"}""")))
        try {
            RelayAdmissionClient.admit(ws, RelayAdmission.Role.PHONE) { RelayAdmission.Proof() }
            fail("expected a refusal")
        } catch (e: TransportException.ConnectionFailed) {
            assertEquals("bad signature", RelayAdmissionRefusal.relayError(e))
        }
        assertTrue(ws.wasCancelled)
    }

    @Test
    fun admissionWithAGarbledChallengeIsMalformed() = runTest {
        val ws = ScriptedWebSocket(listOf(RelayWebSocketMessage.Text("not json")))
        try {
            RelayAdmissionClient.admit(ws, RelayAdmission.Role.PHONE) { RelayAdmission.Proof() }
            fail("expected MalformedFrame")
        } catch (_: TransportException.MalformedFrame) {
        }
    }

    @Test
    fun theConnectorCancelsTheSocketOnAnyFailure() = runTest {
        val ws = ScriptedWebSocket(listOf(RelayWebSocketMessage.Text("not json")))
        val connector = RelayTransportConnector("https://relay.example.com", ByteArray(32), webSocketFactory = SingleSocketFactory(ws))
        try {
            connector.connect(PairingRendezvous("p"), 10_000)
            fail("expected a failure")
        } catch (_: TransportException) {
        }
        assertTrue(ws.wasCancelled)
    }

    @Test
    fun socketURLMapsSchemes() {
        assertEquals("wss://relay.example.com/", RelayAdmissionClient.socketURL("https://relay.example.com"))
        assertEquals("ws://localhost:8787/", RelayAdmissionClient.socketURL("http://localhost:8787"))
        try {
            RelayAdmissionClient.socketURL("ftp://x")
            fail("expected ConnectionFailed")
        } catch (_: TransportException.ConnectionFailed) {
        }
    }

    @Test
    fun theBufferedFirstFrameComesFirst() = runTest {
        val ws = ScriptedWebSocket()
        val transport = RelayTransport(ws, firstFrame = byteArrayOf(1))
        ws.deliver(RelayWebSocketMessage.Binary(byteArrayOf(2)))
        assertArrayEquals(byteArrayOf(1), transport.receive())
        assertArrayEquals(byteArrayOf(2), transport.receive())
    }

    @Test
    fun awaitClosedResolvesAfterCloseAndImmediatelyWhenAlreadyClosed() = runTest {
        val transport = RelayTransport(ScriptedWebSocket())
        val waiter = async(start = CoroutineStart.UNDISPATCHED) { transport.awaitClosed() }
        runCurrent()
        assertFalse("must block while open", waiter.isCompleted)
        transport.close()
        waiter.await()
        transport.awaitClosed()
    }

    @Test
    fun closeUnblocksAParkedReceiveEvenWhenTheSocketIgnoresCancel() = runTest {
        val ws = ScriptedWebSocket(ignoresCancel = true)
        val transport = RelayTransport(ws)
        val pending = async(start = CoroutineStart.UNDISPATCHED) { receiveError(transport) }
        assertFalse(pending.isCompleted)
        transport.close()
        assertTrue(pending.await() is TransportException.Closed)
        assertTrue(ws.wasCancelled)
        ws.deliver(RelayWebSocketMessage.Binary(byteArrayOf(0))) // release the abandoned read
    }

    @Test
    fun keepaliveDeathUnblocksReceiveEvenWhenTheSocketIgnoresCancel() = runTest {
        val ws = ScriptedWebSocket(ignoresCancel = true, pingResult = false)
        val keepalive = relayKeepalive(ws, intervalMillis = 15_000, pingTimeoutMillis = 10_000, scope = backgroundScope)
        val transport = RelayTransport(ws, keepalive = keepalive)
        keepalive.start()
        val pending = async(start = CoroutineStart.UNDISPATCHED) { receiveError(transport) }
        advanceTimeBy(14_999)
        runCurrent()
        assertFalse("no ping has failed yet", pending.isCompleted)
        advanceTimeBy(2)
        runCurrent()
        assertTrue(pending.await() is TransportException.Closed)
        assertTrue("a failed ping cancels the socket", ws.wasCancelled)
        assertTrue(transport.isClosed)
        ws.deliver(RelayWebSocketMessage.Binary(byteArrayOf(0)))
    }

    @Test
    fun aHungPingTimesOutAndTearsTheConnectionDown() = runTest {
        val ws = ScriptedWebSocket(ignoresCancel = true, pingResult = null)
        val keepalive = relayKeepalive(ws, intervalMillis = 15_000, pingTimeoutMillis = 10_000, scope = backgroundScope)
        val transport = RelayTransport(ws, keepalive = keepalive)
        keepalive.start()
        val pending = async(start = CoroutineStart.UNDISPATCHED) { receiveError(transport) }
        advanceTimeBy(15_001)
        runCurrent()
        assertEquals(1, ws.pingCount.get())
        assertFalse("the ping is still within its timeout", pending.isCompleted)
        advanceTimeBy(10_000)
        runCurrent()
        assertTrue(pending.await() is TransportException.Closed)
        assertTrue(ws.wasCancelled)
        ws.releaseHungPings()
        ws.deliver(RelayWebSocketMessage.Binary(byteArrayOf(0)))
    }

    @Test
    fun cancellingAReceiveUnblocksItAndTearsTheTransportDown() = runTest {
        val ws = ScriptedWebSocket(ignoresCancel = true, pingResult = true)
        val keepalive = relayKeepalive(ws, scope = backgroundScope)
        val transport = RelayTransport(ws, keepalive = keepalive)
        keepalive.start()
        val pending = async(start = CoroutineStart.UNDISPATCHED) { transport.receive() }
        pending.cancel()
        try {
            pending.await()
            fail("expected cancellation")
        } catch (_: kotlinx.coroutines.CancellationException) {
        }
        assertTrue(transport.isClosed)
        assertTrue(ws.wasCancelled)
        ws.deliver(RelayWebSocketMessage.Binary(byteArrayOf(0)))
    }

    @Test
    fun aHealthyKeepaliveKeepsPingingAndNeverClosesTheTransport() = runTest {
        val ws = ScriptedWebSocket(pingResult = true)
        val keepalive = relayKeepalive(ws, intervalMillis = 15_000, scope = backgroundScope)
        val transport = RelayTransport(ws, keepalive = keepalive)
        keepalive.start()
        advanceTimeBy(15_000 * 4 + 1)
        runCurrent()
        assertEquals(4, ws.pingCount.get())
        assertFalse(transport.isClosed)
        transport.close()
        advanceTimeBy(60_000)
        runCurrent()
        assertEquals("close() stops the keepalive", 4, ws.pingCount.get())
    }

    @Test
    fun keepaliveStopHaltsPingingAndStartAfterStopIsANoOp() = runTest {
        var pings = 0
        var deaths = 0
        val keepalive = RelayKeepalive(1_000, backgroundScope) {
            pings += 1
            true
        }
        keepalive.setOnDeath { deaths += 1 }
        keepalive.start()
        advanceTimeBy(3_001)
        runCurrent()
        assertEquals(3, pings)
        keepalive.stop()
        keepalive.start()
        advanceTimeBy(10_000)
        runCurrent()
        assertEquals(3, pings)
        assertEquals(0, deaths)
    }

    @Test
    fun keepaliveFiresDeathOnceWhenThePingFails() = runTest {
        var pings = 0
        var deaths = 0
        val keepalive = RelayKeepalive(1_000, backgroundScope) {
            pings += 1
            pings < 3
        }
        keepalive.setOnDeath { deaths += 1 }
        keepalive.start()
        advanceTimeBy(10_000)
        runCurrent()
        assertEquals(3, pings)
        assertEquals(1, deaths)
    }

    @Test
    fun pingTimeoutPassesThroughAFastResultAndBoundsAHungOne() = runTest {
        assertEquals(true, withPingTimeout(10_000, backgroundScope) { true })
        assertEquals(false, withPingTimeout(10_000, backgroundScope) { false })
        val ws = ScriptedWebSocket(pingResult = null)
        val hung = async(start = CoroutineStart.UNDISPATCHED) { withPingTimeout(10_000, backgroundScope) { ws.sendPing() } }
        advanceTimeBy(9_999)
        runCurrent()
        assertFalse(hung.isCompleted)
        advanceTimeBy(2)
        runCurrent()
        assertNull(hung.await())
        ws.releaseHungPings()
        yield()
    }

    @Test
    fun aSendFailurePreservesLongBackoffSignals() = runTest {
        val quota = object : RelayWebSocket by ScriptedWebSocket() {
            override suspend fun send(message: RelayWebSocketMessage) = throw TransportException.QuotaExceeded()
        }
        val transport = RelayTransport(quota)
        try {
            transport.send(byteArrayOf(1))
            fail("expected QuotaExceeded")
        } catch (_: TransportException.QuotaExceeded) {
        }
        try {
            transport.send(byteArrayOf(1))
            fail("expected Closed")
        } catch (_: TransportException.Closed) {
        }
    }
}
