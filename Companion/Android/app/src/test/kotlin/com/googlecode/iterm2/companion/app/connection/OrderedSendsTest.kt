package com.googlecode.iterm2.companion.app.connection

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class OrderedSendsTest {
    @Test
    fun aSlowSendHoldsBackTheOnesQueuedAfterIt() = runTest {
        val sends = OrderedSends(backgroundScope)
        val order = mutableListOf<Int>()
        val firstMayFinish = CompletableDeferred<Unit>()
        sends.enqueue {
            firstMayFinish.await()
            order += 1
        }
        sends.enqueue { order += 2 }
        sends.enqueue { order += 3 }
        runCurrent()
        assertEquals(emptyList<Int>(), order)
        firstMayFinish.complete(Unit)
        runCurrent()
        assertEquals(listOf(1, 2, 3), order)
    }
}
