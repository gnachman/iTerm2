package com.googlecode.iterm2.companion.app.connection

import com.googlecode.iterm2.companion.core.transport.CompanionLog
import com.googlecode.iterm2.companion.core.transport.MessageTransport
import com.googlecode.iterm2.companion.core.transport.TransportException
import com.googlecode.iterm2.companion.media.CompanionFrameChannel
import com.googlecode.iterm2.companion.media.CompanionMediaFrame
import com.googlecode.iterm2.companion.wire.ClientEnvelope
import com.googlecode.iterm2.companion.wire.ClientMessage
import com.googlecode.iterm2.companion.wire.HostMessage
import com.googlecode.iterm2.companion.wire.MalformedPayloadException
import com.googlecode.iterm2.companion.wire.WireCoding
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * Client-side (phone) RPC over a MessageTransport, normally the encrypted
 * NoiseChannel. Port of CompanionSession.swift: it assigns request IDs,
 * correlates host replies with the request that caused them, and routes
 * unsolicited host messages and media frames to handlers.
 */
class CompanionSession(private val transport: MessageTransport) {
    private val nextRequestID = AtomicLong(1)
    private val waiters = ConcurrentHashMap<ULong, CompletableDeferred<HostMessage>>()
    private val closed = AtomicBoolean(false)
    @Volatile
    private var died = false
    private var receiveLoop: Job? = null

    /**
     * Starts the receive loop in [scope]. [onEvent] receives every unsolicited host
     * message. [onClose] fires once if the connection dies remotely (a local
     * [close] does not fire it) with the terminating error.
     */
    fun start(
        scope: CoroutineScope,
        onEvent: (HostMessage) -> Unit,
        onClose: (Throwable) -> Unit,
        onMedia: ((CompanionMediaFrame) -> Unit)? = null,
    ) {
        if (receiveLoop != null) return
        receiveLoop = scope.launch { runReceiveLoop(onEvent, onClose, onMedia) }
    }

    /** False once the session is closed locally or the connection has died. */
    val isOpen: Boolean get() = !closed.get() && !died

    /** Sends [message] and suspends until its correlated reply. Cancellation abandons the waiter. */
    suspend fun request(message: ClientMessage): HostMessage {
        val requestID = nextRequestID.getAndIncrement().toULong()
        val waiter = CompletableDeferred<HostMessage>()
        waiters[requestID] = waiter
        try {
            // Checked after registering, so a concurrent close() either sees this
            // waiter and fails it or this check sees the close.
            if (closed.get()) throw TransportException.Closed()
            transport.send(WireCoding.encodeClient(ClientEnvelope(requestID, message)))
            return waiter.await()
        } finally {
            waiters.remove(requestID)
        }
    }

    /** Sends [message] without waiting for a reply. */
    suspend fun send(message: ClientMessage) {
        if (closed.get()) throw TransportException.Closed()
        transport.send(WireCoding.encodeClient(ClientEnvelope(null, message)))
    }

    suspend fun close() {
        if (!closed.compareAndSet(false, true)) return
        receiveLoop?.cancel()
        transport.close()
        failAllWaiters(TransportException.Closed())
    }

    private suspend fun runReceiveLoop(
        onEvent: (HostMessage) -> Unit,
        onClose: (Throwable) -> Unit,
        onMedia: ((CompanionMediaFrame) -> Unit)?,
    ) {
        while (!closed.get()) {
            val frame = try {
                transport.receive()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                died = true
                failAllWaiters(e)
                if (!closed.get()) {
                    CompanionLog.log { "CompanionSession: connection lost ($e)" }
                    onClose(e)
                }
                return
            }
            when (val inbound = CompanionFrameChannel.classify(frame)) {
                is CompanionFrameChannel.Inbound.Media -> {
                    val media = try {
                        CompanionMediaFrame.decode(inbound.bytes)
                    } catch (e: Exception) {
                        CompanionLog.log { "CompanionSession: dropping undecodable media frame (${inbound.bytes.size} bytes): $e" }
                        null
                    }
                    if (media != null) onMedia?.invoke(media)
                }
                is CompanionFrameChannel.Inbound.Control -> {
                    val envelope = try {
                        WireCoding.decodeHost(inbound.bytes)
                    } catch (e: MalformedPayloadException) {
                        CompanionLog.log { "CompanionSession: undecodable payload (${inbound.bytes.size} bytes): $e" }
                        // A reply nobody can read still answers its request: fail it rather than leave it waiting.
                        e.requestID?.let { waiters.remove(it) }?.completeExceptionally(e)
                        null
                    } catch (e: Exception) {
                        CompanionLog.log { "CompanionSession: dropping undecodable frame (${inbound.bytes.size} bytes): $e" }
                        null
                    }
                    if (envelope != null) {
                        val waiter = envelope.requestID?.let { waiters.remove(it) }
                        if (waiter != null) {
                            waiter.complete(envelope.payload)
                        } else {
                            // Not logged: streamed replies arrive here a token at a time.
                            onEvent(envelope.payload)
                        }
                    }
                }
                null -> CompanionLog.log { "CompanionSession: dropping empty frame" }
            }
        }
    }

    private fun failAllWaiters(error: Throwable) {
        val pending = waiters.values.toList()
        waiters.clear()
        pending.forEach { it.completeExceptionally(error) }
    }
}
