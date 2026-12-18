package com.googlecode.iterm2.companion.app.model

import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.OutputTransformation
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.delete
import androidx.compose.foundation.text.input.placeCursorAtEnd
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.style.TextDecoration

/**
 * A message being composed, with @-mentions of sessions as atomic tokens, port of the iOS
 * MentionComposerController. Each mention is one code point in [state], so the cursor can't
 * land inside it and one backspace removes all of it; it shows as its name and is sent as
 * "@" and the session's guid.
 *
 * Every mention gets a code point of its own, so a token always means its own session: no
 * edit, undo, or paste can shift one mention onto another's session.
 */
@Stable
class MentionDraft {
    data class Mention(val guid: String, val displayName: String)

    val state = TextFieldState()

    /** The mention behind each token handed out. Entries outlive their tokens so undo can bring one back. */
    var tokens by mutableStateOf<Map<Int, Mention>>(emptyMap())
        private set


    /** The mentions in the text, in order. */
    val mentions: List<Mention> get() = mentionsIn(state.text.toString(), tokens)

    /** What gets sent: the text with each mention as "@<guid>". */
    val serialized: String get() = serialize(state.text.toString(), tokens)

    val isBlank: Boolean get() = serialized.isBlank()

    /** Drops tokens with no mention behind them, such as ones pasted from another draft. */
    val inputTransformation = InputTransformation {
        for (range in strayTokens(asCharSequence().toString(), tokens).reversed()) delete(range.first, range.last + 1)
    }

    /** Shows each token as its mention's name, styled as a link. */
    fun outputTransformation(linkColor: Color) = OutputTransformation {
        val known = tokens
        var i = 0
        while (i < length) {
            val cp = Character.codePointAt(asCharSequence(), i)
            val mention = known[cp]
            if (mention != null) {
                val name = "@" + mention.displayName
                replace(i, i + Character.charCount(cp), name)
                addStyle(SpanStyle(color = linkColor, textDecoration = TextDecoration.Underline), i, i + name.length)
                i += name.length
            } else {
                i += Character.charCount(cp)
            }
        }
    }

    /** Puts a mention, then a space, in place of the selection. */
    fun insert(guid: String, displayName: String) {
        val token = nextToken.getAndIncrement()
        // Plane 16 holds about 65,000 code points; it would take that many mentions in one run of the app.
        if (token > LAST_TOKEN) return
        tokens = tokens + (token to Mention(guid, displayName))
        val text = String(Character.toChars(token)) + " "
        val selection = state.selection
        state.edit {
            replace(selection.min, selection.max, text)
            this.selection = TextRange(selection.min + text.length)
        }
    }

    /** Replaces everything with [text], without mentions, such as a message to send again. */
    fun setText(text: String) {
        tokens = emptyMap()
        state.edit {
            replace(0, length, text)
            placeCursorAtEnd()
        }
    }

    fun clear() = setText("")

    companion object {
        /**
         * Tokens come from Supplementary Private Use Area-B, which nothing a user is likely to
         * paste uses (Nerd Font icons live in the BMP's private use area and in plane 15).
         */
        const val FIRST_TOKEN = 0x100000
        const val LAST_TOKEN = 0x10FFFD

        /**
         * Shared by every draft and never reused, so a token that gets out of one draft (a copy,
         * an IME recommitting text) and back into another can't come to mean another session.
         */
        private val nextToken = java.util.concurrent.atomic.AtomicInteger(FIRST_TOKEN)

        fun isToken(codePoint: Int) = codePoint in FIRST_TOKEN..LAST_TOKEN

        fun serialize(text: String, tokens: Map<Int, Mention>): String = buildString {
            var i = 0
            while (i < text.length) {
                val cp = text.codePointAt(i)
                val mention = tokens[cp]
                when {
                    mention != null -> append('@').append(mention.guid)
                    !isToken(cp) -> appendCodePoint(cp)
                }
                i += Character.charCount(cp)
            }
        }

        fun mentionsIn(text: String, tokens: Map<Int, Mention>): List<Mention> =
            text.codePoints().toArray().toList().mapNotNull { tokens[it] }

        /**
         * The char ranges of token code points [tokens] doesn't know, and of unpaired surrogates,
         * such as half a token an IME deleted one char of.
         */
        fun strayTokens(text: String, tokens: Map<Int, Mention>): List<IntRange> {
            val result = ArrayList<IntRange>()
            var i = 0
            while (i < text.length) {
                val cp = text.codePointAt(i)
                val n = Character.charCount(cp)
                if ((isToken(cp) && cp !in tokens) || (n == 1 && Character.isSurrogate(text[i]))) result += i until i + n
                i += n
            }
            return result
        }
    }
}
