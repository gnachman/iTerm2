package com.googlecode.iterm2.companion.core.noise

import com.googlecode.iterm2.companion.core.hex
import com.googlecode.iterm2.companion.core.loadJsonResource
import com.googlecode.iterm2.companion.core.toHex
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test

/** Checks the XK implementation against the noise-c and cacophony vectors. */
class NoiseVectorTest {
    private fun JsonObject.str(key: String) = this[key]!!.jsonPrimitive.content

    @Test
    fun xkVectors() {
        val vectors = loadJsonResource("noise-xk-vectors.json").jsonObject["vectors"]!!.jsonArray
        assertEquals(2, vectors.size)
        for (element in vectors) {
            val v = element.jsonObject
            val initiator = NoiseHandshakeState(
                NoiseRole.INITIATOR,
                NoiseKeyPair.fromPrivateKey(hex(v.str("init_static"))),
                hex(v.str("init_remote_static")),
                hex(v.str("init_prologue")),
                NoiseKeyPair.fromPrivateKey(hex(v.str("init_ephemeral"))),
            )
            val responder = NoiseHandshakeState(
                NoiseRole.RESPONDER,
                NoiseKeyPair.fromPrivateKey(hex(v.str("resp_static"))),
                null,
                hex(v.str("resp_prologue")),
                NoiseKeyPair.fromPrivateKey(hex(v.str("resp_ephemeral"))),
            )
            val messages = v["messages"]!!.jsonArray.map { it.jsonObject }
            var index = 0
            while (!initiator.isComplete) {
                val m = messages[index]
                val (writer, reader) = if (initiator.shouldWrite) initiator to responder else responder to initiator
                val ciphertext = writer.writeMessage(hex(m.str("payload")))
                assertEquals("handshake message $index", m.str("ciphertext"), ciphertext.toHex())
                assertEquals(m.str("payload"), reader.readMessage(ciphertext).toHex())
                index += 1
            }
            v["handshake_hash"]?.let { assertEquals(it.jsonPrimitive.content, initiator.handshakeHash.toHex()) }
            assertEquals(initiator.handshakeHash.toHex(), responder.handshakeHash.toHex())

            val (iSend, iReceive) = initiator.split()
            val (rSend, rReceive) = responder.split()
            // Senders keep alternating across the handshake boundary, so the
            // first transport message (index 3) comes from the responder.
            for ((n, m) in messages.drop(3).withIndex()) {
                val fromInitiator = (n + 3) % 2 == 0
                val (send, receive) = if (fromInitiator) iSend to rReceive else rSend to iReceive
                val ciphertext = send.encryptWithAd(ByteArray(0), hex(m.str("payload")))
                assertEquals("transport message $n", m.str("ciphertext"), ciphertext.toHex())
                assertEquals(m.str("payload"), receive.decryptWithAd(ByteArray(0), ciphertext).toHex())
            }
        }
    }
}
