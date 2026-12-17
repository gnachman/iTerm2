package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.base64ToBytesOrNull
import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.RelayJoin
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okio.ByteString.Companion.toByteString
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

/** Admission and the spliced connection against a scripted relay in MockWebServer. */
class RelayAdmissionTest {
    private lateinit var server: MockWebServer
    private val macKey = ByteArray(32) { (it + 1).toByte() }
    private val pairingID = "pid-1234"
    private val roomName = RelayRoom.name(macKey, pairingID)
    private val rendezvous = PairingRendezvous(pairingID)

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.close()
    }

    private fun connector(
        joinProof: RelayJoinProof? = null,
        nonDisplacing: Boolean = false,
        factory: RelayWebSocketFactory = OkHttpRelayWebSocketFactory(),
    ) = RelayTransportConnector(server.origin, macKey, joinProof, nonDisplacing, factory)

    private suspend fun <T> withRelay(
        result: String = """{"ok":true,"registrationToken":"tok-1"}""",
        client: suspend () -> T,
    ): Pair<T, FakeRelaySocket.Admission> = coroutineScope {
        val relay = server.enqueueRelaySocket()
        val admission = async { relay.admit(result) }
        val value = client()
        value to admission.await()
    }

    @Test
    fun openModeJoinSendsAnEmptyProofAndTheRightHeaders() = blockingTest {
        val (transport, admission) = withRelay { connector().connect(rendezvous, 10_000) }
        assertEquals("tok-1", transport.registrationToken)
        // Hello omits nonDisplacing when displacing (the default), matching iOS.
        assertEquals(setOf("v", "role"), admission.hello.keys)
        assertEquals(JsonPrimitive(1), admission.hello["v"])
        assertEquals("phone", admission.hello["role"]!!.jsonPrimitive.content)
        assertTrue("open mode sends an empty proof", admission.proof.isEmpty())

        val request = server.takeRequest(5, TimeUnit.SECONDS)!!
        assertEquals("/", request.url.encodedPath)
        assertEquals(roomName, request.headers[RelayHttp.ROOM_HEADER])
        assertEquals(CompanionUserAgent.VALUE, request.headers["User-Agent"])
        // The relay 403s any request with an Origin header.
        assertNull(request.headers["Origin"])
        transport.close()
    }

    @Test
    fun anOriginHeaderFromTheCallerIsDropped() = blockingTest {
        val factory = OkHttpRelayWebSocketFactory()
        val withOrigin = RelayWebSocketFactory { url, headers, timeout ->
            factory.makeWebSocket(url, headers + ("Origin" to "https://evil.example"), timeout)
        }
        val (transport, _) = withRelay { connector(factory = withOrigin).connect(rendezvous, 10_000) }
        assertNull(server.takeRequest(5, TimeUnit.SECONDS)!!.headers["Origin"])
        transport.close()
    }

    @Test
    fun nonDisplacingIsSentWhenSet() = blockingTest {
        val (transport, admission) = withRelay { connector(nonDisplacing = true).connect(rendezvous, 10_000) }
        assertEquals(JsonPrimitive(true), admission.hello["nonDisplacing"])
        transport.close()
    }

    @Test
    fun establishedRoomJoinSendsASignatureTheRelayCanVerify() = blockingTest {
        val roomSecret = ByteArray(32) { 42 }
        val code = PairingCode(macKey, pairingID, relayOrigin = server.origin)
        val (transport, admission) = withRelay {
            CompanionTransports.connector(code, roomSecret = { roomSecret }).connect(rendezvous, 10_000)
        }
        assertEquals(setOf("sig"), admission.proof.keys)
        val signature = admission.proof["sig"]!!.jsonPrimitive.content.base64ToBytesOrNull()!!
        // What room.js verifies: the transcript bound to role, nonce, room, and origin.
        val transcript = RelayJoin.transcript(RelayJoin.Role.PHONE, admission.nonce, roomName, server.origin)
        assertTrue(RelayJoin.verify(signature, transcript, RelayJoin.verifier(roomSecret)))
        transport.close()
    }

    @Test
    fun freshPairingWithATicketPresentsIt() = blockingTest {
        val code = PairingCode(macKey, pairingID, relayOrigin = server.origin)
        val (transport, admission) = withRelay {
            CompanionTransports.connector(code, pairingTicket = "ticket-9").connect(rendezvous, 10_000)
        }
        assertEquals(setOf("ticket"), admission.proof.keys)
        assertEquals("ticket-9", admission.proof["ticket"]!!.jsonPrimitive.content)
        transport.close()
    }

    @Test
    fun aRefusalThrowsConnectionFailedWithTheRelaysReasonAndClosesTheSocket() = blockingTest {
        val relay = server.enqueueRelaySocket()
        val admission = async { relay.admit("""{"ok":false,"error":"mac offline"}""") }
        try {
            connector().connect(rendezvous, 10_000)
            fail("expected a refusal")
        } catch (e: TransportException.ConnectionFailed) {
            assertEquals("mac offline", RelayAdmissionRefusal.relayError(e))
            assertFalse(RelayAttestationSupport.isAttestationRequired(e))
        }
        admission.await()
        assertEquals(1001, relay.clientClose.await().first)
    }

    @Test
    fun aTicketRequiredRefusalIsRecognizedAsAttestation() = blockingTest {
        val relay = server.enqueueRelaySocket()
        val admission = async { relay.admit("""{"ok":false,"error":"ticket required"}""") }
        try {
            connector().connect(rendezvous, 10_000)
            fail("expected a refusal")
        } catch (e: TransportException.ConnectionFailed) {
            assertTrue(RelayAttestationSupport.isAttestationRequired(e))
        }
        admission.await()
    }

    @Test
    fun framesRoundTripAfterAdmission() = blockingTest {
        val (transport, admission) = withRelay { connector().connect(rendezvous, 10_000) }
        // Admission consumed the hello and proof; the next client message is the frame.
        transport.send(byteArrayOf(1, 2, 3))
        // The relay's fake socket records it as binary.
        val relay = admission.socket
        relay.send(byteArrayOf(9, 8).toByteString())
        assertArrayEquals(byteArrayOf(9, 8), transport.receive())
        transport.close()
    }

    private suspend fun receiveAfterClose(code: Int, reason: String): Throwable {
        val (transport, admission) = withRelay { connector().connect(rendezvous, 10_000) }
        admission.socket.close(code, reason)
        val error = try {
            transport.receive()
            fail("expected receive() to throw")
            throw AssertionError()
        } catch (e: TransportException) {
            e
        }
        // Once gone, send fails fast.
        try {
            transport.send(byteArrayOf(1))
            fail("expected send() to throw")
        } catch (_: TransportException.Closed) {
        }
        return error
    }

    @Test
    fun dailyQuotaCloseIsQuotaExceeded() = blockingTest {
        assertTrue(receiveAfterClose(1008, "daily quota exceeded") is TransportException.QuotaExceeded)
    }

    @Test
    fun displacedCloseIsDisplaced() = blockingTest {
        assertTrue(receiveAfterClose(1000, "displaced") is TransportException.Displaced)
    }

    @Test
    fun reshardCloseIsReResolveWithTheOwnerHint() = blockingTest {
        val error = receiveAfterClose(4421, "reshard relay9.example.com")
        assertTrue(error is TransportException.ReResolve)
        assertEquals("relay9.example.com", (error as TransportException.ReResolve).ownerHint)
    }

    @Test
    fun peerGoneCloseIsClosed() = blockingTest {
        assertTrue(receiveAfterClose(1001, "peer gone") is TransportException.Closed)
    }

    @Test
    fun otherPolicyClosesAreClosedNotQuota() = blockingTest {
        assertTrue(receiveAfterClose(1008, "frame rate exceeded") is TransportException.Closed)
    }

    @Test
    fun aRefusedUpgradeWith421IsReResolve() = blockingTest {
        server.enqueue(MockResponse.Builder().code(421).addHeader(RelayHttp.OWNER_HEADER, "relay2.example.com").build())
        try {
            connector().connect(rendezvous, 10_000)
            fail("expected ReResolve")
        } catch (e: TransportException.ReResolve) {
            assertEquals("relay2.example.com", e.ownerHint)
        }
    }

    @Test
    fun aRefusedUpgradeWith403IsConnectionFailed() = blockingTest {
        server.enqueue(MockResponse.Builder().code(403).body("forbidden").build())
        try {
            connector().connect(rendezvous, 10_000)
            fail("expected ConnectionFailed")
        } catch (e: TransportException.ConnectionFailed) {
            assertTrue(e.reason.contains("403"))
        }
    }

    @Test
    fun aTextFrameAfterAdmissionIsMalformed() = blockingTest {
        val (transport, admission) = withRelay { connector().connect(rendezvous, 10_000) }
        admission.socket.send("""{"ok":false}""")
        try {
            transport.receive()
            fail("expected MalformedFrame")
        } catch (_: TransportException.MalformedFrame) {
        }
        transport.close()
    }

    @Test
    fun closeUnblocksAPendingReceiveAndTellsTheRelay() = blockingTest {
        val relay = server.enqueueRelaySocket()
        val admission = async { relay.admit("""{"ok":true}""") }
        val transport = connector().connect(rendezvous, 10_000)
        admission.await()
        val pending = async {
            try {
                transport.receive()
                null
            } catch (e: TransportException) {
                e
            }
        }
        transport.close()
        assertTrue(pending.await() is TransportException.Closed)
        assertEquals(1001, relay.clientClose.await().first)
    }

    @Test
    fun admissionThatNeverAnswersTimesOut() = blockingTest {
        val relay = server.enqueueRelaySocket()
        try {
            connector().connect(rendezvous, 500)
            fail("expected a timeout")
        } catch (e: TransportException.ConnectionFailed) {
            assertTrue(e.reason, e.reason.contains("timed out"))
        }
        // The abandoned socket was closed rather than left holding the slot.
        assertEquals(1001, relay.clientClose.await().first)
    }
}
