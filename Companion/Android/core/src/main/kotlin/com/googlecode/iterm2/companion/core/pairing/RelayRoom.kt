package com.googlecode.iterm2.companion.core.pairing

import com.googlecode.iterm2.companion.core.CanonicalEncoding
import com.googlecode.iterm2.companion.core.Crypto
import com.googlecode.iterm2.companion.core.toHex

/** The relay room pseudonym and shard bucket. Mirrors RelayRoom.swift. */
object RelayRoom {
    private fun digest(responderStaticPublicKey: ByteArray, pairingID: String): ByteArray =
        Crypto.sha256(
            CanonicalEncoding.encode(
                "iterm2-room",
                listOf(responderStaticPublicKey, pairingID.toByteArray(Charsets.UTF_8)),
            ),
        )

    /** roomName = SHA256(canonical("iterm2-room", [rs, pid])), lowercase hex. */
    fun name(responderStaticPublicKey: ByteArray, pairingID: String): String =
        digest(responderStaticPublicKey, pairingID).toHex()

    /** The last two digest bytes, big-endian, in [0, 65535]. */
    fun bucket(responderStaticPublicKey: ByteArray, pairingID: String): Int {
        val bytes = digest(responderStaticPublicKey, pairingID)
        return ((bytes[30].toInt() and 0xff) shl 8) or (bytes[31].toInt() and 0xff)
    }

    /** The bucket from a canonical 64-character lowercase-hex room name, or null. */
    fun bucket(roomName: String): Int? {
        if (roomName.length != 64 || !roomName.all { it in '0'..'9' || it in 'a'..'f' }) {
            return null
        }
        return roomName.takeLast(4).toInt(16)
    }
}
