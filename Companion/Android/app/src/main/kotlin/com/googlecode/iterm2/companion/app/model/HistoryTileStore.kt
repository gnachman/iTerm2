package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.wire.CompanionHistoryTile
import com.googlecode.iterm2.companion.wire.CompanionRowLayoutUpdate
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout

/**
 * Rendered scrollback tiles for the live stream, and the row layouts that say where a
 * line's columns are. Port of the history-tile half of AppModel.swift. Main thread only:
 * [scope] must run on it, and every completion runs there.
 *
 * A fast fling wants dozens of tiles a second, and sending them all at once trips the
 * relay's frame-rate limit, which closes the connection. So at most [maxInFlight] requests
 * are out at once, at most [maxPending] wait behind them, and further requests are turned
 * away as [Outcome.Throttled] until a slot frees up, when [onSlotAvailable] says so.
 *
 * Every stream change bumps an epoch. A reply or a queued request from an earlier epoch
 * belongs to another stream: it is neither cached nor sent.
 */
class HistoryTileStore<Image : Any>(
    private val scope: CoroutineScope,
    /** Decodes a tile's PNG; may switch threads, but returns to the main thread. */
    private val decode: suspend (ByteArray) -> Image?,
    private val maxInFlight: Int = 6,
    private val maxPending: Int = 24,
    private val capacity: Int = 256,
    private val timeoutMillis: Long = 20_000,
    /** The most image bytes to keep; least recently used tiles go first. */
    private val maxBytes: Long = Long.MAX_VALUE,
    private val sizeOf: (Image) -> Int = { 0 },
) {
    /** What became of a tile request. */
    /** A tile's image and the lines it shows, which the Mac may have clamped. */
    data class Tile<Image>(val image: Image, val firstAbsLine: Long, val lineCount: Int)

    sealed interface Outcome<out Image> {
        data class Loaded<Image>(val tile: Tile<Image>) : Outcome<Image>

        /** The Mac couldn't render it, or the reply was unusable. */
        data object Failed : Outcome<Nothing>

        /** Transient: dropped by the throttle or a stream change. Keep what is showing and ask again later. */
        data object Throttled : Outcome<Nothing>
    }

    /** Fetches one tile from the Mac. */
    fun interface Fetcher {
        suspend fun fetch(streamID: UInt, firstAbsLine: Long, lineCount: Int, generation: UInt): CompanionHistoryTile
    }

    private class Entry<Image>(
        var image: Image?,
        val firstAbsLine: Long,
        val lineCount: Int,
        val rowLayouts: Map<Long, List<Double>>,
    ) {
        fun contains(absLine: Long) = absLine >= firstAbsLine && absLine < firstAbsLine + lineCount
    }

    private class Pending<Image>(
        val firstAbsLine: Long,
        val lineCount: Int,
        val epoch: Int,
        val completion: (Outcome<Image>) -> Unit,
    )

    private val cache = LinkedHashMap<Long, Entry<Image>>(16, 0.75f, true)
    private val pending = ArrayDeque<Pending<Image>>()
    private val inFlight = HashMap<Int, Job>()
    private var taskCounter = 0
    private var epoch = 0
    private var overflowed = false

    /** The stream tiles are fetched for, and how; null while there is none. */
    private var streamID: UInt? = null
    private var fetcher: Fetcher? = null
    private var generation: UInt = 0u

    /** The generation tiles are fetched for; 0 before the first configuration. */
    val generationValue: UInt get() = generation

    /** A stream is wanted even if none is running right now (between reconnects, say). */
    var streamIntended = false

    /** Called when the throttle has room again after turning requests away. */
    var onSlotAvailable: (() -> Unit)? = null

    /** Called when the live lines' row layouts change, which can move selection handles. */
    var onRowLayoutsChanged: (() -> Unit)? = null

    /** Live lines' column edges from the streamRowLayouts updates, by absolute line. */
    private val liveRowLayouts = HashMap<Long, List<Double>>()

    val inFlightCount: Int get() = inFlight.size
    val pendingCount: Int get() = pending.size

    /** Points requests at a running stream, or at none. */
    fun setStream(streamID: UInt?, fetcher: Fetcher?) {
        this.streamID = streamID
        this.fetcher = fetcher
    }

    /**
     * A stream's generation changed (or it started). A new generation re-renders every
     * line, so the cache, row layouts and outstanding requests are all stale.
     */
    fun setGeneration(generation: UInt) {
        if (generation == this.generation) return
        this.generation = generation
        cache.clear()
        liveRowLayouts.clear()
        // No nudge: the canvas would ask again with the old layout before it hears of the new one.
        flush(nudge = false)
    }

    /** Forgets everything, for a new stream or session. */
    fun reset() {
        generation = 0u
        cache.clear()
        liveRowLayouts.clear()
        flush(nudge = false)
    }

    fun cachedTile(firstAbsLine: Long): Tile<Image>? =
        cache[firstAbsLine]?.let { entry -> entry.image?.let { Tile(it, entry.firstAbsLine, entry.lineCount) } }

    fun cachedImage(firstAbsLine: Long): Image? = cachedTile(firstAbsLine)?.image

    /** Drops a tile's image so it is rendered again; its row layouts stay until the new one replaces them. */
    fun invalidate(firstAbsLine: Long) {
        cache[firstAbsLine]?.image = null
    }

    /** The history was cleared: everything cached describes lines that changed. */
    fun dropAllTiles() = cache.clear()

    /** The history was trimmed: lines above [firstAbsLine] are gone. */
    fun dropTilesBefore(firstAbsLine: Long) {
        cache.keys.removeAll { it < firstAbsLine }
        liveRowLayouts.keys.removeAll { it < firstAbsLine }
    }

    /**
     * Fetches a tile. [completion] always runs on the main thread, and never before this
     * returns unless the tile was cached. Deciding whether a reply is still wanted is the
     * caller's job.
     */
    fun request(firstAbsLine: Long, lineCount: Int, completion: (Outcome<Image>) -> Unit) {
        cachedTile(firstAbsLine)?.let {
            completion(Outcome.Loaded(it))
            return
        }
        if (streamID == null || fetcher == null) {
            // Between streams a stream is still wanted, so this is transient; with none wanted it never will be.
            if (streamIntended) later(completion, Outcome.Throttled) else later(completion, Outcome.Failed)
            return
        }
        if (inFlight.size >= maxInFlight) {
            if (pending.size >= maxPending) {
                // Turn this one away rather than evict a queued tile that is still wanted; evicting
                // churned the whole queue on every pass over a wide viewport.
                overflowed = true
                later(completion, Outcome.Throttled)
                return
            }
            pending.addLast(Pending(firstAbsLine, lineCount, epoch, completion))
            return
        }
        send(firstAbsLine, lineCount, epoch, completion)
    }

    /** Drops queued requests for tiles the user scrolled past; a request already sent finishes and warms the cache. */
    fun cancelPending(firstAbsLines: Set<Long>) {
        if (firstAbsLines.isEmpty()) return
        val dropped = pending.filter { it.firstAbsLine in firstAbsLines }
        if (dropped.isEmpty()) return
        pending.removeAll { it.firstAbsLine in firstAbsLines }
        dropped.forEach { later(it.completion, Outcome.Throttled) }
    }

    private fun send(firstAbsLine: Long, lineCount: Int, requestEpoch: Int, completion: (Outcome<Image>) -> Unit) {
        val id = streamID
        val f = fetcher
        if (id == null || f == null) {
            later(completion, Outcome.Throttled)
            return
        }
        val requestGeneration = generation
        val taskID = taskCounter++
        val job = scope.launch {
            val outcome: Outcome<Image> = try {
                val tile = withTimeout(timeoutMillis) { f.fetch(id, firstAbsLine, lineCount, requestGeneration) }
                accept(tile, firstAbsLine, lineCount, requestEpoch, requestGeneration)
            } catch (e: TimeoutCancellationException) {
                // A lost reply would otherwise hold its slot forever.
                BuddyLog.log("History tile at $firstAbsLine timed out")
                Outcome.Failed
            } catch (e: CancellationException) {
                // A stream change cancelled it: transient.
                Outcome.Throttled
            } catch (e: Exception) {
                BuddyLog.log("History tile at $firstAbsLine failed: $e")
                Outcome.Failed
            }
            inFlight.remove(taskID)
            completion(outcome)
            if (requestEpoch == epoch) drain()
        }
        // A coroutine on an immediate dispatcher may already have finished.
        if (job.isActive) inFlight[taskID] = job
    }

    private suspend fun accept(
        tile: CompanionHistoryTile,
        firstAbsLine: Long,
        lineCount: Int,
        requestEpoch: Int,
        requestGeneration: UInt,
    ): Outcome<Image> {
        if (requestEpoch != epoch || requestGeneration != generation) return Outcome.Throttled
        // The Mac clamps to what it has: a trim it made before telling us starts the reply later,
        // which the reply's range accounts for. One starting outside the request doesn't belong here.
        if (tile.firstAbsLine < firstAbsLine || tile.firstAbsLine >= firstAbsLine + lineCount) {
            BuddyLog.log("History tile origin drift: asked $firstAbsLine, got ${tile.firstAbsLine}")
            return Outcome.Failed
        }
        if (tile.lineCount <= 0) return Outcome.Failed
        val image = decode(tile.pngData) ?: return Outcome.Failed
        // The stream may have moved on while decoding.
        if (requestEpoch != epoch || requestGeneration != generation) return Outcome.Throttled
        val layouts = HashMap<Long, List<Double>>()
        tile.rowLayouts?.forEach { layouts.putIfAbsent(it.absLine, it.edges) }
        cache[firstAbsLine] = Entry(image, tile.firstAbsLine, tile.lineCount, layouts)
        trimCache()
        return Outcome.Loaded(Tile(image, tile.firstAbsLine, tile.lineCount))
    }

    /** Evicts the least recently used tiles past the entry or byte limit, never the newest. */
    private fun trimCache() {
        var bytes = cache.values.sumOf { entry -> entry.image?.let { sizeOf(it).toLong() } ?: 0L }
        val iterator = cache.values.iterator()
        while ((cache.size > capacity || bytes > maxBytes) && cache.size > 1) {
            val eldest = iterator.next()
            bytes -= eldest.image?.let { sizeOf(it).toLong() } ?: 0L
            iterator.remove()
        }
    }

    private fun drain() {
        while (inFlight.size < maxInFlight && pending.isNotEmpty()) {
            val next = pending.removeFirst()
            if (next.epoch != epoch) {
                later(next.completion, Outcome.Throttled)
                continue
            }
            send(next.firstAbsLine, next.lineCount, next.epoch, next.completion)
        }
        if (overflowed && inFlight.size < maxInFlight && pending.isEmpty()) {
            overflowed = false
            onSlotAvailable?.invoke()
        }
    }

    /**
     * A stream change: everything outstanding belongs to the old stream. Cancels what is
     * in flight, reports what is queued as throttled, and, with [nudge], tells the canvas to ask again.
     */
    fun flush(nudge: Boolean = true) {
        epoch += 1
        val jobs = inFlight.values.toList()
        inFlight.clear()
        jobs.forEach { it.cancel() }
        overflowed = false
        val dropped = pending.toList()
        pending.clear()
        dropped.forEach { later(it.completion, Outcome.Throttled) }
        if (nudge) onSlotAvailable?.invoke()
    }

    private fun later(completion: (Outcome<Image>) -> Unit, outcome: Outcome<Image>) {
        // Never call back re-entrantly: the caller may be in the middle of its own loop. This
        // relies on the scope's dispatcher queueing rather than running immediately.
        scope.launch { completion(outcome) }
    }

    // region Row layouts

    fun apply(update: CompanionRowLayoutUpdate) {
        if (update.reset) liveRowLayouts.clear()
        update.cleared.forEach { liveRowLayouts.remove(it) }
        update.rows.forEach { liveRowLayouts[it.absLine] = it.edges }
        val oldest = update.firstAbsLine - LIVE_ROW_LAYOUT_RETENTION
        liveRowLayouts.keys.removeAll { it < oldest }
        onRowLayoutsChanged?.invoke()
    }

    /**
     * The column edges of [absLine], or null when its columns are one cell each. A line
     * above the live view takes its tile's, even when the tile has none: the Mac stops
     * updating a line once it scrolls out, so what the live updates said may be stale.
     */
    fun rowLayoutEdges(absLine: Long, liveTop: Long): List<Double>? {
        if (absLine < liveTop) {
            // Iterating doesn't count as a use, so this leaves the eviction order alone.
            cache.values.firstOrNull { it.contains(absLine) }?.let { return it.rowLayouts[absLine] }
        }
        return liveRowLayouts[absLine]
    }

    // endregion

    companion object {
        /** How far above the live view to keep row layouts of lines that scrolled out of it. */
        const val LIVE_ROW_LAYOUT_RETENTION = 1000L
    }
}
