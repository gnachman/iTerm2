package com.googlecode.iterm2.companion.app.dictation

import org.junit.Assert.assertEquals
import org.junit.Test

class VoiceCaptureTest {
    @Test
    fun silenceAnnotationsAreDropped() {
        for (noise in listOf("[BLANK_AUDIO]", " [ Silence ] ", "(buzzing)", "\n(upbeat music)\n")) {
            assertEquals(noise, "", VoiceCapture.sanitized(noise))
        }
    }

    @Test
    fun dictationWithBracketsIsKept() {
        assertEquals("run ls (in the home folder)", VoiceCapture.sanitized(" run ls (in the home folder) "))
        assertEquals("(a) and (b)", VoiceCapture.sanitized("(a) and (b)"))
    }
}
