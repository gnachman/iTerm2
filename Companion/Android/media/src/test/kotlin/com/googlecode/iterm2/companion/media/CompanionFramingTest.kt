package com.googlecode.iterm2.companion.media

import com.googlecode.iterm2.companion.core.hex
import com.googlecode.iterm2.companion.core.toHex
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Ported from ModernTests/CompanionHEVCFramingTests.swift and
 * CompanionFrameChannelTests.swift, plus the Android-only Annex-B conversion and
 * decoder configuration.
 */
class CompanionFramingTest {
    private fun List<ByteArray>.hexes() = map { it.toHex() }

    // MARK: Parameter sets

    @Test
    fun parameterSetsRoundTrip() {
        val sets = listOf(hex("40010c"), hex("4201010203"), hex("4401"))
        val blob = CompanionHEVCFraming.encodeParameterSets(sets)
        assertEquals(sets.hexes(), CompanionHEVCFraming.decodeParameterSets(blob).hexes())
    }

    @Test
    fun emptyParameterSetsRoundTrip() {
        val blob = CompanionHEVCFraming.encodeParameterSets(emptyList())
        assertEquals("0000", blob.toHex())
        assertTrue(CompanionHEVCFraming.decodeParameterSets(blob).isEmpty())
    }

    @Test
    fun parameterSetsWireLayout() {
        assertEquals("000100000002abcd", CompanionHEVCFraming.encodeParameterSets(listOf(hex("abcd"))).toHex())
    }

    @Test(expected = FramingException.Truncated::class)
    fun decodeParameterSetsTruncatedLength() {
        CompanionHEVCFraming.decodeParameterSets(hex("000100000004ab"))
    }

    @Test(expected = FramingException.Truncated::class)
    fun decodeParameterSetsTruncatedCount() {
        CompanionHEVCFraming.decodeParameterSets(hex("00"))
    }

    // MARK: Access units

    @Test
    fun accessUnitRoundTrip() {
        val nalUnits = listOf(hex("2601af00"), hex("0201"))
        val avcc = CompanionHEVCFraming.encodeAccessUnit(nalUnits)
        assertEquals(nalUnits.hexes(), CompanionHEVCFraming.decodeAccessUnit(avcc).hexes())
    }

    @Test
    fun accessUnitWireLayoutIsFourByteBigEndianLength() {
        assertEquals("00000003aabbcc", CompanionHEVCFraming.encodeAccessUnit(listOf(hex("aabbcc"))).toHex())
    }

    @Test
    fun emptyAccessUnitDecodesToNothing() {
        assertTrue(CompanionHEVCFraming.decodeAccessUnit(ByteArray(0)).isEmpty())
    }

    @Test(expected = FramingException.Truncated::class)
    fun decodeAccessUnitTruncatedLengthPrefix() {
        CompanionHEVCFraming.decodeAccessUnit(hex("0000"))
    }

    @Test(expected = FramingException.Truncated::class)
    fun decodeAccessUnitOverrunningLengthThrows() {
        CompanionHEVCFraming.decodeAccessUnit(hex("000000090102"))
    }

    // MARK: Frame channel

    @Test
    fun markerValueIsStable() {
        assertEquals(0x01.toByte(), CompanionFrameChannel.MEDIA_MARKER)
    }

    @Test
    fun frameMediaPrependsMarker() {
        assertEquals("01aabb", CompanionFrameChannel.frameMedia(hex("aabb")).toHex())
    }

    @Test
    fun classifyMediaStripsMarker() {
        assertEquals(
            CompanionFrameChannel.Inbound.Media(hex("aabb")),
            CompanionFrameChannel.classify(CompanionFrameChannel.frameMedia(hex("aabb"))),
        )
    }

    @Test
    fun classifyMediaEmptyPayload() {
        val framed = CompanionFrameChannel.frameMedia(ByteArray(0))
        assertEquals("01", framed.toHex())
        assertEquals(CompanionFrameChannel.Inbound.Media(ByteArray(0)), CompanionFrameChannel.classify(framed))
    }

    @Test
    fun classifyControlReturnsBytesVerbatim() {
        val json = """{"requestID":1}""".toByteArray()
        assertEquals(CompanionFrameChannel.Inbound.Control(json), CompanionFrameChannel.classify(json))
    }

    @Test
    fun classifyEmptyFrameReturnsNull() {
        assertNull(CompanionFrameChannel.classify(ByteArray(0)))
    }

    @Test
    fun jsonNeverLooksLikeMedia() {
        // Every byte a JSON document may begin with classifies as control.
        for (first in listOf("{", "[", "\"", "0", "-", "t", "f", "n", " ", "\t", "\n", "\r")) {
            val frame = (first + "1").toByteArray()
            assertTrue(first, CompanionFrameChannel.classify(frame) is CompanionFrameChannel.Inbound.Control)
        }
    }

    // MARK: Annex-B and decoder configuration

    @Test
    fun avccConvertsToAnnexBInPlace() {
        val avcc = CompanionHEVCFraming.encodeAccessUnit(listOf(hex("2601af"), hex(""), hex("0201")))
        assertEquals("000000012601af" + "00000001" + "000000010201", AnnexB.fromAvcc(avcc).toHex())
    }

    @Test(expected = FramingException.Truncated::class)
    fun annexBConversionRejectsTruncatedAvcc() {
        AnnexB.fromAvcc(hex("0000000901"))
    }

    @Test
    fun hevcConfigOrdersVpsSpsPpsAndDropsOthers() {
        // SEI (39) dropped; PPS, VPS, SPS reordered.
        val pps = hex("4401c1")
        val vps = hex("40010c01")
        val sps = hex("420101")
        val sei = hex("4e0105")
        val config = VideoDecoderConfig.fromParameterSets(VideoCodec.HEVC, listOf(pps, sei, vps, sps), 64, 32)
        assertEquals(listOf("00000001" + "40010c01" + "00000001" + "420101" + "00000001" + "4401c1"), config.csd.hexes())
        assertEquals("video/hevc", config.mimeType)
    }

    @Test
    fun h264ConfigSplitsSpsAndPps() {
        val config = VideoDecoderConfig.fromParameterSets(
            VideoCodec.H264,
            listOf(hex("674d001f"), hex("68ee3c80")),
            64,
            32,
        )
        assertEquals(listOf("00000001674d001f", "0000000168ee3c80"), config.csd.hexes())
        assertEquals("video/avc", config.mimeType)
        assertEquals("csd-1", VideoDecoderConfig.csdKey(1))
    }

    @Test(expected = CodecConfigException.NoParameterSets::class)
    fun configRejectsNoParameterSets() {
        VideoDecoderConfig.fromParameterSets(VideoCodec.HEVC, emptyList(), 1, 1)
    }

    @Test
    fun configRejectsMissingParameterSet() {
        try {
            VideoDecoderConfig.fromParameterSets(VideoCodec.HEVC, listOf(hex("40010c"), hex("4401")), 1, 1)
        } catch (e: CodecConfigException.MissingParameterSet) {
            assertEquals("SPS", e.kind)
            return
        }
        throw AssertionError("expected MissingParameterSet")
    }

    @Test
    fun decoderInputFromMediaFrame() {
        val frame = CompanionMediaFrame(
            streamId = 1, sequence = 0, ptsMilliseconds = 1234,
            flags = CompanionMediaFrame.Flags.KEYFRAME + CompanionMediaFrame.Flags.END_OF_STREAM,
            payload = CompanionHEVCFraming.encodeAccessUnit(listOf(hex("2601"))),
        )
        val input = DecoderInput.fromMediaFrame(frame)!!
        assertArrayEquals(hex("000000012601"), input.data)
        assertEquals(1_234_000L, input.presentationTimeUs)
        assertEquals("end of stream is not forwarded to MediaCodec", DecoderInput.BUFFER_FLAG_KEY_FRAME, input.flags)
        assertTrue(input.isKeyframe)

        val pFrame = CompanionMediaFrame(1, 1, 1267, CompanionMediaFrame.Flags.NONE, frame.payload)
        assertFalse(DecoderInput.fromMediaFrame(pFrame)!!.isKeyframe)
        assertNull(DecoderInput.fromMediaFrame(CompanionMediaFrame(1, 2, 0, CompanionMediaFrame.Flags.NONE, ByteArray(0))))
    }

    @Test
    fun codecWireNames() {
        assertEquals(VideoCodec.HEVC, VideoCodec.fromWireName("hevc"))
        assertEquals(VideoCodec.H264, VideoCodec.fromWireName("h264"))
        assertNull(VideoCodec.fromWireName("av1"))
    }
}
