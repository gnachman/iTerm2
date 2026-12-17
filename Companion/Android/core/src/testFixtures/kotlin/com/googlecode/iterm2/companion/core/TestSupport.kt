package com.googlecode.iterm2.companion.core

import com.googlecode.iterm2.companion.core.transport.MessageTransport
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ClosedReceiveChannelException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement

fun loadResource(name: String): String =
    requireNotNull(object {}.javaClass.classLoader.getResource(name)) { "missing test resource $name" }.readText()

fun loadJsonResource(name: String): JsonElement = Json.parseToJsonElement(loadResource(name))

fun hex(s: String): ByteArray = requireNotNull(s.hexToBytesOrNull()) { "bad hex $s" }

/** Two in-memory transports wired back to back. */
class LoopbackTransport private constructor(
    private val inbox: Channel<ByteArray>,
    private val outbox: Channel<ByteArray>,
) : MessageTransport {
    val sent = mutableListOf<ByteArray>()

    override suspend fun send(frame: ByteArray) {
        sent.add(frame)
        outbox.send(frame)
    }

    override suspend fun receive(): ByteArray =
        try {
            inbox.receive()
        } catch (_: ClosedReceiveChannelException) {
            throw TransportException.Closed()
        }

    override suspend fun close() {
        outbox.close()
        inbox.close()
    }

    companion object {
        fun pair(): Pair<LoopbackTransport, LoopbackTransport> {
            val a = Channel<ByteArray>(Channel.UNLIMITED)
            val b = Channel<ByteArray>(Channel.UNLIMITED)
            return LoopbackTransport(a, b) to LoopbackTransport(b, a)
        }
    }
}
