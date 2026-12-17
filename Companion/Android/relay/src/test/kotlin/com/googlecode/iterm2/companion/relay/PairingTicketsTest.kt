package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.TransportException
import com.googlecode.iterm2.companion.relay.RelayAttestationClientTest.Companion.response
import com.googlecode.iterm2.companion.relay.RelayAttestationClientTest.FakeRelay
import com.googlecode.iterm2.companion.relay.RelayAttestationClientTest.FakeService
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test
import java.io.IOException

class PairingTicketsTest {
    private val room = "room-1"

    private fun client(attest: () -> RelayHttpResponse) =
        RelayAttestationClient("https://relay.example", FakeService(), FakeRelay { attest() })

    private suspend fun expectThrows(block: suspend () -> Unit): Throwable {
        try {
            block()
        } catch (e: Throwable) {
            return e
        }
        fail("expected an exception")
        error("unreachable")
    }

    @Test
    fun aTicketIsReturned() = runTest {
        assertEquals("T", PairingTickets.obtain(room) { client { response(200, """{"ticket":"T"}""") } })
    }

    @Test
    fun aRelayThatTakesNoAndroidPairingsMeansNoTicket() = runTest {
        val refusal = """{"ok":false,"error":"android attestation not configured"}"""
        assertNull(PairingTickets.obtain(room) { client { response(403, refusal) } })
    }

    @Test
    fun aRefusalIsFinal() = runTest {
        val e = expectThrows {
            PairingTickets.obtain(room) { client { response(403, """{"error":"attestation rejected"}""") } }
        }
        assertEquals(AttestationRefusedException::class, e::class)
    }

    @Test
    fun anotherForbiddenAnswerIsPassing() = runTest {
        val e = expectThrows { PairingTickets.obtain(room) { client { response(403, """{"error":"bad challenge"}""") } } }
        assertEquals(403, (e as RelayHttpException.Http).status)
    }

    @Test
    fun aRelayThatCantCheckIsPassing() = runTest {
        val e = expectThrows {
            PairingTickets.obtain(room) { client { response(503, """{"error":"attestation unavailable"}""") } }
        }
        assertEquals(503, (e as RelayHttpException.Http).status)
    }

    @Test
    fun aNetworkFailureIsPassing() = runTest {
        val e = expectThrows { PairingTickets.obtain(room) { client { throw IOException("offline") } } }
        assertEquals(IOException::class, e::class)
    }

    @Test
    fun anUnresolvableOwnerIsPassing() = runTest {
        val e = expectThrows { PairingTickets.obtain(room) { null } }
        assertEquals(TransportException.ConnectionFailed::class, e::class)
    }

    @Test
    fun aStaleMapAttestsAgainWithAFreshLookup() = runTest {
        val lookups = mutableListOf<Boolean>()
        val ticket = PairingTickets.obtain(room) { forceFresh ->
            lookups += forceFresh
            client { if (forceFresh) response(200, """{"ticket":"T"}""") else response(421, "{}") }
        }
        assertEquals("T", ticket)
        assertEquals(listOf(false, true), lookups)
    }

    @Test
    fun aMapThatStaysStaleGivesUp() = runTest {
        val e = expectThrows { PairingTickets.obtain(room) { client { response(421, "{}") } } }
        assertEquals(TransportException.ReResolve::class, e::class)
    }
}
