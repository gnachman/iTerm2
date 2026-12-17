package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.CompanionLog
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ClosedReceiveChannelException
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import java.util.concurrent.TimeUnit

/** A WebSocket frame: text (the admission handshake) or binary (Noise frames). */
sealed class RelayWebSocketMessage {
    class Text(val text: String) : RelayWebSocketMessage()

    class Binary(val bytes: ByteArray) : RelayWebSocketMessage()
}

/**
 * The minimal WebSocket the relay transport needs, behind an interface so tests
 * (and anything else) can supply the socket. Mirrors RelayWebSocket.swift.
 */
interface RelayWebSocket {
    /** Opens the connection. Called once, before the first send or receive. */
    fun resume()

    /** Sends one message. Throws [TransportException] once the socket is gone. */
    suspend fun send(message: RelayWebSocketMessage)

    /** Awaits the next message. Throws [TransportException] once the socket is gone. */
    suspend fun receive(): RelayWebSocketMessage

    /** One keepalive check; returns false once the socket is gone. */
    suspend fun sendPing(): Boolean

    /** Closes the socket (going away). Idempotent. */
    fun cancel()
}

/** Opens a [RelayWebSocket]. [timeoutMillis] bounds the initial connect (null for the default). */
fun interface RelayWebSocketFactory {
    fun makeWebSocket(url: String, headers: Map<String, String>, timeoutMillis: Long?): RelayWebSocket
}

/**
 * The OkHttp-backed factory.
 *
 * Headers: the room goes in `x-relay-room` and the fixed [CompanionUserAgent]
 * replaces OkHttp's default. The relay's entry Worker REJECTS (403) any request
 * that carries an `Origin` header, because browsers attach one and native
 * clients do not. OkHttp, like URLSession, never adds one, and this factory
 * drops any `Origin` a caller passes so a WebSocket upgrade can never trip that
 * check.
 *
 * Keepalive: OkHttp has no public “send one ping and tell me about the pong”
 * call, so the pinging itself is OkHttp's [OkHttpClient.Builder.pingInterval]:
 * every interval it pings, and if the previous ping's pong has not come back by
 * then it fails the socket. That failure ends [receive], and [sendPing] reports
 * the socket gone so the [RelayKeepalive] loop fires its death handler too. The
 * effective pong deadline is therefore one interval (15 seconds) rather than
 * the iOS client's 10-second ping timeout.
 */
class OkHttpRelayWebSocketFactory(
    private val client: OkHttpClient = RelayHttp.client,
    private val pingIntervalMillis: Long = RelayKeepalive.DEFAULT_INTERVAL_MILLIS,
    private val maxBacklog: Int = OkHttpRelayWebSocket.MAX_BACKLOG,
) : RelayWebSocketFactory {
    override fun makeWebSocket(url: String, headers: Map<String, String>, timeoutMillis: Long?): RelayWebSocket {
        val builder = client.newBuilder()
            .pingInterval(pingIntervalMillis, TimeUnit.MILLISECONDS)
            // Liveness after the upgrade comes from pings, never a read timeout:
            // a parked socket may sit silent for hours.
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .callTimeout(0, TimeUnit.MILLISECONDS)
        if (timeoutMillis != null) {
            builder.connectTimeout(timeoutMillis, TimeUnit.MILLISECONDS)
        }
        val request = Request.Builder().url(url)
        for ((name, value) in headers) {
            if (name.equals("Origin", ignoreCase = true)) {
                CompanionLog.log { "Relay WS: dropping an Origin header (the relay rejects any request that has one)" }
                continue
            }
            request.header(name, value)
        }
        request.header("User-Agent", CompanionUserAgent.VALUE)
        return OkHttpRelayWebSocket(builder.build(), request.build(), maxBacklog)
    }
}

/**
 * One OkHttp WebSocket adapted to the suspend [RelayWebSocket] interface.
 *
 * Inbound messages go to a bounded backlog. The relay is untrusted, so a
 * message over [MAX_MESSAGE_BYTES] (iOS's URLSessionWebSocketTask limit) or a
 * backlog over [MAX_BACKLOG] messages ends the socket rather than growing
 * memory without bound. OkHttp buffers a whole message before delivering it and
 * has no size limit of its own, so one huge message is still read in full
 * before it is rejected. When the socket ends (a close
 * frame, a failure, or [cancel]) the first reason is recorded and the channel is
 * closed, so receivers drain anything already delivered and then get that
 * reason. Close codes are mapped through [RelaySignal]: 4421 or the `reshard`
 * sentinel becomes [TransportException.ReResolve], 1008 “daily quota” becomes
 * [TransportException.QuotaExceeded], 1000 “displaced” becomes
 * [TransportException.Displaced], and an upgrade the relay refused with HTTP
 * 421 becomes [TransportException.ReResolve]. Every other end is
 * [TransportException.Closed] (or [TransportException.ConnectionFailed] when the
 * socket never opened).
 */
internal class OkHttpRelayWebSocket(
    private val client: OkHttpClient,
    private val request: Request,
    maxBacklog: Int = MAX_BACKLOG,
) : RelayWebSocket {
    private val lock = Any()
    private var socket: WebSocket? = null
    private var cancelled = false
    private var failure: TransportException? = null

    // Completes with null once open, or with the failure. A value rather than an
    // exceptional completion, so the exception thrown is the original instance.
    private val opened = CompletableDeferred<TransportException?>()
    private val incoming = Channel<RelayWebSocketMessage>(maxBacklog)
    private val lifecycle = RelaySocketLifecycle()

    private val listener = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            opened.complete(null)
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            // Each UTF-16 unit is at least one UTF-8 byte, so this never undercounts by much
            // for the relay's ASCII control JSON.
            deliver(webSocket, text.length) { RelayWebSocketMessage.Text(text) }
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            deliver(webSocket, bytes.size) { RelayWebSocketMessage.Binary(bytes.toByteArray()) }
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            CompanionLog.log { "Relay WS closing: closeCode=$code reason=${reason.ifEmpty { "-" }} ${lifecycle.summary()}" }
            fail(mapClose(code, reason))
            // Answer the peer's close frame so the closing handshake completes.
            webSocket.close(1000, null)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            fail(mapClose(code, reason))
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            val status = response?.code
            CompanionLog.log {
                "Relay WS failed: http=${status ?: "-"} error=${t.javaClass.simpleName} ${t.message} ${lifecycle.summary()}"
            }
            val mapped = if (status != null && status >= 400) {
                RelaySignal.forHttpStatus(status, response.header(RelayHttp.OWNER_HEADER)).transportException()
                    ?: TransportException.ConnectionFailed("The relay refused the connection (HTTP $status)")
            } else if (!opened.isCompleted) {
                TransportException.ConnectionFailed("Couldn’t connect to the relay: ${t.message ?: t.javaClass.simpleName}")
            } else {
                TransportException.Closed()
            }
            response?.close()
            fail(mapped)
        }
    }

    private inline fun deliver(webSocket: WebSocket, size: Int, message: () -> RelayWebSocketMessage) {
        lifecycle.noteData()
        val error = when {
            size > MAX_MESSAGE_BYTES -> "The relay sent a $size-byte message, over the $MAX_MESSAGE_BYTES-byte limit"
            incoming.trySend(message()).isSuccess -> return
            else -> "Inbound relay messages backed up past the limit"
        }
        CompanionLog.log { "Relay WS: $error; closing" }
        fail(TransportException.ConnectionFailed(error))
        webSocket.cancel()
    }

    private fun mapClose(code: Int, reason: String): TransportException =
        RelaySignal.forWebSocketClose(code, reason).transportException() ?: TransportException.Closed()

    /** Records the first reason the socket ended and wakes every waiter. */
    private fun fail(error: TransportException) {
        synchronized(lock) {
            if (failure == null) failure = error
        }
        opened.complete(currentFailure())
        incoming.close()
    }

    private fun currentFailure(): TransportException = synchronized(lock) { failure } ?: TransportException.Closed()

    override fun resume() {
        synchronized(lock) {
            if (socket != null || cancelled) return
            socket = client.newWebSocket(request, listener)
        }
    }

    override suspend fun send(message: RelayWebSocketMessage) {
        opened.await()?.let { throw it }
        val ws = synchronized(lock) { socket } ?: throw currentFailure()
        val accepted = when (message) {
            is RelayWebSocketMessage.Text -> ws.send(message.text)
            is RelayWebSocketMessage.Binary -> ws.send(message.bytes.toByteString())
        }
        if (!accepted) {
            // OkHttp refuses a send once the socket is closing or failed.
            throw currentFailure()
        }
        lifecycle.noteData()
    }

    override suspend fun receive(): RelayWebSocketMessage =
        try {
            incoming.receive()
        } catch (_: ClosedReceiveChannelException) {
            throw currentFailure()
        }

    override suspend fun sendPing(): Boolean {
        val alive = synchronized(lock) { failure == null && !cancelled && socket != null }
        if (alive) lifecycle.notePingOk()
        return alive
    }

    override fun cancel() {
        val ws = synchronized(lock) {
            if (cancelled) return
            cancelled = true
            socket
        }
        // Going away (1001), as URLSessionWebSocketTask.cancel does, so the relay
        // frees the slot promptly. OkHttp cancels outright if the peer never
        // answers the close.
        CompanionLog.log { "Relay WS cancel() (goingAway/1001)" }
        if (ws != null && !ws.close(1001, null)) {
            ws.cancel()
        }
        fail(TransportException.Closed())
    }

    companion object {
        /** URLSessionWebSocketTask's default maximumMessageSize, which bounds iOS the same way. */
        const val MAX_MESSAGE_BYTES = 1 shl 20

        /** Inbound messages held for a slow reader before the socket is dropped. */
        const val MAX_BACKLOG = 1024
    }
}
