package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.wire.CompanionHistoryTile
import com.googlecode.iterm2.companion.wire.CompanionRowLayout
import com.googlecode.iterm2.companion.wire.CompanionRowLayoutUpdate
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class HistoryTileStoreTest {
    private class Call(val firstAbsLine: Long, val lineCount: Int, val generation: UInt) {
        val reply = CompletableDeferred<CompanionHistoryTile>()
    }

    private val calls = mutableListOf<Call>()
    private val fetcher = HistoryTileStore.Fetcher { _, first, count, generation ->
        val call = Call(first, count, generation)
        calls += call
        call.reply.await()
    }

    private fun tile(first: Long, count: Int = 50, png: String = "img$first", layouts: List<CompanionRowLayout>? = null) =
        CompanionHistoryTile(
            streamID = 1u,
            generationId = 1u,
            firstAbsLine = first,
            lineCount = count,
            windowFirstAbsLine = 0,
            windowLineCount = 1000,
            pngData = png.toByteArray(),
            rowLayouts = layouts,
        )

    private fun TestScope.store(maxInFlight: Int = 6, maxPending: Int = 24, maxBytes: Long = Long.MAX_VALUE) =
        HistoryTileStore<String>(
            this,
            decode = { if (it.isEmpty()) null else String(it) },
            maxInFlight,
            maxPending,
            maxBytes = maxBytes,
            sizeOf = { it.length },
        ).apply {
            setStream(1u, fetcher)
            setGeneration(1u)
        }

    @Test
    fun aFetchedTileIsCachedAndServedFromTheCache() = runTest {
        val store = store()
        var outcome: HistoryTileStore.Outcome<String>? = null
        store.request(0, 50) { outcome = it }
        runCurrent()
        calls.single().reply.complete(tile(0))
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Loaded(HistoryTileStore.Tile("img0", 0, 50)), outcome)
        var again: HistoryTileStore.Outcome<String>? = null
        store.request(0, 50) { again = it }
        assertEquals(HistoryTileStore.Outcome.Loaded(HistoryTileStore.Tile("img0", 0, 50)), again)
        assertEquals(1, calls.size)
    }

    @Test
    fun requestsPastTheWindowQueueAndThenAreTurnedAway() = runTest {
        val store = store(maxInFlight = 2, maxPending = 1)
        val outcomes = mutableMapOf<Long, HistoryTileStore.Outcome<String>>()
        for (first in listOf(0L, 50, 100, 150)) store.request(first, 50) { outcomes[first] = it }
        runCurrent()
        assertEquals(listOf(0L, 50L), calls.map { it.firstAbsLine })
        assertEquals(1, store.pendingCount)
        assertEquals(HistoryTileStore.Outcome.Throttled, outcomes[150])
        var nudged = 0
        store.onSlotAvailable = { nudged += 1 }
        calls[0].reply.complete(tile(0))
        runCurrent()
        // The queued one takes the freed slot.
        assertEquals(listOf(0L, 50L, 100L), calls.map { it.firstAbsLine })
        assertEquals(0, nudged)
        calls[1].reply.complete(tile(50))
        runCurrent()
        // The window has room and the queue is empty after an overflow: ask the canvas to retry.
        assertEquals(1, nudged)
    }

    @Test
    fun aStreamChangeNeutralizesEverythingOutstanding() = runTest {
        val store = store(maxInFlight = 1)
        val outcomes = mutableMapOf<Long, HistoryTileStore.Outcome<String>>()
        store.request(0, 50) { outcomes[0] = it }
        store.request(50, 50) { outcomes[50] = it }
        runCurrent()
        store.flush()
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Throttled, outcomes[0])
        assertEquals(HistoryTileStore.Outcome.Throttled, outcomes[50])
        assertEquals(0, store.inFlightCount)
        // The queued request was never sent.
        assertEquals(1, calls.size)
        assertNull(store.cachedImage(0))
    }

    @Test
    fun aReflowCancelsTheReplyInFlight() = runTest {
        val store = store()
        var outcome: HistoryTileStore.Outcome<String>? = null
        store.request(0, 50) { outcome = it }
        runCurrent()
        // A reflow: the in-flight request is cancelled, so its late reply goes nowhere.
        store.setGeneration(2u)
        calls.single().reply.complete(tile(0))
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Throttled, outcome)
        assertNull(store.cachedImage(0))
    }

    @Test
    fun aTileFromSomewhereElseIsAFailure() = runTest {
        val store = store()
        var outcome: HistoryTileStore.Outcome<String>? = null
        store.request(100, 50) { outcome = it }
        runCurrent()
        calls.single().reply.complete(tile(150))
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Failed, outcome)
        assertNull(store.cachedImage(100))
    }

    @Test
    fun aTileTheMacClampedReportsTheLinesItHas() = runTest {
        // The Mac trimmed past line 100 before the phone heard: the reply starts at 120.
        val store = store()
        var outcome: HistoryTileStore.Outcome<String>? = null
        store.request(100, 50) { outcome = it }
        runCurrent()
        calls.single().reply.complete(tile(120, count = 30))
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Loaded(HistoryTileStore.Tile("img120", 120, 30)), outcome)
        assertEquals(HistoryTileStore.Tile("img120", 120, 30), store.cachedTile(100))
    }

    @Test
    fun anEmptyOrUndecodableTileIsAFailure() = runTest {
        val store = store()
        val outcomes = mutableListOf<HistoryTileStore.Outcome<String>>()
        store.request(0, 50) { outcomes += it }
        store.request(50, 50) { outcomes += it }
        runCurrent()
        calls[0].reply.complete(tile(0, count = 0))
        calls[1].reply.complete(tile(50, png = ""))
        runCurrent()
        assertEquals(listOf(HistoryTileStore.Outcome.Failed, HistoryTileStore.Outcome.Failed), outcomes)
    }

    @Test
    fun aLostReplyTimesOutAndFreesItsSlot() = runTest {
        val store = store(maxInFlight = 1)
        val outcomes = mutableMapOf<Long, HistoryTileStore.Outcome<String>>()
        store.request(0, 50) { outcomes[0] = it }
        store.request(50, 50) { outcomes[50] = it }
        runCurrent()
        advanceTimeBy(20_001)
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Failed, outcomes[0])
        assertEquals(listOf(0L, 50L), calls.map { it.firstAbsLine })
        calls[1].reply.complete(tile(50))
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Loaded(HistoryTileStore.Tile("img50", 50, 50)), outcomes[50])
    }

    @Test
    fun theCacheKeepsWithinItsByteLimitDroppingTheLeastRecentlyUsed() = runTest {
        // Images are 5 or 6 bytes ("img50", "img100"): 11 bytes holds two.
        val store = store(maxBytes = 11)
        for (first in listOf(50L, 100L, 150L)) {
            store.request(first, 50) {}
            runCurrent()
            calls.last().reply.complete(tile(first))
            runCurrent()
            // Using 50 keeps it fresher than 100.
            store.cachedImage(50)
        }
        assertEquals("img50", store.cachedImage(50))
        assertNull(store.cachedImage(100))
        assertEquals("img150", store.cachedImage(150))
    }

    @Test
    fun withNoStreamARequestIsThrottledOnlyWhileOneIsWanted() = runTest {
        val store = store()
        store.setStream(null, null)
        val outcomes = mutableListOf<HistoryTileStore.Outcome<String>>()
        store.streamIntended = true
        store.request(0, 50) { outcomes += it }
        store.streamIntended = false
        store.request(0, 50) { outcomes += it }
        // Never called back before request returns.
        assertTrue(outcomes.isEmpty())
        runCurrent()
        assertEquals(listOf(HistoryTileStore.Outcome.Throttled, HistoryTileStore.Outcome.Failed), outcomes)
    }

    @Test
    fun cancelledQueuedRequestsReportThrottledAndAreNotSent() = runTest {
        val store = store(maxInFlight = 1)
        val outcomes = mutableMapOf<Long, HistoryTileStore.Outcome<String>>()
        store.request(0, 50) { outcomes[0] = it }
        store.request(50, 50) { outcomes[50] = it }
        store.cancelPending(setOf(50L))
        runCurrent()
        assertEquals(HistoryTileStore.Outcome.Throttled, outcomes[50])
        calls.single().reply.complete(tile(0))
        runCurrent()
        assertEquals(1, calls.size)
    }

    @Test
    fun trimmingDropsOnlyEarlierTiles() = runTest {
        val store = store()
        store.request(0, 50) {}
        store.request(50, 50) {}
        runCurrent()
        calls[0].reply.complete(tile(0))
        calls[1].reply.complete(tile(50))
        runCurrent()
        store.dropTilesBefore(50)
        assertNull(store.cachedImage(0))
        assertEquals("img50", store.cachedImage(50))
    }

    @Test
    fun aLineAboveTheLiveViewTakesItsTilesLayoutEvenWhenTheTileHasNone() = runTest {
        val store = store()
        store.apply(CompanionRowLayoutUpdate(firstAbsLine = 40, lineCount = 20, reset = false,
            rows = listOf(CompanionRowLayout(45, listOf(0.0, 2.0)), CompanionRowLayout(55, listOf(0.0, 1.5))), cleared = emptyList()))
        store.request(0, 50) {}
        runCurrent()
        calls.single().reply.complete(tile(0, layouts = listOf(CompanionRowLayout(10, listOf(0.0, 3.0)))))
        runCurrent()
        val liveTop = 50L
        assertEquals(listOf(0.0, 3.0), store.rowLayoutEdges(10, liveTop))
        // The tile covers line 45 and says nothing about it, which wins over the stale live update.
        assertNull(store.rowLayoutEdges(45, liveTop))
        assertEquals(listOf(0.0, 1.5), store.rowLayoutEdges(55, liveTop))
    }

    @Test
    fun rowLayoutUpdatesResetClearAndAgeOut() = runTest {
        val store = store()
        var changes = 0
        store.onRowLayoutsChanged = { changes += 1 }
        store.apply(CompanionRowLayoutUpdate(0, 10, reset = false, rows = listOf(CompanionRowLayout(1, listOf(0.0, 2.0)), CompanionRowLayout(2, listOf(0.0, 2.0))), cleared = emptyList()))
        store.apply(CompanionRowLayoutUpdate(0, 10, reset = false, rows = emptyList(), cleared = listOf(2)))
        assertEquals(listOf(0.0, 2.0), store.rowLayoutEdges(1, 0))
        assertNull(store.rowLayoutEdges(2, 0))
        store.apply(CompanionRowLayoutUpdate(2_000, 10, reset = false, rows = emptyList(), cleared = emptyList()))
        assertNull(store.rowLayoutEdges(1, 0))
        store.apply(CompanionRowLayoutUpdate(2_000, 10, reset = false, rows = listOf(CompanionRowLayout(2_001, listOf(0.0, 2.0))), cleared = emptyList()))
        store.apply(CompanionRowLayoutUpdate(2_000, 10, reset = true, rows = emptyList(), cleared = emptyList()))
        assertNull(store.rowLayoutEdges(2_001, 0))
        assertEquals(5, changes)
    }
}
