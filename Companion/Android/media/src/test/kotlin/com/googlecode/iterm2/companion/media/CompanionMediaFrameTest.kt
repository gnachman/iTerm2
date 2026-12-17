package com.googlecode.iterm2.companion.media

import com.googlecode.iterm2.companion.core.toHex
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Ported from ModernTests/CompanionMediaFrameTests.swift. */
class CompanionMediaFrameTest {
    private val deadBeef = byteArrayOf(0xDE.toByte(), 0xAD.toByte(), 0xBE.toByte(), 0xEF.toByte())

    private fun sample(
        payload: ByteArray = deadBeef,
        flags: CompanionMediaFrame.Flags = CompanionMediaFrame.Flags.KEYFRAME,
    ) = CompanionMediaFrame(
        streamId = 0x01020304,
        sequence = 0x0A0B0C0D,
        ptsMilliseconds = 0x0102_0304_0506_0708,
        flags = flags,
        payload = payload,
    )

    private inline fun <reified T : MediaFrameDecodeException> assertDecodeFails(data: ByteArray): T {
        try {
            CompanionMediaFrame.decode(data)
        } catch (e: MediaFrameDecodeException) {
            assertTrue("expected ${T::class.simpleName}, got $e", e is T)
            return e as T
        }
        fail("expected a decode failure")
        throw AssertionError()
    }

    @Test
    fun roundTrip() {
        val frame = sample()
        assertEquals(frame, CompanionMediaFrame.decode(frame.encoded()))
    }

    @Test
    fun roundTripEmptyPayload() {
        val frame = sample(payload = ByteArray(0), flags = CompanionMediaFrame.Flags.NONE)
        val encoded = frame.encoded()
        assertEquals(CompanionMediaFrame.HEADER_SIZE, encoded.size)
        assertEquals(frame, CompanionMediaFrame.decode(encoded))
    }

    @Test
    fun roundTripCombinedFlags() {
        val flags = CompanionMediaFrame.Flags.KEYFRAME + CompanionMediaFrame.Flags.CONFIG_CHANGED
        val decoded = CompanionMediaFrame.decode(sample(flags = flags).encoded())
        assertEquals(flags, decoded.flags)
        assertTrue(decoded.flags.isKeyframe)
        assertTrue(decoded.flags.isConfigChanged)
        assertTrue(!decoded.flags.isEndOfStream)
    }

    @Test
    fun wireLayoutVersion2IsBigEndian() {
        val frame = CompanionMediaFrame(
            streamId = 0x01020304,
            sequence = 0x0A0B0C0D,
            ptsMilliseconds = 0x0102_0304_0506_0708,
            flags = CompanionMediaFrame.Flags.KEYFRAME,
            payload = deadBeef,
            generationId = 0x11223344,
            liveTop = 0x0506_0708_090A_0B0C,
        )
        assertEquals(
            "02" + "01" + "01020304" + "0a0b0c0d" + "0102030405060708" + "11223344" + "05060708090a0b0c" +
                "00000004" + "deadbeef",
            frame.encoded().toHex(),
        )
    }

    @Test
    fun generationAndLiveTopRoundTrip() {
        val frame = CompanionMediaFrame(
            streamId = 7, sequence = 3, ptsMilliseconds = 99,
            flags = CompanionMediaFrame.Flags.KEYFRAME + CompanionMediaFrame.Flags.CONFIG_CHANGED,
            payload = byteArrayOf(1, 2, 3), generationId = 42, liveTop = 1_000_000,
        )
        val decoded = CompanionMediaFrame.decode(frame.encoded())
        assertEquals(frame, decoded)
        assertEquals(42L, decoded.generationId)
        assertEquals(1_000_000L, decoded.liveTop)
    }

    @Test
    fun legacyVersion1RoundTripDropsGeometry() {
        val frame = CompanionMediaFrame(
            streamId = 7, sequence = 3, ptsMilliseconds = 99, flags = CompanionMediaFrame.Flags.KEYFRAME,
            payload = byteArrayOf(1, 2, 3), generationId = 42, liveTop = 5,
        )
        val encoded = frame.encoded(CompanionMediaFrame.LEGACY_VERSION)
        assertEquals(CompanionMediaFrame.HEADER_SIZE_V1 + 3, encoded.size)
        assertEquals(1, encoded[0].toInt())
        val decoded = CompanionMediaFrame.decode(encoded)
        assertEquals(7L, decoded.streamId)
        assertArrayEquals(byteArrayOf(1, 2, 3), decoded.payload)
        assertEquals("v1 carries no generation", 0L, decoded.generationId)
        assertEquals("v1 carries no liveTop", 0L, decoded.liveTop)
    }

    @Test
    fun decodeFromOffset() {
        // The Swift test decodes from a non-zero-based Data slice; here, from an offset.
        val encoded = sample().encoded()
        val padded = byteArrayOf(-1, -1, -1) + encoded + byteArrayOf(-1)
        assertEquals(sample(), CompanionMediaFrame.decode(padded, offset = 3, length = encoded.size))
    }

    @Test
    fun truncatedHeaderThrows() {
        assertDecodeFails<MediaFrameDecodeException.Truncated>(byteArrayOf(1, 0, 0, 0))
    }

    @Test
    fun unsupportedVersionThrows() {
        val encoded = sample().encoded()
        encoded[0] = 99
        assertEquals(99, assertDecodeFails<MediaFrameDecodeException.UnsupportedVersion>(encoded).version)
    }

    @Test
    fun payloadLongerThanDeclaredThrows() {
        val e = assertDecodeFails<MediaFrameDecodeException.PayloadLengthMismatch>(sample().encoded() + byteArrayOf(0))
        assertEquals(4L, e.declared)
        assertEquals(5, e.actual)
    }

    @Test
    fun payloadShorterThanDeclaredThrows() {
        val encoded = sample().encoded()
        val e = assertDecodeFails<MediaFrameDecodeException.PayloadLengthMismatch>(encoded.copyOf(encoded.size - 1))
        assertEquals(4L, e.declared)
        assertEquals(3, e.actual)
    }

    @Test
    fun unknownFlagBitsSurvive() {
        val frame = sample(flags = CompanionMediaFrame.Flags(0x81))
        val decoded = CompanionMediaFrame.decode(frame.encoded())
        assertEquals(0x81, decoded.flags.rawValue)
        assertTrue(decoded.isKeyframe)
    }

    @Test(expected = IllegalArgumentException::class)
    fun streamIdOutOfRangeIsRejected() {
        CompanionMediaFrame(streamId = -1, sequence = 0, ptsMilliseconds = 0, flags = CompanionMediaFrame.Flags.NONE, payload = ByteArray(0))
    }
}
