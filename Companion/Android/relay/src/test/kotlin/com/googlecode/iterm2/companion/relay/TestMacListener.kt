package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.RelayAdmission
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.selects.select

/**
 * The Mac's side of the relay, for tests only: a minimal port of
 * RelayTransportListener. It parks in the room as the mac, signals
 * [onParked] once admitted, and returns a transport once the phone's first
 * frame (Noise message 1) arrives. One accept per instance; the room has one
 * mac slot, newest wins, so a test makes a fresh listener per pairing cycle.
 */
class TestMacListener(
    private val relayOrigin: String,
    private val roomName: String,
    private val joinProof: RelayJoinProof? = null,
    private val webSocketFactory: RelayWebSocketFactory = OkHttpRelayWebSocketFactory(),
) {
    @Volatile
    private var parkedSocket: RelayWebSocket? = null

    suspend fun accept(onParked: () -> Unit): RelayTransport {
        val ws = webSocketFactory.makeWebSocket(
            RelayAdmissionClient.socketURL(relayOrigin),
            mapOf(RelayHttp.ROOM_HEADER to roomName),
            null,
        )
        parkedSocket = ws
        try {
            RelayAdmissionClient.admit(ws, RelayAdmission.Role.MAC) { challenge ->
                joinProof?.invoke(challenge, roomName) ?: RelayAdmission.Proof()
            }
            onParked()
            // A failed ping fires `death`, so the parked read fails even on a
            // half-open socket instead of hanging.
            val death = CompletableDeferred<Unit>()
            val keepalive = relayKeepalive(ws)
            keepalive.setOnDeath { death.complete(Unit) }
            keepalive.start()
            val read = scope.async(start = CoroutineStart.UNDISPATCHED) { runCatching { ws.receive() } }
            val first = select<Result<RelayWebSocketMessage>?> {
                read.onAwait { it }
                death.onAwait { null }
            }
            val message = first?.getOrElse {
                keepalive.stop()
                throw it
            } ?: run {
                keepalive.stop()
                throw TransportException.Closed()
            }
            if (message !is RelayWebSocketMessage.Binary) {
                keepalive.stop()
                throw TransportException.MalformedFrame()
            }
            return RelayTransport(ws, firstFrame = message.bytes, keepalive = keepalive)
        } catch (e: Throwable) {
            ws.cancel()
            throw e
        }
    }

    /** Cancels an in-flight park. */
    fun stop() {
        parkedSocket?.cancel()
    }

    private companion object {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    }
}
