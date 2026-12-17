package com.googlecode.iterm2.companion.app.session

import android.view.KeyCharacterMap
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DeadKeysTest {
    private val acute = 0x0301
    private val grave = 0x0300

    /** Just enough of the system's table: acute and grave over e, and their spacing forms over space. */
    private fun combine(accent: Int, c: Int): Int = when (accent to c) {
        acute to 'e'.code -> 'é'.code
        grave to 'e'.code -> 'è'.code
        acute to ' '.code -> '´'.code
        grave to ' '.code -> '`'.code
        else -> 0
    }

    private fun dead(accent: Int) = accent or KeyCharacterMap.COMBINING_ACCENT

    @Test
    fun anAccentCombinesWithTheNextCharacter() {
        val keys = DeadKeys(::combine)
        assertNull(keys.text(dead(acute)))
        assertEquals("é", keys.text('e'.code))
        assertEquals("e", keys.text('e'.code))
    }

    @Test
    fun anAccentThatDoesNotCombineIsSentBeforeTheCharacter() {
        val keys = DeadKeys(::combine)
        keys.text(dead(acute))
        assertEquals("´x", keys.text('x'.code))
    }

    @Test
    fun aSecondAccentReleasesTheFirst() {
        val keys = DeadKeys(::combine)
        keys.text(dead(acute))
        assertEquals("´", keys.text(dead(grave)))
        assertEquals("è", keys.text('e'.code))
    }

    @Test
    fun aDeadKeyValueNeverReachesToChars() {
        // The bug: Character.toChars threw IllegalArgumentException for the negative value.
        assertNull(DeadKeys { _, _ -> 0 }.text(dead(acute)))
    }
}
