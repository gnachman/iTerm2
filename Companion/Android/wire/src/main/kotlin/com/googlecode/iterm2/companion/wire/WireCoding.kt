package com.googlecode.iterm2.companion.wire

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonObject

/**
 * The envelope every application message travels in. [requestID] correlates a
 * host reply with the client message that triggered it; it is null for
 * unsolicited host events.
 */
data class ClientEnvelope(val requestID: ULong?, val payload: ClientMessage)

/** See [ClientEnvelope]. */
data class HostEnvelope(val requestID: ULong?, val payload: HostMessage)

/**
 * Encodes and decodes application frames exactly as Swift's CompanionEnvelope
 * and CompanionCore's WireCoding do. Decoding a payload whose discriminator this
 * build does not know yields `Unsupported` with the requestID kept. A known case
 * whose body is malformed throws [SerializationException].
 */
/** An envelope whose payload is a case this build knows, with a malformed body. */
class MalformedPayloadException(val requestID: ULong?, cause: Throwable) :
    SerializationException("malformed payload: ${cause.message}", cause)

object WireCoding {
    fun encodeClient(envelope: ClientEnvelope): ByteArray =
        wireJson.encodeToString(ClientEnvelopeSerializer, envelope).encodeToByteArray()

    /** Throws [SerializationException] for a malformed frame. */
    fun decodeHost(bytes: ByteArray): HostEnvelope =
        wireJson.decodeFromString(HostEnvelopeSerializer, decodeUtf8(bytes))

    /** The host's direction, for tests and tools. */
    fun encodeHost(envelope: HostEnvelope): ByteArray =
        wireJson.encodeToString(HostEnvelopeSerializer, envelope).encodeToByteArray()

    /** The host's direction, for tests and tools. Throws [SerializationException] for a malformed frame. */
    fun decodeClient(bytes: ByteArray): ClientEnvelope =
        wireJson.decodeFromString(ClientEnvelopeSerializer, decodeUtf8(bytes))

    /** Encodes any wire model value with the companion JSON rules. */
    fun <T> encode(serializer: KSerializer<T>, value: T): String = wireJson.encodeToString(serializer, value)

    /** Decodes any wire model value with the companion JSON rules. */
    fun <T> decode(serializer: KSerializer<T>, string: String): T = wireJson.decodeFromString(serializer, string)

    private fun decodeUtf8(bytes: ByteArray): String =
        try {
            bytes.decodeToString(throwOnInvalidSequence = true)
        } catch (e: CharacterCodingException) {
            throw SerializationException("frame is not UTF-8", e)
        }
}

private abstract class EnvelopeSerializer<E, P : Any>(
    name: String,
    private val payloadSerializer: SwiftEnumSerializer<P>,
    private val unsupported: P,
    private val requestIDOf: (E) -> ULong?,
    private val payloadOf: (E) -> P,
    private val make: (ULong?, P) -> E,
) : KSerializer<E> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor(name)

    override fun serialize(encoder: Encoder, value: E) {
        val enc = encoder.asJson()
        val json = enc.json
        enc.encodeJsonElement(buildJsonObject {
            requestIDOf(value)?.let { put("requestID", json.encodeToJsonElement(ULong.serializer(), it)) }
            put("payload", json.encodeToJsonElement(payloadSerializer, payloadOf(value)))
        })
    }

    override fun deserialize(decoder: Decoder): E {
        val dec = decoder.asJson()
        val json = dec.json
        val obj = dec.decodeJsonElement().asObject("envelope")
        val requestID = obj["requestID"]?.takeIf { it !is JsonNull }?.let {
            json.decodeFromJsonElement(ULong.serializer(), it)
        }
        val payloadElement = obj["payload"] ?: throw SerializationException("envelope: missing payload")
        val payload = try {
            json.decodeForwardCompatible(payloadSerializer, payloadElement, payloadSerializer.knownNames)
        } catch (_: ForwardCompatibilityException) {
            unsupported
        } catch (e: IllegalArgumentException) {
            // Kept apart from a broken envelope, so a reply's waiter can be failed rather than left hanging.
            throw MalformedPayloadException(requestID, e)
        }
        return make(requestID, payload)
    }
}

private object ClientEnvelopeSerializer : EnvelopeSerializer<ClientEnvelope, ClientMessage>(
    "ClientEnvelope", ClientMessage.Serializer, ClientMessage.Unsupported,
    { it.requestID }, { it.payload }, ::ClientEnvelope,
)

private object HostEnvelopeSerializer : EnvelopeSerializer<HostEnvelope, HostMessage>(
    "HostEnvelope", HostMessage.Serializer, HostMessage.Unsupported,
    { it.requestID }, { it.payload }, ::HostEnvelope,
)
