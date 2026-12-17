package com.googlecode.iterm2.companion.media

// Turns the Companion media stream into what Android's MediaCodec consumes. This
// replaces CompanionHEVCSampleBuilder.swift, which builds VideoToolbox objects.
//
// MediaCodec wants Annex-B: every NAL unit preceded by a 00 00 00 01 start code.
// The parameter sets go in the codec-specific data buffers of the MediaFormat
// (csd-0 holds VPS, SPS and PPS for HEVC; csd-0 holds the SPS and csd-1 the PPS
// for H.264). Access units arrive in AVCC framing with 4-byte lengths, which
// convert to Annex-B one for one because the start code is also 4 bytes.
//
// This module has no Android dependency, so MediaCodec and MediaFormat constants
// are repeated here with the names they have there.

/** A codec for a live session stream. Mirrors CompanionStreamCodec in CompanionMessages.swift. */
enum class VideoCodec(
    /** The value CompanionStreamCodec uses on the wire. */
    val wireName: String,
    /** The MediaFormat MIME type (MediaFormat.MIMETYPE_VIDEO_HEVC or MIMETYPE_VIDEO_AVC). */
    val mimeType: String,
) {
    HEVC("hevc", "video/hevc"),
    H264("h264", "video/avc"),
    ;

    /** The NAL unit type from a NAL unit's first header byte. */
    fun nalType(firstByte: Byte): Int {
        val b = firstByte.toInt() and 0xff
        return when (this) {
            HEVC -> (b ushr 1) and 0x3f
            H264 -> b and 0x1f
        }
    }

    /** Whether a NAL unit of this type starts a random access point (HEVC IRAP or H.264 IDR). */
    fun isRandomAccessNalType(type: Int): Boolean =
        when (this) {
            HEVC -> type in HEVC_IRAP_FIRST..HEVC_IRAP_LAST
            H264 -> type == H264_IDR
        }

    companion object {
        const val HEVC_VPS = 32
        const val HEVC_SPS = 33
        const val HEVC_PPS = 34
        const val HEVC_IRAP_FIRST = 16
        const val HEVC_IRAP_LAST = 23
        const val H264_IDR = 5
        const val H264_SPS = 7
        const val H264_PPS = 8

        fun fromWireName(name: String): VideoCodec? = entries.firstOrNull { it.wireName == name }
    }
}

/** Annex-B byte stream helpers. */
object AnnexB {
    private val START_CODE_BYTES = byteArrayOf(0, 0, 0, 1)

    /** The 4-byte start code this module writes before every NAL unit. */
    val START_CODE: ByteArray get() = START_CODE_BYTES.copyOf()

    /** Concatenates NAL units, each preceded by a 4-byte start code. */
    fun join(nalUnits: List<ByteArray>): ByteArray {
        val out = ByteArray(nalUnits.sumOf { START_CODE_BYTES.size + it.size })
        var cursor = 0
        for (nal in nalUnits) {
            START_CODE_BYTES.copyInto(out, cursor)
            nal.copyInto(out, cursor + START_CODE_BYTES.size)
            cursor += START_CODE_BYTES.size + nal.size
        }
        return out
    }

    /**
     * Converts an AVCC access unit (4-byte big-endian NAL lengths, as the Mac
     * sends) to Annex-B. The output is the same size as the input.
     *
     * @throws FramingException.Truncated if a declared length overruns the buffer.
     */
    fun fromAvcc(accessUnit: ByteArray): ByteArray {
        val out = accessUnit.copyOf()
        CompanionHEVCFraming.forEachNalUnit(accessUnit) { start, _ ->
            START_CODE_BYTES.copyInto(out, start - CompanionHEVCFraming.NAL_LENGTH_SIZE)
        }
        return out
    }
}

/**
 * Everything needed to configure a MediaCodec decoder for one stream config:
 *
 *     val format = MediaFormat.createVideoFormat(config.mimeType, config.width, config.height)
 *     config.csd.forEachIndexed { i, bytes -> format.setByteBuffer("csd-$i", ByteBuffer.wrap(bytes)) }
 *     codec.configure(format, surface, null, 0)
 */
class VideoDecoderConfig(
    val codec: VideoCodec,
    val width: Int,
    val height: Int,
    /** csd-0, then csd-1 for H.264. Each is Annex-B with 4-byte start codes. */
    val csd: List<ByteArray>,
) {
    val mimeType get() = codec.mimeType

    /** Whether [other] would configure the decoder identically, so it need not be rebuilt. */
    fun isEquivalent(other: VideoDecoderConfig?): Boolean =
        other != null && codec == other.codec && width == other.width && height == other.height &&
            csd.size == other.csd.size && csd.indices.all { csd[it].contentEquals(other.csd[it]) }

    companion object {
        /** The MediaFormat key for codec-specific data buffer [index] ("csd-0", "csd-1"). */
        fun csdKey(index: Int) = "csd-$index"

        /**
         * Builds the decoder configuration from streamConfig.codecExtradata (the
         * blob from [CompanionHEVCFraming.encodeParameterSets]) and the config's
         * pixelWidth and pixelHeight.
         *
         * @throws FramingException.Truncated if the blob is malformed.
         * @throws CodecConfigException if a required parameter set is missing.
         */
        fun fromExtradata(codec: VideoCodec, extradata: ByteArray, width: Int, height: Int): VideoDecoderConfig =
            fromParameterSets(codec, CompanionHEVCFraming.decodeParameterSets(extradata), width, height)

        /**
         * Builds the decoder configuration from decoded parameter sets. For HEVC,
         * csd-0 holds every VPS, then every SPS, then every PPS. For H.264, csd-0
         * holds the SPSs and csd-1 the PPSs. Any other NAL unit in the list is
         * left out.
         *
         * @throws CodecConfigException if a required parameter set is missing.
         */
        fun fromParameterSets(
            codec: VideoCodec,
            parameterSets: List<ByteArray>,
            width: Int,
            height: Int,
        ): VideoDecoderConfig {
            if (parameterSets.isEmpty()) throw CodecConfigException.NoParameterSets()
            fun ofType(type: Int, name: String): List<ByteArray> {
                val sets = parameterSets.filter { it.isNotEmpty() && codec.nalType(it[0]) == type }
                if (sets.isEmpty()) throw CodecConfigException.MissingParameterSet(name)
                return sets
            }
            val csd = when (codec) {
                VideoCodec.HEVC -> listOf(
                    AnnexB.join(
                        ofType(VideoCodec.HEVC_VPS, "VPS") +
                            ofType(VideoCodec.HEVC_SPS, "SPS") +
                            ofType(VideoCodec.HEVC_PPS, "PPS"),
                    ),
                )
                VideoCodec.H264 -> listOf(
                    AnnexB.join(ofType(VideoCodec.H264_SPS, "SPS")),
                    AnnexB.join(ofType(VideoCodec.H264_PPS, "PPS")),
                )
            }
            return VideoDecoderConfig(codec, width, height, csd)
        }
    }
}

/** Why parameter sets could not become a decoder configuration. */
sealed class CodecConfigException(message: String) : Exception(message) {
    class NoParameterSets : CodecConfigException("no parameter sets")

    class MissingParameterSet(val kind: String) : CodecConfigException("missing $kind")
}

/**
 * One access unit ready for MediaCodec:
 *
 *     codec.getInputBuffer(index)!!.put(input.data)
 *     codec.queueInputBuffer(index, 0, input.data.size, input.presentationTimeUs, input.flags)
 */
class DecoderInput(
    /** The access unit in Annex-B. */
    val data: ByteArray,
    /** The frame's PTS in microseconds (the host sends milliseconds). */
    val presentationTimeUs: Long,
    /** MediaCodec buffer flags: [BUFFER_FLAG_KEY_FRAME] on a keyframe, otherwise 0. */
    val flags: Int,
) {
    val isKeyframe get() = flags and BUFFER_FLAG_KEY_FRAME != 0

    companion object {
        /** MediaCodec.BUFFER_FLAG_KEY_FRAME. */
        const val BUFFER_FLAG_KEY_FRAME = 1

        /** MediaCodec.BUFFER_FLAG_CODEC_CONFIG, for queueing csd in band instead of in the MediaFormat. */
        const val BUFFER_FLAG_CODEC_CONFIG = 2

        /** MediaCodec.BUFFER_FLAG_END_OF_STREAM. Never set by [fromMediaFrame]. */
        const val BUFFER_FLAG_END_OF_STREAM = 4

        /**
         * Converts a media frame's payload to decoder input. Returns null for an
         * empty payload, which has nothing to decode.
         *
         * The keyframe flag comes from the frame header, which the Mac sets from
         * VideoToolbox's sync-sample attachment. The endOfStream flag is not
         * translated into MediaCodec's: the stream's end arrives on the control
         * channel, and the decoder should stay usable for a restarted stream.
         *
         * @throws FramingException.Truncated if the payload is not valid AVCC.
         */
        fun fromMediaFrame(frame: CompanionMediaFrame): DecoderInput? {
            if (frame.payload.isEmpty()) return null
            return DecoderInput(
                data = AnnexB.fromAvcc(frame.payload),
                presentationTimeUs = frame.ptsMilliseconds * 1000,
                flags = if (frame.isKeyframe) BUFFER_FLAG_KEY_FRAME else 0,
            )
        }

        /** The NAL unit types in an AVCC access unit, for diagnostics. */
        fun nalTypes(codec: VideoCodec, accessUnit: ByteArray): List<Int> {
            val types = mutableListOf<Int>()
            CompanionHEVCFraming.forEachNalUnit(accessUnit) { start, length ->
                types.add(if (length == 0) -1 else codec.nalType(accessUnit[start]))
            }
            return types
        }
    }
}
