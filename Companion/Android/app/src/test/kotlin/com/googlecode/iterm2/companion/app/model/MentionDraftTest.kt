package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.app.model.MentionDraft.Companion.FIRST_TOKEN
import com.googlecode.iterm2.companion.app.model.MentionDraft.Mention
import org.junit.Assert.assertEquals
import androidx.compose.foundation.text.input.placeCursorAtEnd
import org.junit.Test

class MentionDraftTest {
    private val zsh = FIRST_TOKEN
    private val vim = FIRST_TOKEN + 1
    private val tokens = mapOf(zsh to Mention("G1", "zsh"), vim to Mention("G2", "vim"))

    private fun t(cp: Int) = String(Character.toChars(cp))

    @Test
    fun mentionsSerializeAsTheirGuids() {
        assertEquals("ask @G1 and @G2 now", MentionDraft.serialize("ask ${t(zsh)} and ${t(vim)} now", tokens))
    }

    @Test
    fun adjacentTokensKeepTheirOwnSessionsWhenOneIsDeleted() {
        // The space between them deleted, then the first token backspaced: vim remains, not zsh.
        val text = t(vim)
        assertEquals("@G2", MentionDraft.serialize(text, tokens))
        assertEquals(listOf(Mention("G2", "vim")), MentionDraft.mentionsIn(text, tokens))
    }

    @Test
    fun reorderedTokensFollowTheirSessions() {
        // An undo or a cut and paste that moves a token carries its session with it.
        assertEquals("@G2 then @G1", MentionDraft.serialize("${t(vim)} then ${t(zsh)}", tokens))
    }

    @Test
    fun anUnknownTokenIsStrayAndNotSent() {
        val other = FIRST_TOKEN + 7
        val text = "a${t(other)}b${t(zsh)}"
        assertEquals(listOf(1..2), MentionDraft.strayTokens(text, tokens))
        assertEquals("ab@G1", MentionDraft.serialize(text, tokens))
    }

    @Test
    fun otherPrivateUseCharactersAreLeftAlone() {
        // A Nerd Font icon, from the BMP's private use area, is ordinary text.
        val text = " branch"
        assertEquals(emptyList<IntRange>(), MentionDraft.strayTokens(text, tokens))
        assertEquals(text, MentionDraft.serialize(text, tokens))
    }

    @Test
    fun halfATokenIsStray() {
        // An IME that deletes one UTF-16 unit leaves the token's high surrogate behind.
        val text = "a" + t(zsh)[0] + "b"
        assertEquals(listOf(1..1), MentionDraft.strayTokens(text, tokens))
    }

    @Test
    fun dictationReplacesItsOwnSpanAsTheTranscriptChanges() {
        val draft = MentionDraft()
        draft.setText("run")
        draft.beginLive()
        draft.updateLive("the test")
        assertEquals("run the test", draft.state.text.toString())
        // A later pass corrects earlier words; only dictation's span changes.
        draft.updateLive("the tests please")
        assertEquals("run the tests please", draft.state.text.toString())
        draft.endLive("the tests, please")
        assertEquals("run the tests, please", draft.state.text.toString())
        // Finished: further transcripts go nowhere.
        draft.updateLive("ignored")
        assertEquals("run the tests, please", draft.state.text.toString())
    }

    @Test
    fun dictationIntoAnEmptyDraftAddsNoLeadingSpace() {
        val draft = MentionDraft()
        draft.beginLive()
        draft.endLive("hello")
        assertEquals("hello", draft.state.text.toString())
    }

    @Test
    fun dictationReplacesTheSelection() {
        val draft = MentionDraft()
        draft.setText("say hi there")
        draft.state.edit { selection = androidx.compose.ui.text.TextRange(4, 6) }
        draft.beginLive()
        draft.endLive("hello")
        assertEquals("say hello there", draft.state.text.toString())
    }

    @Test
    fun textShrinkingUnderTheSpanStopsDictationRatherThanCrashing() {
        val draft = MentionDraft()
        draft.setText("a long line of text")
        draft.state.edit { placeCursorAtEnd() }
        draft.beginLive()
        draft.updateLive("more")
        draft.state.edit { replace(0, length, "x") }
        draft.updateLive("more words")
        assertEquals("x", draft.state.text.toString())
    }
}
