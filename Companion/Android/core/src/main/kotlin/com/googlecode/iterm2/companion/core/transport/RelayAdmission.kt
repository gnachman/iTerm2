package com.googlecode.iterm2.companion.core.transport

import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * The JSON admission handshake spoken with the relay before it splices two
 * sockets: Hello, Challenge, Proof, Result. Mirrors RelayAdmission.swift.
 */
object RelayAdmission {
    @Serializable
    enum class Role {
        @SerialName("mac")
        MAC,

        @SerialName("phone")
        PHONE,
    }

    @Serializable
    data class Hello(
        val v: Int,
        val role: Role,
        /** Omitted when null, so the wire matches clients that never send it. */
        val nonDisplacing: Boolean? = null,
    )

    @Serializable
    class Challenge(
        @Serializable(with = Base64ByteArraySerializer::class)
        val nonce: ByteArray,
    )

    /** Exactly one of [ticket] or [signature] is present (or neither, in open mode). */
    @Serializable
    class Proof(
        val ticket: String? = null,
        @SerialName("sig")
        @Serializable(with = Base64ByteArraySerializer::class)
        val signature: ByteArray? = null,
    )

    @Serializable
    data class Result(
        val ok: Boolean,
        val registrationToken: String? = null,
        val error: String? = null,
    )

    // explicitNulls = false omits nil optionals, as Swift's synthesized Codable does.
    private val json = Json {
        explicitNulls = false
        ignoreUnknownKeys = true
    }

    fun encodeHello(hello: Hello): String = json.encodeToString(Hello.serializer(), hello)

    fun encodeProof(proof: Proof): String = json.encodeToString(Proof.serializer(), proof)

    fun decodeChallenge(text: String): Challenge = json.decodeFromString(Challenge.serializer(), text)

    fun decodeResult(text: String): Result = json.decodeFromString(Result.serializer(), text)
}
