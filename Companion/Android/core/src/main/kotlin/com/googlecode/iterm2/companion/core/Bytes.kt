package com.googlecode.iterm2.companion.core

import java.util.Base64

/** Lowercase hex, two characters per byte. Mirrors Swift's `Data.hexEncodedString()`. */
fun ByteArray.toHex(): String {
    val digits = "0123456789abcdef"
    val out = StringBuilder(size * 2)
    for (b in this) {
        val v = b.toInt() and 0xff
        out.append(digits[v ushr 4]).append(digits[v and 0x0f])
    }
    return out.toString()
}

/** Parses lowercase or uppercase hex. Returns null on odd length or a non-hex digit. */
fun String.hexToBytesOrNull(): ByteArray? {
    if (length % 2 != 0) return null
    val out = ByteArray(length / 2)
    for (i in out.indices) {
        val hi = Character.digit(this[2 * i], 16)
        val lo = Character.digit(this[2 * i + 1], 16)
        if (hi < 0 || lo < 0) return null
        out[i] = ((hi shl 4) or lo).toByte()
    }
    return out
}

/** Standard base64 with padding, as Swift's `base64EncodedString()` and JSONEncoder emit for Data. */
fun ByteArray.toBase64(): String = Base64.getEncoder().encodeToString(this)

fun String.base64ToBytesOrNull(): ByteArray? =
    try {
        Base64.getDecoder().decode(this)
    } catch (_: IllegalArgumentException) {
        null
    }

/** base64url without padding (RFC 4648 section 5). */
fun ByteArray.toBase64Url(): String = Base64.getUrlEncoder().withoutPadding().encodeToString(this)

/** Decodes base64url with optional padding. Returns null if the input is not valid base64url. */
fun String.base64UrlToBytesOrNull(): ByteArray? =
    try {
        Base64.getUrlDecoder().decode(this)
    } catch (_: IllegalArgumentException) {
        null
    }

fun uint32BigEndian(value: Int): ByteArray =
    byteArrayOf((value ushr 24).toByte(), (value ushr 16).toByte(), (value ushr 8).toByte(), value.toByte())
