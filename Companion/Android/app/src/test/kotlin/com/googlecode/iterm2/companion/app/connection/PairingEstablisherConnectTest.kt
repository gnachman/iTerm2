package com.googlecode.iterm2.companion.app.connection

import com.googlecode.iterm2.companion.app.identity.FakeSecretStorage
import com.googlecode.iterm2.companion.app.identity.PhoneIdentity
import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.transport.TransportException
import com.googlecode.iterm2.companion.relay.KeyAttestationService
import com.googlecode.iterm2.companion.relay.PairingRendezvous
import com.googlecode.iterm2.companion.relay.InMemoryShardMapVersionFloorStore
import com.googlecode.iterm2.companion.relay.RelayAdmissionRefusal
import com.googlecode.iterm2.companion.relay.RelayHttpClient
import com.googlecode.iterm2.companion.relay.RelayHttpException
import com.googlecode.iterm2.companion.relay.RelayHttpResponse
import com.googlecode.iterm2.companion.relay.RelayTransport
import com.googlecode.iterm2.companion.relay.TransportConnector
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test

/**
 * The admission choices in [PairingEstablisher.connect]: whether to attest, sign
 * or both, and which refusals are final. The connector is a fake that records
 * each join and answers from a script; the relay's /attest is a fake too.
 */
class PairingEstablisherConnectTest {
    private val code = PairingCode(ByteArray(32) { 1 }, "0011223344556677", relayOrigin = "https://relay.example")
    private val storage = FakeSecretStorage()
    private val identity = PhoneIdentity(storage)

    /** One join: whether it signed and the ticket it carried. */
    private data class Join(val signed: Boolean, val ticket: String?)

    /** Thrown by the fake connector for a join the script admits: the test only cares how it got there. */
    private class Admitted : Exception()

    private val joins = mutableListOf<Join>()

    /** Each join's outcome in order: null admits, a string is the relay's refusal. */
    private var script = mutableListOf<String?>()

    /** What /attest answers. */
    private var attestReply = RelayHttpResponse(200, """{"ok":true,"ticket":"T"}""".toByteArray())

    private val service = object : KeyAttestationService {
        val keys = mutableSetOf<String>()
        override val isSupported = true

        override suspend fun generateAttestedKey(alias: String, challenge: ByteArray): List<ByteArray> {
            keys += alias
            return listOf(byteArrayOf(1), byteArrayOf(2))
        }

        override suspend fun sign(alias: String, data: ByteArray) = if (alias in keys) byteArrayOf(9) else null

        override suspend fun hasKey(alias: String) = alias in keys

        override suspend fun deleteKey(alias: String) {
            keys -= alias
        }
    }

    private val http = RelayHttpClient { path, _, _ ->
        when (path) {
            "/attest/challenge" -> RelayHttpResponse(200, """{"challenge":"AAAA"}""".toByteArray())
            "/attest" -> attestReply
            else -> RelayHttpResponse(404, "{}".toByteArray())
        }
    }

    private val establisher = PairingEstablisher(
        identity,
        InMemoryShardMapVersionFloorStore(),
        service,
        httpFor = { http },
        makeConnector = { _, roomSecret, ticket, _ ->
            object : TransportConnector {
                override val transportName = "fake"

                override suspend fun connect(rendezvous: PairingRendezvous, timeoutMillis: Long): RelayTransport {
                    joins += Join(signed = roomSecret() != null, ticket = ticket)
                    val refusal = script.removeAt(0) ?: throw Admitted()
                    throw TransportException.ConnectionFailed(RelayAdmissionRefusal.PREFIX + refusal)
                }
            }
        },
    )

    private suspend fun connect(): Throwable {
        try {
            establisher.connect(code)
        } catch (e: Throwable) {
            return e
        }
        fail("the fake connector never returns")
        error("unreachable")
    }

    private fun markEstablished() {
        identity.roomSecret()
        identity.storeRegisteredRoomName(establisher.roomName(code))
    }

    @Test
    fun aFreshRoomJoinsWithItsTicket() = runTest {
        script = mutableListOf(null)
        assertEquals(Admitted::class, connect()::class)
        assertEquals(listOf(Join(signed = false, ticket = "T")), joins)
    }

    @Test
    fun anOpenRelayJoinsWithAnEmptyProof() = runTest {
        attestReply = RelayHttpResponse(400, """{"ok":false,"error":"attestation disabled"}""".toByteArray())
        script = mutableListOf(null)
        assertEquals(Admitted::class, connect()::class)
        assertEquals(listOf(Join(signed = false, ticket = null)), joins)
    }

    @Test
    fun anEstablishedRoomSignsWithoutAttesting() = runTest {
        markEstablished()
        script = mutableListOf(null)
        assertEquals(Admitted::class, connect()::class)
        assertEquals(listOf(Join(signed = true, ticket = null)), joins)
    }

    @Test
    fun aRelayThatLostTheVerifierGetsAFreshTicket() = runTest {
        markEstablished()
        script = mutableListOf("ticket required", null)
        assertEquals(Admitted::class, connect()::class)
        assertEquals(listOf(Join(signed = true, ticket = null), Join(signed = false, ticket = "T")), joins)
        assertNull("the marker goes until registration restores it", identity.registeredRoomName())
    }

    @Test
    fun aLostMarkerHealsBySigningEvenWhenAttestationIsRefused() = runTest {
        identity.roomSecret()
        attestReply = RelayHttpResponse(403, """{"ok":false,"error":"attestation rejected"}""".toByteArray())
        script = mutableListOf("signature required", null)
        assertEquals(Admitted::class, connect()::class)
        assertEquals(listOf(Join(signed = false, ticket = null), Join(signed = true, ticket = null)), joins)
        assertEquals(establisher.roomName(code), identity.registeredRoomName())
    }

    @Test
    fun aPassingTicketFailureStaysPassingWhenTheRoomWasntEstablished() = runTest {
        // A room secret without the marker: registration was deferred, so the relay has no verifier.
        identity.roomSecret()
        attestReply = RelayHttpResponse(503, """{"ok":false,"error":"attestation unavailable"}""".toByteArray())
        script = mutableListOf("ticket required")
        val e = connect()
        assertEquals(503, (e as RelayHttpException.Http).status)
        // It got there by trying the join, as the room might have been established.
        assertEquals(listOf(Join(signed = false, ticket = null)), joins)
    }

    @Test
    fun aRefusalStaysFinalWhenTheRoomWasntEstablished() = runTest {
        identity.roomSecret()
        attestReply = RelayHttpResponse(403, """{"ok":false,"error":"attestation rejected"}""".toByteArray())
        script = mutableListOf("ticket required")
        assertEquals(AttestationRequiredException::class, connect()::class)
        assertEquals(listOf(Join(signed = false, ticket = null)), joins)
    }

    @Test
    fun aRefusedAttestationIsFinal() = runTest {
        attestReply = RelayHttpResponse(403, """{"ok":false,"error":"attestation rejected"}""".toByteArray())
        assertEquals(AttestationRequiredException::class, connect()::class)
        assertEquals(emptyList<Join>(), joins)
    }

    @Test
    fun aRelayThatTakesNoAndroidPairingsIsFinal() = runTest {
        attestReply = RelayHttpResponse(403, """{"ok":false,"error":"android attestation not configured"}""".toByteArray())
        script = mutableListOf("ticket required")
        assertEquals(AttestationRequiredException::class, connect()::class)
        assertEquals(listOf(Join(signed = false, ticket = null)), joins)
    }

    @Test
    fun aTicketTheRelayTurnsDownIsPassing() = runTest {
        script = mutableListOf("ticket required")
        val e = connect()
        assertEquals(TransportException.ConnectionFailed::class, e::class)
    }

    @Test
    fun aRelayThatCantCheckIsPassing() = runTest {
        attestReply = RelayHttpResponse(503, """{"ok":false,"error":"attestation unavailable"}""".toByteArray())
        val e = connect()
        assertEquals(503, (e as RelayHttpException.Http).status)
        assertEquals(emptyList<Join>(), joins)
    }
}
