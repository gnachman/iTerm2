package com.googlecode.iterm2.companion.wire

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.serializer
import java.util.UUID
import kotlin.reflect.KClass

/*
 * Helpers that reproduce the JSON Swift's synthesized Codable produces, so the
 * Kotlin model encodes and decodes byte-compatibly with the Mac and iOS apps.
 *
 * The rules, in short:
 *  - An enum case with associated values encodes as {"caseName":{"label":value}}.
 *    Unlabeled values use "_0", "_1", and so on. A case with no associated
 *    values encodes as {"caseName":{}}. Decoding requires exactly one key.
 *  - Optionals are omitted when nil.
 *  - A synthesized struct decode requires every non-optional key, even when the
 *    Swift property has a default value. Kotlin properties that have a default
 *    here mirror a Swift `decodeIfPresent(...) ?? default`.
 *  - Data is standard base64, Date is milliseconds since 1970, UUID is an
 *    uppercase string.
 */

/**
 * Thrown while decoding when a forward-compatible enum (the envelope payload,
 * Message content, ClientLocal.Action) carries a discriminator this build does
 * not know. Mirrors Swift's ForwardCompatibilityError.unknownCase: the nearest
 * forward-compatible boundary turns it into an `Unsupported` value. A known case
 * whose body fails to decode throws an ordinary SerializationException instead.
 */
class ForwardCompatibilityException(val discriminator: String) :
    SerializationException("unknown case “$discriminator”")

/** The JSON configuration that matches Swift's JSONEncoder and JSONDecoder. */
internal val wireJson: Json = Json {
    // Swift's decoder ignores keys it does not know.
    ignoreUnknownKeys = true
    // Swift omits a nil optional (encodeIfPresent). With this, a null Kotlin
    // property is omitted on encode and a missing nullable key decodes as null.
    explicitNulls = false
    // Swift always encodes non-optional properties, even when they equal the
    // property's default value.
    encodeDefaults = true
}

/**
 * Decodes [element] with [deserializer], but first peeks at its single
 * discriminator key. If that key is not in [known], throws
 * [ForwardCompatibilityException]. Port of Swift's
 * KeyedDecodingContainer.decodeForwardCompatible.
 */
internal fun <T> Json.decodeForwardCompatible(
    deserializer: KSerializer<T>,
    element: JsonElement,
    known: Set<String>,
): T {
    if (element is JsonObject) {
        val discriminator = element.keys.firstOrNull()
        if (discriminator != null && discriminator !in known) {
            throw ForwardCompatibilityException(discriminator)
        }
    }
    return decodeFromJsonElement(deserializer, element)
}

internal fun Decoder.asJson(): JsonDecoder =
    this as? JsonDecoder ?: throw SerializationException("the companion wire format is JSON only")

internal fun Encoder.asJson(): JsonEncoder =
    this as? JsonEncoder ?: throw SerializationException("the companion wire format is JSON only")

internal fun JsonElement.asObject(what: String): JsonObject =
    this as? JsonObject ?: throw SerializationException("expected an object for $what")

/** Collects the cases of a Swift enum with associated values. */
class SwiftEnumCases<T : Any> internal constructor() {
    internal class Case<T : Any>(
        val name: String,
        val kclass: KClass<out T>,
        val serializer: KSerializer<out T>,
        val wrapped: Boolean,
    )

    internal val cases = mutableListOf<Case<T>>()

    /**
     * A case whose Kotlin class lists the Swift associated values as properties.
     * The Swift case name is the class's @SerialName.
     */
    inline fun <reified C : T> case() = add(C::class, serializer<C>(), wrapped = false)

    /**
     * A case with one unlabeled associated value that is itself a struct. The
     * Kotlin class lists the struct's properties, and the JSON nests them under
     * "_0": {"caseName":{"_0":{...}}}.
     */
    inline fun <reified C : T> wrapped() = add(C::class, serializer<C>(), wrapped = true)

    @PublishedApi
    internal fun add(kclass: KClass<out T>, serializer: KSerializer<out T>, wrapped: Boolean) {
        cases += Case(serializer.descriptor.serialName, kclass, serializer, wrapped)
    }
}

/**
 * Serializer for a Swift enum with associated values, encoded the way Swift's
 * synthesized Codable does. Decoding an unknown case throws an ordinary
 * SerializationException; forward-compatible callers check [knownNames] first.
 */
abstract class SwiftEnumSerializer<T : Any>(
    serialName: String,
    build: SwiftEnumCases<T>.() -> Unit,
) : KSerializer<T> {
    // Lazy, because the enums are recursive (a Message can carry a Message).
    private val table by lazy { SwiftEnumCases<T>().apply(build).cases }
    private val byName by lazy { table.associateBy { it.name } }
    private val byClass by lazy { table.associateBy { it.kclass } }

    /** The Swift case names, which are the JSON discriminators. */
    val knownNames: Set<String> by lazy { table.map { it.name }.toSet() }

    override val descriptor: SerialDescriptor = buildClassSerialDescriptor(serialName)

    override fun serialize(encoder: Encoder, value: T) {
        val json = encoder.asJson()
        val case = byClass[value::class] ?: throw SerializationException("${value::class} is not a case of ${descriptor.serialName}")
        @Suppress("UNCHECKED_CAST")
        var body = json.json.encodeToJsonElement(case.serializer as KSerializer<T>, value)
        if (case.wrapped) {
            body = JsonObject(mapOf("_0" to body))
        }
        json.encodeJsonElement(JsonObject(mapOf(case.name to body)))
    }

    override fun deserialize(decoder: Decoder): T {
        val json = decoder.asJson()
        return decodeElement(json.json, json.decodeJsonElement())
    }

    internal fun decodeElement(json: Json, element: JsonElement): T {
        val obj = element.asObject(descriptor.serialName)
        if (obj.size != 1) {
            throw SerializationException("${descriptor.serialName}: invalid number of keys found, expected one")
        }
        val (name, value) = obj.entries.single()
        val case = byName[name] ?: throw SerializationException("${descriptor.serialName}: unknown case $name")
        val body = if (case.wrapped) {
            value.asObject(name)["_0"] ?: throw SerializationException("$name: missing _0")
        } else {
            value.asObject(name)
        }
        return json.decodeFromJsonElement(case.serializer, body)
    }
}

/** java.util.UUID as Swift encodes UUID: an uppercase string. */
object UuidSerializer : KSerializer<UUID> {
    private val pattern = Regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$")

    override val descriptor = PrimitiveSerialDescriptor("SwiftUUID", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: UUID) = encoder.encodeString(value.toString().uppercase())

    override fun deserialize(decoder: Decoder): UUID {
        val s = decoder.decodeString()
        if (!pattern.matches(s)) throw SerializationException("invalid UUID")
        return UUID.fromString(s)
    }
}

/**
 * A Swift Date on the wire: milliseconds since 1970 (WireCoding's
 * millisecondsSince1970 strategy). Kept as a Double because Swift dates carry
 * sub-millisecond precision.
 */
@kotlinx.serialization.Serializable(with = WireDateSerializer::class)
data class WireDate(val epochMillis: Double) {
    companion object {
        fun now(): WireDate = WireDate(System.currentTimeMillis().toDouble())
        fun ofEpochMillis(millis: Long): WireDate = WireDate(millis.toDouble())
    }
}

object WireDateSerializer : KSerializer<WireDate> {
    override val descriptor = PrimitiveSerialDescriptor("SwiftDate", PrimitiveKind.DOUBLE)

    override fun serialize(encoder: Encoder, value: WireDate) {
        val ms = value.epochMillis
        // Swift writes a whole number without a fraction.
        if (ms == Math.rint(ms) && kotlin.math.abs(ms) < 9.0e15) {
            encoder.encodeLong(ms.toLong())
        } else {
            encoder.encodeDouble(ms)
        }
    }

    override fun deserialize(decoder: Decoder): WireDate {
        val element = decoder.asJson().decodeJsonElement()
        val p = element as? JsonPrimitive
        if (p == null || p.isString) throw SerializationException("expected a number for a date")
        val ms = p.longOrNull?.toDouble() ?: p.doubleOrNull ?: throw SerializationException("expected a number for a date")
        return WireDate(ms)
    }
}

/** A Swift enum whose raw value is an Int, such as iTermAIError.ErrorType. */
abstract class IntRawEnumSerializer<T : Enum<T>>(
    serialName: String,
    private val values: Array<T>,
    private val raw: (T) -> Int,
) : KSerializer<T> {
    override val descriptor = PrimitiveSerialDescriptor(serialName, PrimitiveKind.INT)

    override fun serialize(encoder: Encoder, value: T) = encoder.encodeInt(raw(value))

    override fun deserialize(decoder: Decoder): T {
        val n = decoder.decodeInt()
        return values.firstOrNull { raw(it) == n }
            ?: throw SerializationException("${descriptor.serialName}: cannot initialize from invalid raw value $n")
    }
}
