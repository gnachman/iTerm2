package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.CanonicalEncoding
import com.googlecode.iterm2.companion.core.base64ToBytesOrNull
import com.googlecode.iterm2.companion.core.toBase64
import com.googlecode.iterm2.companion.core.transport.CompanionLog
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.coroutines.CancellationException
import java.security.MessageDigest

/**
 * The platform's hardware-backed key attestation (AndroidKeyStore in the app; a
 * fake in tests). Keys are named by an alias the caller picks.
 */
interface KeyAttestationService {
    /** False on a device or build that can't attest a key; the caller then sends an empty proof. */
    val isSupported: Boolean

    /**
     * Makes a new P-256 signing key under [alias], replacing any key there, with
     * [challenge] bound into its attestation. Returns the certificate chain, leaf
     * first, each certificate DER-encoded.
     */
    suspend fun generateAttestedKey(alias: String, challenge: ByteArray): List<ByteArray>

    /** An ECDSA (SHA-256) signature over [data] by the key under [alias], DER-encoded; null if there is no key. */
    suspend fun sign(alias: String, data: ByteArray): ByteArray?

    /** True when a key is stored under [alias]. */
    suspend fun hasKey(alias: String): Boolean

    /** Deletes the key under [alias], if any. */
    suspend fun deleteKey(alias: String)
}

/**
 * The phone's attestation client for the relay. Under attestation the relay
 * admits a pairing phone only with a single-use ticket earned by attesting a
 * genuine-app key, and registers its verifier only with a signature by that same
 * key. This client produces both:
 *
 *     obtainTicket(roomName)      POST /attest/challenge, attest a new key, POST /attest
 *     registerAssertion(roomName) POST /attest/challenge, sign with that key
 *
 * Ported from RelayAttestationClient.swift, with Android Key Attestation in place
 * of App Attest. The key's alias is derived from the room, so the registration
 * signs with the key the ticket attested. A relay in open mode, or a device that
 * can't attest, yields null so the caller sends an empty proof or a token-only
 * registration.
 */
class RelayAttestationClient(
    private val origin: String,
    private val service: KeyAttestationService,
    private val http: RelayHttpClient = OkHttpRelayHttpClient(origin),
) {
    /**
     * Earns the admission ticket for a fresh pairing. Null when none is needed
     * (an open relay) or none can be had here (a device that can't attest, a
     * relay that takes no Android pairings). Throws [RelayHttpException.Http]
     * when the relay refuses (403) or can't check (503) the attestation, and
     * the network's or keystore's error otherwise.
     */
    suspend fun obtainTicket(roomName: String): String? {
        if (!service.isSupported) {
            CompanionLog.log { "obtainTicket: this device can't attest keys" }
            return null
        }
        val challenge = http.fetchChallenge(roomName)
        val alias = keyAlias(roomName)
        val chain = try {
            service.generateAttestedKey(alias, clientDataHash(challenge, origin))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Some keystores can't attest (keys not provisioned, an OEM quirk), and some fail
            // once and then work. A relay that takes no Android ticket needs none either way, so
            // ask: there it is no ticket; on one that wants it the failure passes up, and a
            // reconnect tries again.
            CompanionLog.log { "obtainTicket: the keystore couldn’t attest a key: $e" }
            service.deleteKey(alias)
            if (takesNoAndroidTicket(roomName)) return null
            throw e
        }
        CompanionLog.log { "obtainTicket: attested a key (${chain.size} certificates); POST /attest" }
        val body = JsonObject(
            mapOf(
                "format" to JsonPrimitive(FORMAT),
                "challenge" to JsonPrimitive(challenge),
                "certificateChain" to JsonArray(chain.map { JsonPrimitive(it.toBase64()) }),
            ),
        )
        val response = http.post("/attest", roomName, body)
        CompanionLog.log { "obtainTicket: /attest -> HTTP ${response.status} ${response.errorMessage ?: ""}" }
        // Keep the key only when it earned a ticket, so a later registration signs only when the relay wants it.
        if (response.status != 200) service.deleteKey(alias)
        return when {
            response.status == 200 -> response.jsonField("ticket") ?: throw RelayHttpException.MalformedResponse()
            // An open relay, or an attested one that takes no Android pairings (admission then fails
            // with “ticket required”).
            isNoTicketAnswer(response) -> null
            else -> {
                throwIfStaleMapRejection(response.status)
                throw RelayHttpException.Http(response.status, response.errorMessage ?: "")
            }
        }
    }

    /**
     * The challenge and signature that authorize verifier registration, by the
     * key [obtainTicket] attested for this room; null when there is no such key.
     */
    suspend fun registerAssertion(roomName: String): Assertion? {
        val alias = keyAlias(roomName)
        if (!service.isSupported || !service.hasKey(alias)) {
            CompanionLog.log { "registerAssertion: no attested key for this room" }
            return null
        }
        val challenge = http.fetchChallenge(roomName)
        val signature = service.sign(alias, clientDataHash(challenge, origin)) ?: return null
        return Assertion(challenge, signature.toBase64())
    }

    data class Assertion(val challenge: String, val assertion: String)

    /**
     * An /attest naming only the format: an open relay answers before reading it, an attested
     * one without Android settings says so, and one that would take a ticket wants the rest.
     */
    private suspend fun takesNoAndroidTicket(roomName: String): Boolean {
        val response = http.post("/attest", roomName, JsonObject(mapOf("format" to JsonPrimitive(FORMAT))))
        throwIfStaleMapRejection(response.status)
        return isNoTicketAnswer(response)
    }

    private fun isNoTicketAnswer(response: RelayHttpResponse) =
        (response.status == 400 && response.errorMessage == "attestation disabled") ||
            (response.status == 403 && response.errorMessage == "android attestation not configured")

    companion object {
        const val FORMAT = "android-key"

        /**
         * SHA256(canonical("iterm2-relay-attest", [challenge bytes, origin])): the
         * bytes the relay rebuilds and checks against the attestation challenge
         * and the registration signature. Same as iOS.
         */
        fun clientDataHash(challenge: String, origin: String): ByteArray {
            val preimage = CanonicalEncoding.encode(
                "iterm2-relay-attest",
                listOf(challenge.base64ToBytesOrNull() ?: ByteArray(0), origin.toByteArray(Charsets.UTF_8)),
            )
            return MessageDigest.getInstance("SHA-256").digest(preimage)
        }

        /** Every attested key's keystore alias starts with this. */
        const val KEY_ALIAS_PREFIX = "relay-attest-"

        /** The keystore alias of the attested key for [roomName]. */
        fun keyAlias(roomName: String) = KEY_ALIAS_PREFIX + roomName
    }
}
