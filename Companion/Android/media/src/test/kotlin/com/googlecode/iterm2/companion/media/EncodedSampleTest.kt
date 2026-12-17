package com.googlecode.iterm2.companion.media

import com.googlecode.iterm2.companion.core.hex
import com.googlecode.iterm2.companion.core.loadJsonResource
import com.googlecode.iterm2.companion.core.toHex
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Runs real VideoToolbox output (HEVC from the Mac's CompanionVideoEncoder, and
 * H.264 with the same settings) through the whole receive path: the transport
 * frame, channel classification, media frame decode, decoder configuration and
 * Annex-B conversion. The generator also checked with ffprobe that the expected
 * csd plus Annex-B access units decode.
 */
class EncodedSampleTest {
    private val samples = loadJsonResource("golden/encoded-samples.json").jsonObject["samples"]!!.jsonArray
        .map { it.jsonObject }

    private fun JsonObject.str(key: String) = this[key]!!.jsonPrimitive.content

    private fun sample(codec: VideoCodec) = samples.single { it.str("codec") == codec.wireName }

    /** Splits an Annex-B stream written with 4-byte start codes, checking that every NAL unit has one. */
    private fun splitAnnexB(stream: ByteArray): List<ByteArray> {
        val starts = mutableListOf<Int>()
        var i = 0
        while (i + 4 <= stream.size) {
            if (stream[i] == 0.toByte() && stream[i + 1] == 0.toByte() && stream[i + 2] == 0.toByte() &&
                stream[i + 3] == 1.toByte()
            ) {
                starts.add(i)
                i += 4
            } else {
                i++
            }
        }
        assertTrue("stream must begin with a start code", starts.firstOrNull() == 0)
        return starts.mapIndexed { index, start ->
            stream.copyOfRange(start + 4, if (index + 1 < starts.size) starts[index + 1] else stream.size)
        }
    }

    private fun checkSample(codec: VideoCodec) {
        val s = sample(codec)
        val width = s["width"]!!.jsonPrimitive.int
        val height = s["height"]!!.jsonPrimitive.int
        val config = VideoDecoderConfig.fromExtradata(codec, hex(s.str("extradata")), width, height)
        assertEquals(codec.mimeType, config.mimeType)
        assertEquals(width, config.width)
        assertEquals(height, config.height)

        val parameterSetTypes = s["parameterSetNalTypes"]!!.jsonArray.map { it.jsonPrimitive.int }
        val expectedCsd = listOfNotNull(s.str("csd0"), s["csd1"]?.takeIf { it != JsonNull }?.jsonPrimitive?.content)
        assertEquals(expectedCsd, config.csd.map { it.toHex() })
        when (codec) {
            VideoCodec.HEVC -> {
                assertEquals(1, config.csd.size)
                val types = splitAnnexB(config.csd[0]).map { codec.nalType(it[0]) }
                assertEquals(listOf(VideoCodec.HEVC_VPS, VideoCodec.HEVC_SPS, VideoCodec.HEVC_PPS), types)
            }
            VideoCodec.H264 -> {
                assertEquals(2, config.csd.size)
                assertEquals(listOf(VideoCodec.H264_SPS), splitAnnexB(config.csd[0]).map { codec.nalType(it[0]) })
                assertEquals(listOf(VideoCodec.H264_PPS), splitAnnexB(config.csd[1]).map { codec.nalType(it[0]) })
            }
        }
        assertTrue(parameterSetTypes.isNotEmpty())

        val frames = s["frames"]!!.jsonArray.map { it.jsonObject }
        assertEquals(2, frames.size)
        for ((index, f) in frames.withIndex()) {
            // Start where the transport hands off a decrypted frame.
            val inbound = CompanionFrameChannel.classify(hex(f.str("channelFrame")))
            assertTrue(inbound is CompanionFrameChannel.Inbound.Media)
            val frame = CompanionMediaFrame.decode(inbound!!.bytes)
            assertEquals(f.str("accessUnit"), frame.payload.toHex())
            assertEquals(f["isKeyframe"]!!.jsonPrimitive.boolean, frame.isKeyframe)
            assertEquals(index == 0, frame.flags.isConfigChanged)
            assertEquals(f["ptsMilliseconds"]!!.jsonPrimitive.long, frame.ptsMilliseconds)

            val input = DecoderInput.fromMediaFrame(frame)
            assertNotNull(input)
            input!!
            assertEquals(f.str("annexB"), input.data.toHex())
            assertEquals(frame.payload.size, input.data.size)
            assertEquals(frame.ptsMilliseconds * 1000, input.presentationTimeUs)
            assertEquals(frame.isKeyframe, input.isKeyframe)
            assertEquals(if (frame.isKeyframe) DecoderInput.BUFFER_FLAG_KEY_FRAME else 0, input.flags)

            // Structure: start codes in front of the same NAL units the AVCC carried.
            val nalUnits = splitAnnexB(input.data)
            val expectedTypes = f["nalTypes"]!!.jsonArray.map { it.jsonPrimitive.int }
            assertEquals(expectedTypes, nalUnits.map { codec.nalType(it[0]) })
            assertEquals(expectedTypes, DecoderInput.nalTypes(codec, frame.payload))
            val avccNalUnits = CompanionHEVCFraming.decodeAccessUnit(frame.payload)
            assertEquals(avccNalUnits.size, nalUnits.size)
            for ((a, b) in avccNalUnits.zip(nalUnits)) assertArrayEquals(a, b)

            // The header's keyframe flag agrees with the NAL unit types.
            assertEquals(frame.isKeyframe, expectedTypes.any { codec.isRandomAccessNalType(it) })
        }
        assertTrue(frames[0]["isKeyframe"]!!.jsonPrimitive.boolean)
        assertFalse(frames[1]["isKeyframe"]!!.jsonPrimitive.boolean)
    }

    @Test
    fun hevcSample() = checkSample(VideoCodec.HEVC)

    @Test
    fun h264Sample() = checkSample(VideoCodec.H264)

    @Test
    fun configsFromTheSameExtradataAreEquivalent() {
        val s = sample(VideoCodec.HEVC)
        val a = VideoDecoderConfig.fromExtradata(VideoCodec.HEVC, hex(s.str("extradata")), 320, 240)
        val b = VideoDecoderConfig.fromExtradata(VideoCodec.HEVC, hex(s.str("extradata")), 320, 240)
        val c = VideoDecoderConfig.fromExtradata(VideoCodec.HEVC, hex(s.str("extradata")), 640, 240)
        assertTrue(a.isEquivalent(b))
        assertFalse(a.isEquivalent(c))
        assertFalse(a.isEquivalent(null))
    }
}
