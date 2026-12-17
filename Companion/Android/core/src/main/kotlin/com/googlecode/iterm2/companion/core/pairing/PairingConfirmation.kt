package com.googlecode.iterm2.companion.core.pairing

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * The Mac's verdict on a fresh pairing, the first frame on the new channel.
 * Mirrors PairingConfirmation.swift. Decoding is strict: anything but the two
 * exact verdicts is null, so a garbled frame never reads as acceptance.
 */
enum class PairingConfirmation(private val wireValue: String) {
    ACCEPTED("accepted"),
    REJECTED("rejected"),
    ;

    fun encoded(): ByteArray = "{\"pairing\":\"$wireValue\"}".toByteArray(Charsets.UTF_8)

    companion object {
        fun decode(data: ByteArray): PairingConfirmation? {
            val obj = try {
                Json.parseToJsonElement(data.toString(Charsets.UTF_8)) as? JsonObject
            } catch (_: Exception) {
                null
            } ?: return null
            val value = obj["pairing"] as? JsonPrimitive ?: return null
            if (!value.isString) return null
            return entries.firstOrNull { it.wireValue == value.content }
        }
    }
}
