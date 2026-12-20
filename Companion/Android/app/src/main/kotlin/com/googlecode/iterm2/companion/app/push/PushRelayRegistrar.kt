package com.googlecode.iterm2.companion.app.push

import com.googlecode.iterm2.companion.relay.CompanionUserAgent
import com.googlecode.iterm2.companion.core.toHex
import com.googlecode.iterm2.companion.app.BuildConfig
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.core.Crypto
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlin.coroutines.cancellation.CancellationException

/**
 * Registers this phone with the push relay (Companion/PushRelay) so the Mac can wake it:
 * a random id standing in for an APNs token, the hash of the secret only the paired Mac
 * holds, and the UnifiedPush endpoint with the keys the relay encrypts to. Port of the
 * iOS AppModel.registerWithPushRelay and CompanionPushRelay's failover.
 */
class PushRelayRegistrar(
    private val baseURLs: List<String> = BASE_URLS,
    /** POSTs JSON; returns the status (null for a transport error) and the body. */
    private val post: suspend (url: String, json: String) -> Pair<Int?, String> = ::httpPost,
) {
    @Serializable
    data class WebPush(val endpoint: String, val p256dh: String, val auth: String)

    @Serializable
    private data class Registration(val token: String, val secretHash: String, val webpush: WebPush)

    /**
     * Tries each relay instance until one takes it; the one that does passes it on to the
     * others. A 400 is final, since every instance runs the same code; anything else may be
     * that host's alone. True if one took it.
     */
    suspend fun register(tokenHex: String, secret: ByteArray, webpush: WebPush): Boolean {
        val body = json.encodeToString(Registration.serializer(), Registration(tokenHex, Crypto.sha256(secret).toHex(), webpush))
        for (base in baseURLs) {
            val (status, reply) = try {
                post("$base/register", body)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                null to e.toString()
            }
            if (status != null && status in 200..299) {
                BuddyLog.log("Registered with push relay $base")
                return true
            }
            BuddyLog.log("Push relay $base registration failed (${status ?: "no response"}): ${reply.take(200)}")
            if (!shouldTryNext(status, isRelayError(reply))) return false
        }
        return false
    }

    companion object {
        /** In the order they're tried. A debug build may be pointed elsewhere; see build.gradle.kts. */
        val BASE_URLS: List<String> = BuildConfig.PUSH_RELAY_URL.takeIf { it.startsWith("https://") }?.let { listOf(it) }
            ?: listOf("https://push.iterm2.com", "https://push2.iterm2.com")

        private val json = Json { encodeDefaults = true }

        /** A 400 from the relay itself is final; a proxy's page, a transport error, or any other status isn't. */
        fun shouldTryNext(status: Int?, relayAnswered: Boolean): Boolean = status == null || !relayAnswered || status != 400

        /** Whether [body] is the relay's own error reply: JSON with an "error" string. */
        fun isRelayError(body: String): Boolean = try {
            (json.parseToJsonElement(body) as? JsonObject)?.get("error")?.let { it is kotlinx.serialization.json.JsonPrimitive && it.isString } == true
        } catch (e: Exception) {
            false
        }

        private suspend fun httpPost(url: String, body: String): Pair<Int?, String> = withContext(Dispatchers.IO) {
            val connection = URL(url).openConnection() as HttpURLConnection
            try {
                connection.requestMethod = "POST"
                connection.connectTimeout = TIMEOUT_MILLIS
                connection.readTimeout = TIMEOUT_MILLIS
                connection.instanceFollowRedirects = false
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.setRequestProperty("User-Agent", CompanionUserAgent.VALUE)
                connection.outputStream.use { it.write(body.toByteArray()) }
                val status = connection.responseCode
                val stream = if (status >= 400) connection.errorStream else connection.inputStream
                // The relay's replies are small; more than this is someone else's page.
                status to (stream?.use { String(it.readNBytesCompat(MAX_REPLY_BYTES), Charsets.UTF_8) } ?: "")
            } catch (e: IOException) {
                null to e.toString()
            } finally {
                connection.disconnect()
            }
        }

        private const val TIMEOUT_MILLIS = 15_000
        private const val MAX_REPLY_BYTES = 4096

        /** InputStream.readNBytes, which needs API 33. */
        private fun java.io.InputStream.readNBytesCompat(limit: Int): ByteArray {
            val out = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(1024)
            while (out.size() < limit) {
                val n = read(buffer, 0, minOf(buffer.size, limit - out.size()))
                if (n < 0) break
                out.write(buffer, 0, n)
            }
            return out.toByteArray()
        }
    }
}
