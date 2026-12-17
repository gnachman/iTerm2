package com.googlecode.iterm2.companion.relay

/**
 * Tracks a relay socket's lifecycle timing so a drop can be attributed instead
 * of surfacing as an opaque “closed”: how long the socket was open, how long
 * since the last real data frame, and how long since the last good keepalive.
 * Mirrors RelaySocketLifecycle.swift. Thread-safe.
 */
class RelaySocketLifecycle(private val clock: () -> Long = ::monotonicMillis) {
    private val lock = Any()
    private val openedAt = clock()
    private var lastDataAt = openedAt
    private var lastPingOkAt = 0L
    private var pingOk = false

    /** A real data frame was sent or received. */
    fun noteData() {
        val t = clock()
        synchronized(lock) { lastDataAt = t }
    }

    /** A keepalive check succeeded. */
    fun notePingOk() {
        val t = clock()
        synchronized(lock) {
            lastPingOkAt = t
            pingOk = true
        }
    }

    /** For example “(parked 32s, 31s since last data frame, last ping ok 1s ago)”. */
    fun summary(): String {
        val now = clock()
        val (parked, sinceData, ping) = synchronized(lock) {
            Triple(now - openedAt, now - lastDataAt, if (pingOk) "${(now - lastPingOkAt) / 1000}s ago" else "never")
        }
        return "(parked ${parked / 1000}s, ${sinceData / 1000}s since last data frame, last ping ok $ping)"
    }
}

internal fun monotonicMillis(): Long = System.nanoTime() / 1_000_000
