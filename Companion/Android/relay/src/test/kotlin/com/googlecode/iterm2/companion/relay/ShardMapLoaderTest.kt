package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.SocketTimeoutException
import java.net.UnknownHostException

/** A canned, thread-safe fetcher. Ports the stubs in ShardMapLoaderTests and ShardMapLoaderFallbackTests. */
class FakeFetcher : ShardMapFetching {
    sealed class Response {
        class Data(val text: String) : Response()

        class Fail(val error: Throwable) : Response()

        /** Never completes on its own; ends when cancelled. */
        object Hang : Response()

        /** Never completes, even when cancelled, until [releaseStuck]. */
        object IgnoreCancellation : Response()

        /** Answers once [gate] completes. */
        class Gated(val gate: CompletableDeferred<Unit>, val text: String) : Response()
    }

    private val responses = HashMap<String, Response>()
    private val requestedURLs = mutableListOf<String>()
    private val stuck = CompletableDeferred<Unit>()

    val requested: List<String>
        get() = synchronized(this) { requestedURLs.toList() }

    fun set(url: String, response: Response) {
        synchronized(this) { responses[url] = response }
    }

    fun releaseStuck() {
        stuck.complete(Unit)
    }

    override suspend fun data(url: String): ByteArray {
        val response = synchronized(this) {
            requestedURLs.add(url)
            responses[url]
        }
        return when (response) {
            is Response.Data -> response.text.toByteArray()
            is Response.Fail -> throw response.error
            Response.Hang -> awaitCancellation()
            Response.IgnoreCancellation -> {
                withContext(NonCancellable) { stuck.await() }
                throw SocketTimeoutException("timed out")
            }
            is Response.Gated -> {
                response.gate.await()
                response.text.toByteArray()
            }
            null -> throw ShardMapLoaderException.HttpStatus(404)
        }
    }
}

fun mapJSON(version: Int, host: String = "relay1.iterm2.com") =
    """{ "version": $version, "ranges": [ { "low": 0, "high": 65535, "host": "$host" } ] }"""

/** Ports ShardMapLoaderTests, ShardMapLoaderFallbackTests, and ShardHostResolverTests, on virtual time. */
@OptIn(ExperimentalCoroutinesApi::class)
class ShardMapLoaderTest {
    private val primary = "https://resolver.example.com/shardmap.json"
    private val mirror1 = "https://mirror1.example.com/shardmap.json"
    private val mirror2 = "https://mirror2.example.com/shardmap.json"
    private val fetcher = FakeFetcher()

    private fun TestScope.loader(
        mirrors: List<String> = emptyList(),
        timing: ShardMapMirrorTiming = ShardMapMirrorTiming.AFTER_DELAY,
        seed: Int? = null,
        store: ShardMapVersionFloorStore? = null,
        resolverURL: String = primary,
        fallbackURLs: List<String>? = mirrors,
    ) = ShardMapLoader(
        resolverURL = resolverURL,
        fallbackURLs = fallbackURLs,
        fallbackDelayMillis = 2_000,
        mirrorTiming = timing,
        fetcher = fetcher,
        initialHighestVersion = seed?.toLong(),
        floorStore = store,
        dispatcher = StandardTestDispatcher(testScheduler),
        clock = { testScheduler.currentTime },
    )

    private suspend fun refreshFailure(loader: ShardMapLoader): ShardMapFetchError =
        try {
            loader.refresh()
            fail("expected ShardMapFetchError")
            throw AssertionError()
        } catch (e: ShardMapFetchError) {
            e
        }

    // Monotonic versioning (ShardMapLoaderTests)

    @Test
    fun freshLoadAdoptsTheMap() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(3)))
        val loader = loader()
        assertEquals(3, loader.refresh()!!.version)
        assertEquals(3L, loader.highestVersion)
        assertEquals("relay1.iterm2.com", loader.currentHost(123))
        assertEquals(listOf(primary), fetcher.requested)
    }

    @Test
    fun newerVersionIsAdoptedOlderAndEqualAreNot() = runTest {
        val loader = loader()
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(3, "a.example")))
        loader.refresh()
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(4, "b.example")))
        assertEquals("b.example", loader.refresh()!!.ranges[0].host)
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(2, "c.example")))
        assertEquals("b.example", loader.refresh()!!.ranges[0].host)
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(4, "d.example")))
        assertEquals("b.example", loader.refresh()!!.ranges[0].host)
        assertEquals(4L, loader.highestVersion)
    }

    @Test
    fun aRestartSeededWithAVersionAdoptsThatVersionButNotAnOlderOne() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(7)))
        assertEquals(7, loader(seed = 7).refresh()!!.version)

        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(6)))
        val stale = loader(seed = 7)
        val error = refreshFailure(stale)
        assertTrue(error.attempts.single().error is ShardMapLoaderException.OutdatedMap)
        assertNull(stale.current)
    }

    @Test
    fun theFloorIsPersistedAndSeedsAFreshLoader() = runTest {
        val store = InMemoryShardMapVersionFloorStore()
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(9)))
        loader(store = store).refresh()
        assertEquals(9L, store.floor(primary))

        // A fresh process hitting a lagging edge cannot go backward.
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(8)))
        val relaunched = loader(store = store)
        assertEquals(9L, relaunched.highestVersion)
        refreshFailure(relaunched)
        assertNull(relaunched.current)

        // But it adopts the floor version itself.
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(9)))
        assertEquals(9, loader(store = store).refresh()!!.version)
    }

    @Test
    fun anExplicitSeedAndTheStoreTakeTheHigher() = runTest {
        val store = InMemoryShardMapVersionFloorStore()
        store.setFloor(5, primary)
        assertEquals(8L, loader(seed = 8, store = store).highestVersion)
        assertEquals(5L, loader(seed = 2, store = store).highestVersion)
    }

    @Test
    fun malformedAndInvalidMapsFailAndKeepTheCurrentMap() = runTest {
        val loader = loader()
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(3)))
        loader.refresh()
        fetcher.set(primary, FakeFetcher.Response.Data("<html>captive portal</html>"))
        assertTrue(refreshFailure(loader).attempts.single().error is ShardMapLoaderException.MalformedMap)
        fetcher.set(primary, FakeFetcher.Response.Data("""{"version":4,"ranges":[{"low":0,"high":100,"host":"x"}]}"""))
        assertTrue(refreshFailure(loader).attempts.single().error is ShardMap.ValidationException.GapOrOverlap)
        fetcher.set(primary, FakeFetcher.Response.Fail(ShardMapLoaderException.HttpStatus(500)))
        assertTrue(refreshFailure(loader).attempts.single().error is ShardMapLoaderException.HttpStatus)
        assertEquals(3, loader.current!!.version)
    }

    @Test
    fun anInvalidResolverURLThrows() = runTest {
        try {
            loader(resolverURL = "not a url").refresh()
            fail("expected InvalidResolverURL")
        } catch (_: ShardMapLoaderException.InvalidResolverURL) {
        }
    }

    // Racing the mirrors (ShardMapLoaderFallbackTests)

    @Test
    fun theMirrorWinsWhenThePrimaryHangs() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Hang)
        fetcher.set(mirror1, FakeFetcher.Response.Data(mapJSON(3, "mirror.example")))
        val result = async { loader(listOf(mirror1)).refresh() }
        advanceTimeBy(1_999)
        runCurrent()
        assertFalse("the primary keeps priority until the delay", result.isCompleted)
        assertEquals(listOf(primary), fetcher.requested)
        advanceTimeBy(2)
        runCurrent()
        assertEquals("mirror.example", result.await()!!.ranges[0].host)
    }

    @Test
    fun theMirrorWinsEvenWhenThePrimaryIgnoresCancellation() = runTest {
        fetcher.set(primary, FakeFetcher.Response.IgnoreCancellation)
        fetcher.set(mirror1, FakeFetcher.Response.Data(mapJSON(3, "mirror.example")))
        assertEquals("mirror.example", loader(listOf(mirror1)).refresh()!!.ranges[0].host)
        fetcher.releaseStuck()
    }

    @Test
    fun aPrimaryFailureUsesTheMirrorWithoutWaitingForTheDelay() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Fail(UnknownHostException("resolver.example.com")))
        fetcher.set(mirror1, FakeFetcher.Response.Data(mapJSON(3, "mirror.example")))
        val result = async(start = CoroutineStart.UNDISPATCHED) { loader(listOf(mirror1)).refresh() }
        runCurrent()
        assertTrue(result.isCompleted)
        assertEquals("mirror.example", result.await()!!.ranges[0].host)
        assertEquals(0L, testScheduler.currentTime)
    }

    @Test
    fun afterDelayDoesNotTouchTheMirrorWhenThePrimaryAnswers() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(3)))
        fetcher.set(mirror1, FakeFetcher.Response.Data(mapJSON(3)))
        loader(listOf(mirror1)).refresh()
        assertEquals(listOf(primary), fetcher.requested)
    }

    @Test
    fun withPrimaryFetchesTheMirrorAtOnceButPrefersAPrimaryWithinTheDelay() = runTest {
        val gate = CompletableDeferred<Unit>()
        fetcher.set(primary, FakeFetcher.Response.Gated(gate, mapJSON(3, "primary.example")))
        fetcher.set(mirror1, FakeFetcher.Response.Data(mapJSON(4, "mirror.example")))
        val result = async { loader(listOf(mirror1), ShardMapMirrorTiming.WITH_PRIMARY).refresh() }
        advanceTimeBy(1_000)
        runCurrent()
        assertEquals(setOf(primary, mirror1), fetcher.requested.toSet())
        assertFalse(result.isCompleted)
        gate.complete(Unit)
        assertEquals("primary.example", result.await()!!.ranges[0].host)
    }

    @Test
    fun unusableMirrorsAreSkippedUntilOneServesAValidMap() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Fail(SocketTimeoutException("timed out")))
        fetcher.set(mirror1, FakeFetcher.Response.Data("garbage"))
        fetcher.set(mirror2, FakeFetcher.Response.Data(mapJSON(5, "mirror2.example")))
        assertEquals("mirror2.example", loader(listOf(mirror1, mirror2)).refresh()!!.ranges[0].host)
    }

    @Test
    fun everySourceFailingReportsEveryAttemptPrimaryFirst() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Fail(UnknownHostException("resolver.example.com")))
        fetcher.set(mirror1, FakeFetcher.Response.Fail(ShardMapLoaderException.HttpStatus(503)))
        val error = refreshFailure(loader(listOf(mirror1)))
        assertEquals(listOf(primary, mirror1), error.attempts.map { it.url })
        assertEquals(listOf(false, true), error.attempts.map { it.isMirror })
        assertEquals(
            "Couldn’t get the list of relay servers from resolver.example.com because its address couldn’t be looked up, " +
                "or from its mirror mirror1.example.com because it answered with an error (HTTP 503, service unavailable).",
            error.summary,
        )
    }

    @Test
    fun anOlderMapFromAMirrorIsNotAdopted() = runTest {
        val loader = loader(listOf(mirror1))
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(10, "primary.example")))
        loader.refresh()
        fetcher.set(primary, FakeFetcher.Response.Fail(SocketTimeoutException("timed out")))
        fetcher.set(mirror1, FakeFetcher.Response.Data(mapJSON(9, "mirror.example")))
        val error = refreshFailure(loader)
        assertTrue(error.attempts.any { it.error is ShardMapLoaderException.OutdatedMap })
        assertEquals("primary.example", loader.current!!.ranges[0].host)
    }

    @Test
    fun aStaleMirrorDoesNotBeatASlowPrimaryOnColdStart() = runTest {
        val gate = CompletableDeferred<Unit>()
        fetcher.set(primary, FakeFetcher.Response.Gated(gate, mapJSON(10, "primary.example")))
        fetcher.set(mirror1, FakeFetcher.Response.Data(mapJSON(9, "mirror.example")))
        val result = async { loader(listOf(mirror1), seed = 10).refresh() }
        advanceTimeBy(5_000)
        runCurrent()
        assertFalse(result.isCompleted)
        gate.complete(Unit)
        assertEquals("primary.example", result.await()!!.ranges[0].host)
    }

    @Test
    fun failureSoFarReportsFailuresAndSourcesStillWaiting() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Fail(UnknownHostException("resolver.example.com")))
        fetcher.set(mirror1, FakeFetcher.Response.Hang)
        val loader = loader(listOf(mirror1))
        val result = async { loader.refresh() }
        advanceTimeBy(20_000)
        runCurrent()
        val soFar = loader.failureSoFar()!!
        assertEquals(2, soFar.attempts.size)
        assertTrue(soFar.attempts[0].error is UnknownHostException)
        // The mirror has waited long enough for its silence to count as no response.
        assertTrue(soFar.attempts[1].error is SocketTimeoutException)
        result.cancel()
    }

    @Test
    fun aSourceCutShortIsNotCalledUnresponsive() {
        val progress = ShardMapFetchProgress(listOf(primary))
        progress.started(0, at = 0)
        progress.abandon(at = 5_000)
        val report = progress.report(now = 60_000)!!
        val attempt = report.attempts.single()
        assertTrue(attempt.error is ShardMapLoaderException.CutShort)
        assertEquals(5.0, attempt.durationSeconds!!, 0.0)
        assertFalse(report.isNetworkFailure)
    }

    @Test
    fun failureSoFarInAScopeDescribesThatScopesFetch() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Hang)
        val loader = loader()
        val scope = ShardMapFetchScope()
        val mine = async(scope) { loader.refresh() }
        runCurrent()
        fetcher.set(primary, FakeFetcher.Response.Fail(UnknownHostException("x")))
        // Another caller's fetch fails; the scoped report still describes the first one.
        refreshFailure(loader)
        val scoped = withContext(scope) { loader.failureSoFar() }!!
        assertTrue(scoped.attempts.single().error is ShardMapLoaderException.CutShort)
        assertTrue(loader.failureSoFar()!!.attempts.single().error is UnknownHostException)
        mine.cancel()
    }

    @Test
    fun failureSoFarIsNullAfterASuccessfulFetch() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(1)))
        val loader = loader()
        loader.refresh()
        assertNull(loader.failureSoFar())
    }

    @Test
    fun theDefaultResolverGetsItsMirrorByDefault() = runTest {
        val official = "https://resolver.iterm2.com/shardmap.json"
        val loader = loader(resolverURL = official, fallbackURLs = null)
        assertEquals(listOf(official, ShardMapMirrors.GITHUB_PAGES_URL), loader.sourceURLs)
    }

    // ShardHostResolver (ShardHostResolverTests)

    private val code = PairingCode(ByteArray(32) { 1 }, "pid-7", resolverURL = primary)
    private val bucket = RelayRoom.bucket(code.responderStaticPublicKey, code.pairingID)

    private fun TestScope.resolver() =
        ShardHostResolver(primary, fetcher, dispatcher = StandardTestDispatcher(testScheduler))

    @Test
    fun resolvesTheBucketToAnOrigin() = runTest {
        // Two hosts split right at this pairing's bucket, so only the bucket lookup picks “a”.
        val ranges = if (bucket < 65535) {
            """{"low":0,"high":$bucket,"host":"a.example"},{"low":${bucket + 1},"high":65535,"host":"b.example"}"""
        } else {
            """{"low":0,"high":${bucket - 1},"host":"b.example"},{"low":$bucket,"high":65535,"host":"a.example"}"""
        }
        fetcher.set(primary, FakeFetcher.Response.Data("""{"version":1,"ranges":[$ranges]}"""))
        assertEquals("https://a.example", resolver().relayOrigin(code))
    }

    @Test
    fun aCachedHostSurvivesAFetchBlipAndRefreshesInTheBackground() = runTest {
        val resolver = resolver()
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(1, "a.example")))
        assertEquals("https://a.example", resolver.relayOrigin(code))
        fetcher.set(primary, FakeFetcher.Response.Fail(SocketTimeoutException("timed out")))
        assertEquals("https://a.example", resolver.relayOrigin(code))
        // A later background refresh picks up a reshard for the next connect.
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(2, "b.example")))
        assertEquals("https://a.example", resolver.relayOrigin(code))
        runCurrent()
        assertEquals("https://b.example", resolver.relayOrigin(code))
    }

    @Test
    fun forceFreshPicksUpTheNewOwnerAfterAReshard() = runTest {
        val resolver = resolver()
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(1, "a.example")))
        resolver.relayOrigin(code)
        fetcher.set(primary, FakeFetcher.Response.Data(mapJSON(2, "b.example")))
        assertEquals("https://b.example", resolver.relayOrigin(code, forceFresh = true))
    }

    @Test
    fun aCodeThatIsNotResolvedModeThrows() = runTest {
        try {
            resolver().relayOrigin(PairingCode(ByteArray(32), "p", relayOrigin = "https://relay.example.com"))
            fail("expected ConnectionFailed")
        } catch (_: TransportException.ConnectionFailed) {
        }
    }

    @Test
    fun aFailedFirstFetchThrowsTheFetchError() = runTest {
        fetcher.set(primary, FakeFetcher.Response.Fail(UnknownHostException("x")))
        try {
            resolver().relayOrigin(code)
            fail("expected ShardMapFetchError")
        } catch (e: ShardMapFetchError) {
            assertTrue(e.isNetworkFailure)
            assertNotNull(e.summary)
        }
    }

    @Test
    fun theResolverCacheReusesAResolverForTheSameKey() {
        val cache = ShardResolverCache()
        val token = Any()
        val first = cache.resolver(primary, token, fetcher)
        assertSame(first, cache.resolver(primary, token, fetcher))
        assertFalse(first === cache.resolver(primary, Any(), fetcher))
        assertFalse(first === cache.resolver(mirror1, token, fetcher))
    }
}
