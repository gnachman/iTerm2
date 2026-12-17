package com.googlecode.iterm2.companion.relay

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import kotlin.coroutines.cancellation.CancellationException

/** Ports ShardMapRaceArbiterTests.swift. Index 0 is the primary. */
class ShardMapRaceArbiterTest {
    private fun map(version: Int) = ShardMap(version.toLong(), listOf(ShardMap.Entry(0, 65535, "v$version.iterm2.com")))

    private fun arbiter(floor: Int? = null) = ShardMapRaceArbiter(2, floor?.toLong(), hasCurrentMap = false)

    private fun warm(loaded: Int, sources: Int = 2) = ShardMapRaceArbiter(sources, loaded.toLong(), hasCurrentMap = true)

    private fun mapOutcome(version: Int, index: Int) = ShardMapRaceOutcome.Map(map(version), index)

    private fun failed(index: Int, error: Throwable = SocketTimeoutException("timed out")) =
        ShardMapRaceOutcome.Failed(error, index, 1.0)

    /** (version, index) of a win, or null. */
    private fun winner(decision: ShardMapRaceArbiter.Decision): Pair<Int, Int>? =
        (decision as? ShardMapRaceArbiter.Decision.Win)?.let { it.map.version.toInt() to it.index }

    private fun assertWait(decision: ShardMapRaceArbiter.Decision) = assertSame(ShardMapRaceArbiter.Decision.Wait, decision)

    private fun assertFail(decision: ShardMapRaceArbiter.Decision) = assertSame(ShardMapRaceArbiter.Decision.Fail, decision)

    private fun assertOutdated(rejection: ShardMapLoaderException?, served: Int, latestSeen: Int) {
        val outdated = rejection as ShardMapLoaderException.OutdatedMap
        assertEquals(served.toLong(), outdated.served)
        assertEquals(latestSeen.toLong(), outdated.latestSeen)
    }

    @Test
    fun primaryWinsImmediately() {
        assertEquals(3 to 0, winner(arbiter().handle(mapOutcome(3, 0))))
    }

    @Test
    fun primaryWinsEvenWhenNotNewerIfAMapIsLoaded() {
        assertEquals(10 to 0, winner(warm(10).handle(mapOutcome(10, 0))))
    }

    @Test
    fun primaryAtTheFloorWinsOnColdStart() {
        assertEquals(10 to 0, winner(arbiter(10).handle(mapOutcome(10, 0))))
    }

    @Test
    fun stalePrimaryOnColdStartLetsAHeldMirrorWin() {
        val a = arbiter(12)
        assertWait(a.handle(mapOutcome(12, 1)))
        assertEquals(12 to 1, winner(a.handle(mapOutcome(11, 0))))
    }

    @Test
    fun stalePrimaryOnColdStartLetsALaterMirrorWin() {
        val a = arbiter(12)
        assertWait(a.handle(mapOutcome(11, 0)))
        assertFalse(a.primaryHasPriority)
        assertEquals(12 to 1, winner(a.handle(mapOutcome(12, 1))))
    }

    @Test
    fun stalePrimaryOnColdStartWithNothingBetterFails() {
        val a = arbiter(12)
        assertOutdated(a.rejection(map(11), 0), 11, 12)
        assertWait(a.handle(mapOutcome(11, 0)))
        assertFail(a.handle(failed(1)))
    }

    @Test
    fun usefulMirrorIsHeldUntilTheDelayElapses() {
        val a = arbiter()
        assertWait(a.handle(mapOutcome(3, 1)))
        assertEquals(3 to 1, winner(a.handle(ShardMapRaceOutcome.DelayElapsed)))
    }

    @Test
    fun usefulMirrorWinsWhenThePrimaryFails() {
        val a = arbiter()
        assertWait(a.handle(mapOutcome(3, 1)))
        assertEquals(3 to 1, winner(a.handle(failed(0))))
    }

    @Test
    fun staleMirrorDoesNotWinAfterTheDelay() {
        val a = arbiter(10)
        assertWait(a.handle(mapOutcome(9, 1)))
        assertWait(a.handle(ShardMapRaceOutcome.DelayElapsed))
        assertEquals(10 to 0, winner(a.handle(mapOutcome(10, 0))))
    }

    @Test
    fun staleMirrorArrivingAfterTheDelayDoesNotWin() {
        val a = arbiter(10)
        assertWait(a.handle(ShardMapRaceOutcome.DelayElapsed))
        assertWait(a.handle(mapOutcome(9, 1)))
        assertEquals(10 to 0, winner(a.handle(mapOutcome(10, 0))))
    }

    @Test
    fun staleMirrorIsAFailedAttemptWhenNothingElseIsLeft() {
        val a = arbiter(10)
        assertOutdated(a.rejection(map(9), 1), 9, 10)
        assertWait(a.handle(mapOutcome(9, 1)))
        assertFail(a.handle(failed(0)))
    }

    @Test
    fun mirrorServingTheLoadedVersionWinsWhenThePrimaryFails() {
        val a = warm(10)
        assertWait(a.handle(mapOutcome(10, 1)))
        assertEquals(10 to 1, winner(a.handle(failed(0))))
    }

    @Test
    fun mirrorServingTheLoadedVersionWinsAfterThePrimaryFailed() {
        val a = warm(10)
        assertWait(a.handle(failed(0)))
        assertEquals(10 to 1, winner(a.handle(mapOutcome(10, 1))))
    }

    @Test
    fun mirrorOlderThanTheLoadedMapIsOutdated() {
        val a = warm(10)
        assertOutdated(a.rejection(map(9), 1), 9, 10)
        assertWait(a.handle(mapOutcome(9, 1)))
        assertFail(a.handle(failed(0)))
    }

    @Test
    fun mapsThatCanWinAreNotRejected() {
        val a = warm(10)
        assertNull(a.rejection(map(9), 0))
        assertNull(a.rejection(map(10), 0))
        assertNull(a.rejection(map(10), 1))
        assertNull(a.rejection(map(11), 1))
    }

    @Test
    fun heldNewerMirrorBeatsAPrimaryWithNothingNew() {
        val a = warm(5)
        assertWait(a.handle(mapOutcome(6, 1)))
        assertEquals(6 to 1, winner(a.handle(mapOutcome(5, 0))))
    }

    @Test
    fun primaryWithNothingNewBeatsAHeldMirrorThatOnlyConfirmsIt() {
        val a = warm(5)
        assertWait(a.handle(mapOutcome(5, 1)))
        assertEquals(5 to 0, winner(a.handle(mapOutcome(5, 0))))
    }

    @Test
    fun newerPrimaryBeatsAHeldNewerMirror() {
        val a = warm(5)
        assertWait(a.handle(mapOutcome(6, 1)))
        assertEquals(7 to 0, winner(a.handle(mapOutcome(7, 0))))
    }

    @Test
    fun newerMirrorReplacesAHeldOne() {
        val a = warm(10, sources = 3)
        assertWait(a.handle(mapOutcome(10, 1)))
        assertWait(a.handle(mapOutcome(11, 2)))
        assertEquals(11 to 2, winner(a.handle(ShardMapRaceOutcome.DelayElapsed)))
    }

    @Test
    fun lonePrimaryBelowTheFloorOnColdStartFails() {
        val a = ShardMapRaceArbiter(1, 12, hasCurrentMap = false)
        assertOutdated(a.rejection(map(11), 0), 11, 12)
        assertFail(a.handle(mapOutcome(11, 0)))
    }

    @Test
    fun cancelledFetchCountsAsFailed() {
        val a = arbiter()
        assertWait(a.handle(failed(0, CancellationException("cancelled"))))
        assertFalse(a.primaryHasPriority)
        assertFail(a.handle(failed(1, UnknownHostException("x"))))
    }

    @Test
    fun failsWhenEverySourceFails() {
        val a = arbiter()
        assertWait(a.handle(failed(1)))
        assertFail(a.handle(failed(0)))
    }
}
