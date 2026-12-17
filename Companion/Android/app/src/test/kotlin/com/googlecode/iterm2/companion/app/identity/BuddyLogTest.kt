package com.googlecode.iterm2.companion.app.identity

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BuddyLogTest {
    @get:Rule
    val folder = TemporaryFolder()

    @Test
    fun theSharedLogHoldsBothHalvesOlderFirst() {
        val dir = folder.root
        dir.resolve("buddy.log.1").writeText("old\n")
        dir.resolve("buddy.log").writeText("new\n")
        assertEquals("old\nnew\n", BuddyLog.combine(dir)?.readText())
    }

    @Test
    fun aLogThatNeverRotatedIsSharedWhole() {
        val dir = folder.root
        dir.resolve("buddy.log").writeText("only\n")
        assertEquals("only\n", BuddyLog.combine(dir)?.readText())
    }

    @Test
    fun noLogMeansNothingToShare() {
        assertNull(BuddyLog.combine(folder.root))
    }
}
