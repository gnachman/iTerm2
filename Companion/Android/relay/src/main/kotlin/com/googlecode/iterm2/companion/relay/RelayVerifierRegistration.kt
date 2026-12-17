package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.pairing.RelayJoin
import com.googlecode.iterm2.companion.core.toBase64
import com.googlecode.iterm2.companion.core.transport.CompanionLog
import kotlinx.coroutines.CancellationException

/**
 * Registers the room's public verifier with the relay, which locks the room to
 * this pairing: from then on every join must be signed. Ported from
 * `registerRelayVerifier` in the iOS app's AppModel.swift. Under attestation the
 * relay also wants a signature by the attested key ([RelayAttestationClient]).
 */
object RelayVerifierRegistration {
    sealed class Outcome {
        /** A fresh 2xx: the verifier is registered. Stop retrying. */
        object Registered : Outcome() {
            override fun toString() = "Registered"
        }

        /**
         * A 403 reporting the room already has a verifier (for example, a prior
         * attempt landed but its reply was lost). Also done: stop retrying.
         */
        object AlreadyRegistered : Outcome() {
            override fun toString() = "AlreadyRegistered"
        }

        /**
         * HTTP 421: this host no longer owns the bucket. The token was minted on
         * the old host and cannot be replayed at the new one, so do not retry
         * the POST: the reconnect lands on the new owner and registers there
         * with a fresh token.
         */
        object StaleMap : Outcome() {
            override fun toString() = "StaleMap"
        }

        /** Anything else. Retry on the next connect. [status] is null when no reply came back. */
        data class Failed(val status: Int?, val message: String) : Outcome()

        /** True when the caller should record the room as registered. */
        val isRegistered: Boolean
            get() = this == Registered || this == AlreadyRegistered
    }

    /**
     * POSTs the verifier derived from [roomSecret] to [relayOrigin]'s /register,
     * authenticated by the one-time [registrationToken] from admission
     * ([RelayTransport.registrationToken]). [assertion] proves the phone still
     * holds the attested key; null on an open-mode relay. Never throws except on
     * cancellation.
     */
    suspend fun register(
        roomSecret: ByteArray,
        registrationToken: String,
        relayOrigin: String,
        roomName: String,
        assertion: RelayAttestationClient.Assertion? = null,
        http: RelayHttpClient = OkHttpRelayHttpClient(relayOrigin),
    ): Outcome {
        val verifier = RelayJoin.verifier(roomSecret).toBase64()
        CompanionLog.log {
            "Relay /register: verifier ${verifier.take(12)}…, assertion ${if (assertion != null) "present" else "absent (open mode)"}"
        }
        val fields = listOfNotNull(
            "registrationToken" to registrationToken,
            "verifier" to verifier,
            assertion?.let { "challenge" to it.challenge },
            assertion?.let { "assertion" to it.assertion },
        )
        val response = try {
            http.post("/register", roomName, jsonFields(*fields.toTypedArray()))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            CompanionLog.log { "Relay verifier registration failed: $e" }
            return Outcome.Failed(null, e.message ?: e.javaClass.simpleName)
        }
        val body = response.body.toString(Charsets.UTF_8)
        return when {
            response.status in 200..299 -> {
                CompanionLog.log { "Relay verifier registered; room locked to this pairing" }
                Outcome.Registered
            }
            response.status == 403 && body.contains("already registered") -> {
                CompanionLog.log { "Relay verifier already registered" }
                Outcome.AlreadyRegistered
            }
            response.status == 421 -> {
                CompanionLog.log { "Relay /register: stale map (421); reconnect will re-establish and re-register on the new owner" }
                Outcome.StaleMap
            }
            else -> {
                CompanionLog.log { "Relay verifier registration rejected (${response.status}): $body" }
                Outcome.Failed(response.status, response.errorMessage ?: body)
            }
        }
    }
}
