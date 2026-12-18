package com.googlecode.iterm2.companion.app.ui

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class InlineMarkdownTest {
    private fun AnnotatedString.styled(predicate: (androidx.compose.ui.text.SpanStyle) -> Boolean): List<String> =
        spanStyles.filter { predicate(it.item) }.map { text.substring(it.start, it.end) }

    @Test
    fun emphasisAndStrong() {
        val r = InlineMarkdown.render("a *b* and **c** and ***d***")
        assertEquals("a b and c and d", r.text)
        assertEquals(listOf("b", "d"), r.styled { it.fontStyle == FontStyle.Italic })
        assertEquals(listOf("c", "d"), r.styled { it.fontWeight == FontWeight.Bold })
    }

    @Test
    fun underscoresInsideWordsStay() {
        assertEquals("snake_case_name and ptys_ABC", InlineMarkdown.render("snake_case_name and ptys_ABC").text)
        assertEquals("x y", InlineMarkdown.render("x _y_").text)
    }

    @Test
    fun codeIsLiteral() {
        val r = InlineMarkdown.render("run `ls *.txt` now, or `` a`b ``")
        assertEquals("run ls *.txt now, or a`b", r.text)
        assertEquals(listOf("ls *.txt", "a`b"), r.styled { it.fontFamily == FontFamily.Monospace })
    }

    @Test
    fun unclosedDelimitersShowLiterally() {
        assertEquals("a **b and `c", InlineMarkdown.render("a **b and `c").text)
        assertEquals("2 * 3 * 4", InlineMarkdown.render("2 * 3 * 4").text)
    }

    @Test
    fun linksOpenOnlyOnTheWeb() {
        val r = InlineMarkdown.render("see [the **docs**](https://iterm2.com/doc) or [x](intent://evil)")
        assertEquals("see the docs or x", r.text)
        val links = r.getLinkAnnotations(0, r.length)
        assertEquals(listOf("https://iterm2.com/doc"), links.map { (it.item as LinkAnnotation.Url).url })
        assertEquals("the docs", r.text.substring(links[0].start, links[0].end))
    }

    @Test
    fun escapesAndStrikethrough() {
        val r = InlineMarkdown.render("\\*not\\* ~~gone~~")
        assertEquals("*not* gone", r.text)
        assertEquals(listOf("gone"), r.styled { it.textDecoration == TextDecoration.LineThrough })
    }

    @Test
    fun blockSyntaxPassesThrough() {
        val text = "# Title\n- item\n\n1. one"
        assertTrue(InlineMarkdown.render(text).text == text)
    }

    private fun describe(r: AnnotatedString): String =
        r.text + "|" + r.spanStyles.joinToString { "${it.start}-${it.end}:${it.item}" } +
            "|" + r.getLinkAnnotations(0, r.length).joinToString { "${it.start}-${it.end}:${(it.item as? LinkAnnotation.Url)?.url}" }

    @Test
    fun anUnclosedBracketDoesNotHideALaterLink() {
        for (text in listOf("[[a](https://x.y)", "x [y [see](https://x.y) z", "arr[0 and [docs](https://x.y)")) {
            val r = InlineMarkdown.render(text)
            assertEquals(text, listOf("https://x.y"), r.getLinkAnnotations(0, r.length).map { (it.item as LinkAnnotation.Url).url })
        }
    }

    @Test
    fun aBacktickInALinkDoesNotHideLaterEmphasis() {
        val r = InlineMarkdown.render("*a [l](https://x`y) *b* c`")
        assertEquals(listOf("b"), r.styled { it.fontStyle == FontStyle.Italic })
    }

    /** The memos only skip work: every rendering must match the plain parser's. */
    @Test
    fun theFastParserRendersLikeThePlainOne() {
        val pieces = listOf("a", " ", "*", "**", "_", "[", "]", "(", ")", "`", "``", "~~", "\\", "](https://x.y)", "b c", "\n")
        val random = java.util.Random(8291)
        repeat(30_000) {
            val text = buildString { repeat(1 + random.nextInt(24)) { append(pieces[random.nextInt(pieces.size)]) } }
            assertEquals(text, describe(InlineMarkdown.render(text, memoize = false)), describe(InlineMarkdown.render(text)))
        }
    }

    @Test
    fun manyUnmatchedDelimitersRenderAsWritten() {
        // Each "*" and "_" can open but nothing can close it (a closer needs non-space before it).
        val text = "[ *x _y ".repeat(5_000)
        assertEquals(text, InlineMarkdown.render(text).text)
    }
}
