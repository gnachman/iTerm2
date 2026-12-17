package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.transport.CompanionLog
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers

/**
 * Resolves the relay origin that currently owns a pairing's room. Mirrors
 * ShardHostResolving in ShardHostResolver.swift.
 */
interface ShardHostResolving {
    /**
     * The relay origin (`https://host`) the shard map assigns to [code]'s room.
     * [forceFresh] skips the cached host and blocks on a fresh fetch, for a
     * re-resolve after HTTP 421 / WS 4421, when the cached map is known stale.
     */
    suspend fun relayOrigin(code: PairingCode, forceFresh: Boolean = false): String

    /** What the latest map fetch has found so far, for a caller whose own timeout cut it short. */
    suspend fun failureSoFar(): ShardMapFetchError? = null

    /** Every URL the map is fetched from, primary first. Empty if unknown. */
    fun mapSourceURLs(): List<String> = emptyList()
}

/**
 * The default resolver: one [ShardMapLoader] bound to a resolver URL. Create
 * one per pairing and reuse it across connects so the cached map and the
 * monotonic floor survive reconnects. Mirrors ShardHostResolver.swift.
 */
class ShardHostResolver(
    resolverURL: String,
    fetcher: ShardMapFetching = OkHttpShardMapFetcher(),
    mirrorTiming: ShardMapMirrorTiming = ShardMapMirrorTiming.AFTER_DELAY,
    initialHighestVersion: Long? = null,
    floorStore: ShardMapVersionFloorStore? = null,
    dispatcher: CoroutineDispatcher = Dispatchers.IO,
) : ShardHostResolving {
    internal val loader = ShardMapLoader(
        resolverURL = resolverURL,
        mirrorTiming = mirrorTiming,
        fetcher = fetcher,
        initialHighestVersion = initialHighestVersion,
        floorStore = floorStore,
        dispatcher = dispatcher,
    )

    override suspend fun relayOrigin(code: PairingCode, forceFresh: Boolean): String {
        if (code.resolverURL == null) {
            throw TransportException.ConnectionFailed("pairing code is not resolved mode (no resolver URL)")
        }
        val bucket = RelayRoom.bucket(code.responderStaticPublicKey, code.pairingID)
        // Steady state: answer from the adopted map at once and refresh in the
        // background, so a connect never blocks on, or fails from, the control plane.
        if (!forceFresh) {
            loader.currentHost(bucket)?.let { host ->
                loader.refreshInBackground()
                CompanionLog.log { "shardresolve: bucket $bucket -> https://$host (cached; refreshing in background)" }
                return "https://$host"
            }
        }
        CompanionLog.log {
            "shardresolve: pid ${code.pairingID} -> bucket $bucket; ${if (forceFresh) "forced re-resolve" else "no map yet"}, fetching"
        }
        loader.refresh()
        val host = loader.currentHost(bucket)
        if (host == null) {
            CompanionLog.log { "shardresolve: no host owns bucket $bucket (no map adopted)" }
            throw TransportException.ConnectionFailed("shard map assigns no host to bucket $bucket")
        }
        CompanionLog.log { "shardresolve: bucket $bucket -> https://$host" }
        return "https://$host"
    }

    override suspend fun failureSoFar(): ShardMapFetchError? = loader.failureSoFar()

    override fun mapSourceURLs(): List<String> = loader.sourceURLs

    companion object {
        /**
         * The relay origin to delete a room against at unpair: the owning shard
         * host in resolved mode, else the direct origin, else null. Best effort:
         * on any miss the relay's idle TTL reclaims the room.
         */
        suspend fun resolveDeleteOrigin(
            code: PairingCode,
            fetcher: ShardMapFetching = OkHttpShardMapFetcher(),
            directOrigin: String? = null,
        ): String? {
            val resolverURL = code.resolverURL ?: return code.relayOrigin ?: directOrigin
            return try {
                ShardHostResolver(resolverURL, fetcher).relayOrigin(code)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
        }
    }
}

/**
 * A per-session cache of one [ShardHostResolver], keyed by resolver URL and an
 * egress token (compared by identity). Reused across a pairing's reconnects so
 * the cached map and floor survive within a session. Mirrors ShardResolverCache.
 */
class ShardResolverCache {
    private var cachedURL: String? = null
    private var cachedToken: Any? = null
    private var cachedResolver: ShardHostResolver? = null

    @Synchronized
    fun resolver(
        resolverURL: String,
        token: Any? = null,
        fetcher: ShardMapFetching = OkHttpShardMapFetcher(),
        mirrorTiming: ShardMapMirrorTiming = ShardMapMirrorTiming.AFTER_DELAY,
        floorStore: ShardMapVersionFloorStore? = null,
    ): ShardHostResolver {
        val cached = cachedResolver
        if (cached != null && cachedURL == resolverURL && cachedToken === token) return cached
        val resolver = ShardHostResolver(resolverURL, fetcher, mirrorTiming, floorStore = floorStore)
        cachedURL = resolverURL
        cachedToken = token
        cachedResolver = resolver
        return resolver
    }
}
