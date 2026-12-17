package com.googlecode.iterm2.companion.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BytesTest {
    @Test
    fun hexRoundTrip() {
        val bytes = byteArrayOf(0x0a, 0xff.toByte(), 0x00)
        assertEquals("0aff00", bytes.toHex())
        assertArrayEquals(bytes, "0aff00".hexToBytesOrNull())
        assertNull("0g".hexToBytesOrNull())
    }

    @Test
    fun base64UrlAcceptsMissingPadding() {
        assertArrayEquals(byteArrayOf(0xfb.toByte()), "-w".base64UrlToBytesOrNull())
        assertEquals("-w", byteArrayOf(0xfb.toByte()).toBase64Url())
    }
}
