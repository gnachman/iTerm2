package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.serialization.SerializationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import kotlin.random.Random

/** Ports RelaySignalTests, ShardMapTests, ShardMapMirrors cases, and RelayReconnectBackoffTests. */
class RelaySignalAndShardMapTest {
    // RelaySignal

    @Test
    fun ws4421IsReResolve() {
        assertEquals(RelaySignal.ReResolve(null), RelaySignal.forWebSocketClose(4421, ""))
    }

    @Test
    fun reshardSentinelIsReResolveEvenWithoutTheCode() {
        assertEquals(RelaySignal.ReResolve(null), RelaySignal.forWebSocketClose(0, "reshard"))
        assertEquals(RelaySignal.ReResolve("relay2.iterm2.com"), RelaySignal.forWebSocketClose(1000, "reshard relay2.iterm2.com"))
        assertEquals(RelaySignal.ReResolve(null), RelaySignal.forWebSocketClose(0, "RESHARD"))
    }

    @Test
    fun reshardPrefixDoesNotMatchResharding() {
        assertEquals(RelaySignal.RetryHere, RelaySignal.forWebSocketClose(1000, "resharding"))
        // 4421 with a non-sentinel reason re-resolves but yields no owner hint.
        assertEquals(RelaySignal.ReResolve(null), RelaySignal.forWebSocketClose(4421, "resharding now"))
    }

    @Test
    fun http421IsReResolveWithTheOwnerFromTheHeader() {
        assertEquals(RelaySignal.ReResolve("relay3.iterm2.com"), RelaySignal.forHttpStatus(421, "relay3.iterm2.com"))
    }

    @Test
    fun longBackoffIsMatchedByCodeAndReason() {
        assertEquals(
            RelaySignal.LongBackoff(RelaySignal.LongBackoffReason.DAILY_QUOTA),
            RelaySignal.forWebSocketClose(1008, "daily quota exceeded"),
        )
        assertEquals(
            RelaySignal.LongBackoff(RelaySignal.LongBackoffReason.DISPLACED),
            RelaySignal.forWebSocketClose(1000, "displaced"),
        )
        for (reason in listOf("bad hello", "mac offline", "rate limited", "frame rate exceeded", "admission timeout")) {
            assertEquals(reason, RelaySignal.RetryHere, RelaySignal.forWebSocketClose(1008, reason))
        }
        assertEquals(RelaySignal.RetryHere, RelaySignal.forWebSocketClose(1000, ""))
        assertEquals(RelaySignal.RetryHere, RelaySignal.forWebSocketClose(1008, "displaced"))
        assertEquals(RelaySignal.RetryHere, RelaySignal.forWebSocketClose(1000, "daily quota exceeded"))
    }

    @Test
    fun httpStatusClasses() {
        for (status in listOf(429, 500, 502, 503)) assertEquals(RelaySignal.RetryHere, RelaySignal.forHttpStatus(status))
        for (status in listOf(400, 403, 404, 413)) assertEquals(RelaySignal.Fatal, RelaySignal.forHttpStatus(status))
    }

    @Test
    fun transportExceptionBridge() {
        assertTrue(RelaySignal.ReResolve("h").transportException() is TransportException.ReResolve)
        assertEquals("h", (RelaySignal.ReResolve("h").transportException() as TransportException.ReResolve).ownerHint)
        assertTrue(
            RelaySignal.LongBackoff(RelaySignal.LongBackoffReason.DAILY_QUOTA).transportException() is TransportException.QuotaExceeded,
        )
        assertTrue(
            RelaySignal.LongBackoff(RelaySignal.LongBackoffReason.DISPLACED).transportException() is TransportException.Displaced,
        )
        assertNull(RelaySignal.RetryHere.transportException())
        assertNull(RelaySignal.Fatal.transportException())
    }

    // ShardMap

    private fun entry(low: Int, high: Int, host: String = "relay1.iterm2.com") = ShardMap.Entry(low, high, host)

    private inline fun <reified T : ShardMap.ValidationException> assertInvalid(map: ShardMap) {
        try {
            map.validate()
            fail("expected ${T::class.simpleName}")
        } catch (e: ShardMap.ValidationException) {
            assertTrue("got $e", e is T)
        }
    }

    @Test
    fun decodesTheExampleAndIgnoresUnknownKeys() {
        val map = ShardMap.decode(
            """{ "version": 37, "extra": 1, "ranges": [
                 { "low": 0, "high": 32767, "host": "relay1.iterm2.com" },
                 { "low": 32768, "high": 65535, "host": "relay2.iterm2.com" } ] }""",
        )
        assertEquals(37, map.version)
        map.validate()
        assertEquals("relay1.iterm2.com", map.host(0))
        assertEquals("relay1.iterm2.com", map.host(32767))
        assertEquals("relay2.iterm2.com", map.host(32768))
        assertEquals("relay2.iterm2.com", map.host(65535))
        assertNull(map.host(65536))
        assertNull(map.host(-1))
    }

    @Test
    fun decodesAVersionPast32Bits() {
        // Swift's Int is 64 bits, so a map version may exceed Int.MAX_VALUE.
        val map = ShardMap.decode("""{"version":4294967296,"ranges":[{"low":0,"high":65535,"host":"relay1.iterm2.com"}]}""")
        assertEquals(4_294_967_296L, map.version)
    }

    @Test
    fun malformedJsonThrows() {
        try {
            ShardMap.decode("""{"version":"x"}""")
            fail("expected an exception")
        } catch (_: SerializationException) {
        }
    }

    @Test
    fun validatesWrapArcsAndOutOfOrderRanges() {
        ShardMap(1, listOf(entry(0, 65535))).validate()
        ShardMap(1, listOf(entry(60000, 65535, "a"), entry(10000, 59999, "b"), entry(0, 9999, "a"))).validate()
        assertEquals("a", ShardMap(1, listOf(entry(60000, 65535, "a"), entry(0, 59999, "b"))).host(65000))
    }

    @Test
    fun rejectsMalformedMaps() {
        assertInvalid<ShardMap.ValidationException.GapOrOverlap>(ShardMap(1, listOf(entry(0, 100), entry(102, 65535))))
        assertInvalid<ShardMap.ValidationException.GapOrOverlap>(ShardMap(1, listOf(entry(0, 100), entry(100, 65535))))
        assertInvalid<ShardMap.ValidationException.GapOrOverlap>(ShardMap(1, listOf(entry(0, 65000))))
        assertInvalid<ShardMap.ValidationException.EmptyRanges>(ShardMap(1, emptyList()))
        assertInvalid<ShardMap.ValidationException.EmptyHost>(ShardMap(1, listOf(entry(0, 65535, ""))))
        assertInvalid<ShardMap.ValidationException.InvalidRange>(ShardMap(1, listOf(entry(10, 5))))
        assertInvalid<ShardMap.ValidationException.InvalidRange>(ShardMap(1, listOf(entry(0, 65536))))
        assertInvalid<ShardMap.ValidationException.NegativeVersion>(ShardMap(-1, listOf(entry(0, 65535))))
    }

    @Test
    fun hostsMustBeBareAuthorities() {
        for (host in listOf("relay1.iterm2.com", "127.0.0.1", "127.0.0.1:8787", "[::1]:8787", "relay-1.example")) {
            assertTrue(host, ShardMap.isBareAuthority(host))
        }
        for (host in listOf(
            "https://relay1", "relay1/x", "user@relay1", "relay1?q", "relay1#f", "relay 1", "Relay1.iterm2.com", "relay1.iterm2.com.", "",
        )) {
            assertFalse(host, ShardMap.isBareAuthority(host))
        }
        assertInvalid<ShardMap.ValidationException.InvalidHost>(ShardMap(1, listOf(entry(0, 65535, "https://relay1"))))
    }

    // Mirrors

    @Test
    fun onlyTheOfficialResolverGetsTheGitHubPagesMirror() {
        assertEquals(listOf(ShardMapMirrors.GITHUB_PAGES_URL), ShardMapMirrors.fallbackURLs("https://resolver.iterm2.com/shardmap.json"))
        assertEquals(listOf(ShardMapMirrors.GITHUB_PAGES_URL), ShardMapMirrors.fallbackURLs("HTTPS://Resolver.iTerm2.com/shardmap.json"))
        assertTrue(ShardMapMirrors.fallbackURLs("https://resolver.example.com/shardmap.json").isEmpty())
        assertTrue(ShardMapMirrors.fallbackURLs("https://resolver.iterm2.com:8443/shardmap.json").isEmpty())
        assertTrue(ShardMapMirrors.fallbackURLs("https://resolver.iterm2.com/other.json").isEmpty())
        assertTrue(ShardMapMirrors.fallbackURLs("http://resolver.iterm2.com/shardmap.json").isEmpty())
    }

    // Floor store

    @Test
    fun inMemoryFloorStoreIsMonotonicPerResolver() {
        val store = InMemoryShardMapVersionFloorStore()
        assertNull(store.floor("a"))
        store.setFloor(0, "a")
        assertEquals(0L, store.floor("a"))
        store.setFloor(5, "a")
        store.setFloor(3, "a")
        assertEquals(5L, store.floor("a"))
        assertNull(store.floor("b"))
    }

    // Backoff

    @Test
    fun backoffWindowsGrowToTheCap() {
        val backoff = RelayReconnectBackoff()
        assertEquals(3.0, backoff.jitterUpperBound(1), 0.0)
        assertEquals(4.0, backoff.jitterUpperBound(2), 0.0)
        assertEquals(8.0, backoff.jitterUpperBound(3), 0.0)
        assertEquals(16.0, backoff.jitterUpperBound(4), 0.0)
        assertEquals(30.0, backoff.jitterUpperBound(5), 0.0)
        assertEquals(30.0, backoff.jitterUpperBound(50), 0.0)
        val random = Random(1)
        for (n in 1..20) {
            repeat(50) {
                val delay = backoff.delaySeconds(n, random)
                assertTrue(delay >= 0.0 && delay <= backoff.jitterUpperBound(n))
            }
        }
        val custom = RelayReconnectBackoff(initialJitterSeconds = 1.0, baseSeconds = 0.5, capSeconds = 5.0)
        assertEquals(1.0, custom.jitterUpperBound(1), 0.0)
        assertEquals(2.0, custom.jitterUpperBound(2), 0.0)
        assertEquals(5.0, custom.jitterUpperBound(10), 0.0)
    }
}
