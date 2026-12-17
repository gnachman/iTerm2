package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.util.concurrent.TimeUnit

/** A relay HTTP reply: status and body. */
class RelayHttpResponse(val status: Int, val body: ByteArray) {
    /** The `error` field of a JSON body, if any. */
    val errorMessage: String?
        get() = jsonField("error")

    internal fun jsonField(name: String): String? =
        try {
            (Json.parseToJsonElement(body.toString(Charsets.UTF_8)).jsonObject[name])?.jsonPrimitive?.contentOrNull
        } catch (_: IllegalArgumentException) {
            null
        }
}

/**
 * The tiny HTTP surface the relay calls need: a POST to a relay path with the
 * room header and an optional JSON body. Injected so the logic can run against
 * a fake. Mirrors RelayHTTPClient in RelayAttestationClient.swift.
 */
fun interface RelayHttpClient {
    suspend fun post(path: String, roomName: String, json: JsonObject?): RelayHttpResponse
}

/** A JSON object of string fields, for [RelayHttpClient.post]. */
fun jsonFields(vararg fields: Pair<String, String>): JsonObject =
    JsonObject(fields.associate { (name, value) -> name to JsonPrimitive(value) })

/** Failures of the relay's HTTP endpoints. Mirrors RelayAttestationError. */
sealed class RelayHttpException(message: String) : Exception(message) {
    class MalformedResponse : RelayHttpException("The relay sent a malformed response")

    class Http(val status: Int, val error: String) : RelayHttpException("The relay answered HTTP $status ($error)")

    class InvalidOrigin(val origin: String) : RelayHttpException("Invalid relay origin: $origin")
}

/**
 * Throws [TransportException.ReResolve] for a stale-map rejection (HTTP 421) on
 * a room-scoped call, so the caller re-resolves the owner and retries there.
 */
internal fun throwIfStaleMapRejection(status: Int) {
    if (status == 421) throw TransportException.ReResolve(null)
}

/** POST /attest/challenge: a fresh single-use challenge (base64) for attesting, signing or deleting. */
internal suspend fun RelayHttpClient.fetchChallenge(roomName: String): String {
    val response = post("/attest/challenge", roomName, null)
    if (response.status != 200) {
        throwIfStaleMapRejection(response.status)
        throw RelayHttpException.Http(response.status, response.errorMessage ?: "")
    }
    return response.jsonField("challenge") ?: throw RelayHttpException.MalformedResponse()
}

/** The production client: a POST to `origin + path` over the no-redirect client. */
class OkHttpRelayHttpClient(
    private val origin: String,
    client: OkHttpClient = RelayHttp.client,
    timeoutMillis: Long = 15_000,
) : RelayHttpClient {
    private val client = client.newBuilder().callTimeout(timeoutMillis, TimeUnit.MILLISECONDS).build()

    override suspend fun post(path: String, roomName: String, json: JsonObject?): RelayHttpResponse {
        val url = (origin + path).toHttpUrlOrNull() ?: throw RelayHttpException.InvalidOrigin(origin)
        val body = if (json != null) {
            json.toString().toRequestBody(JSON_TYPE)
        } else {
            ByteArray(0).toRequestBody(null)
        }
        val request = Request.Builder()
            .url(url)
            .post(body)
            .header(RelayHttp.ROOM_HEADER, roomName)
            .header("User-Agent", CompanionUserAgent.VALUE)
            .build()
        client.newCall(request).await().use { response ->
            return RelayHttpResponse(response.code, response.body.bytes())
        }
    }

    private companion object {
        val JSON_TYPE = "application/json".toMediaType()
    }
}
