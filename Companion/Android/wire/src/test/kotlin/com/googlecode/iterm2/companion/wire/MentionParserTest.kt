package com.googlecode.iterm2.companion.wire

import org.junit.Test
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue

/** Ported from ModernTests/MentionParserStableIDTests.swift, plus protect(). */
class MentionParserTest {
    private val id = StableSessionID.generate()
    private val uuid = "0F8FAD5B-D9CB-469F-A165-70867728950E"

    @Test
    fun matchesAtSignedStableIDs() {
        val mentions = MentionParser.mentions("hey @$id and @session:$id")
        assertEquals(listOf(null, "session:"), mentions.map { it.prefix })
        assertEquals(listOf(id, "session:$id"), mentions.map { it.identifier })
    }

    @Test
    fun foldsCaseToCanonical() {
        assertEquals(listOf(id), MentionParser.mentions("@${id.uppercase()}").map { it.token })
    }

    @Test
    fun matchesLegacyUUIDsVerbatim() {
        val mentions = MentionParser.mentions("@$uuid @session:$uuid @WG-$uuid")
        assertEquals(listOf(uuid, uuid, uuid), mentions.map { it.token })
        assertEquals(listOf(null, "session:", "wg-"), mentions.map { it.prefix })
    }

    @Test
    fun ignoresNonMentions() {
        assertTrue(MentionParser.mentions("@world hello @notanid").isEmpty())
        assertTrue(MentionParser.mentions("ping foo@example.com").isEmpty())
        assertTrue(MentionParser.mentions("@${id}Z").isEmpty())
    }

    @Test
    fun bareStableIDsNeedTheOptIn() {
        assertTrue(MentionParser.mentions("look at $id please").isEmpty())
        assertEquals(listOf(id), MentionParser.mentions("look at $id please", atSignOptional = true).map { it.token })
        assertEquals(listOf(id), MentionParser.mentions("${id.lowercase()} first", atSignOptional = true).map { it.token })
    }

    @Test
    fun bareFormsOtherThanStableIDsNeverMatch() {
        assertTrue(MentionParser.mentions("run id $uuid done", atSignOptional = true).isEmpty())
        assertTrue(MentionParser.mentions("session:$id", atSignOptional = true).isEmpty())
        assertTrue(MentionParser.mentions("wg-$id", atSignOptional = true).isEmpty())
        assertTrue(MentionParser.mentions("x$id", atSignOptional = true).isEmpty())
    }

    @Test
    fun rejectsABadChecksum() {
        val last = id.last()
        val mangled = id.dropLast(1) + (if (last == '0') '2' else '0')
        assertNull(StableSessionID.canonical(mangled))
        assertTrue(MentionParser.mentions("id $mangled x", atSignOptional = true).isEmpty())
    }

    @Test
    fun splitRoundTrips() {
        assertEquals("session:" to id, MentionParser.split("session:${id.lowercase()}"))
        assertEquals(null to id, MentionParser.split(id))
        assertNull(MentionParser.split("not a mention"))
        assertNull(MentionParser.split("$id trailing"))
    }

    @Test
    fun protectShieldsMentionsButNotCode() {
        val other = StableSessionID.generate()
        val text = "ask @$id and @$other, not `@$id`"
        val protected = MentionParser.protect(text)
        assertEquals(2, protected.substitutions.size)
        assertTrue(protected.text.endsWith("not `@$id`"))
        assertTrue('_' !in protected.text.substringBefore(", not"))
        var restored = protected.text
        for ((placeholder, original) in protected.substitutions) restored = restored.replace(placeholder, original)
        assertEquals(text, restored)
    }
}
