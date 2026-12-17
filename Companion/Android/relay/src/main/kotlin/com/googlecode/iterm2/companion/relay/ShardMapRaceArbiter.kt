package com.googlecode.iterm2.companion.relay

/** One event in a shard-map race. */
internal sealed class ShardMapRaceOutcome {
    class Map(val map: ShardMap, val index: Int) : ShardMapRaceOutcome()

    class Failed(val error: Throwable, val index: Int, val durationSeconds: Double) : ShardMapRaceOutcome()

    object DelayElapsed : ShardMapRaceOutcome()
}

/**
 * Picks the winner when the loader fetches the map from the primary resolver
 * and its mirrors at once. Pure: it takes each event and says whether to keep
 * waiting. Mirrors ShardMapRaceArbiter.swift; the rules:
 *
 * - The primary is authoritative: with a map loaded its map wins as soon as it
 *   arrives, even if not newer, unless a held mirror map is one the loader
 *   would adopt (then the primary came from a lagging edge). On a cold start a
 *   primary map below the floor is treated like an outdated mirror copy.
 * - A mirror map only competes if the loader would adopt it or it is the very
 *   version already loaded. It is held until the delay elapses or the primary
 *   fails, then wins.
 * - An older mirror map never wins; it counts as a failed attempt.
 * - If every source fails, the race fails.
 *
 * @param sourceCount how many sources race. Index 0 is the primary.
 */
internal class ShardMapRaceArbiter(
    sourceCount: Int,
    private val highestVersion: Long?,
    private val hasCurrentMap: Boolean,
) {
    sealed class Decision {
        object Wait : Decision()

        class Win(val map: ShardMap, val index: Int) : Decision()

        object Fail : Decision()
    }

    private var pending = sourceCount

    /** Whether a useful mirror map must still wait for the primary. */
    var primaryHasPriority = true
        private set

    private var heldMirror: Pair<ShardMap, Int>? = null

    private fun wouldAdopt(map: ShardMap): Boolean =
        ShardMapLoader.wouldAdopt(map.version, hasCurrentMap, highestVersion)

    /** Why the map source [index] served is no use, or null if it can win. */
    fun rejection(map: ShardMap, index: Int): ShardMapLoaderException? {
        if (wouldAdopt(map)) return null
        if (hasCurrentMap && (index == 0 || map.version == highestVersion)) return null
        return ShardMapLoaderException.OutdatedMap(map.version, highestVersion ?: map.version)
    }

    fun handle(outcome: ShardMapRaceOutcome): Decision {
        when (outcome) {
            is ShardMapRaceOutcome.Map -> {
                val map = outcome.map
                val index = outcome.index
                pending -= 1
                if (rejection(map, index) != null) {
                    if (index == 0) primaryHasPriority = false
                } else if (index == 0) {
                    // A primary with nothing new loses to a held mirror map that has something new.
                    val held = heldMirror
                    if (!wouldAdopt(map) && held != null && wouldAdopt(held.first)) {
                        return Decision.Win(held.first, held.second)
                    }
                    return Decision.Win(map, index)
                } else if (!primaryHasPriority) {
                    return Decision.Win(map, index)
                } else if (map.version > (heldMirror?.first?.version ?: Long.MIN_VALUE)) {
                    heldMirror = map to index
                }
            }
            is ShardMapRaceOutcome.Failed -> {
                pending -= 1
                if (outcome.index == 0) primaryHasPriority = false
            }
            ShardMapRaceOutcome.DelayElapsed -> primaryHasPriority = false
        }
        val held = heldMirror
        if (!primaryHasPriority && held != null) return Decision.Win(held.first, held.second)
        return if (pending == 0) Decision.Fail else Decision.Wait
    }
}
