package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.CompanionLog
import com.googlecode.iterm2.companion.core.transport.TransportException

/** The relay looked at this phone's attestation and refused it. Retrying won't help. */
class AttestationRefusedException(message: String) : Exception(message)

/**
 * The ticket step of a fresh room's admission, with the outcomes kept apart so
 * the caller can tell a final answer from a passing failure:
 * - a ticket;
 * - null: none is needed (an open relay) or none can be had here (a device or
 *   keystore that can't attest, a relay that takes no Android pairings), so
 *   join with an empty proof;
 * - [AttestationRefusedException]: the relay refused this device (HTTP 403
 *   “attestation rejected”; another 403, such as a challenge a restarted relay
 *   forgot, is passing);
 * - anything else (the network, a 503 while the relay can't reach Google's
 *   revocation list): passing, so the caller retries later.
 *
 * A stale shard map re-resolves and attests again at the new owner, since a
 * ticket binds the origin it was earned at. Ported from pairingTicketIfNeeded
 * in the iOS app's AppModel.swift, which instead swallows every failure.
 */
object PairingTickets {
    const val ATTEMPTS = 2

    /**
     * @param clientFor the attestation client for the room's current owner;
     *   `forceFresh` asks for a fresh lookup. Null when the owner can't be resolved.
     */
    suspend fun obtain(roomName: String, clientFor: suspend (forceFresh: Boolean) -> RelayAttestationClient?): String? {
        var lastStale: TransportException.ReResolve? = null
        repeat(ATTEMPTS) { attempt ->
            val client = clientFor(attempt > 0)
                ?: throw TransportException.ConnectionFailed("Couldn’t find the relay for this pairing")
            try {
                return client.obtainTicket(roomName)
            } catch (e: TransportException.ReResolve) {
                CompanionLog.log { "Attestation: stale shard map; attesting again at the new owner" }
                lastStale = e
            } catch (e: RelayHttpException.Http) {
                if (e.status == 403 && e.error == "attestation rejected") throw AttestationRefusedException(e.error)
                throw e
            }
        }
        throw lastStale!!
    }
}
