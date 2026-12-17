package com.googlecode.iterm2.companion.media

// Big-endian helpers for the media wire formats. Mirrors Data+BigEndian.swift.

internal fun ByteArray.readUInt16(at: Int): Int =
    ((this[at].toInt() and 0xff) shl 8) or (this[at + 1].toInt() and 0xff)

/** An unsigned 32-bit value, widened to Long so it is never negative. */
internal fun ByteArray.readUInt32(at: Int): Long {
    var result = 0L
    for (i in 0 until 4) {
        result = (result shl 8) or (this[at + i].toLong() and 0xff)
    }
    return result
}

/** A 64-bit value as its raw bit pattern. */
internal fun ByteArray.readUInt64(at: Int): Long {
    var result = 0L
    for (i in 0 until 8) {
        result = (result shl 8) or (this[at + i].toLong() and 0xff)
    }
    return result
}

internal fun ByteArray.writeUInt16(at: Int, value: Int) {
    this[at] = (value ushr 8).toByte()
    this[at + 1] = value.toByte()
}

internal fun ByteArray.writeUInt32(at: Int, value: Long) {
    for (i in 0 until 4) {
        this[at + i] = (value ushr (24 - 8 * i)).toByte()
    }
}

internal fun ByteArray.writeUInt64(at: Int, value: Long) {
    for (i in 0 until 8) {
        this[at + i] = (value ushr (56 - 8 * i)).toByte()
    }
}

internal const val UINT32_MAX = 0xFFFF_FFFFL

internal fun requireUInt32(value: Long, name: String) {
    require(value in 0..UINT32_MAX) { "$name must fit in an unsigned 32-bit integer: $value" }
}
