package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.wire.CompanionSelectionPoint
import com.googlecode.iterm2.companion.wire.CompanionSelectionRange
import com.googlecode.iterm2.companion.wire.CompanionStreamConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class StreamConfigsTest {
    private fun config(streamID: UInt, generation: UInt = 1u, extradata: ByteArray = byteArrayOf(1, 2, 3)) =
        CompanionStreamConfig(
            streamID = streamID,
            generationId = generation,
            codecExtradata = extradata,
            pixelWidth = 100,
            pixelHeight = 50,
            scale = 2.0,
            columns = 80,
            rows = 24,
        )

    private val waiting = AppModel.StreamState(guid = "g", streamID = null)

    @Test
    fun aConfigThatBeatsTheStartReplyIsAppliedWhenTheStreamIsAdopted() {
        val early = EarlyStreamConfigs()
        val c = config(7u)
        val afterConfig = waiting.receiving(c, early)
        assertNull(afterConfig.config)
        val adopted = afterConfig.adopt(7u, early)
        assertEquals(7u, adopted.streamID)
        assertSame(c, adopted.config)
        assertNull("taken once", early.take(7u))
    }

    @Test
    fun aConfigForAnotherStreamIsNotApplied() {
        val early = EarlyStreamConfigs()
        val adopted = waiting.receiving(config(7u), early).adopt(8u, early)
        assertNull(adopted.config)
    }

    @Test
    fun aPausedStreamHoldsNothing() {
        val early = EarlyStreamConfigs()
        waiting.copy(paused = true).receiving(config(7u), early)
        assertNull(early.take(7u))
    }

    @Test
    fun theLatestConfigForAStreamWins() {
        val early = EarlyStreamConfigs()
        val second = config(7u, generation = 2u)
        waiting.receiving(config(7u), early).receiving(second, early)
        assertSame(second, early.take(7u))
    }

    @Test
    fun heldConfigsAreBounded() {
        val early = EarlyStreamConfigs(capacity = 2)
        for (id in 1u..3u) early.hold(config(id))
        assertNull(early.take(1u))
        assertEquals(3u, early.take(3u)?.streamID)
    }

    @Test
    fun aResendKeepsTheErrorButNewParameterSetsClearIt() {
        val c = config(7u)
        val failed = waiting.adopt(7u, EarlyStreamConfigs()).withConfig(c).copy(error = "bad")
        assertEquals("bad", failed.withConfig(config(7u)).error)
        assertNull(failed.withConfig(config(7u, extradata = byteArrayOf(9))).error)
        assertNull(failed.withConfig(config(7u, generation = 2u)).error)
    }

    @Test
    fun aReflowDropsTheSelectionButTheFirstConfigKeepsIt() {
        val selection = CompanionSelectionRange(CompanionSelectionPoint(5, 0), CompanionSelectionPoint(6, 3))
        val first = AppModel.StreamState(guid = "g", streamID = 7u, selection = selection).withConfig(config(7u))
        assertEquals(selection, first.selection)
        assertEquals(selection, first.withConfig(config(7u)).selection)
        assertNull(first.withConfig(config(7u, generation = 2u)).selection)
    }

    @Test
    fun aConfigSetsTheExtent() {
        val c = CompanionStreamConfig(
            streamID = 7u, generationId = 1u, codecExtradata = byteArrayOf(1), pixelWidth = 100, pixelHeight = 50,
            scale = 2.0, columns = 80, rows = 24, firstAbsLine = 300, totalLines = 900,
        )
        val s = AppModel.StreamState(guid = "g", streamID = 7u).withConfig(c)
        assertEquals(300L, s.firstAbsLine)
        assertEquals(900, s.totalLines)
    }
}
