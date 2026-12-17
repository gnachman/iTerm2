package com.googlecode.iterm2.companion.app.session

import org.junit.Assert.assertEquals
import org.junit.Test

class KeyframeThrottleTest {
    @Test
    fun theFirstRequestGoesAtOnceAndLaterOnesBackOff() {
        val throttle = KeyframeThrottle(minimumMillis = 500, maximumMillis = 2_000)
        assertEquals(0, throttle.delayBeforeRequest(1_000))
        throttle.requestSent(1_000)
        assertEquals(500, throttle.delayBeforeRequest(1_000))
        assertEquals(0, throttle.delayBeforeRequest(1_500))
        throttle.requestSent(1_500)
        assertEquals(1_000, throttle.delayBeforeRequest(1_500))
        throttle.requestSent(2_500)
        throttle.requestSent(4_500)
        assertEquals(2_000, throttle.delayBeforeRequest(4_500))
    }

    @Test
    fun aDecodedFrameResetsTheBackoff() {
        val throttle = KeyframeThrottle(minimumMillis = 500)
        throttle.requestSent(0)
        throttle.requestSent(500)
        throttle.frameDecoded()
        assertEquals(0, throttle.delayBeforeRequest(600))
    }
}
