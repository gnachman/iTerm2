package com.googlecode.iterm2.companion.app.session

/**
 * Spaces out keyframe requests. A keyframe is the most expensive frame the Mac
 * sends, and a decoder that fails on every one would otherwise ask for them
 * back to back. The wait doubles with each request until a frame decodes.
 */
class KeyframeThrottle(
    private val minimumMillis: Long = 500,
    private val maximumMillis: Long = 8_000,
) {
    private var lastRequestAt: Long? = null
    private var intervalMillis = 0L

    /** How long to wait, from [now], before the next request may go out. */
    fun delayBeforeRequest(now: Long): Long {
        val last = lastRequestAt ?: return 0
        return (last + intervalMillis - now).coerceAtLeast(0)
    }

    fun requestSent(now: Long) {
        lastRequestAt = now
        intervalMillis = if (intervalMillis == 0L) minimumMillis else (intervalMillis * 2).coerceAtMost(maximumMillis)
    }

    /** A frame decoded: the stream is healthy again. */
    fun frameDecoded() {
        intervalMillis = 0
        lastRequestAt = null
    }
}
