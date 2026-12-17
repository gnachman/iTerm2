package com.googlecode.iterm2.companion.media

/**
 * Splits a decrypted application frame into the JSON control channel and the
 * binary media channel. Mirrors CompanionFrameChannel.swift.
 *
 * Control frames are bare JSON. A media frame is the marker byte 0x01 followed by
 * an encoded [CompanionMediaFrame]. No JSON document can begin with 0x01, so the
 * two never collide.
 */
object CompanionFrameChannel {
    /** A byte no JSON document can begin with. Wire contract: never change it. */
    const val MEDIA_MARKER: Byte = 0x01

    /** A received application frame, classified by channel. */
    sealed class Inbound {
        abstract val bytes: ByteArray

        /** Bare JSON envelope bytes, returned verbatim. */
        class Control(override val bytes: ByteArray) : Inbound() {
            override fun equals(other: Any?) = other is Control && bytes.contentEquals(other.bytes)

            override fun hashCode() = bytes.contentHashCode()

            override fun toString() = "Control(${bytes.size} bytes)"
        }

        /** A media payload with the marker stripped: an encoded [CompanionMediaFrame]. */
        class Media(override val bytes: ByteArray) : Inbound() {
            override fun equals(other: Any?) = other is Media && bytes.contentEquals(other.bytes)

            override fun hashCode() = bytes.contentHashCode()

            override fun toString() = "Media(${bytes.size} bytes)"
        }
    }

    /** Wraps a media payload for the transport by prepending the marker byte. */
    fun frameMedia(payload: ByteArray): ByteArray {
        val out = ByteArray(payload.size + 1)
        out[0] = MEDIA_MARKER
        payload.copyInto(out, destinationOffset = 1)
        return out
    }

    /**
     * Classifies a received application frame. Control frames come back verbatim;
     * media frames have the marker stripped. Returns null for an empty frame.
     */
    fun classify(frame: ByteArray): Inbound? {
        if (frame.isEmpty()) return null
        if (frame[0] != MEDIA_MARKER) return Inbound.Control(frame)
        return Inbound.Media(frame.copyOfRange(1, frame.size))
    }
}
