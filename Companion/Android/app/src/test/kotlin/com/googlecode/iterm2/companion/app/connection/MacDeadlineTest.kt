package com.googlecode.iterm2.companion.app.connection

import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class MacDeadlineTest {
    @Test
    fun anUnansweredRequestTimesOut() = runTest {
        val result = async { runCatching { withMacDeadline(5_000, "Request", { false }) { CompletableDeferred<Int>().await() } } }
        advanceTimeBy(5_001)
        runCurrent()
        assertTrue(result.await().exceptionOrNull() is TransportException.ConnectionFailed)
    }

    @Test
    fun theClockStopsWhileTheMacIsBlocked() = runTest {
        var blocked = true
        val reply = CompletableDeferred<Int>()
        val result = async { runCatching { withMacDeadline(5_000, "Request", { blocked }) { reply.await() } } }
        advanceTimeBy(60_000)
        runCurrent()
        assertFalse(result.isCompleted)
        blocked = false
        advanceTimeBy(3_000)
        reply.complete(7)
        runCurrent()
        assertEquals(7, result.await().getOrThrow())
    }

    @Test
    fun anUnblockStartsTheFullTimeoutOver() = runTest {
        var blocked = false
        val result = async { runCatching { withMacDeadline(5_000, "Request", { blocked }) { CompletableDeferred<Int>().await() } } }
        advanceTimeBy(4_500)
        blocked = true
        advanceTimeBy(2_000)
        blocked = false
        // 4.5 s had passed before the block; a clock that resumed instead of restarting would expire within a second.
        advanceTimeBy(4_000)
        runCurrent()
        assertFalse(result.isCompleted)
        advanceTimeBy(2_000)
        runCurrent()
        assertTrue(result.await().exceptionOrNull() is TransportException.ConnectionFailed)
    }

    @Test
    fun theBodysFailureIsRethrown() = runTest {
        val result = runCatching { withMacDeadline(5_000, "Request", { false }) { throw IllegalStateException("boom") } }
        assertTrue(result.exceptionOrNull() is IllegalStateException)
    }

    @Test
    fun aNullReplyIsNotATimeout() = runTest {
        assertEquals(null, withMacDeadline<Int?>(5_000, "Request", { false }) { null })
    }
}
