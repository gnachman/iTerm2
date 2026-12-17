package com.googlecode.iterm2.companion.media

/**
 * One frame on the media channel: a fixed big-endian header followed by a codec
 * access unit (AVCC framing, 4-byte NAL lengths). Mirrors CompanionMediaFrame.swift.
 *
 * Wire layout. Version 2 added generationId and liveTop; version 1 omits both.
 *
 *     offset             size  field
 *     0                  1     version
 *     1                  1     flags
 *     2                  4     streamID
 *     6                  4     sequence
 *     10                 8     ptsMilliseconds
 *     [v2 only] 18       4     generationId
 *     [v2 only] 22       8     liveTop (signed)
 *     18 (v1) / 30 (v2)  4     payloadLength
 *     22 (v1) / 34 (v2)  ...   payload
 *
 * Unsigned 32-bit fields ([streamId], [sequence], [generationId]) are held in a
 * Long and are never negative. [ptsMilliseconds] is the raw 64-bit pattern of the
 * unsigned wire value; the host's capture clock never comes near the sign bit.
 */
class CompanionMediaFrame(
    val streamId: Long,
    val sequence: Long,
    val ptsMilliseconds: Long,
    val flags: Flags,
    val payload: ByteArray,
    /** The streamConfig generation this frame was rendered under (0 for a v1 frame). */
    val generationId: Long = 0,
    /** Absolute line number of the top visible row at this frame (0 for a v1 frame). */
    val liveTop: Long = 0,
) {
    init {
        requireUInt32(streamId, "streamId")
        requireUInt32(sequence, "sequence")
        requireUInt32(generationId, "generationId")
    }

    /** The frame flags, an option set over one byte. Unknown bits are preserved. */
    @JvmInline
    value class Flags(val rawValue: Int) {
        init {
            require(rawValue in 0..0xff) { "flags must fit in one byte: $rawValue" }
        }

        operator fun contains(other: Flags) = rawValue and other.rawValue == other.rawValue

        operator fun plus(other: Flags) = Flags(rawValue or other.rawValue)

        /** An IDR: decodable without prior frames. */
        val isKeyframe get() = KEYFRAME in this

        /** A fresh streamConfig was sent on the control channel right before this frame. */
        val isConfigChanged get() = CONFIG_CHANGED in this

        /** The stream is ending; no more frames follow for this streamID. */
        val isEndOfStream get() = END_OF_STREAM in this

        companion object {
            val NONE = Flags(0)
            val KEYFRAME = Flags(1 shl 0)
            val CONFIG_CHANGED = Flags(1 shl 1)
            val END_OF_STREAM = Flags(1 shl 2)
        }
    }

    val isKeyframe get() = flags.isKeyframe

    /**
     * Serializes to the wire layout for [version]. A version below [VERSION] emits
     * the version 1 layout, which omits generationId and liveTop.
     */
    fun encoded(version: Int = VERSION): ByteArray {
        val v2 = version >= VERSION
        val headerSize = if (v2) HEADER_SIZE_V2 else HEADER_SIZE_V1
        val out = ByteArray(headerSize + payload.size)
        out[0] = version.toByte()
        out[1] = flags.rawValue.toByte()
        out.writeUInt32(2, streamId)
        out.writeUInt32(6, sequence)
        out.writeUInt64(10, ptsMilliseconds)
        var cursor = 18
        if (v2) {
            out.writeUInt32(cursor, generationId)
            out.writeUInt64(cursor + 4, liveTop)
            cursor += 12
        }
        out.writeUInt32(cursor, payload.size.toLong())
        payload.copyInto(out, destinationOffset = headerSize)
        return out
    }

    override fun equals(other: Any?): Boolean =
        other is CompanionMediaFrame &&
            streamId == other.streamId &&
            sequence == other.sequence &&
            ptsMilliseconds == other.ptsMilliseconds &&
            flags == other.flags &&
            generationId == other.generationId &&
            liveTop == other.liveTop &&
            payload.contentEquals(other.payload)

    override fun hashCode(): Int {
        var result = streamId.hashCode()
        result = 31 * result + sequence.hashCode()
        result = 31 * result + ptsMilliseconds.hashCode()
        result = 31 * result + flags.hashCode()
        result = 31 * result + generationId.hashCode()
        result = 31 * result + liveTop.hashCode()
        return 31 * result + payload.contentHashCode()
    }

    override fun toString() =
        "CompanionMediaFrame(stream=$streamId seq=$sequence pts=$ptsMilliseconds flags=${flags.rawValue} " +
            "gen=$generationId liveTop=$liveTop payload=${payload.size} bytes)"

    companion object {
        /** The current wire version. */
        const val VERSION = 2

        /** The pre-geometry version, still accepted on decode. */
        const val LEGACY_VERSION = 1

        const val HEADER_SIZE_V1 = 22
        const val HEADER_SIZE_V2 = 34
        const val HEADER_SIZE = HEADER_SIZE_V2

        /**
         * Parses exactly one frame from [length] bytes of [data] starting at [offset].
         * Accepts versions 1 and 2.
         *
         * @throws MediaFrameDecodeException on a short buffer, an unknown version,
         *   or a payload length that disagrees with the trailing bytes.
         */
        fun decode(data: ByteArray, offset: Int = 0, length: Int = data.size - offset): CompanionMediaFrame {
            require(offset >= 0 && length >= 0 && offset + length <= data.size) { "range out of bounds" }
            if (length < 2) throw MediaFrameDecodeException.Truncated()
            val version = data[offset].toInt() and 0xff
            val headerSize = when (version) {
                LEGACY_VERSION -> HEADER_SIZE_V1
                VERSION -> HEADER_SIZE_V2
                else -> throw MediaFrameDecodeException.UnsupportedVersion(version)
            }
            if (length < headerSize) throw MediaFrameDecodeException.Truncated()
            val flags = Flags(data[offset + 1].toInt() and 0xff)
            val streamId = data.readUInt32(offset + 2)
            val sequence = data.readUInt32(offset + 6)
            val pts = data.readUInt64(offset + 10)
            var generationId = 0L
            var liveTop = 0L
            var cursor = offset + 18
            if (version >= VERSION) {
                generationId = data.readUInt32(cursor)
                liveTop = data.readUInt64(cursor + 4)
                cursor += 12
            }
            val declared = data.readUInt32(cursor)
            val actual = length - headerSize
            if (declared != actual.toLong()) {
                throw MediaFrameDecodeException.PayloadLengthMismatch(declared, actual)
            }
            val payloadStart = offset + headerSize
            return CompanionMediaFrame(
                streamId = streamId,
                sequence = sequence,
                ptsMilliseconds = pts,
                flags = flags,
                payload = data.copyOfRange(payloadStart, payloadStart + actual),
                generationId = generationId,
                liveTop = liveTop,
            )
        }
    }
}

/** Why a media frame could not be parsed. Mirrors CompanionMediaFrame.DecodeError. */
sealed class MediaFrameDecodeException(message: String) : Exception(message) {
    /** Fewer bytes than a header. */
    class Truncated : MediaFrameDecodeException("truncated media frame")

    /** A version this build does not understand. */
    class UnsupportedVersion(val version: Int) : MediaFrameDecodeException("unsupported media frame version $version")

    /** The declared payload length does not match the bytes that follow. */
    class PayloadLengthMismatch(val declared: Long, val actual: Int) :
        MediaFrameDecodeException("media frame declares $declared payload bytes but has $actual")
}
