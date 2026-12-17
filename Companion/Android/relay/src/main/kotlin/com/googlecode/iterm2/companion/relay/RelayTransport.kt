package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.transport.CompanionLog
import com.googlecode.iterm2.companion.core.transport.MessageTransport
import com.googlecode.iterm2.companion.core.transport.RelayAdmission
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.SerializationException

/** What both peers know about a pairing, independent of transport. Mirrors TransportConnector.swift. */
data class PairingRendezvous(
    val pairingID: String,
    val version: Int = PairingCode.DIRECT_VERSION,
)

/**
 * The phone side of connection establishment: produces a connected, admitted
 * relay transport for a pairing, or throws a [TransportException].
 * Mirrors TransportConnector in TransportConnector.swift.
 */
interface TransportConnector {
    /** Stable identifier for logging (“relay”, “relay-resolved”). */
    val transportName: String

    /**
     * Connects and runs admission. [timeoutMillis] bounds the whole attempt.
     * The returned transport carries the relay's one-time
     * [RelayTransport.registrationToken], if it minted one.
     */
    suspend fun connect(rendezvous: PairingRendezvous, timeoutMillis: Long): RelayTransport
}

/**
 * Builds a join proof for the relay's challenge. Given the challenge and the
 * room name; returns the proof to send.
 */
typealias RelayJoinProof = (challenge: RelayAdmission.Challenge, roomName: String) -> RelayAdmission.Proof

/**
 * One spliced relay connection, presented as a [MessageTransport]. Mirrors
 * RelayTransport.swift.
 *
 * Once admitted, every WebSocket message is one binary transport frame.
 * [receive] races the socket read against this transport's close signal, so a
 * [close], a keepalive-detected death, or the caller's cancellation unblocks it
 * even when the socket's own read would not return. Cancelling a coroutine
 * blocked in [receive] tears the transport down, as on iOS: the read it
 * abandoned might still consume a frame, so the connection cannot be reused.
 *
 * Errors: [TransportException.QuotaExceeded], [TransportException.Displaced],
 * and [TransportException.ReResolve] are preserved so the caller can pick the
 * right backoff (long, long, and re-resolve); every other end of the
 * connection is [TransportException.Closed]. A text frame after admission is
 * [TransportException.MalformedFrame].
 */
class RelayTransport internal constructor(
    private val ws: RelayWebSocket,
    firstFrame: ByteArray? = null,
    /**
     * The one-time token the relay minted at admission (phone role only). The
     * phone presents it to /register to register its verifier (see
     * [RelayVerifierRegistration]). The relay mints one on every phone admission.
     */
    val registrationToken: String? = null,
    private val keepalive: RelayKeepalive? = null,
) : MessageTransport {
    private val lock = Any()
    private var pendingFirstFrame: ByteArray? = firstFrame
    private var cancelled = false
    private val closeSignal = CompletableDeferred<Unit>()

    init {
        // A keepalive-detected death hard-closes this transport so a blocked
        // receive() unblocks and the owner reconnects.
        keepalive?.setOnDeath { cancelAndSignalClosed() }
    }

    override suspend fun send(frame: ByteArray) {
        // Once the connection is known gone, fail fast instead of feeding a dead socket.
        if (closeSignal.isCompleted) throw TransportException.Closed()
        try {
            ws.send(RelayWebSocketMessage.Binary(frame))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            signalClosed()
            throw preserved(e)
        }
    }

    override suspend fun receive(): ByteArray {
        synchronized(lock) {
            val buffered = pendingFirstFrame
            pendingFirstFrame = null
            buffered
        }?.let { return it }
        if (closeSignal.isCompleted) throw TransportException.Closed()

        // The read runs outside the caller's scope so a socket read that ignores
        // cancellation cannot hold this function after the close signal wins: it
        // is abandoned (and ends when the socket does). Its outcome is wrapped in
        // a Result so the exception rethrown is the original instance.
        val read = readScope.async(start = CoroutineStart.UNDISPATCHED) { runCatching { ws.receive() } }
        val outcome: Result<RelayWebSocketMessage>? = try {
            select {
                read.onAwait { it }
                closeSignal.onAwait { null }
            }
        } catch (e: CancellationException) {
            read.cancel()
            cancelAndSignalClosed()
            throw e
        }
        if (outcome == null) {
            read.cancel()
            throw TransportException.Closed()
        }
        val message = outcome.getOrElse { error ->
            signalClosed()
            throw preserved(error)
        }
        return when (message) {
            is RelayWebSocketMessage.Binary -> message.bytes
            is RelayWebSocketMessage.Text -> {
                // Post-admission frames are always binary; text is a protocol error.
                signalClosed()
                throw TransportException.MalformedFrame()
            }
        }
    }

    override suspend fun close() {
        cancelAndSignalClosed()
    }

    /** Returns once this connection is gone (closed, failed, or keepalive death). */
    internal suspend fun awaitClosed() {
        closeSignal.await()
    }

    internal val isClosed: Boolean
        get() = closeSignal.isCompleted

    /** Cancels the socket and marks the connection gone. Idempotent; safe from any thread. */
    internal fun cancelAndSignalClosed() {
        val shouldCancel = synchronized(lock) {
            if (cancelled) {
                false
            } else {
                cancelled = true
                true
            }
        }
        if (shouldCancel) ws.cancel()
        signalClosed()
    }

    private fun signalClosed() {
        if (closeSignal.complete(Unit)) {
            keepalive?.stop()
        }
    }

    private companion object {
        val readScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

        fun preserved(error: Throwable): TransportException =
            when (error) {
                is TransportException.QuotaExceeded,
                is TransportException.Displaced,
                is TransportException.ReResolve,
                -> error
                else -> TransportException.Closed()
            }
    }
}

/**
 * Shared admission: Hello, Challenge, Proof, Result over a fresh socket.
 * Mirrors RelayAdmissionClient in RelayTransport.swift.
 */
internal object RelayAdmissionClient {
    const val PROTOCOL_VERSION = 1

    /**
     * The WebSocket URL for a relay origin: https becomes wss. http (for
     * `wrangler dev` tests) becomes ws; the https-only policy for real pairings
     * is enforced when the QR code is parsed.
     */
    fun socketURL(relayOrigin: String): String =
        when {
            relayOrigin.startsWith("https://") -> "wss://" + relayOrigin.removePrefix("https://") + "/"
            relayOrigin.startsWith("http://") -> "ws://" + relayOrigin.removePrefix("http://") + "/"
            else -> throw TransportException.ConnectionFailed("Invalid relay origin: $relayOrigin")
        }

    /**
     * Opens [ws] and runs admission. Cancels the socket and throws
     * [TransportException.ConnectionFailed] if the relay refuses.
     */
    suspend fun admit(
        ws: RelayWebSocket,
        role: RelayAdmission.Role,
        nonDisplacing: Boolean = false,
        proofFor: (RelayAdmission.Challenge) -> RelayAdmission.Proof,
    ): RelayAdmission.Result {
        ws.resume()
        // null (not false) when displacing, so the field is omitted and the wire
        // matches clients that never send it.
        val hello = RelayAdmission.Hello(PROTOCOL_VERSION, role, if (nonDisplacing) true else null)
        ws.send(RelayWebSocketMessage.Text(RelayAdmission.encodeHello(hello)))
        val challenge = decode(receiveText(ws)) { RelayAdmission.decodeChallenge(it) }
        ws.send(RelayWebSocketMessage.Text(RelayAdmission.encodeProof(proofFor(challenge))))
        val result = decode(receiveText(ws)) { RelayAdmission.decodeResult(it) }
        if (!result.ok) {
            ws.cancel()
            throw TransportException.ConnectionFailed(REFUSAL_PREFIX + (result.error ?: "unknown"))
        }
        return result
    }

    /** Prefix of the reason when the relay refuses admission; [RelayAdmissionRefusal] parses it. */
    const val REFUSAL_PREFIX = "Relay refused admission: "

    private suspend fun receiveText(ws: RelayWebSocket): String =
        when (val message = ws.receive()) {
            is RelayWebSocketMessage.Text -> message.text
            is RelayWebSocketMessage.Binary -> message.bytes.toString(Charsets.UTF_8)
        }

    private inline fun <T> decode(text: String, decoder: (String) -> T): T =
        try {
            decoder(text)
        } catch (_: SerializationException) {
            throw TransportException.MalformedFrame()
        } catch (_: IllegalArgumentException) {
            throw TransportException.MalformedFrame()
        }
}

/** Reads the relay's own reason out of an admission refusal. */
object RelayAdmissionRefusal {
    /** What an admission refusal's reason starts with; the relay's own error follows. */
    const val PREFIX = RelayAdmissionClient.REFUSAL_PREFIX

    /**
     * The relay's error string (for example “mac offline”, “signature
     * required”, “ticket required”) if [error] is an admission refusal, else null.
     */
    fun relayError(error: Throwable): String? {
        val failed = error as? TransportException.ConnectionFailed ?: return null
        val reason = failed.reason
        return if (reason.startsWith(RelayAdmissionClient.REFUSAL_PREFIX)) {
            reason.removePrefix(RelayAdmissionClient.REFUSAL_PREFIX)
        } else {
            null
        }
    }
}

/**
 * Runs [body] within [timeoutMillis], throwing [TransportException.ConnectionFailed]
 * naming [label] if it does not finish. The body is cancelled on timeout.
 * Mirrors withDeadline in Deadline.swift.
 */
suspend fun <T> withDeadline(timeoutMillis: Long, label: String, body: suspend () -> T): T {
    // Boxed so a body that returns null is not mistaken for a timeout.
    val box = withTimeoutOrNull(timeoutMillis) { Box(body()) }
    if (box == null) {
        CompanionLog.log { "Deadline exceeded: $label" }
        throw TransportException.ConnectionFailed("$label timed out after ${secondsText(timeoutMillis)}")
    }
    return box.value
}

private class Box<T>(val value: T)

internal fun secondsText(millis: Long): String {
    val seconds = maxOf(1L, (millis + 500) / 1000)
    return if (seconds == 1L) "1 second" else "$seconds seconds"
}

/**
 * Phone side, direct mode: connect to the relay room and join as the phone.
 * Mirrors RelayTransportConnector in RelayTransport.swift.
 *
 * @param responderStaticKey the Mac's static public key (rs from the QR), to derive the room name.
 * @param joinProof null for an empty proof (open-mode pairing); supply it to sign an established-room join.
 * @param nonDisplacing when true the relay rejects the join if the phone slot
 *   is taken instead of displacing its holder. For background work that must
 *   yield to the foreground app.
 */
class RelayTransportConnector(
    private val relayOrigin: String,
    private val responderStaticKey: ByteArray,
    private val joinProof: RelayJoinProof? = null,
    private val nonDisplacing: Boolean = false,
    private val webSocketFactory: RelayWebSocketFactory = OkHttpRelayWebSocketFactory(),
) : TransportConnector {
    override val transportName = "relay"

    override suspend fun connect(rendezvous: PairingRendezvous, timeoutMillis: Long): RelayTransport {
        val roomName = RelayRoom.name(responderStaticKey, rendezvous.pairingID)
        val url = RelayAdmissionClient.socketURL(relayOrigin)
        val ws = webSocketFactory.makeWebSocket(url, mapOf(RelayHttp.ROOM_HEADER to roomName), timeoutMillis)
        try {
            val result = withDeadline(timeoutMillis, "Relay admission") {
                RelayAdmissionClient.admit(ws, RelayAdmission.Role.PHONE, nonDisplacing) { challenge ->
                    joinProof?.invoke(challenge, roomName) ?: RelayAdmission.Proof()
                }
            }
            val keepalive = relayKeepalive(ws)
            val transport = RelayTransport(ws, registrationToken = result.registrationToken, keepalive = keepalive)
            keepalive.start()
            return transport
        } catch (e: Throwable) {
            // A failed or cancelled join must not leave a half-open socket holding the slot.
            ws.cancel()
            throw e
        }
    }
}
