package com.googlecode.iterm2.companion.app.session

import android.view.KeyCharacterMap

/**
 * Turns a hardware key's Unicode value into text, combining dead keys the way a
 * text field would: an accent key (such as ´ on a German layout) sends nothing
 * and changes the next character. Without this a dead key's value, which has
 * [KeyCharacterMap.COMBINING_ACCENT] set, is not a code point at all.
 */
class DeadKeys(private val combine: (accent: Int, c: Int) -> Int = KeyCharacterMap::getDeadChar) {
    private var pendingAccent = 0

    /** The text [unicode] types, or null while an accent waits for its character. */
    fun text(unicode: Int): String? {
        if (unicode and KeyCharacterMap.COMBINING_ACCENT != 0) {
            val accent = unicode and KeyCharacterMap.COMBINING_ACCENT_MASK
            if (pendingAccent == 0) {
                pendingAccent = accent
                return null
            }
            // A second accent: the first stands alone, and the second waits in its place.
            val first = spacing(pendingAccent)
            pendingAccent = accent
            return first.ifEmpty { null }
        }
        if (!Character.isValidCodePoint(unicode)) return null
        val typed = String(Character.toChars(unicode))
        if (pendingAccent == 0) return typed
        val accent = pendingAccent
        pendingAccent = 0
        val composed = combine(accent, unicode)
        return if (composed != 0) String(Character.toChars(composed)) else spacing(accent) + typed
    }

    private fun spacing(accent: Int): String {
        val c = combine(accent, ' '.code)
        return if (c != 0) String(Character.toChars(c)) else ""
    }
}
