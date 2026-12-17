package com.googlecode.iterm2.companion.core.transport

/**
 * Moves opaque, ordered, reliable frames between the two paired peers. Mirrors
 * MessageTransport.swift. Layering: MessageTransport, then NoiseChannel, then
 * the RPC session.
 */
interface MessageTransport {
    /** Sends one frame. Throws [TransportException] once closed. */
    suspend fun send(frame: ByteArray)

    /** Awaits the next inbound frame. Throws [TransportException.Closed] once the connection ends. */
    suspend fun receive(): ByteArray

    /** Closes the connection. Idempotent. */
    suspend fun close()
}

/** Mirrors TransportError in MessageTransport.swift. */
sealed class TransportException(message: String) : Exception(message) {
    class Closed : TransportException("The connection was closed")

    class FrameTooLarge(val size: Int, val maximum: Int) :
        TransportException("Received a frame of $size bytes, larger than the limit of $maximum")

    class MalformedFrame : TransportException("Received a malformed frame")

    class ConnectionFailed(val reason: String) : TransportException(reason)

    /** The relay closed the room because it hit its daily data quota. Back off long. */
    class QuotaExceeded : TransportException("The relay’s daily data limit was reached")

    class ShardMapUnavailable(val summary: String, val details: String) : TransportException(summary)

    /** The host does not own this pairing's bucket (HTTP 421 / WS 4421): re-resolve. */
    class ReResolve(val ownerHint: String?) :
        TransportException("This relay no longer serves the pairing; re-resolving to the current host")

    /** A duplicate same-role connection took the room's slot. Back off long. */
    class Displaced : TransportException("Another connection took over this pairing’s slot")
}

/** Logging hook for the core layers. The app installs a handler at startup. */
object CompanionLog {
    @Volatile
    var handler: ((String) -> Unit)? = null

    fun log(message: () -> String) {
        handler?.invoke(message())
    }
}
