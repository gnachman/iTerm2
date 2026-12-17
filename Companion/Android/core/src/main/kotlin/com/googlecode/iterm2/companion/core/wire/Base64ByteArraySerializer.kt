package com.googlecode.iterm2.companion.core.wire

import com.googlecode.iterm2.companion.core.base64ToBytesOrNull
import com.googlecode.iterm2.companion.core.toBase64
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/** Encodes a ByteArray as standard padded base64, the way Swift's JSONEncoder encodes Data. */
object Base64ByteArraySerializer : KSerializer<ByteArray> {
    override val descriptor = PrimitiveSerialDescriptor("Base64Data", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ByteArray) = encoder.encodeString(value.toBase64())

    override fun deserialize(decoder: Decoder): ByteArray =
        decoder.decodeString().base64ToBytesOrNull() ?: throw SerializationException("invalid base64")
}
