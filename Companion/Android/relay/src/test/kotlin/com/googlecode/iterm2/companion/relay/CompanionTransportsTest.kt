package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.base64ToBytesOrNull
import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.RelayJoin
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.transport.RelayAdmission
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.SocketTimeoutException
import java.net.UnknownHostException

/** Ports CompanionTransportsTests.swift and the ShardMapFetchError wording tests. */
@OptIn(ExperimentalCoroutinesApi::class)
class CompanionTransportsTest {
    private val macKey = ByteArray(32) { 3 }
    private val pid = "pid-42"
    private val roomName = RelayRoom.name(macKey, pid)
    private val challenge = RelayAdmission.Challenge(ByteArray(32) { 9 })
    private val origin = "https://relay.example.com"
    private val secret = ByteArray(32) { 1 }

    // Proofs

    @Test
    fun signedProofIsEmptyWithoutARoomSecret() {
        val proof = CompanionTransports.signedProof(RelayJoin.Role.PHONE, challenge, roomName, origin, null)
        assertNull(proof.signature)
        assertNull(proof.ticket)
        assertEquals("{}", RelayAdmission.encodeProof(proof))
    }

    @Test
    fun signedProofVerifiesAgainstTheRegisteredVerifierOnly() {
        val proof = CompanionTransports.signedProof(RelayJoin.Role.MAC, challenge, roomName, origin, secret)
        val verifier = RelayJoin.verifier(secret)
        val transcript = RelayJoin.transcript(RelayJoin.Role.MAC, challenge.nonce, roomName, origin)
        assertTrue(RelayJoin.verify(proof.signature!!, transcript, verifier))
        // A different secret, or any tampered field, fails.
        assertFalse(RelayJoin.verify(proof.signature!!, transcript, RelayJoin.verifier(ByteArray(32) { 2 })))
        for (tampered in listOf(
            RelayJoin.transcript(RelayJoin.Role.PHONE, challenge.nonce, roomName, origin),
            RelayJoin.transcript(RelayJoin.Role.MAC, ByteArray(32), roomName, origin),
            RelayJoin.transcript(RelayJoin.Role.MAC, challenge.nonce, "00$roomName".take(64), origin),
            RelayJoin.transcript(RelayJoin.Role.MAC, challenge.nonce, roomName, "https://evil.example.com"),
        )) {
            assertFalse(RelayJoin.verify(proof.signature!!, tampered, verifier))
        }
    }

    @Test
    fun admissionProofPrefersASignatureThenATicketThenNothing() {
        val signed = CompanionTransports.admissionProof(RelayJoin.Role.PHONE, challenge, roomName, origin, secret, "t")
        assertTrue(signed.signature != null && signed.ticket == null)
        val ticket = CompanionTransports.admissionProof(RelayJoin.Role.PHONE, challenge, roomName, origin, null, "t")
        assertEquals("t", ticket.ticket)
        assertNull(ticket.signature)
        val empty = CompanionTransports.admissionProof(RelayJoin.Role.PHONE, challenge, roomName, origin, null, null)
        assertEquals("{}", RelayAdmission.encodeProof(empty))
    }

    // Connector choice

    @Test
    fun theConnectorMatchesTheCode() {
        assertEquals("relay", CompanionTransports.connector(PairingCode(macKey, pid, relayOrigin = origin)).transportName)
        assertEquals(
            "relay-resolved",
            CompanionTransports.connector(PairingCode(macKey, pid, resolverURL = "https://resolver.example.com/m.json")).transportName,
        )
        assertEquals("none", CompanionTransports.connector(PairingCode(macKey, pid)).transportName)
    }

    @Test
    fun aCodeWithNoRelayFailsFast() = runTest {
        try {
            CompanionTransports.connector(PairingCode(macKey, pid)).connect(PairingRendezvous(pid), 10_000)
            fail("expected ConnectionFailed")
        } catch (_: TransportException.ConnectionFailed) {
        }
    }

    // Resolved connect

    private val resolvedCode = PairingCode(macKey, pid, resolverURL = "https://resolver.example.com/shardmap.json")

    private class StubResolver(
        private val result: suspend () -> String,
        private val soFar: ShardMapFetchError? = null,
        private val sources: List<String> = emptyList(),
    ) : ShardHostResolving {
        override suspend fun relayOrigin(code: PairingCode, forceFresh: Boolean): String = result()

        override suspend fun failureSoFar(): ShardMapFetchError? = soFar

        override fun mapSourceURLs(): List<String> = sources
    }

    private suspend fun resolvedFailure(resolver: ShardHostResolving, timeoutMillis: Long = 10_000): Throwable =
        try {
            CompanionTransports.connector(resolvedCode, shardResolver = resolver).connect(PairingRendezvous(pid), timeoutMillis)
            fail("expected a failure")
            throw AssertionError()
        } catch (e: TransportException) {
            e
        }

    @Test
    fun aResolvedConnectJoinsTheResolvedHostAndSignsForIt() = runTest {
        val ws = ScriptedWebSocket(listOf(challengeReply(challenge.nonce), okReply("tok")))
        val factory = SingleSocketFactory(ws)
        val connector = CompanionTransports.connector(
            resolvedCode,
            webSocketFactory = factory,
            roomSecret = { secret },
            shardResolver = StubResolver({ "https://relay7.example.com" }),
        )
        val transport = connector.connect(PairingRendezvous(pid), 10_000)
        assertEquals("tok", transport.registrationToken)
        assertEquals("wss://relay7.example.com/", factory.url)
        assertEquals(roomName, factory.headers!![RelayHttp.ROOM_HEADER])
        ws.sent.receive() // Hello
        val proof = Json.parseToJsonElement((ws.sent.receive() as RelayWebSocketMessage.Text).text).jsonObject
        val signature = proof["sig"]!!.jsonPrimitive.content.base64ToBytesOrNull()!!
        // The resolved origin is what the transcript binds.
        val transcript = RelayJoin.transcript(RelayJoin.Role.PHONE, challenge.nonce, roomName, "https://relay7.example.com")
        assertTrue(RelayJoin.verify(signature, transcript, RelayJoin.verifier(secret)))
        transport.close()
    }

    @Test
    fun aFailedMapFetchIsShardMapUnavailableWithEveryReason() = runTest {
        val fetchError = ShardMapFetchError(
            listOf(ShardMapFetchError.Attempt("https://resolver.example.com/shardmap.json", UnknownHostException("x"))),
        )
        val error = resolvedFailure(StubResolver({ throw fetchError })) as TransportException.ShardMapUnavailable
        assertEquals(fetchError.summary, error.summary)
        assertEquals(fetchError.details, error.details)
        assertTrue(error.summary.endsWith("Try another network or a VPN."))
    }

    @Test
    fun aHangingMapFetchNamesTheSourcesWithinTheTimeout() = runTest {
        val sources = listOf("https://resolver.iterm2.com/shardmap.json", ShardMapMirrors.GITHUB_PAGES_URL)
        val error = resolvedFailure(StubResolver({ awaitCancellation() }, sources = sources)) as TransportException.ShardMapUnavailable
        assertEquals(
            "Couldn’t get the list of relay servers from resolver.iterm2.com or from its mirror gnachman.github.io " +
                "within 10 seconds. Try another network or a VPN.",
            error.summary,
        )
    }

    @Test
    fun aHangingFetchWithUnknownSourcesNamesTheCodesResolver() = runTest {
        val error = resolvedFailure(StubResolver({ awaitCancellation() })) as TransportException.ShardMapUnavailable
        assertTrue(error.summary, error.summary.contains("resolver.example.com"))
    }

    @Test
    fun aTimeoutKeepsWhatAlreadyWentWrong() = runTest {
        val soFar = ShardMapFetchError(
            listOf(
                ShardMapFetchError.Attempt("https://resolver.example.com/shardmap.json", UnknownHostException("x"), 1.0),
                ShardMapFetchError.Attempt("https://mirror.example.com/m.json", ShardMapLoaderException.CutShort(), 9.0, isMirror = true),
            ),
        )
        val error = resolvedFailure(StubResolver({ awaitCancellation() }, soFar = soFar)) as TransportException.ShardMapUnavailable
        assertEquals(soFar.summary, error.summary)
        assertTrue(error.summary.contains("its address couldn’t be looked up"))
    }

    @Test
    fun otherResolveErrorsPassThrough() = runTest {
        val error = resolvedFailure(StubResolver({ throw TransportException.ConnectionFailed("no host") }))
        assertEquals("no host", (error as TransportException.ConnectionFailed).reason)
    }

    // ShardMapFetchError wording

    @Test
    fun fetchErrorWordingNamesEachHostAndAdvisesOnlyForNetworkFailures() {
        val network = ShardMapFetchError(
            listOf(ShardMapFetchError.Attempt("https://a.example/m.json", SocketTimeoutException("timed out"), 15.4)),
        )
        assertEquals(
            "Couldn’t get the list of relay servers from a.example because it didn’t respond within 15 seconds. " +
                "Try another network or a VPN.",
            network.summary,
        )
        assertTrue(network.details.startsWith("a.example: No response after 15 seconds."))
        assertEquals(network.summary, network.message)

        val server = ShardMapFetchError(
            listOf(ShardMapFetchError.Attempt("https://a.example/m.json", ShardMapLoaderException.HttpStatus(404))),
        )
        assertFalse(server.isNetworkFailure)
        assertFalse(server.summary.contains("VPN"))

        // An outdated copy decides nothing; the other source's failure does.
        val mixed = ShardMapFetchError(
            listOf(
                ShardMapFetchError.Attempt("https://a.example/m.json", java.net.ConnectException("refused")),
                ShardMapFetchError.Attempt("https://b.example/m.json", ShardMapLoaderException.OutdatedMap(3, 5), isMirror = true),
            ),
        )
        assertTrue(mixed.isNetworkFailure)
        assertTrue(mixed.details.contains("version 3; this device has already seen version 5"))

        val mirrorAlone = ShardMapFetchError(
            listOf(ShardMapFetchError.Attempt("https://b.example/m.json", SocketTimeoutException("t"), isMirror = true)),
        )
        assertTrue(mirrorAlone.summary.contains("from the mirror b.example"))
        assertEquals("1 second", ShardMapFetchError.seconds(0.2))
        assertEquals("3 seconds", ShardMapFetchError.seconds(2.6))
    }
}
