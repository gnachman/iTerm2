package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.base64ToBytesOrNull
import com.googlecode.iterm2.companion.core.pairing.RelayJoin
import com.googlecode.iterm2.companion.core.toBase64
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

/** /register, /delete, the attestation probe, and the shard-map GET against MockWebServer. */
class RelayHttpTest {
    private lateinit var server: MockWebServer
    private val roomName = "ab".repeat(32)
    private val roomSecret = ByteArray(32) { 5 }

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.close()
    }

    private fun reply(status: Int, body: String) {
        server.enqueue(MockResponse.Builder().code(status).body(body).build())
    }

    private fun bodyJson(request: RecordedRequest) =
        Json.parseToJsonElement(request.body!!.utf8()).jsonObject

    private suspend fun register(): RelayVerifierRegistration.Outcome =
        RelayVerifierRegistration.register(roomSecret, "tok-1", server.origin, roomName)

    // /register

    @Test
    fun registerPostsTheTokenAndVerifier() = blockingTest {
        reply(200, """{"ok":true}""")
        assertEquals(RelayVerifierRegistration.Outcome.Registered, register())
        val request = server.takeRequest(5, TimeUnit.SECONDS)!!
        assertEquals("POST", request.method)
        assertEquals("/register", request.url.encodedPath)
        assertEquals(roomName, request.headers[RelayHttp.ROOM_HEADER])
        assertEquals(CompanionUserAgent.VALUE, request.headers["User-Agent"])
        assertNull(request.headers["Origin"])
        assertTrue(request.headers["Content-Type"]!!.startsWith("application/json"))
        val body = bodyJson(request)
        // Open mode: just the token and verifier, no challenge or assertion.
        assertEquals(setOf("registrationToken", "verifier"), body.keys)
        assertEquals("tok-1", body["registrationToken"]!!.jsonPrimitive.content)
        assertEquals(RelayJoin.verifier(roomSecret).toBase64(), body["verifier"]!!.jsonPrimitive.content)
    }

    @Test
    fun registerTreatsAlreadyRegisteredAsDone() = blockingTest {
        reply(403, """{"ok":false,"error":"already registered"}""")
        val outcome = register()
        assertEquals(RelayVerifierRegistration.Outcome.AlreadyRegistered, outcome)
        assertTrue(outcome.isRegistered)
    }

    @Test
    fun registerReportsAStaleMap() = blockingTest {
        reply(421, "")
        val outcome = register()
        assertEquals(RelayVerifierRegistration.Outcome.StaleMap, outcome)
        assertFalse(outcome.isRegistered)
    }

    @Test
    fun registerReportsOtherRejectionsAsFailures() = blockingTest {
        reply(403, """{"ok":false,"error":"bad token"}""")
        val outcome = register() as RelayVerifierRegistration.Outcome.Failed
        assertEquals(403, outcome.status)
        assertEquals("bad token", outcome.message)
        assertFalse(outcome.isRegistered)
    }


    @Test
    fun registerReportsAnUnreachableRelayAsAFailure() = blockingTest {
        val origin = server.origin
        server.close()
        val outcome = RelayVerifierRegistration.register(roomSecret, "tok", origin, roomName)
        assertNull((outcome as RelayVerifierRegistration.Outcome.Failed).status)
    }

    // /delete

    /** A relay that checks the delete signature the way room.js does. */
    private fun deletingRelay(establishedVerifier: ByteArray?, onDelete: (RecordedRequest) -> Unit = {}) {
        val challenge = ByteArray(32) { 3 }.toBase64()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse =
                when (request.url.encodedPath) {
                    "/attest/challenge" -> MockResponse.Builder().code(200).body("""{"ok":true,"challenge":"$challenge"}""").build()
                    "/delete" -> {
                        onDelete(request)
                        val body = bodyJson(request)
                        val signature = body["signature"]!!.jsonPrimitive.content.base64ToBytesOrNull()!!
                        val transcript = RelayJoin.deleteTranscript(
                            challenge.base64ToBytesOrNull()!!,
                            request.headers[RelayHttp.ROOM_HEADER]!!,
                            server.origin,
                        )
                        when {
                            establishedVerifier == null ->
                                MockResponse.Builder().code(403).body("""{"ok":false,"error":"not established"}""").build()
                            body["challenge"]!!.jsonPrimitive.content != challenge ||
                                !RelayJoin.verify(signature, transcript, establishedVerifier) ->
                                MockResponse.Builder().code(403).body("""{"ok":false,"error":"bad signature"}""").build()
                            else -> MockResponse.Builder().code(200).body("""{"ok":true}""").build()
                        }
                    }
                    else -> MockResponse.Builder().code(501).build()
                }
        }
    }

    @Test
    fun deleteRoomSignsTheTranscript() = blockingTest {
        deletingRelay(RelayJoin.verifier(roomSecret))
        assertTrue(RelayRoomDeleter(server.origin).deleteRoom(roomName, roomSecret))
        assertEquals(2, server.requestCount)
    }

    @Test
    fun deleteRoomTreatsAnAlreadyGoneRoomAsSuccess() = blockingTest {
        deletingRelay(null)
        assertTrue(RelayRoomDeleter(server.origin).deleteRoom(roomName, roomSecret))
    }

    @Test
    fun deleteRoomWithTheWrongSecretIsRejected() = blockingTest {
        deletingRelay(RelayJoin.verifier(ByteArray(32) { 9 }))
        try {
            RelayRoomDeleter(server.origin).deleteRoom(roomName, roomSecret)
            fail("expected a rejection")
        } catch (e: RelayHttpException.Http) {
            assertEquals(403, e.status)
            assertEquals("bad signature", e.error)
        }
    }

    @Test
    fun deleteRoomStaleMapIsReResolve() = blockingTest {
        reply(421, "")
        try {
            RelayRoomDeleter(server.origin).deleteRoom(roomName, roomSecret)
            fail("expected ReResolve")
        } catch (_: TransportException.ReResolve) {
        }
    }

    // Attestation probe

    @Test
    fun probeRecognizesAnOpenModeRelay() = blockingTest {
        reply(400, """{"ok":false,"error":"attestation disabled"}""")
        assertEquals(RelayAttestationSupport.Mode.OPEN, RelayAttestationSupport.probe(OkHttpRelayHttpClient(server.origin), roomName))
        val request = server.takeRequest(5, TimeUnit.SECONDS)!!
        assertEquals("/attest", request.url.encodedPath)
        assertEquals(0L, request.bodySize)
    }

    @Test
    fun probeRecognizesAnAttestedRelay() = blockingTest {
        reply(400, """{"ok":false,"error":"bad json"}""")
        assertEquals(
            RelayAttestationSupport.Mode.ATTESTATION_REQUIRED,
            RelayAttestationSupport.probe(OkHttpRelayHttpClient(server.origin), roomName),
        )
    }

    @Test
    fun probeStaleMapIsReResolve() = blockingTest {
        reply(421, "")
        try {
            RelayAttestationSupport.probe(OkHttpRelayHttpClient(server.origin), roomName)
            fail("expected ReResolve")
        } catch (_: TransportException.ReResolve) {
        }
    }

    // Shard-map GET

    @Test
    fun shardMapFetcherReturnsTheBodyOfTheVerbatimURL() = blockingTest {
        reply(200, "hello")
        val url = server.url("/some/path/shardmap.json").toString()
        assertEquals("hello", OkHttpShardMapFetcher().data(url).toString(Charsets.UTF_8))
        assertEquals("/some/path/shardmap.json", server.takeRequest(5, TimeUnit.SECONDS)!!.url.encodedPath)
    }

    @Test
    fun shardMapFetcherRefusesRedirects() = blockingTest {
        server.enqueue(MockResponse.Builder().code(302).addHeader("Location", server.url("/elsewhere")).build())
        reply(200, "should never be fetched")
        try {
            OkHttpShardMapFetcher().data(server.url("/shardmap.json").toString())
            fail("expected HttpStatus")
        } catch (e: ShardMapLoaderException.HttpStatus) {
            assertEquals(302, e.status)
        }
        assertEquals(1, server.requestCount)
    }

    @Test
    fun shardMapFetcherThrowsOnHttpErrors() = blockingTest {
        reply(503, "")
        try {
            OkHttpShardMapFetcher().data(server.url("/shardmap.json").toString())
            fail("expected HttpStatus")
        } catch (e: ShardMapLoaderException.HttpStatus) {
            assertEquals(503, e.status)
        }
    }
}
