package com.googlecode.iterm2.companion.app.ui

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle

/**
 * Inline markdown, the subset iOS renders with inlineOnlyPreservingWhitespace: emphasis,
 * strong, strikethrough, code spans, links, and backslash escapes. Block syntax and
 * whitespace pass through as written. Text that doesn't close a delimiter shows it
 * literally, so a partial streaming chunk still reads sensibly.
 */
object InlineMarkdown {
    private val codeStyle = SpanStyle(fontFamily = FontFamily.Monospace)
    private val linkStyles = TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline))

    fun render(text: String): AnnotatedString = render(text, memoize = true)

    /** Without [memoize], the plain quadratic parser, which tests compare the fast one against. */
    internal fun render(text: String, memoize: Boolean): AnnotatedString =
        buildAnnotatedString { Parser(text, this, memoize).run(0, text.length) }

    /** Only web links open: a message can't send the phone to an arbitrary app. */
    private fun isSafeURL(url: String): Boolean =
        url.startsWith("https://", ignoreCase = true) || url.startsWith("http://", ignoreCase = true)

    private class Parser(val s: String, val out: AnnotatedString.Builder, val memoize: Boolean) {
        /**
         * For each kind of opener and range end, the earliest place a search for its closer
         * failed. A later opener of that kind would scan a subset of the same text and fail too,
         * so text full of unmatched delimiters parses in linear time rather than quadratic.
         */
        private val unclosed = HashMap<String, Int>()

        private fun knownUnclosed(kind: String, i: Int, end: Int): Boolean =
            memoize && unclosed["$kind:$end"]?.let { i >= it } == true

        private fun noteUnclosed(kind: String, i: Int, end: Int) {
            if (!memoize) return
            val key = "$kind:$end"
            unclosed[key] = minOf(unclosed[key] ?: Int.MAX_VALUE, i)
        }

        fun run(start: Int, end: Int) {
            var i = start
            while (i < end) {
                i = when (val c = s[i]) {
                    '\\' -> escape(i, end)
                    '`' -> code(i, end)
                    '[' -> link(i, end)
                    '*', '_' -> emphasis(i, end, c)
                    '~' -> strike(i, end)
                    else -> {
                        out.append(c)
                        i + 1
                    }
                } ?: run {
                    out.append(s[i])
                    i + 1
                }
            }
        }

        private fun escape(i: Int, end: Int): Int? {
            if (i + 1 >= end || s[i + 1] !in PUNCTUATION) return null
            out.append(s[i + 1])
            return i + 2
        }

        private fun code(i: Int, end: Int): Int {
            val run = runLength(i, end, '`')
            val close = codeClose(i, end, run)
            if (close == null) {
                // No closing run: show the backticks literally.
                out.append(s, i, i + run)
                return i + run
            }
            var content = s.substring(i + run, close)
            // CommonMark strips one space from each side when both are present.
            if (content.length >= 2 && content.first() == ' ' && content.last() == ' ' && content.isNotBlank()) {
                content = content.substring(1, content.length - 1)
            }
            out.withStyle(codeStyle) { append(content) }
            return close + run
        }

        /** Where the run of [run] backticks opening a code span at [i] closes, or null if it doesn't. */
        private fun codeClose(i: Int, end: Int, run: Int): Int? {
            val kind = "`$run"
            if (knownUnclosed(kind, i, end)) return null
            var j = i + run
            while (j < end) {
                if (s[j] == '`') {
                    val close = runLength(j, end, '`')
                    if (close == run) return j
                    j += close
                } else {
                    j++
                }
            }
            noteUnclosed(kind, i, end)
            return null
        }

        private fun link(i: Int, end: Int): Int? {
            val close = matchingBracket(i, end) ?: return null
            if (close + 1 >= end || s[close + 1] != '(') return null
            val paren = s.indexOf(')', close + 2).takeIf { it in 0 until end } ?: return null
            val url = s.substring(close + 2, paren).trim()
            if (url.any { it.isWhitespace() }) return null
            if (isSafeURL(url)) {
                out.withLink(LinkAnnotation.Url(url, linkStyles)) { run(i + 1, close) }
            } else {
                run(i + 1, close)
            }
            return paren + 1
        }

        /**
         * The "]" closing the "[" at [i] within [end]: the one that brings the nesting back to
         * where it started, unless a backtick comes first. Nesting doesn't depend on where a
         * search starts, so every bracket's match is found in one pass over the text.
         */
        private fun matchingBracket(i: Int, end: Int): Int? {
            if (!memoize) return scanForBracket(i, end)
            val m = bracketMatches[i]
            if (m < 0 || m >= end || backticksBefore[m] > backticksBefore[i]) return null
            return m
        }

        private fun scanForBracket(i: Int, end: Int): Int? {
            var depth = 0
            var j = i
            while (j < end) {
                when (s[j]) {
                    '\\' -> j++
                    '[' -> depth++
                    ']' -> if (--depth == 0) return j
                    '`' -> return null
                }
                j++
            }
            return null
        }

        private val bracketMatches: IntArray by lazy {
            val matches = IntArray(s.length) { -1 }
            val open = ArrayDeque<Int>()
            var j = 0
            while (j < s.length) {
                when (s[j]) {
                    '\\' -> j++
                    '[' -> open.addLast(j)
                    ']' -> open.removeLastOrNull()?.let { matches[it] = j }
                }
                j++
            }
            matches
        }

        /** How many backticks come before each index, not counting escaped ones, which the scan skips too. */
        private val backticksBefore: IntArray by lazy {
            val counts = IntArray(s.length + 1)
            var k = 0
            while (k < s.length) {
                val escaped = s[k] == '\\' && k + 1 < s.length
                counts[k + 1] = counts[k] + if (s[k] == '`') 1 else 0
                if (escaped) {
                    counts[k + 2] = counts[k + 1]
                    k += 2
                } else {
                    k += 1
                }
            }
            counts
        }

        private fun emphasis(i: Int, end: Int, c: Char): Int? {
            val run = runLength(i, end, c).coerceAtMost(3)
            if (!canOpen(i, i + run, c)) return null
            val delimiter = c.toString().repeat(run)
            if (knownUnclosed(delimiter, i, end)) return null
            var j = i + run
            // A code span this scan skips may not be one run() sees (a backtick in a link's URL
            // isn't), so a scan that skipped one is no evidence about later openers.
            var skippedCode = false
            while (j < end) {
                when {
                    s[j] == '\\' -> j += 2
                    s[j] == '`' -> {
                        val after = skipCode(j, end)
                        if (after > j + runLength(j, end, '`')) skippedCode = true
                        j = after
                    }
                    s.startsWith(delimiter, j) && j > i + run && canClose(j, j + run, c) -> {
                        val style = when (run) {
                            1 -> SpanStyle(fontStyle = FontStyle.Italic)
                            2 -> SpanStyle(fontWeight = FontWeight.Bold)
                            else -> SpanStyle(fontWeight = FontWeight.Bold, fontStyle = FontStyle.Italic)
                        }
                        out.withStyle(style) { run(i + run, j) }
                        return j + run
                    }
                    else -> j++
                }
            }
            if (!skippedCode) noteUnclosed(delimiter, i, end)
            return null
        }

        private fun strike(i: Int, end: Int): Int? {
            if (runLength(i, end, '~') != 2 || knownUnclosed("~~", i, end)) return null
            val found = s.indexOf("~~", i + 2)
            // Only "none before the end" holds for later openers too; "~~~~" is just an empty span here.
            if (found < 0 || found >= end) {
                noteUnclosed("~~", i, end)
                return null
            }
            val close = found.takeIf { it >= i + 3 } ?: return null
            out.withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { run(i + 2, close) }
            return close + 2
        }

        private fun skipCode(j: Int, end: Int): Int {
            val run = runLength(j, end, '`')
            return codeClose(j, end, run)?.let { it + run } ?: (j + run)
        }

        private fun runLength(i: Int, end: Int, c: Char): Int {
            var j = i
            while (j < end && s[j] == c) j++
            return j - i
        }

        // Simplified flanking rules: an opener is followed by non-space, a closer preceded by
        // non-space, and "_" never opens or closes inside a word, so snake_case stays as is.
        private fun canOpen(start: Int, after: Int, c: Char): Boolean {
            if (after >= s.length || s[after].isWhitespace()) return false
            return c != '_' || start == 0 || !s[start - 1].isLetterOrDigit()
        }

        private fun canClose(start: Int, after: Int, c: Char): Boolean {
            if (start == 0 || s[start - 1].isWhitespace()) return false
            return c != '_' || after >= s.length || !s[after].isLetterOrDigit()
        }
    }

    private const val PUNCTUATION = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
}
