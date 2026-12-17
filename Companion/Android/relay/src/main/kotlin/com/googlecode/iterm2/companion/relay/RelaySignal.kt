package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.TransportException

/**
 * The client-side classification of a relay's rejection or close into the four
 * actions of the re-resolution wire-code contract (design section 6.9). Mirrors
 * RelaySignal.swift. A re-resolve code (HTTP 421 / WS 4421) is the ONLY thing
 * that moves a client to a different host. Long-backoff cases (quota,
 * displaced) are same-host and are told apart by REASON, never by the bare
 * number, because the relay overloads 1008 and 1000.
 */
sealed class RelaySignal {
    /** Refetch the shard map and connect to whatever host it names. The hint is diagnostic only. */
    data class ReResolve(val ownerHint: String?) : RelaySignal()

    /** Transient: retry the SAME host with the ordinary short jittered backoff. */
    object RetryHere : RelaySignal() {
        override fun toString() = "RetryHere"
    }

    /** Same host, but a deliberately LONG backoff. */
    data class LongBackoff(val reason: LongBackoffReason) : RelaySignal()

    /** A client or configuration error, not transient. Surface it; do not loop. */
    object Fatal : RelaySignal() {
        override fun toString() = "Fatal"
    }

    enum class LongBackoffReason {
        /** WS 1008 with “daily quota”. */
        DAILY_QUOTA,

        /** WS 1000 with “displaced”: a duplicate instance took the slot. */
        DISPLACED,
    }

    /**
     * The transport exception a WebSocket read or write (or a failed upgrade)
     * should throw for this signal, or null to keep the original error.
     */
    fun transportException(): TransportException? =
        when (this) {
            is ReResolve -> TransportException.ReResolve(ownerHint)
            is LongBackoff -> when (reason) {
                LongBackoffReason.DAILY_QUOTA -> TransportException.QuotaExceeded()
                LongBackoffReason.DISPLACED -> TransportException.Displaced()
            }
            RetryHere, Fatal -> null
        }

    companion object {
        /** Classify a WebSocket close. The reason sentinel is the fallback when the code is unknown. */
        fun forWebSocketClose(code: Int, reason: String): RelaySignal {
            val lower = reason.lowercase()
            // Guard the space/end so “resharding” does not match.
            if (code == 4421 || lower == "reshard" || lower.startsWith("reshard ")) {
                return ReResolve(ownerAfterReshardSentinel(reason))
            }
            if (code == 1008 && lower.contains("daily quota")) {
                return LongBackoff(LongBackoffReason.DAILY_QUOTA)
            }
            if (code == 1000 && lower.contains("displaced")) {
                return LongBackoff(LongBackoffReason.DISPLACED)
            }
            return RetryHere
        }

        /** Classify an HTTP status. [ownerHint] is the x-relay-owner header, if any. */
        fun forHttpStatus(status: Int, ownerHint: String? = null): RelaySignal =
            when (status) {
                421 -> ReResolve(ownerHint)
                429 -> RetryHere
                403, 413 -> Fatal
                in 500..599 -> RetryHere
                in 400..499 -> Fatal
                else -> RetryHere
            }

        /** The owner named after the `reshard` sentinel, or null for the bare sentinel. */
        internal fun ownerAfterReshardSentinel(reason: String): String? {
            val trimmed = reason.trim(' ', '\t')
            val lower = trimmed.lowercase()
            if (lower != "reshard" && !lower.startsWith("reshard ")) return null
            val rest = trimmed.substring("reshard".length).trim(' ', '\t')
            return rest.ifEmpty { null }
        }
    }
}
