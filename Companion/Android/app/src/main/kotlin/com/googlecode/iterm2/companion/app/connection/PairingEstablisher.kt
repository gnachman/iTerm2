package com.googlecode.iterm2.companion.app.connection

import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.app.identity.PhoneIdentity
import com.googlecode.iterm2.companion.core.noise.NoiseChannel
import com.googlecode.iterm2.companion.core.noise.NoiseHandshake
import com.googlecode.iterm2.companion.core.noise.NoiseRole
import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.PairingConfirmation
import com.googlecode.iterm2.companion.core.pairing.PairingSAS
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.transport.TransportException
import com.googlecode.iterm2.companion.relay.AttestationRefusedException
import com.googlecode.iterm2.companion.relay.CompanionTransports
import com.googlecode.iterm2.companion.relay.KeyAttestationService
import com.googlecode.iterm2.companion.relay.PairingRendezvous
import com.googlecode.iterm2.companion.relay.TransportConnector
import com.googlecode.iterm2.companion.relay.ShardMapVersionFloorStore
import com.googlecode.iterm2.companion.relay.RelayHttpClient
import com.googlecode.iterm2.companion.relay.PairingTickets
import com.googlecode.iterm2.companion.relay.RelayAdmissionRefusal
import com.googlecode.iterm2.companion.relay.RelayAttestationClient
import com.googlecode.iterm2.companion.relay.RelayAttestationSupport
import com.googlecode.iterm2.companion.relay.RelayTransport
import com.googlecode.iterm2.companion.relay.ShardHostResolving
import com.googlecode.iterm2.companion.relay.ShardMapMirrorTiming
import com.googlecode.iterm2.companion.relay.ShardResolverCache
import com.googlecode.iterm2.companion.relay.withDeadline
import kotlinx.coroutines.CancellationException

/**
 * Connects to the Mac for a pairing code and runs Noise XK, mirroring
 * AppModel.establish on iOS: the first connect to a room presents a ticket
 * earned by key attestation (or an empty proof on an open relay), and later
 * connects sign the join with the room secret.
 */
class PairingEstablisher(
    private val identity: PhoneIdentity,
    private val floorStore: ShardMapVersionFloorStore,
    private val attestation: KeyAttestationService,
    /** The relay HTTP client for an origin, in tests; null for the real one. */
    private val httpFor: ((origin: String) -> RelayHttpClient)? = null,
    /** Builds the connector for a join; replaced in tests. */
    private val makeConnector: (code: PairingCode, roomSecret: () -> ByteArray?, ticket: String?, resolver: ShardHostResolving?) ->
    TransportConnector = { code, roomSecret, ticket, resolver ->
        CompanionTransports.connector(code, roomSecret = roomSecret, pairingTicket = ticket, shardResolver = resolver)
    },
    /** Builds the connector for a quiet join, which leaves the app's own connection in place; replaced in tests. */
    private val makeQuietConnector: (code: PairingCode, roomSecret: () -> ByteArray?, resolver: ShardHostResolving?) -> TransportConnector =
        { code, roomSecret, resolver ->
            CompanionTransports.connector(code, roomSecret = roomSecret, nonDisplacing = true, shardResolver = resolver)
        },
) {
    /** How far a connection has got, for the status line. */
    enum class Stage { SECURING, AWAITING_CONFIRMATION }

    private val resolverCache = ShardResolverCache()

    class Established(val channel: NoiseChannel, val registrationToken: String?)

    fun roomName(code: PairingCode): String = RelayRoom.name(code.responderStaticPublicKey, code.pairingID)

    /** True once this room's verifier is registered, so joins must be signed. */
    fun verifierRegistered(code: PairingCode): Boolean = identity.registeredRoomName() == roomName(code)

    fun shardResolver(code: PairingCode): ShardHostResolving? =
        code.resolverURL?.let {
            resolverCache.resolver(it, mirrorTiming = ShardMapMirrorTiming.WITH_PRIMARY, floorStore = floorStore)
        }

    /** The relay origin for HTTP calls: the resolved shard host, or the direct relay. */
    suspend fun resolvedOrigin(code: PairingCode, forceFresh: Boolean = false): String? {
        val resolver = shardResolver(code) ?: return code.relayOrigin
        return try {
            resolver.relayOrigin(code, forceFresh)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            BuddyLog.log("Resolve failed: $e")
            null
        }
    }

    private fun connector(code: PairingCode, signed: Boolean, ticket: String? = null) =
        makeConnector(code, { if (signed) identity.existingRoomSecret() else null }, ticket, shardResolver(code))

    /** The attestation client for the relay that owns [code]'s room, or null without one. */
    suspend fun attestationClient(code: PairingCode, forceFresh: Boolean = false): RelayAttestationClient? =
        resolvedOrigin(code, forceFresh)?.let { origin ->
            httpFor?.let { RelayAttestationClient(origin, attestation, it(origin)) } ?: RelayAttestationClient(origin, attestation)
        }

    /**
     * For a fresh room, the ticket the relay wants before it admits the phone;
     * null on an open relay or where none can be had. A refusal is final
     * ([AttestationRequiredException]); any other failure passes up, so a
     * reconnect tries again. See [PairingTickets].
     */
    private suspend fun pairingTicket(code: PairingCode): String? =
        try {
            PairingTickets.obtain(roomName(code)) { forceFresh -> attestationClient(code, forceFresh) }
        } catch (e: AttestationRefusedException) {
            BuddyLog.log("Attestation refused: ${e.message}")
            throw AttestationRequiredException()
        }

    /** Connects to the relay and gets admitted, healing a lost or stale “established” marker. Internal for tests. */
    internal suspend fun connect(code: PairingCode): RelayTransport {
        val rendezvous = PairingRendezvous(code.pairingID)
        val established = verifierRegistered(code)
        // A ticket failure swallowed so a lost marker can heal; rethrown if the room turns out not to be established.
        var ticketError: Exception? = null
        val ticket = when {
            established -> null
            // The marker may just be lost (a registration whose reply never came): join without
            // a ticket if attesting fails, so the “signature required” self-heal below can run.
            identity.existingRoomSecret() != null -> try {
                pairingTicket(code)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("No ticket ($e); trying the join anyway, as the room may be established")
                ticketError = e
                null
            }
            else -> pairingTicket(code)
        }
        BuddyLog.log(
            "Connecting; room " + when {
                established -> "established (signed join)"
                ticket != null -> "fresh (attestation ticket)"
                else -> "fresh (empty proof)"
            },
        )
        try {
            return connector(code, established, ticket).connect(rendezvous, CONNECT_TIMEOUT_MILLIS)
        } catch (e: TransportException) {
            val refusal = RelayAdmissionRefusal.relayError(e)
            when {
                // Self-heal a lost "established" marker: the relay still holds our verifier.
                !established && refusal == "signature required" && identity.existingRoomSecret() != null -> {
                    BuddyLog.log("Admission wants a signature; retrying signed")
                    identity.storeRegisteredRoomName(roomName(code))
                    return connector(code, true).connect(rendezvous, CONNECT_TIMEOUT_MILLIS)
                }
                // The host lost the verifier (reshard or restart): attest again, and the
                // registration after the handshake restores the same verifier.
                established && RelayAttestationSupport.isAttestationRequired(e) -> {
                    BuddyLog.log("Admission wants a ticket for an established room; attesting again")
                    identity.deleteRegisteredRoomName()
                    val fresh = pairingTicket(code) ?: throw AttestationRequiredException()
                    return connector(code, false, fresh).connect(rendezvous, CONNECT_TIMEOUT_MILLIS)
                }
                // No ticket could be had here. (A ticket the relay then turned down is passing: rethrown.)
                // The room wasn't established after all: the ticket failure is the real answer, passing or not.
                ticketError != null && RelayAttestationSupport.isAttestationRequired(e) -> throw ticketError
                ticket == null && RelayAttestationSupport.isAttestationRequired(e) -> throw AttestationRequiredException()
                else -> throw e
            }
        }
    }

    /**
     * Connects and handshakes. For a fresh pairing, [onSas] receives the code
     * to show, and this waits for the Mac's verdict.
     */
    suspend fun establish(
        code: PairingCode,
        requireConfirmation: Boolean,
        handshakeTimeoutMillis: Long,
        onSas: (String?) -> Unit,
        onStatus: (Stage) -> Unit,
    ): Established {
        val keyPair = identity.keyPair(createIfMissing = requireConfirmation)
        val transport = connect(code)
        onStatus(Stage.SECURING)
        val channel = try {
            withDeadline(handshakeTimeoutMillis, "Noise handshake") {
                NoiseHandshake.perform(
                    NoiseRole.INITIATOR,
                    transport,
                    keyPair,
                    code.responderStaticPublicKey,
                    code.handshakePrologue(),
                )
            }
        } catch (e: Exception) {
            transport.close()
            throw e
        }
        BuddyLog.log("Handshake complete")
        if (requireConfirmation) {
            onSas(PairingSAS.code(channel.handshakeHash))
            onStatus(Stage.AWAITING_CONFIRMATION)
            try {
                val verdict = withDeadline(SAS_CONFIRMATION_TIMEOUT_MILLIS, "Pairing confirmation") { channel.receive() }
                if (PairingConfirmation.decode(verdict) != PairingConfirmation.ACCEPTED) {
                    throw PairingDeclinedException()
                }
            } catch (e: Exception) {
                channel.close()
                throw e
            } finally {
                onSas(null)
            }
            BuddyLog.log("SAS confirmation accepted")
        }
        return Established(channel, transport.registrationToken)
    }

    /**
     * A short-lived, signed connection that doesn't displace the app's own, for answering a
     * push as the iOS Notification Service Extension does. Only for an established room:
     * it never attests or confirms. Null if the room isn't established.
     */
    suspend fun establishQuietly(code: PairingCode, timeoutMillis: Long): NoiseChannel? {
        if (!verifierRegistered(code)) return null
        val keyPair = identity.keyPair(createIfMissing = false)
        val transport = makeQuietConnector(code, { identity.existingRoomSecret() }, shardResolver(code))
            .connect(PairingRendezvous(code.pairingID), timeoutMillis)
        return try {
            withDeadline(timeoutMillis, "Noise handshake") {
                NoiseHandshake.perform(NoiseRole.INITIATOR, transport, keyPair, code.responderStaticPublicKey, code.handshakePrologue())
            }
        } catch (e: Exception) {
            transport.close()
            throw e
        }
    }

    companion object {
        const val CONNECT_TIMEOUT_MILLIS = 30_000L
        const val FIRST_PAIR_HANDSHAKE_TIMEOUT_MILLIS = 15_000L
        const val RECONNECT_HANDSHAKE_TIMEOUT_MILLIS = 6_000L
        const val SAS_CONFIRMATION_TIMEOUT_MILLIS = 180_000L
    }
}

/** The relay wants an attestation ticket this phone couldn’t earn. Retrying won’t help. */
class AttestationRequiredException : Exception("The relay requires key attestation")

/** The user declined the pairing on the Mac. */
class PairingDeclinedException : Exception("The pairing was declined on the Mac")
