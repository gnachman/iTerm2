package com.googlecode.iterm2.companion.media

/**
 * Byte-level framing shared by the Mac encoder and the phone decoder. Mirrors
 * CompanionHEVCFraming.swift. Despite the name it carries H.264 as well: the
 * formats do not depend on the codec.
 *
 * Parameter sets travel in streamConfig.codecExtradata as a simple container (not
 * an hvcC or avcC box): a UInt16 count, then each set as a UInt32 length and its
 * bytes, all big-endian. Access units are AVCC: each NAL unit preceded by its
 * length as a 4-byte big-endian integer.
 */
object CompanionHEVCFraming {
    /** The NAL length prefix size, matching VideoToolbox's nalUnitHeaderLength. */
    const val NAL_LENGTH_SIZE = 4

    /** Serializes parameter sets into one blob. The count is truncated to 16 bits, as in Swift. */
    fun encodeParameterSets(sets: List<ByteArray>): ByteArray {
        val out = ByteArray(2 + sets.sumOf { 4 + it.size })
        out.writeUInt16(0, sets.size and 0xffff)
        var cursor = 2
        for (set in sets) {
            out.writeUInt32(cursor, set.size.toLong())
            set.copyInto(out, cursor + 4)
            cursor += 4 + set.size
        }
        return out
    }

    /**
     * Inverse of [encodeParameterSets].
     *
     * @throws FramingException.Truncated if the buffer ends mid-record.
     */
    fun decodeParameterSets(data: ByteArray): List<ByteArray> {
        var cursor = 0
        fun need(n: Long) {
            if (data.size - cursor < n) throw FramingException.Truncated()
        }
        need(2)
        val count = data.readUInt16(cursor)
        cursor += 2
        val sets = ArrayList<ByteArray>(count)
        repeat(count) {
            need(4)
            val length = data.readUInt32(cursor)
            cursor += 4
            need(length)
            sets.add(data.copyOfRange(cursor, cursor + length.toInt()))
            cursor += length.toInt()
        }
        return sets
    }

    /** Builds an AVCC access unit: each NAL unit prefixed with its 4-byte big-endian length. */
    fun encodeAccessUnit(nalUnits: List<ByteArray>): ByteArray {
        val out = ByteArray(nalUnits.sumOf { NAL_LENGTH_SIZE + it.size })
        var cursor = 0
        for (nal in nalUnits) {
            out.writeUInt32(cursor, nal.size.toLong())
            nal.copyInto(out, cursor + NAL_LENGTH_SIZE)
            cursor += NAL_LENGTH_SIZE + nal.size
        }
        return out
    }

    /**
     * Splits an AVCC access unit into its NAL units.
     *
     * @throws FramingException.Truncated if a declared length overruns the buffer.
     */
    fun decodeAccessUnit(data: ByteArray): List<ByteArray> {
        val nalUnits = mutableListOf<ByteArray>()
        forEachNalUnit(data) { start, length -> nalUnits.add(data.copyOfRange(start, start + length)) }
        return nalUnits
    }

    /**
     * Walks an AVCC access unit, calling [action] with each NAL unit's offset and
     * length in [data], without copying.
     *
     * @throws FramingException.Truncated if a declared length overruns the buffer.
     */
    internal inline fun forEachNalUnit(data: ByteArray, action: (start: Int, length: Int) -> Unit) {
        var cursor = 0
        while (cursor < data.size) {
            if (data.size - cursor < NAL_LENGTH_SIZE) throw FramingException.Truncated()
            val length = data.readUInt32(cursor)
            cursor += NAL_LENGTH_SIZE
            if (data.size - cursor < length) throw FramingException.Truncated()
            action(cursor, length.toInt())
            cursor += length.toInt()
        }
    }
}

/** Mirrors CompanionHEVCFraming.FramingError. */
sealed class FramingException(message: String) : Exception(message) {
    class Truncated : FramingException("truncated")

    /** Present for parity with Swift, which declares but never throws it. */
    class TooManyParameterSets : FramingException("too many parameter sets")
}
