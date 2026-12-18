package com.googlecode.iterm2.companion.app.ui.screens

import com.googlecode.iterm2.companion.wire.LlmStatusUpdate
import org.junit.Assert.assertEquals
import org.junit.Test

class StatusPartsTest {
    @Test
    fun keepsTheLastLongUpdateAndWhatFollows() {
        val parts = listOf(
            LlmStatusUpdate.ReasoningSummaryUpdate("first"),
            LlmStatusUpdate.WebSearchStarted,
            LlmStatusUpdate.Multipart(listOf(LlmStatusUpdate.WebSearchFinished("q"), LlmStatusUpdate.CodeInterpreterStarted)),
        )
        assertEquals(
            listOf(LlmStatusUpdate.WebSearchFinished("q"), LlmStatusUpdate.CodeInterpreterStarted),
            statusPartsForDisplay(parts),
        )
    }

    @Test
    fun keepsEverythingWithoutALongUpdate() {
        val parts = listOf(LlmStatusUpdate.WebSearchStarted, LlmStatusUpdate.CodeInterpreterStarted)
        assertEquals(parts, statusPartsForDisplay(parts))
    }
}
