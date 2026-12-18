package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.app.model.MentionDraft.Companion.FIRST_TOKEN
import com.googlecode.iterm2.companion.app.model.MentionDraft.Mention
import org.junit.Assert.assertEquals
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
}
