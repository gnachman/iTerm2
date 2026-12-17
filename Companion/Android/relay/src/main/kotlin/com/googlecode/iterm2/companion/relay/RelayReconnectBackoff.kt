package com.googlecode.iterm2.companion.relay

import kotlin.math.min
import kotlin.math.pow
import kotlin.random.Random

/**
 * The full-jitter reconnect backoff of design section 7.3: the first reconnect
 * waits a uniform [0, initialJitter]; later ones a uniform
 * [0, min(cap, base * 2^n)]. One consecutive-failure counter drives it for every
 * failure class. Mirrors RelayReconnectBackoff.swift. Durations are seconds.
 */
data class RelayReconnectBackoff(
    val initialJitterSeconds: Double = 3.0,
    val baseSeconds: Double = 1.0,
    val capSeconds: Double = 30.0,
) {
    /** The upper bound of the jitter window for the nth consecutive failure (1-based). */
    fun jitterUpperBound(consecutiveFailures: Int): Double {
        require(consecutiveFailures >= 1) { "consecutiveFailures is 1-based" }
        if (consecutiveFailures == 1) return initialJitterSeconds
        return min(capSeconds, baseSeconds * 2.0.pow(consecutiveFailures))
    }

    /** A delay in [0, jitterUpperBound(n)] seconds. The caller schedules the wait. */
    fun delaySeconds(consecutiveFailures: Int, random: Random = Random.Default): Double {
        val upper = jitterUpperBound(consecutiveFailures)
        return if (upper <= 0.0) 0.0 else random.nextDouble(0.0, Math.nextUp(upper))
    }
}
