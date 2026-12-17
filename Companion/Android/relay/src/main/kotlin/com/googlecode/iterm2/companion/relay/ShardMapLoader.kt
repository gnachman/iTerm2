package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.CompanionLog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.SerializationException
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

/** “GET this URL, give me the body”, so the loader can be tested without a network. */
fun interface ShardMapFetching {
    suspend fun data(url: String): ByteArray
}

/**
 * OkHttp-backed fetcher: GET the URL, require a 2xx, return the body. Uses the
 * no-redirect [RelayHttp.client], so a compromised CDN edge cannot redirect
 * the shard-map GET; a refused redirect surfaces as a non-2xx status.
 */
class OkHttpShardMapFetcher(
    client: OkHttpClient = RelayHttp.client,
    timeoutMillis: Long = 15_000,
) : ShardMapFetching {
    private val client = client.newBuilder().callTimeout(timeoutMillis, TimeUnit.MILLISECONDS).build()

    override suspend fun data(url: String): ByteArray {
        val httpUrl = url.toHttpUrlOrNull() ?: throw ShardMapLoaderException.InvalidResolverURL(url)
        val request = Request.Builder()
            .url(httpUrl)
            .header("User-Agent", CompanionUserAgent.VALUE)
            .build()
        client.newCall(request).await().use { response ->
            if (response.code !in 200..299) throw ShardMapLoaderException.HttpStatus(response.code)
            return response.body.bytes()
        }
    }
}

/**
 * Loads the shard map and applies monotonic versioning. The map URL is the
 * `resolver=` value from the pairing QR, fetched verbatim. For the official
 * resolver the loader also races mirror copies; see [ShardMapRaceArbiter] for
 * who wins. Mirrors ShardMapLoader.swift (a Swift actor; here a class whose
 * state is guarded by a lock that is never held across a suspension, which
 * gives the same interleaving as actor reentrancy).
 *
 * @param fallbackURLs mirrors to race; null for the defaults ([ShardMapMirrors]).
 * @param fallbackDelayMillis how long the primary's map is preferred over a mirror's.
 * @param dispatcher where fetches and the delay run. Tests pass a virtual-time dispatcher.
 * @param clock monotonic milliseconds, for durations in failure reports.
 */
class ShardMapLoader(
    private val resolverURL: String,
    fallbackURLs: List<String>? = null,
    private val fallbackDelayMillis: Long = 2_000,
    private val mirrorTiming: ShardMapMirrorTiming = ShardMapMirrorTiming.AFTER_DELAY,
    private val fetcher: ShardMapFetching = OkHttpShardMapFetcher(),
    initialHighestVersion: Long? = null,
    private val floorStore: ShardMapVersionFloorStore? = null,
    dispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val clock: () -> Long = ::monotonicMillis,
) {
    private val fallbackURLs: List<String> = fallbackURLs ?: ShardMapMirrors.fallbackURLs(resolverURL)
    private val scope = CoroutineScope(SupervisorJob() + dispatcher)
    private val lock = Any()

    /** The latest blocking fetch's running record, for failureSoFar() outside a [ShardMapFetchScope]. */
    private var progress: ShardMapFetchProgress? = null
    private var backgroundRefreshInFlight = false

    /** The highest map version adopted so far (or the seeded floor), or null. */
    var highestVersion: Long? = run {
        // The higher of an explicit seed and the persisted floor.
        val persisted = floorStore?.floor(resolverURL)
        listOfNotNull(initialHighestVersion, persisted).maxOrNull()
    }
        get() = synchronized(lock) { field }
        private set

    /** The most recently adopted map, or null before the first successful load. */
    var current: ShardMap? = null
        get() = synchronized(lock) { field }
        private set

    /** Every URL a fetch tries, primary first. */
    val sourceURLs: List<String>
        get() = listOf(resolverURL) + fallbackURLs

    /**
     * Fetches and validates the latest map and adopts it if the monotonic rule
     * allows. Returns the current map afterwards. Throws [ShardMapFetchError]
     * when no source produced a usable map, leaving the adopted map untouched.
     */
    suspend fun refresh(): ShardMap? = refresh(recordingProgress = true)

    private suspend fun refresh(recordingProgress: Boolean): ShardMap? {
        val map = fetchMap(recordingProgress)
        synchronized(lock) {
            if (!wouldAdopt(map.version, current != null, highestVersion)) {
                CompanionLog.log { "shardmap: fetched v${map.version} not newer than current v${highestVersion ?: 0}; keeping current" }
                return current
            }
            current = map
            highestVersion = map.version
        }
        floorStore?.setFloor(map.version, resolverURL)
        CompanionLog.log { "shardmap: adopted v${map.version} (${map.ranges.size} ranges)" }
        return map
    }

    /**
     * What the latest blocking refresh() has found so far, for a caller whose
     * own timeout cut it short. Within a [ShardMapFetchScope] it describes the
     * refresh() made in that scope. Null after a successful fetch.
     */
    suspend fun failureSoFar(): ShardMapFetchError? {
        val scoped = currentCoroutineContext()[ShardMapFetchScope]
        val record = if (scoped != null) scoped.progress else synchronized(lock) { progress }
        return record?.report(clock())
    }

    /** Refreshes without blocking the caller, deduplicated. Failures are swallowed. */
    fun refreshInBackground() {
        synchronized(lock) {
            if (backgroundRefreshInFlight) return
            backgroundRefreshInFlight = true
        }
        scope.launch {
            try {
                refresh(recordingProgress = false)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // The caller already holds a usable map; the next call retries.
            } finally {
                synchronized(lock) { backgroundRefreshInFlight = false }
            }
        }
    }

    /** The host owning [bucket] per the adopted map, or null. */
    fun currentHost(bucket: Int): String? = current?.host(bucket)

    private suspend fun fetchMap(recordingProgress: Boolean): ShardMap {
        if (resolverURL.toHttpUrlOrNull() == null) throw ShardMapLoaderException.InvalidResolverURL(resolverURL)
        val sources = listOf(resolverURL) + fallbackURLs.filter { it.toHttpUrlOrNull() != null }
        val record = ShardMapFetchProgress(sources)
        if (recordingProgress) {
            synchronized(lock) { progress = record }
            currentCoroutineContext()[ShardMapFetchScope]?.progress = record
        }
        val arbiter = synchronized(lock) { ShardMapRaceArbiter(sources.size, highestVersion, current != null) }
        return race(sources, arbiter, record)
    }

    /**
     * Fetches the primary and the mirrors (started per [mirrorTiming]) and lets
     * [arbiter] pick the winner. The fetches are launched in the loader's own
     * scope rather than as children, because not every fetcher honors
     * cancellation: on exit the losers are cancelled without waiting for them.
     */
    private suspend fun race(
        sources: List<String>,
        arbiter: ShardMapRaceArbiter,
        record: ShardMapFetchProgress,
    ): ShardMap {
        val outcomes = Channel<ShardMapRaceOutcome>(Channel.UNLIMITED)
        val jobs = mutableListOf<Job>()
        fun start(index: Int) {
            val url = sources[index]
            // Recorded before the job exists, so a launched source is never missing from the report.
            val startedAt = clock()
            record.started(index, startedAt)
            jobs += scope.launch {
                try {
                    val map = fetchMap(url)
                    record.succeeded(index)
                    outcomes.trySend(ShardMapRaceOutcome.Map(map, index))
                } catch (e: Throwable) {
                    val duration = (clock() - startedAt) / 1000.0
                    record.failed(index, e, duration)
                    outcomes.trySend(ShardMapRaceOutcome.Failed(e, index, duration))
                }
            }
        }
        var mirrorsStarted = false
        fun startMirrors() {
            if (mirrorsStarted) return
            mirrorsStarted = true
            for (index in 1 until sources.size) start(index)
        }
        try {
            start(0)
            if (mirrorTiming == ShardMapMirrorTiming.WITH_PRIMARY) startMirrors()
            jobs += scope.launch {
                delay(fallbackDelayMillis.coerceAtLeast(0))
                outcomes.trySend(ShardMapRaceOutcome.DelayElapsed)
            }
            while (true) {
                val outcome = outcomes.receive()
                // An outdated copy is a failure only the arbiter recognizes.
                if (outcome is ShardMapRaceOutcome.Map) {
                    arbiter.rejection(outcome.map, outcome.index)?.let { record.failed(outcome.index, it) }
                }
                val decision = arbiter.handle(outcome)
                if (!arbiter.primaryHasPriority) startMirrors()
                when (decision) {
                    ShardMapRaceArbiter.Decision.Wait -> continue
                    is ShardMapRaceArbiter.Decision.Win -> {
                        record.finish(succeeded = true)
                        if (decision.index > 0) {
                            CompanionLog.log { "shardmap: primary unavailable; using mirror ${sources[decision.index]}" }
                        }
                        return decision.map
                    }
                    ShardMapRaceArbiter.Decision.Fail -> {
                        record.finish(succeeded = false)
                        throw record.failure()
                    }
                }
            }
        } catch (e: CancellationException) {
            // The caller gave up. Stop the clock on the sources still waiting, for failureSoFar().
            record.abandon(clock())
            throw e
        } finally {
            jobs.forEach { it.cancel() }
            outcomes.close()
        }
    }

    /** GET, decode, and validate one source. An invalid map counts as a failed fetch. */
    private suspend fun fetchMap(url: String): ShardMap {
        val data = try {
            fetcher.data(url)
        } catch (e: Throwable) {
            if (ShardMapFetchError.isFailureWorthLogging(e)) {
                CompanionLog.log { "shardmap: GET $url failed: $e" }
            }
            throw e
        }
        val map = try {
            ShardMap.decode(data.toString(Charsets.UTF_8))
        } catch (_: SerializationException) {
            CompanionLog.log { "shardmap: GET $url returned an undecodable body (${data.size} bytes)" }
            throw ShardMapLoaderException.MalformedMap()
        } catch (_: IllegalArgumentException) {
            CompanionLog.log { "shardmap: GET $url returned an undecodable body (${data.size} bytes)" }
            throw ShardMapLoaderException.MalformedMap()
        }
        try {
            map.validate()
        } catch (e: ShardMap.ValidationException) {
            CompanionLog.log { "shardmap: v${map.version} from $url failed validation: ${e.message}; not adopting" }
            throw e
        }
        return map
    }

    companion object {
        /**
         * The monotonicity rule. With a map loaded, adopt only a strictly newer
         * version. With none yet (a fresh start), adopt one equal to the floor
         * too, so a relaunch against an unchanged publisher picks a host; one
         * below the floor is the stale-edge regression the floor exists to prevent.
         */
        internal fun wouldAdopt(version: Long, hasCurrentMap: Boolean, highestVersion: Long?): Boolean {
            if (highestVersion == null) return true
            return if (hasCurrentMap) version > highestVersion else version >= highestVersion
        }
    }
}
