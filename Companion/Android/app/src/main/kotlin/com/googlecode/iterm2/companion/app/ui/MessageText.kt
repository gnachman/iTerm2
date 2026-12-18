package com.googlecode.iterm2.companion.app.ui

import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.material3.LocalTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.withStyle
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.unit.em
import com.googlecode.iterm2.companion.wire.CompanionMentionResolution
import com.googlecode.iterm2.companion.wire.MentionParser

/** Where a tapped mention leads. */
sealed interface MentionTarget {
    val name: String

    data class Session(val guid: String, override val name: String) : MentionTarget

    data class Workgroup(val id: String, override val name: String) : MentionTarget
}

/**
 * Chat text with @-mentions as tappable links to what they name, port of
 * MessageBubbleView.textWithMentions: a terminal glyph and the underlined name, like the
 * Mac's OrchestrationMentionRenderer. A mention of something gone reads [defunctText]; one
 * not yet resolved stays as written until its resolution arrives.
 */
object MessageText {
    const val ICON_ID = "mention-icon"

    fun build(
        text: String,
        markdown: Boolean,
        resolutions: Map<String, CompanionMentionResolution>,
        defunctText: String,
        linkColor: Color,
        onMention: ((MentionTarget) -> Unit)?,
    ): AnnotatedString {
        if (!markdown) return withMentions(AnnotatedString(text), resolutions, defunctText, linkColor, onMention)
        // Shield mentions from the markdown pass, so the "_" in a stable id isn't taken for emphasis.
        val protected = MentionParser.protect(text)
        val rendered = InlineMarkdown.render(protected.text)
        if (protected.substitutions.isEmpty()) return withMentions(rendered, resolutions, defunctText, linkColor, onMention)
        val originals = protected.substitutions.toMap()
        // One walk puts every mention back, keeping what markdown gave its placeholder, such as bold or a link.
        val restored = buildAnnotatedString {
            var cursor = 0
            for (match in PLACEHOLDER.findAll(rendered.text)) {
                val original = originals[match.value] ?: continue
                val at = match.range.first
                val end = match.range.last + 1
                append(rendered.subSequence(cursor, at))
                val start = length
                append(original)
                rendered.spanStyles.filter { it.start <= at && it.end >= end }.forEach { addStyle(it.item, start, length) }
                for (link in rendered.getLinkAnnotations(at, end)) {
                    if (link.start > at || link.end < end) continue
                    when (val item = link.item) {
                        is LinkAnnotation.Url -> addLink(item, start, length)
                        is LinkAnnotation.Clickable -> addLink(item, start, length)
                    }
                }
                cursor = end
            }
            append(rendered.subSequence(cursor, rendered.length))
        }
        return withMentions(restored, resolutions, defunctText, linkColor, onMention)
    }

    private val PLACEHOLDER = Regex("iTermMention[0-9a-f]+X[0-9]+Z")

    /** The identifiers of the mentions in [text], which decide which resolutions it shows. */
    fun identifiers(text: String): Set<String> =
        MentionParser.mentions(text, atSignOptional = true).mapTo(HashSet()) { it.identifier }

    private fun withMentions(
        text: AnnotatedString,
        resolutions: Map<String, CompanionMentionResolution>,
        defunctText: String,
        linkColor: Color,
        onMention: ((MentionTarget) -> Unit)?,
    ): AnnotatedString {
        val mentions = MentionParser.mentions(text.text)
        if (mentions.isEmpty()) return text
        return buildAnnotatedString {
            var cursor = 0
            for (mention in mentions) {
                val range = mention.range
                if (range.first < cursor) continue
                append(text.subSequence(cursor, range.first))
                cursor = range.last + 1
                val resolution = resolutions[mention.identifier]
                if (resolution == null) {
                    append(text.subSequence(range.first, cursor))
                    continue
                }
                val name = resolution.displayName
                // A workgroup opens its member list; a session opens directly.
                val target = when {
                    name == null -> null
                    resolution.workgroupID != null -> MentionTarget.Workgroup(resolution.workgroupID!!, name)
                    resolution.sessionGuid != null -> MentionTarget.Session(resolution.sessionGuid!!, name)
                    else -> null
                }
                val start = length
                if (target == null) {
                    append(defunctText)
                } else if (onMention == null) {
                    // Not tappable, as in a chat list row, where a tap opens the chat.
                    withStyle(SpanStyle(color = linkColor)) {
                        appendInlineContent(ICON_ID, "@")
                        append("\u2009")
                        append(target.name)
                    }
                } else {
                    val style = TextLinkStyles(SpanStyle(color = linkColor, textDecoration = TextDecoration.Underline))
                    withLink(LinkAnnotation.Clickable(mention.identifier, style) { onMention(target) }) {
                        appendInlineContent(ICON_ID, "@")
                        append("\u2009")
                        append(target.name)
                    }
                }
                // Keep what the text around it gave the mention, such as bold.
                text.spanStyles.filter { it.start <= range.first && it.end > range.first }.forEach { addStyle(it.item, start, length) }
            }
            append(text.subSequence(cursor, text.length))
        }
    }

    /** The terminal glyph a mention starts with. */
    fun inlineContent(tint: Color): Map<String, InlineTextContent> = mapOf(
        ICON_ID to InlineTextContent(Placeholder(1.1.em, 1.em, PlaceholderVerticalAlign.TextCenter)) {
            Icon(Icons.Filled.Terminal, contentDescription = null, tint = tint, modifier = Modifier.fillMaxSize())
        },
    )
}

/** Shows [text] with its markdown and mentions rendered. */
@Composable
fun RichMessageText(
    text: String,
    markdown: Boolean,
    resolutions: Map<String, CompanionMentionResolution>,
    defunctText: String,
    linkColor: Color,
    onMention: ((MentionTarget) -> Unit)?,
    modifier: Modifier = Modifier,
    style: TextStyle = LocalTextStyle.current,
    maxLines: Int = Int.MAX_VALUE,
) {
    // The links call through this, so a new callback needn't rebuild the text.
    val currentOnMention by rememberUpdatedState(onMention)
    val interactive = onMention != null
    // Keyed on only this text's resolutions, so a mention resolving elsewhere doesn't re-parse this bubble.
    val identifiers = remember(text) { MessageText.identifiers(text) }
    val relevant = if (identifiers.isEmpty()) emptyMap() else resolutions.filterKeys { it in identifiers }
    val annotated = remember(text, markdown, relevant, defunctText, linkColor, interactive) {
        val tap: ((MentionTarget) -> Unit)? = if (interactive) { target -> currentOnMention?.invoke(target) } else null
        MessageText.build(text, markdown, relevant, defunctText, linkColor, tap)
    }
    Text(
        annotated,
        modifier = modifier,
        inlineContent = MessageText.inlineContent(linkColor),
        color = LocalContentColor.current,
        style = style,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
    )
}
