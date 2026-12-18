package com.googlecode.iterm2.companion.wire

import java.security.SecureRandom
import java.util.UUID

/**
 * A stable per-session identifier, port of StableSessionID.swift: "ptys_" plus twelve
 * Crockford base32 characters and a checksum character. Only validation is needed here;
 * the Mac mints them.
 */
object StableSessionID {
    const val PREFIX = "ptys_"
    private const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    private const val BODY_LENGTH = 12

    /** The strict canonical shape, for embedding in a larger pattern. */
    const val TOKEN_PATTERN = "$PREFIX[$ALPHABET]{${BODY_LENGTH + 1}}"

    /** The canonical form of [candidate] when it is a valid id, folding case and Crockford confusables. */
    fun canonical(candidate: String): String? {
        if (candidate.length != PREFIX.length + BODY_LENGTH + 1) return null
        if (!candidate.startsWith(PREFIX, ignoreCase = true)) return null
        val indices = candidate.substring(PREFIX.length).map { ch ->
            ALPHABET.indexOf(normalize(ch)).takeIf { it >= 0 } ?: return null
        }
        if (indices[BODY_LENGTH] != checksum(indices.subList(0, BODY_LENGTH))) return null
        return PREFIX + indices.joinToString("") { ALPHABET[it].toString() }
    }

    /** A fresh id, for tests. */
    fun generate(random: SecureRandom = SecureRandom()): String {
        val body = List(BODY_LENGTH) { random.nextInt(ALPHABET.length) }
        return PREFIX + body.joinToString("") { ALPHABET[it].toString() } + ALPHABET[checksum(body)]
    }

    private fun checksum(body: List<Int>): Int = body.withIndex().sumOf { (i, v) -> (i + 1) * v } % ALPHABET.length

    private fun normalize(ch: Char): Char = when (ch) {
        'i', 'I', 'l', 'L' -> '1'
        'o', 'O' -> '0'
        else -> ch.uppercaseChar()
    }
}

/**
 * Finds @-mentions of sessions and workgroups in chat text, port of MentionParser.swift,
 * so a mention means the same thing here as on the Mac.
 */
object MentionParser {
    private const val UUID_PATTERN = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
    private const val ID_PATTERN = "$UUID_PATTERN|${StableSessionID.TOKEN_PATTERN}"
    private val regex = Regex("@(session:|wg-)?($ID_PATTERN)(?![0-9A-Za-z-])", RegexOption.IGNORE_CASE)
    private val regexOptionalAt = Regex("@?(session:|wg-)?($ID_PATTERN)(?![0-9A-Za-z-])", RegexOption.IGNORE_CASE)

    data class Mention(
        /** The whole match, including any "@", in UTF-16 offsets. */
        val range: IntRange,
        /** "session:", "wg-", or null for a bare session reference, lowercased. */
        val prefix: String?,
        /** The id without its prefix: a UUID verbatim or a stable id in canonical form. */
        val token: String,
    ) {
        /** The identifier as written, without the "@". */
        val identifier: String get() = prefix.orEmpty() + token
    }

    /**
     * Every mention in [text]. With [atSignOptional], for text the AI wrote, a mention may
     * also lack its "@", but only when it is a checksummed stable id with no prefix and a
     * clean left boundary, so a stray UUID in prose isn't taken for one.
     */
    fun mentions(text: String, atSignOptional: Boolean = false): List<Mention> =
        (if (atSignOptional) regexOptionalAt else regex).findAll(text).mapNotNull { match ->
            val prefix = match.groups[1]?.value?.lowercase()
            val rawToken = match.groups[2]!!.value
            val canonical = StableSessionID.canonical(rawToken)
            if (text[match.range.first] != '@') {
                if (prefix != null || canonical == null || !hasLeftBoundary(text, match.range.first)) return@mapNotNull null
            }
            Mention(match.range, prefix, canonical ?: rawToken)
        }.toList()

    /** Text with its mentions swapped for placeholders, so a markdown pass can't mangle them. */
    data class Protected(val text: String, val substitutions: List<Pair<String, String>>)

    // Spans where a mention is safe from emphasis parsing or isn't shown: fenced code, inline
    // code, link destinations, autolinks, and bare URLs. A loose approximation of CommonMark.
    private val unprotectedSpans = Regex(
        listOf(
            "^[ \\t]{0,3}(`{3,}|~{3,}).*?(?:^[ \\t]{0,3}\\1|\\z)",
            "(`+)(?:(?!\\n[ \\t]*\\n).)+?(?<!`)\\2(?!`)",
            "\\]\\([^)\\n]*\\)",
            "<[A-Za-z][A-Za-z0-9+.-]*:[^<>\\s]*>",
            "https?://[^\\s<>()]+",
        ).joinToString("|"),
        setOf(RegexOption.MULTILINE, RegexOption.DOT_MATCHES_ALL),
    )

    /** Replaces each mention outside the spans above with a placeholder that means nothing to markdown. */
    fun protect(text: String): Protected {
        val found = mentions(text, atSignOptional = true)
        if (found.isEmpty()) return Protected(text, emptyList())
        val spans = unprotectedSpans.findAll(text).map { it.range }.toList()
        val kept = found.filter { mention -> spans.none { it.first <= mention.range.last && mention.range.first <= it.last } }
        if (kept.isEmpty()) return Protected(text, emptyList())
        val nonce = UUID.randomUUID().toString().replace("-", "")
        val result = StringBuilder(text)
        val substitutions = mutableListOf<Pair<String, String>>()
        for ((i, mention) in kept.withIndex().reversed()) {
            val placeholder = "iTermMention${nonce}X${i}Z"
            substitutions += placeholder to text.substring(mention.range)
            result.replace(mention.range.first, mention.range.last + 1, placeholder)
        }
        return Protected(result.toString(), substitutions)
    }

    /** Splits a bare identifier into prefix and canonical token, or null when it isn't exactly one mention. */
    fun split(identifier: String): Pair<String?, String>? {
        val full = "@$identifier"
        val mention = mentions(full).firstOrNull() ?: return null
        if (mention.range.first != 0 || mention.range.last != full.length - 1) return null
        return mention.prefix to mention.token
    }

    private fun hasLeftBoundary(text: String, index: Int): Boolean {
        if (index == 0) return true
        val c = text[index - 1]
        return !(c.isLetterOrDigit() || c == '_' || c == '-')
    }
}
