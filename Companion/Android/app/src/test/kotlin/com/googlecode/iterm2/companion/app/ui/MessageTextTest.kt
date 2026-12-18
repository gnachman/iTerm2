package com.googlecode.iterm2.companion.app.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.font.FontWeight
import com.googlecode.iterm2.companion.wire.CompanionMentionResolution
import com.googlecode.iterm2.companion.wire.StableSessionID
import org.junit.Assert.assertEquals
import org.junit.Test

class MessageTextTest {
    private val id = StableSessionID.generate()
    private val other = StableSessionID.generate()
    private val tapped = mutableListOf<MentionTarget>()

    private fun build(text: String, markdown: Boolean, resolutions: Map<String, CompanionMentionResolution>) =
        MessageText.build(text, markdown, resolutions, "[defunct session]", Color.Blue) { tapped += it }

    @Test
    fun aResolvedMentionBecomesALinkToItsSession() {
        val r = build("ask @$id now", markdown = false, mapOf(id to CompanionMentionResolution(id, "zsh", sessionGuid = "G1")))
        // The glyph's alternate text, a thin space, then the name.
        assertEquals("ask @ zsh now", r.text)
        val link = r.getLinkAnnotations(0, r.length).single()
        (link.item as LinkAnnotation.Clickable).linkInteractionListener!!.onClick(link.item)
        assertEquals(listOf<MentionTarget>(MentionTarget.Session("G1", "zsh")), tapped)
    }

    // The builder's contract; the model, like iOS, keeps only named resolutions today.
    @Test
    fun goneAndUnresolvedMentionsReadDifferently() {
        val r = build("@$id and @$other", markdown = false, mapOf(id to CompanionMentionResolution(id, null)))
        assertEquals("[defunct session] and @$other", r.text)
    }

    @Test
    fun markdownDoesNotEatAStableIDsUnderscores() {
        // Two stable ids in one paragraph would otherwise pair their underscores as emphasis.
        val r = build("**see** @$id and @$other", markdown = true, emptyMap())
        assertEquals("see @$id and @$other", r.text)
        assertEquals(listOf("see"), r.spanStyles.filter { it.item.fontWeight == FontWeight.Bold }.map { r.text.substring(it.start, it.end) })
    }

    @Test
    fun aWorkgroupMentionOpensTheWorkgroup() {
        val r = build("**@wg-$id**", markdown = true, mapOf("wg-$id" to CompanionMentionResolution("wg-$id", "Review", workgroupID = "W")))
        assertEquals("@ Review", r.text)
        val link = r.getLinkAnnotations(0, r.length).single()
        (link.item as LinkAnnotation.Clickable).linkInteractionListener!!.onClick(link.item)
        assertEquals(listOf<MentionTarget>(MentionTarget.Workgroup("W", "Review")), tapped)
        // Still bold, as markdown made it.
        assertEquals(listOf(0 to r.length), r.spanStyles.filter { it.item.fontWeight == FontWeight.Bold && it.start < it.end }.map { it.start to it.end })
    }

    @Test
    fun aMentionInsideALinkStaysPartOfTheLink() {
        val r = build("[ask @$id here](https://example.com)", markdown = true, emptyMap())
        assertEquals("ask @$id here", r.text)
        val links = r.getLinkAnnotations(0, r.length).filter { (it.item as? LinkAnnotation.Url)?.url == "https://example.com" }
        // Every character, the mention's included, opens the link.
        assertEquals(r.length, links.sumOf { it.end - it.start })
    }

    @Test
    fun aMentionInAChatListSnippetIsNamedButNotALink() {
        val r = MessageText.build("ask @$id", false, mapOf(id to CompanionMentionResolution(id, "zsh", sessionGuid = "G1")), "", Color.Blue, null)
        assertEquals("ask @\u2009zsh", r.text)
        assertEquals(0, r.getLinkAnnotations(0, r.length).size)
    }
}
