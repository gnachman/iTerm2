package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.toBase64
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Bounds a test that does real (loopback) I/O, so a regression fails instead
 * of hanging the suite. Generous: it never decides a passing run, it only
 * catches a deadlock.
 */
fun blockingTest(body: suspend CoroutineScope.() -> Unit) = runBlocking { withTimeout(60_000) { body() } }

/** The server half of a relay WebSocket in MockWebServer: records what the client sends. */
class FakeRelaySocket : WebSocketListener() {
    val opened = CompletableDeferred<WebSocket>()
    val fromClient = Channel<RelayWebSocketMessage>(Channel.UNLIMITED)

    /** The close code and reason the client sent, or -1 on a failure. */
    val clientClose = CompletableDeferred<Pair<Int, String>>()

    override fun onOpen(webSocket: WebSocket, response: Response) {
        opened.complete(webSocket)
    }

    override fun onMessage(webSocket: WebSocket, text: String) {
        fromClient.trySend(RelayWebSocketMessage.Text(text))
    }

    override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
        fromClient.trySend(RelayWebSocketMessage.Binary(bytes.toByteArray()))
    }

    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
        clientClose.complete(code to reason)
        webSocket.close(1000, null)
    }

    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
        clientClose.complete(-1 to (t.message ?: ""))
    }

    suspend fun nextText(): String = (fromClient.receive() as RelayWebSocketMessage.Text).text

    suspend fun nextJson(): JsonObject = Json.parseToJsonElement(nextText()).jsonObject

    /**
     * Plays the relay's side of admission: reads Hello, sends a challenge,
     * reads the Proof, sends [result]. Returns Hello, Proof, and the nonce.
     */
    suspend fun admit(result: String, nonce: ByteArray = ByteArray(32) { it.toByte() }): Admission {
        val ws = opened.await()
        val hello = nextJson()
        ws.send("""{"nonce":"${nonce.toBase64()}"}""")
        val proof = nextJson()
        ws.send(result)
        return Admission(hello, proof, nonce, ws)
    }

    class Admission(val hello: JsonObject, val proof: JsonObject, val nonce: ByteArray, val socket: WebSocket)
}

fun MockWebServer.enqueueRelaySocket(): FakeRelaySocket {
    val socket = FakeRelaySocket()
    enqueue(MockResponse.Builder().webSocketUpgrade(socket).build())
    return socket
}

/** The http:// origin of a MockWebServer, as a relay origin. */
val MockWebServer.origin: String
    get() = url("/").toString().removeSuffix("/")

/**
 * A scripted [RelayWebSocket]: admission replies are served in order, then
 * receive() parks until [deliver] or [cancel]. Knobs model a half-open socket.
 */
class ScriptedWebSocket(
    replies: List<RelayWebSocketMessage> = emptyList(),
    /** When true, cancel() does NOT unblock a parked receive (a half-open socket). */
    private val ignoresCancel: Boolean = false,
    /** What sendPing() returns; null makes it hang forever, ignoring cancellation. */
    @Volatile var pingResult: Boolean? = true,
) : RelayWebSocket {
    private val scripted = ArrayDeque(replies)
    private val inbox = Channel<RelayWebSocketMessage>(Channel.UNLIMITED)
    private val cancelSignal = CompletableDeferred<Unit>()
    private val pingRelease = CompletableDeferred<Unit>()
    val sent = Channel<RelayWebSocketMessage>(Channel.UNLIMITED)
    val cancelCount = AtomicInteger()
    val resumed = AtomicBoolean()
    val pingCount = AtomicInteger()

    val wasCancelled: Boolean
        get() = cancelCount.get() > 0

    /** Test cleanup: lets hung pings return (false), so nothing outlives the test. */
    fun releaseHungPings() {
        pingRelease.complete(Unit)
    }

    fun deliver(message: RelayWebSocketMessage) {
        inbox.trySend(message)
    }

    override fun resume() {
        resumed.set(true)
    }

    override suspend fun send(message: RelayWebSocketMessage) {
        if (cancelSignal.isCompleted && !ignoresCancel) throw TransportException.Closed()
        sent.trySend(message)
    }

    override suspend fun receive(): RelayWebSocketMessage {
        synchronized(scripted) { scripted.removeFirstOrNull() }?.let { return it }
        if (ignoresCancel) {
            // Parks until a message arrives; cancel() and coroutine cancellation are ignored.
            return kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { inbox.receive() }
        }
        return kotlinx.coroutines.selects.select {
            inbox.onReceive { it }
            cancelSignal.onAwait { throw TransportException.Closed() }
        }
    }

    override suspend fun sendPing(): Boolean {
        pingCount.incrementAndGet()
        val result = pingResult
        if (result == null) {
            kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { pingRelease.await() }
        }
        return result ?: false
    }

    override fun cancel() {
        cancelCount.incrementAndGet()
        cancelSignal.complete(Unit)
    }
}

/** A [RelayWebSocketFactory] that hands out one prepared socket and records the request. */
class SingleSocketFactory(private val socket: RelayWebSocket) : RelayWebSocketFactory {
    @Volatile var url: String? = null

    @Volatile var headers: Map<String, String>? = null

    override fun makeWebSocket(url: String, headers: Map<String, String>, timeoutMillis: Long?): RelayWebSocket {
        this.url = url
        this.headers = headers
        return socket
    }
}

fun challengeReply(nonce: ByteArray = ByteArray(32) { 7 }) =
    RelayWebSocketMessage.Text("""{"nonce":"${nonce.toBase64()}"}""")

fun okReply(token: String? = null) =
    RelayWebSocketMessage.Text(if (token != null) """{"ok":true,"registrationToken":"$token"}""" else """{"ok":true}""")
