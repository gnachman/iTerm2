package com.googlecode.iterm2.companion.wire

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.util.UUID

/** The Swift decoders' forward-compatibility and leniency rules, and the builder API. */
class WireBehaviorTest {
    private fun host(json: String) = WireCoding.decodeHost(json.encodeToByteArray())
    private fun client(json: String) = WireCoding.decodeClient(json.encodeToByteArray())

    private fun assertThrows(what: String, block: () -> Unit) {
        try {
            block()
        } catch (_: SerializationException) {
            return
        }
        fail("$what should have thrown")
    }

    private val messageJSON =
        """{"chatID":"c","author":"agent","sentDate":1700000000250,"uniqueID":"11111111-2222-3333-4444-555555555555","content":%s}"""

    private fun delivery(content: String) =
        host("""{"payload":{"delivery":{"chatID":"c","partial":false,"message":${messageJSON.format(content)}}}}""")
            .payload as HostMessage.Delivery

    @Test
    fun unknownHostMessageDecodesToUnsupportedKeepingRequestID() {
        val env = host("""{"requestID":42,"payload":{"brandNewEvent":{"x":1}}}""")
        assertEquals(42uL, env.requestID)
        assertEquals(HostMessage.Unsupported, env.payload)
    }

    @Test
    fun unknownClientMessageDecodesToUnsupported() {
        val env = client("""{"requestID":7,"payload":{"someFutureMessage":{}}}""")
        assertEquals(7uL, env.requestID)
        assertEquals(ClientMessage.Unsupported, env.payload)
    }

    @Test
    fun unsupportedRoundTrips() {
        assertEquals(HostMessage.Unsupported, host("""{"payload":{"unsupported":{}}}""").payload)
    }

    @Test
    fun malformedKnownCaseThrows() {
        // hello is known, so a body missing a required field is an error, not Unsupported.
        assertThrows("hello without minimumPeer") { host("""{"requestID":1,"payload":{"hello":{"revision":17}}}""") }
        // A known delivery whose message is corrupt (missing sentDate).
        assertThrows("delivery with a corrupt message") {
            host("""{"payload":{"delivery":{"chatID":"c","partial":false,"message":{"chatID":"c","author":"agent","uniqueID":"11111111-2222-3333-4444-555555555555","content":{"markdown":{"_0":"x"}}}}}}""")
        }
        // A known content case with a malformed body.
        assertThrows("markdown content without _0") { delivery("""{"markdown":{}}""") }
        // A nested raw-value enum with an unknown value is not forward compatible.
        assertThrows("unknown special key") {
            client("""{"payload":{"sendKey":{"sessionGuid":"s","event":{"key":{"special":{"_0":"f13"}},"modifiers":{"control":false,"shift":false,"leftOption":false,"rightOption":false}}}}}""")
        }
        assertThrows("missing payload") { host("""{"requestID":1}""") }
        assertThrows("two discriminators") { host("""{"payload":{"pong":{},"unpaired":{}}}""") }
        assertThrows("not JSON") { WireCoding.decodeHost(byteArrayOf(1, 2, 3)) }
    }

    @Test
    fun unknownContentDecodesToUnsupportedContent() {
        assertEquals(Message.Content.Unsupported, delivery("""{"hologram":{"_0":"x"}}""").message.content)
    }

    @Test
    fun unknownClientLocalActionDecodesToUnsupportedContent() {
        val message = delivery("""{"clientLocal":{"_0":{"action":{"teleport":{}}}}}""").message
        assertEquals(Message.Content.Unsupported, message.content)
        // A known action still decodes.
        val known = delivery("""{"clientLocal":{"_0":{"action":{"notice":{"_0":"hi"}}}}}""").message.content
        assertEquals(Message.Content.ClientLocal(ClientLocal(ClientLocal.Action.Notice("hi"))), known)
    }

    @Test
    fun unknownTurnEventDecodesToUnknownFuture() {
        val payload = host("""{"payload":{"turnLifecycle":{"event":"paused","chatID":"c"}}}""").payload
        assertEquals(HostMessage.TurnLifecycle(TurnEvent.UNKNOWN_FUTURE, "c"), payload)
    }

    @Test
    fun syncItemsDecodeLeniently() {
        val payload = host(
            """{"payload":{"syncSince":{"items":[{"message":{"bad":1}},{"future":{}},{"alert":{"alertID":"11111111-2222-3333-4444-555555555555","threadKey":"t","title":"T","body":"B","seq":3}}],"maxMessageSeq":1,"maxAlertSeq":3,"messageReset":false,"alertReset":false,"truncated":false}}}""",
        ).payload as HostMessage.SyncSince
        assertEquals(CompanionSyncItem.Unsupported, payload.items[0])
        assertEquals(CompanionSyncItem.Unsupported, payload.items[1])
        assertTrue(payload.items[2] is CompanionSyncItem.Alert)
    }

    @Test
    fun lenientStructsUseSwiftDefaults() {
        val config = (host(
            """{"payload":{"streamConfig":{"_0":{"streamID":1,"generationId":2,"codecExtradata":"AQ==","pixelWidth":10,"pixelHeight":20,"scale":2,"columns":3,"rows":4}}}}""",
        ).payload as HostMessage.StreamConfig).config
        assertEquals(0L, config.firstAbsLine)
        assertEquals(false, config.altScreen)
        assertNull(config.canResize)

        val status = (host("""{"payload":{"macStatusChanged":{"status":{"modalAlerts":[{"id":"a","buttons":[{"title":"OK"}],"inputs":[{"id":"i"}]}]}}}}""")
            .payload as HostMessage.MacStatusChanged).status
        val alert = status.modalAlerts.single()
        assertEquals(true, alert.isAppModal)
        assertEquals(true, alert.buttons.single().offered)
        assertEquals(CompanionModalAlert.Input.TEXT_KIND, alert.inputs.single().kind)
        assertEquals(false, status.mainBlocked)

        val summary = (host("""{"payload":{"chatsAndSessions":{"chats":[],"sessions":[{"guid":"g","name":"n","subtitle":"s"}]}}}""")
            .payload as HostMessage.ChatsAndSessions).sessions.single()
        assertEquals(false, summary.isBrowser)
    }

    @Test
    fun strictStructsRequireEveryKey() {
        // Chat is synthesized Codable: orchestrationEnabled has a Swift default but is still required.
        assertThrows("chat without orchestrationEnabled") {
            host("""{"payload":{"chatCreated":{"entry":{"chat":{"id":"c","title":"t","creationDate":0,"lastModifiedDate":0,"permissions":"","claimedScopes":[],"watchers":[]}}}}}""")
        }
    }

    @Test
    fun legacyLlmMessageDecodes() {
        val json = Json { ignoreUnknownKeys = true }
        fun decode(s: String) = WireCoding.decode(LlmMessage.serializer(), s)
        assertEquals(LlmBody.FunctionOutput("fn", "out", null), decode("""{"role":"function","content":"out","function_name":"fn"}""").body)
        assertEquals(LlmBody.FunctionCall(LlmFunctionCall(name = "x"), null), decode("""{"function_call":{"name":"x"}}""").body)
        assertEquals(LlmBody.Text("hi"), decode("""{"content":"hi"}""").body)
        val bare = decode("""{"responseID":"r"}""")
        assertEquals(LlmBody.Uninitialized, bare.body)
        assertNull(bare.role)
        assertNull(bare.responseID)
        // responseID decodes alongside a body but is never encoded.
        val withBody = decode("""{"responseID":"r","body":{"text":{"_0":"x"}}}""")
        assertEquals("r", withBody.responseID)
        assertEquals(json.parseToJsonElement("""{"role":"user","body":{"text":{"_0":"x"}}}"""),
            json.parseToJsonElement(WireCoding.encode(LlmMessage.serializer(), withBody.copy(role = LlmRole.USER))))
    }

    @Test
    fun permissionCategoryAcceptsLegacyNames() {
        val content = delivery("""{"setPermissions":{"_0":["View History","Type for You"]}}""").message.content
        assertEquals(
            Message.Content.SetPermissions(
                setOf(RemoteCommand.PermissionCategory.VIEW_CONTENTS, RemoteCommand.PermissionCategory.CONTROL_TERMINAL),
            ),
            content,
        )
    }

    @Test
    fun abortedTerminalCommand() {
        val aborted = TerminalCommand(command = "sleep", output = "", exitCode = null, url = "file:///tmp")
        val json = WireCoding.encode(TerminalCommand.serializer(), aborted)
        assertEquals(Json.parseToJsonElement("""{"command":"sleep","output":"","exitCode":0,"aborted":true,"url":"file:///tmp"}"""), Json.parseToJsonElement(json))
        assertNull(WireCoding.decode(TerminalCommand.serializer(), json).exitCode)
    }

    @Test
    fun builderApiProducesSwiftShapes() {
        fun encoded(requestID: ULong?, payload: ClientMessage) =
            Json.parseToJsonElement(WireCoding.encodeClient(ClientEnvelope(requestID, payload)).decodeToString())
        fun expect(json: String, requestID: ULong?, payload: ClientMessage) =
            assertJsonEquivalent(Json.parseToJsonElement(json), encoded(requestID, payload))

        expect("""{"requestID":1,"payload":{"hello":{"revision":17,"minimumPeer":11}}}""", 1uL, ClientMessage.Hello.current())
        expect("""{"requestID":2,"payload":{"listChatsAndSessions":{}}}""", 2uL, ClientMessage.ListChatsAndSessions)
        expect("""{"requestID":3,"payload":{"subscribe":{"chatID":"c"}}}""", 3uL, ClientMessage.Subscribe("c"))
        val id = UUID.fromString("a1b2c3d4-e5f6-4711-8899-aabbccddeeff")
        expect(
            """{"requestID":4,"payload":{"publish":{"toChatID":"c","partial":false,"message":{"chatID":"c","author":"user","sentDate":1700000000000,"uniqueID":"A1B2C3D4-E5F6-4711-8899-AABBCCDDEEFF","content":{"plainText":{"_0":"hi"}}}}}}""",
            4uL,
            ClientMessage.Publish(
                Message("c", Participant.USER, Message.Content.PlainText("hi"), WireDate.ofEpochMillis(1_700_000_000_000), id),
                toChatID = "c",
                partial = false,
            ),
        )
        expect(
            """{"requestID":5,"payload":{"startSessionStream":{"sessionGuid":"s","params":{"supportedCodecs":["hevc","h264"],"maxFrameRate":30}}}}""",
            5uL,
            ClientMessage.StartSessionStream(
                "s",
                CompanionStreamParams(listOf(CompanionStreamCodec.HEVC, CompanionStreamCodec.H264), maxFrameRate = 30.0),
            ),
        )
        expect(
            """{"payload":{"sendKey":{"sessionGuid":"s","event":{"key":{"special":{"_0":"escape"}},"modifiers":{"control":false,"shift":false,"leftOption":false,"rightOption":false}}}}}""",
            null,
            ClientMessage.SendKey("s", CompanionKeyEvent(CompanionKeyEvent.Key.Special(CompanionSpecialKey.ESCAPE))),
        )
    }

    @Test
    fun protocolVersionEvaluate() {
        assertEquals(CompanionProtocolVersion.Compatibility.COMPATIBLE, CompanionProtocolVersion.evaluate(17, 11))
        assertEquals(CompanionProtocolVersion.Compatibility.PEER_MUST_UPGRADE, CompanionProtocolVersion.evaluate(10, 5))
        assertEquals(CompanionProtocolVersion.Compatibility.SELF_MUST_UPGRADE, CompanionProtocolVersion.evaluate(30, 18))
        // Both out of range: upgrade this app.
        assertEquals(
            CompanionProtocolVersion.Compatibility.SELF_MUST_UPGRADE,
            CompanionProtocolVersion.evaluate(peerRevision = 5, peerMinimumPeer = 20, localRevision = 17, localMinimumPeer = 11),
        )
    }
}
