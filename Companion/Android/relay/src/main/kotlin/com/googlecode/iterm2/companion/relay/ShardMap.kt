package com.googlecode.iterm2.companion.relay

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * The shard map: a versioned JSON file served from a CDN that maps bucket
 * ranges to relay hostnames. In resolved mode the pairing QR carries its URL.
 * Pure value type with validation and the bucket-to-host lookup. Mirrors
 * ShardMap.swift. The map is not signed: its integrity rests on TLS to the
 * resolver (and its mirrors), on the redirect refusal in [RelayHttp], on the
 * validation here, and on the monotonic version floor in [ShardMapLoader].
 *
 * Example:
 * ```
 * { "version": 37,
 *   "ranges": [ { "low": 0, "high": 32767, "host": "relay1.iterm2.com" },
 *               { "low": 32768, "high": 65535, "host": "relay2.iterm2.com" } ] }
 * ```
 */
@Serializable
data class ShardMap(
    /** Monotonic version. Clients ignore any map older than the newest they have seen. */
    /** Swift's Int: 64 bits. */
    val version: Long,
    /** Inclusive bucket ranges. A valid map's ranges exactly tile [0, EXPECTED_BUCKETS - 1]. */
    val ranges: List<Entry>,
) {
    @Serializable
    data class Entry(val low: Int, val high: Int, val host: String)

    sealed class ValidationException(message: String) : Exception(message) {
        class NegativeVersion : ValidationException("negative version")

        class EmptyRanges : ValidationException("no ranges")

        class EmptyHost : ValidationException("a range has an empty host")

        /** A host that is not a bare authority. The same string is the connect target, cert SAN, and proof origin. */
        class InvalidHost(val host: String) : ValidationException("invalid host $host")

        class InvalidRange(val low: Int, val high: Int) : ValidationException("invalid range $low-$high")

        /** The ranges do not exactly tile the bucket space. */
        class GapOrOverlap : ValidationException("ranges have a gap or overlap")
    }

    /** Throws [ValidationException] unless this map is well formed. */
    fun validate() {
        if (version < 0) throw ValidationException.NegativeVersion()
        if (ranges.isEmpty()) throw ValidationException.EmptyRanges()
        for (range in ranges) {
            if (range.host.isEmpty()) throw ValidationException.EmptyHost()
            if (!isBareAuthority(range.host)) throw ValidationException.InvalidHost(range.host)
            if (range.low < 0 || range.high >= EXPECTED_BUCKETS || range.low > range.high) {
                throw ValidationException.InvalidRange(range.low, range.high)
            }
        }
        var expectedNext = 0
        for (range in ranges.sortedBy { it.low }) {
            if (range.low != expectedNext) throw ValidationException.GapOrOverlap()
            expectedNext = range.high + 1
        }
        if (expectedNext != EXPECTED_BUCKETS) throw ValidationException.GapOrOverlap()
    }

    /** The host owning [bucket], or null if it is out of range or uncovered. */
    fun host(forBucket: Int): String? {
        if (forBucket !in 0 until EXPECTED_BUCKETS) return null
        return ranges.firstOrNull { forBucket in it.low..it.high }?.host
    }

    companion object {
        /** Fixed forever: changing it rehashes every pairing. */
        const val EXPECTED_BUCKETS = 65536

        private val json = Json { ignoreUnknownKeys = true }

        /** Decodes (without validating). Throws on malformed JSON. */
        fun decode(text: String): ShardMap = json.decodeFromString(serializer(), text)

        /**
         * A bare authority: no scheme, path, userinfo, query, fragment, or
         * whitespace; lowercase; no trailing dot. Mirrors the Node isBareAuthority check.
         */
        internal fun isBareAuthority(host: String): Boolean {
            if (host.isEmpty() || host.endsWith(".")) return false
            for (ch in host) {
                if (ch == '/' || ch == '@' || ch == '?' || ch == '#') return false
                if (ch.isWhitespace() || ch.isUpperCase()) return false
            }
            return true
        }
    }
}

/**
 * Durable persistence of the highest shard-map version adopted per resolver
 * URL, so the monotonic floor survives an app relaunch. The app supplies the
 * persistent implementation (SharedPreferences or DataStore). Mirrors
 * ShardMapVersionFloorStore.swift.
 */
interface ShardMapVersionFloorStore {
    /** The highest version ever adopted for [resolverURL], or null if none. */
    fun floor(resolverURL: String): Long?

    /** Persists [version]. Implementations MUST never lower a stored floor. */
    fun setFloor(version: Long, resolverURL: String)
}

/** An in-memory [ShardMapVersionFloorStore], monotonic per resolver. For tests and as a reference. */
class InMemoryShardMapVersionFloorStore : ShardMapVersionFloorStore {
    private val floors = HashMap<String, Long>()

    @Synchronized
    override fun floor(resolverURL: String): Long? = floors[resolverURL]

    @Synchronized
    override fun setFloor(version: Long, resolverURL: String) {
        val existing = floors[resolverURL]
        if (existing == null || version > existing) floors[resolverURL] = version
    }
}

/** When the loader starts fetching the map's mirrors. Mirrors ShardMapMirrorTiming. */
enum class ShardMapMirrorTiming {
    /** Alongside the primary. For the phone, which refreshes rarely. */
    WITH_PRIMARY,

    /** Only once the fallback delay elapses or the primary fails. */
    AFTER_DELAY,
}

/** Fallback copies of the official shard map. Mirrors ShardMapMirrors.swift. */
object ShardMapMirrors {
    internal const val OFFICIAL_RESOLVER_HOST = "resolver.iterm2.com"
    internal const val OFFICIAL_RESOLVER_PATH = "/shardmap.json"
    internal const val GITHUB_PAGES_URL = "https://gnachman.github.io/iterm2-companion-relay/shardmap.json"

    /** Only the official resolver has mirrors: a self-hosted one must never fall back to the official map. */
    fun fallbackURLs(resolverURL: String): List<String> {
        val uri = try {
            java.net.URI(resolverURL)
        } catch (_: java.net.URISyntaxException) {
            return emptyList()
        }
        val official = uri.scheme?.lowercase() == "https" &&
            uri.host?.lowercase() == OFFICIAL_RESOLVER_HOST &&
            uri.port == -1 &&
            uri.rawPath == OFFICIAL_RESOLVER_PATH
        return if (official) listOf(GITHUB_PAGES_URL) else emptyList()
    }
}
