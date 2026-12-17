package com.googlecode.iterm2.companion.core

import java.io.ByteArrayOutputStream

/**
 * Unambiguous, domain-separated encoding for values that are hashed or signed:
 * `len32(domain) || domain || len32(f0) || f0 || ...` with 4-byte big-endian
 * lengths. Must stay byte-identical to CanonicalEncoding.swift and the relay's
 * canonicalEncode in room.js.
 */
object CanonicalEncoding {
    fun encode(domain: String, fields: List<ByteArray>): ByteArray {
        val out = ByteArrayOutputStream()
        appendLengthPrefixed(out, domain.toByteArray(Charsets.UTF_8))
        for (field in fields) {
            appendLengthPrefixed(out, field)
        }
        return out.toByteArray()
    }

    private fun appendLengthPrefixed(out: ByteArrayOutputStream, field: ByteArray) {
        out.write(uint32BigEndian(field.size))
        out.write(field)
    }
}
