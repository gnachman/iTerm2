package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.RelayJoin
import com.googlecode.iterm2.companion.core.transport.CompanionLog
import com.googlecode.iterm2.companion.core.transport.RelayAdmission
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The single place that decides which connector a pairing uses. Mirrors
 * CompanionTransports.swift (phone side only).
 */
object CompanionTransports {
    /**
     * A signature over the bound join transcript when [roomSecret] is known (an
     * established room), else an empty proof (an open-mode pairing).
     */
    fun signedProof(
        role: RelayJoin.Role,
        challenge: RelayAdmission.Challenge,
        roomName: String,
        origin: String,
        roomSecret: ByteArray?,
    ): RelayAdmission.Proof {
        if (roomSecret == null) return RelayAdmission.Proof()
        val transcript = RelayJoin.transcript(role, challenge.nonce, roomName, origin)
        return RelayAdmission.Proof(signature = RelayJoin.sign(roomSecret, transcript))
    }

    /**
     * The admission proof by room state: an established room signs; a fresh
     * pairing presents its ticket if it has one; otherwise an empty proof. A
     * signature always wins. Android has no attestation, so [pairingTicket] is
     * null in practice; it is kept so the rule matches iOS.
     */
    fun admissionProof(
        role: RelayJoin.Role,
        challenge: RelayAdmission.Challenge,
        roomName: String,
        origin: String,
        roomSecret: ByteArray?,
        pairingTicket: String?,
    ): RelayAdmission.Proof {
        val signed = signedProof(role, challenge, roomName, origin, roomSecret)
        if (signed.signature != null) return signed
        return RelayAdmission.Proof(ticket = pairingTicket)
    }

    /**
     * The phone's connector for a scanned or stored pairing code.
     *
     * Direct (v1) codes connect straight to the code's relay origin. Resolved
     * (v2) codes look the owning relay up in the shard map on every connect,
     * then join it the same way. A code with neither fails fast.
     *
     * @param roomSecret returns the room secret once the pairing is established
     *   (the verifier is registered), so the join is signed; null before then.
     *   Called on each connect.
     * @param shardResolver for resolved codes, a long-lived resolver for this
     *   pairing (see [ShardResolverCache]) so its cached map and floor survive
     *   reconnects. When null a transient one is made from the code.
     */
    fun connector(
        code: PairingCode,
        webSocketFactory: RelayWebSocketFactory = OkHttpRelayWebSocketFactory(),
        roomSecret: (() -> ByteArray?)? = null,
        pairingTicket: String? = null,
        nonDisplacing: Boolean = false,
        shardResolver: ShardHostResolving? = null,
    ): TransportConnector {
        val relayOrigin = code.relayOrigin
        if (relayOrigin != null) {
            return RelayTransportConnector(
                relayOrigin = relayOrigin,
                responderStaticKey = code.responderStaticPublicKey,
                joinProof = { challenge, roomName ->
                    admissionProof(RelayJoin.Role.PHONE, challenge, roomName, relayOrigin, roomSecret?.invoke(), pairingTicket)
                },
                nonDisplacing = nonDisplacing,
                webSocketFactory = webSocketFactory,
            )
        }
        val resolverURL = code.resolverURL
        if (resolverURL != null) {
            return ResolvingTransportConnector(
                code = code,
                resolver = shardResolver ?: ShardHostResolver(resolverURL),
                webSocketFactory = webSocketFactory,
                roomSecret = roomSecret,
                pairingTicket = pairingTicket,
                nonDisplacing = nonDisplacing,
            )
        }
        return UnavailableTransportConnector
    }
}

/**
 * Phone side, resolved (v2) mode: resolve the owning origin from the shard map,
 * then join it exactly as direct mode does. The resolved origin is bound into
 * the admission transcript. Mirrors ResolvingTransport.swift.
 */
internal class ResolvingTransportConnector(
    private val code: PairingCode,
    private val resolver: ShardHostResolving,
    private val webSocketFactory: RelayWebSocketFactory,
    private val roomSecret: (() -> ByteArray?)?,
    private val pairingTicket: String?,
    private val nonDisplacing: Boolean,
    private val clock: () -> Long = ::monotonicMillis,
) : TransportConnector {
    override val transportName = "relay-resolved"

    override suspend fun connect(rendezvous: PairingRendezvous, timeoutMillis: Long): RelayTransport {
        // The resolve is a network fetch, so it shares the caller's budget; the
        // join gets what is left.
        val start = clock()
        // The scope ties failureSoFar() to this connect's own fetch: the resolver
        // is shared and another caller's fetch may overlap this one.
        val relayOrigin = withContext(ShardMapFetchScope()) { resolveRelayOrigin(timeoutMillis) }
        val remaining = maxOf(1_000L, timeoutMillis - (clock() - start))
        CompanionLog.log { "resolved connect: joining $relayOrigin (${remaining / 1000}s left of ${timeoutMillis / 1000}s)" }
        val connector = RelayTransportConnector(
            relayOrigin = relayOrigin,
            responderStaticKey = code.responderStaticPublicKey,
            joinProof = { challenge, roomName ->
                CompanionTransports.admissionProof(
                    RelayJoin.Role.PHONE, challenge, roomName, relayOrigin, roomSecret?.invoke(), pairingTicket,
                )
            },
            nonDisplacing = nonDisplacing,
            webSocketFactory = webSocketFactory,
        )
        return connector.connect(rendezvous, remaining)
    }

    /** The relay origin for [code] within [timeoutMillis]; an unfetchable map is [TransportException.ShardMapUnavailable]. */
    private suspend fun resolveRelayOrigin(timeoutMillis: Long): String {
        val origin = try {
            withTimeoutOrNull(timeoutMillis) { resolver.relayOrigin(code) }
        } catch (error: ShardMapFetchError) {
            CompanionLog.log { "resolved connect: shard map unavailable: ${error.details}" }
            throw TransportException.ShardMapUnavailable(error.summary, error.details)
        }
        if (origin != null) return origin
        // Timed out. Keep whatever already went wrong rather than claiming no source responded.
        val partial = resolver.failureSoFar()
        if (partial != null) {
            CompanionLog.log { "resolved connect: shard map timed out: ${partial.details}" }
            throw TransportException.ShardMapUnavailable(partial.summary, partial.details)
        }
        val known = resolver.mapSourceURLs()
        val urls = known.ifEmpty { listOfNotNull(code.resolverURL) }
        val seconds = timeoutMillis / 1000.0
        val summary = ShardMapFetchError.noAnswerSummary(urls, seconds)
        val details = ShardMapFetchError.noAnswerDetails(urls, seconds)
        CompanionLog.log { "resolved connect: shard map timed out: $summary" }
        throw TransportException.ShardMapUnavailable(summary, details)
    }
}

/** Returned when a pairing has no relay origin and no resolver: connecting fails fast. */
private object UnavailableTransportConnector : TransportConnector {
    override val transportName = "none"

    override suspend fun connect(rendezvous: PairingRendezvous, timeoutMillis: Long): RelayTransport =
        throw TransportException.ConnectionFailed("No transport configured (no relay origin)")
}
