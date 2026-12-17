package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.toHex
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test

class RelayAttestationClientTest {
    private val origin = "https://relay.example"
    private val room = "room-1"

    internal class FakeService(override val isSupported: Boolean = true) : KeyAttestationService {
        val challenges = mutableMapOf<String, ByteArray>()
        val signed = mutableListOf<Pair<String, ByteArray>>()

        override suspend fun generateAttestedKey(alias: String, challenge: ByteArray): List<ByteArray> {
            challenges[alias] = challenge
            return listOf(byteArrayOf(1), byteArrayOf(2))
        }

        override suspend fun sign(alias: String, data: ByteArray): ByteArray? {
            if (alias !in challenges) return null
            signed += alias to data
            return byteArrayOf(9)
        }

        override suspend fun hasKey(alias: String) = alias in challenges

        override suspend fun deleteKey(alias: String) {
            challenges.remove(alias)
        }
    }

    /** Answers /attest/challenge with a fixed challenge and /attest with [attest]; records each request. */
    internal class FakeRelay(val attest: (JsonObject?) -> RelayHttpResponse) : RelayHttpClient {
        val requests = mutableListOf<Pair<String, JsonObject?>>()

        override suspend fun post(path: String, roomName: String, json: JsonObject?): RelayHttpResponse {
            requests += path to json
            return when (path) {
                "/attest/challenge" -> response(200, """{"challenge":"$CHALLENGE"}""")
                "/attest" -> attest(json)
                else -> response(404, "{}")
            }
        }
    }

    @Test
    fun theClientDataHashMatchesTheRelays() {
        // Computed with the relay's canonicalEncode (src/room.js) and SHA-256.
        assertEquals(
            "d3116a8b425d01d181a3e295fbca9b9db2c0330b0bfa31e0939d350aa6bee8ea",
            RelayAttestationClient.clientDataHash(CHALLENGE, origin).toHex(),
        )
    }

    @Test
    fun aTicketComesFromAKeyAttestedOverTheChallenge() = runTest {
        val service = FakeService()
        val relay = FakeRelay { response(200, """{"ok":true,"ticket":"T"}""") }
        assertEquals("T", RelayAttestationClient(origin, service, relay).obtainTicket(room))
        val body = relay.requests.last().second!!
        assertEquals("android-key", body["format"]!!.jsonPrimitive.content)
        assertEquals(CHALLENGE, body["challenge"]!!.jsonPrimitive.content)
        assertEquals(listOf("AQ==", "Ag=="), body["certificateChain"]!!.jsonArray.map { it.jsonPrimitive.content })
        assertArrayEquals(
            RelayAttestationClient.clientDataHash(CHALLENGE, origin),
            service.challenges[RelayAttestationClient.keyAlias(room)],
        )
    }

    @Test
    fun anOpenRelayNeedsNoTicketAndKeepsNoKey() = runTest {
        val service = FakeService()
        val relay = FakeRelay { response(400, """{"ok":false,"error":"attestation disabled"}""") }
        val client = RelayAttestationClient(origin, service, relay)
        assertNull(client.obtainTicket(room))
        assertFalse(service.hasKey(RelayAttestationClient.keyAlias(room)))
        // So registration neither signs nor spends a challenge.
        val requests = relay.requests.size
        assertNull(client.registerAssertion(room))
        assertEquals(requests, relay.requests.size)
    }

    @Test
    fun aDeviceThatCantAttestAsksNothing() = runTest {
        val relay = FakeRelay { fail("no request expected"); response(500, "{}") }
        assertNull(RelayAttestationClient(origin, FakeService(isSupported = false), relay).obtainTicket(room))
        assertEquals(emptyList<Pair<String, JsonObject?>>(), relay.requests)
    }

    private fun failingKeystore() = object : KeyAttestationService by FakeService() {
        override suspend fun generateAttestedKey(alias: String, challenge: ByteArray): List<ByteArray> =
            throw java.security.ProviderException("attestation keys not provisioned")
    }

    private suspend fun keystoreFailureAgainst(status: Int, body: String): Pair<Result<String?>, FakeRelay> {
        val relay = FakeRelay { response(status, body) }
        val service = failingKeystore()
        val result = runCatching { RelayAttestationClient(origin, service, relay).obtainTicket(room) }
        assertFalse("the failed key is deleted", service.hasKey(RelayAttestationClient.keyAlias(room)))
        // The check names the format and nothing else.
        assertEquals("/attest", relay.requests.last().first)
        assertEquals(setOf("format"), relay.requests.last().second!!.keys)
        return result to relay
    }

    @Test
    fun aKeystoreThatCantAttestNeedsNoTicketFromAnOpenRelay() = runTest {
        val (result, _) = keystoreFailureAgainst(400, """{"ok":false,"error":"attestation disabled"}""")
        assertNull(result.getOrThrow())
    }

    @Test
    fun aKeystoreThatCantAttestNeedsNoTicketFromARelayWithoutAndroid() = runTest {
        val (result, _) = keystoreFailureAgainst(403, """{"ok":false,"error":"android attestation not configured"}""")
        assertNull(result.getOrThrow())
    }

    @Test
    fun aKeystoreFailureOnAnAttestedRelayPassesUp() = runTest {
        val (result, _) = keystoreFailureAgainst(400, """{"ok":false,"error":"missing fields"}""")
        assertEquals(java.security.ProviderException::class, result.exceptionOrNull()!!::class)
    }

    @Test
    fun aKeystoreFailureWithAStaleMapReResolves() = runTest {
        val (result, _) = keystoreFailureAgainst(421, "{}")
        assertEquals(TransportException.ReResolve::class, result.exceptionOrNull()!!::class)
    }

    @Test
    fun aKeystoreFailureWithAnUnavailableRelayPassesUp() = runTest {
        val (result, _) = keystoreFailureAgainst(503, "{}")
        assertEquals(java.security.ProviderException::class, result.exceptionOrNull()!!::class)
    }

    @Test
    fun aRejectedAttestationThrows() = runTest {
        val relay = FakeRelay { response(403, """{"ok":false,"error":"attestation rejected"}""") }
        try {
            RelayAttestationClient(origin, FakeService(), relay).obtainTicket(room)
            fail("expected an HTTP error")
        } catch (e: RelayHttpException.Http) {
            assertEquals(403, e.status)
        }
    }

    @Test
    fun aStaleMapReResolves() = runTest {
        val relay = FakeRelay { response(421, "{}") }
        try {
            RelayAttestationClient(origin, FakeService(), relay).obtainTicket(room)
            fail("expected ReResolve")
        } catch (_: TransportException.ReResolve) {
        }
    }

    @Test
    fun theRegistrationIsSignedByTheAttestedKey() = runTest {
        val service = FakeService()
        val relay = FakeRelay { response(200, """{"ok":true,"ticket":"T"}""") }
        val client = RelayAttestationClient(origin, service, relay)
        client.obtainTicket(room)
        assertEquals(RelayAttestationClient.Assertion(CHALLENGE, "CQ=="), client.registerAssertion(room))
        val (alias, data) = service.signed.single()
        assertEquals(RelayAttestationClient.keyAlias(room), alias)
        assertArrayEquals(RelayAttestationClient.clientDataHash(CHALLENGE, origin), data)
    }

    @Test
    fun noAttestedKeyMeansNoAssertionAndNoChallenge() = runTest {
        val relay = FakeRelay { response(200, "{}") }
        assertNull(RelayAttestationClient(origin, FakeService(), relay).registerAssertion(room))
        assertEquals(emptyList<Pair<String, JsonObject?>>(), relay.requests)
    }

    internal companion object {
        const val CHALLENGE = "KioqKioqKioqKioqKioqKioqKioqKioqKioqKioqKio="

        fun response(status: Int, body: String) = RelayHttpResponse(status, body.toByteArray())
    }
}
