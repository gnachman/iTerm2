package com.googlecode.iterm2.companion.core.pairing

import com.googlecode.iterm2.companion.core.base64UrlToBytesOrNull
import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.Serializable
import java.io.ByteArrayOutputStream
import java.net.URI
import java.net.URISyntaxException

/**
 * The iterm2://pair URL in the QR code the Mac shows. Mirrors PairingCode.swift.
 *
 * Direct (v1):   iterm2://pair?v=1&proto=…&rs=…&pid=…&relay=https://relay.example.com
 * Resolved (v2): iterm2://pair?v=2&proto=…&rs=…&pid=…&resolver=https://resolver.example.com/shardmap.json
 */
@Serializable
data class PairingCode(
    /** Responder (Mac) static X25519 public key, 32 bytes. */
    @Serializable(with = Base64ByteArraySerializer::class)
    val responderStaticPublicKey: ByteArray,
    val pairingID: String,
    /** A canonical bare https origin, or null when the code names no relay. */
    val relayOrigin: String? = null,
    /** A canonical https resolver URL (path allowed), or null in direct mode. */
    val resolverURL: String? = null,
) {
    /**
     * The host the phone contacts first, for showing to the user: the resolver's in sharded
     * mode, otherwise the relay's. Null when the code names neither.
     */
    val serverHost: String?
        get() = (resolverURL ?: relayOrigin)?.let { hostOf(it) }

    sealed class ParseError(message: String) : Exception(message) {
        /** A message phrased for the user. */
        abstract val userMessage: String

        class UnsupportedVersion(val found: String?) : ParseError("unsupported version $found") {
            override val userMessage = UPGRADE_MESSAGE
        }

        class UnsupportedProtocol(val found: String?) : ParseError("unsupported protocol $found") {
            override val userMessage = UPGRADE_MESSAGE
        }

        object InvalidResponderKey : ParseError("invalid responder key") {
            private fun readResolve(): Any = InvalidResponderKey
            override val userMessage = INVALID_MESSAGE
        }

        object MalformedURL : ParseError("malformed URL") {
            private fun readResolve(): Any = MalformedURL
            override val userMessage = "This QR code is not an iTerm2 pairing code"
        }

        object MissingPairingID : ParseError("missing pairing id") {
            private fun readResolve(): Any = MissingPairingID
            override val userMessage = INVALID_MESSAGE
        }

        object InvalidRelay : ParseError("invalid relay") {
            private fun readResolve(): Any = InvalidRelay
            override val userMessage = INVALID_MESSAGE
        }

        object InvalidResolver : ParseError("invalid resolver") {
            private fun readResolve(): Any = InvalidResolver
            override val userMessage = INVALID_MESSAGE
        }
    }

    /** Resolved (v2) when the code carries a resolver, direct (v1) otherwise. */
    val version: Int
        get() = if (resolverURL != null) RESOLVED_VERSION else DIRECT_VERSION

    /**
     * The Noise prologue. Uses the fixed handshake prologue version, never
     * [version], so direct and resolved pairings handshake identically.
     */
    fun handshakePrologue(): ByteArray =
        "iterm2-companion/v$HANDSHAKE_PROLOGUE_VERSION/pid:$pairingID".toByteArray(Charsets.UTF_8)

    override fun equals(other: Any?): Boolean =
        other is PairingCode &&
            responderStaticPublicKey.contentEquals(other.responderStaticPublicKey) &&
            pairingID == other.pairingID &&
            relayOrigin == other.relayOrigin &&
            resolverURL == other.resolverURL

    override fun hashCode(): Int =
        listOf(responderStaticPublicKey.contentHashCode(), pairingID, relayOrigin, resolverURL).hashCode()

    companion object {
        const val SUPPORTED_PROTOCOL = "Noise_XK_25519_ChaChaPoly_BLAKE2s"
        const val DIRECT_VERSION = 1
        const val RESOLVED_VERSION = 2
        private const val HANDSHAKE_PROLOGUE_VERSION = 1
        // The iOS strings name the iOS app. These name this app instead.
        private const val UPGRADE_MESSAGE = "Upgrade the Android app to the newest version to scan this code"
        private const val INVALID_MESSAGE = "This QR code is invalid"

        /** Canonicalizes a relay= value to a bare https origin, or throws [ParseError.InvalidRelay]. */
        fun canonicalRelayOrigin(raw: String): String {
            val url = parseHttps(raw) ?: throw ParseError.InvalidRelay
            val path = url.uri.rawPath ?: ""
            if (url.uri.rawQuery != null || url.uri.rawFragment != null || !(path.isEmpty() || path == "/")) {
                throw ParseError.InvalidRelay
            }
            return origin(url)
        }

        /** Canonicalizes a resolver= value to an https URL that keeps its path, or throws. */
        fun canonicalResolverURL(raw: String): String {
            val url = parseHttps(raw) ?: throw ParseError.InvalidResolver
            if (url.uri.rawQuery != null || url.uri.rawFragment != null) {
                throw ParseError.InvalidResolver
            }
            return origin(url) + (url.uri.rawPath ?: "")
        }

        /** The host of an https URL without brackets, or null if it isn't one. Unlike java.net.URI, keeps registry-style hosts. */
        fun hostOf(httpsURL: String): String? = parseHttps(httpsURL)?.host?.removePrefix("[")?.removeSuffix("]")

        /** A parsed https URL's pieces, or null if [raw] isn't an https URL with a host and no userinfo. */
        private class HttpsURL(val uri: URI, val host: String, val port: Int)

        private fun parseHttps(raw: String): HttpsURL? {
            val uri = try {
                URI(raw)
            } catch (_: URISyntaxException) {
                return null
            }
            if (uri.scheme?.lowercase() != "https") return null
            if (uri.rawUserInfo != null) return null
            uri.host?.takeIf { it.isNotEmpty() }?.let { return HttpsURL(uri, it, uri.port) }
            // java.net.URI leaves host null for a registry-style authority (one with
            // an underscore, say) that URLComponents accepts. Split it by hand.
            val authority = uri.rawAuthority ?: return null
            if (authority.contains('@') || authority.startsWith('[')) return null
            val colon = authority.lastIndexOf(':')
            val host = if (colon >= 0) authority.substring(0, colon) else authority
            val portText = if (colon >= 0) authority.substring(colon + 1) else null
            // Digits only: toIntOrNull would also take "-1" and "+443".
            if (portText != null && (portText.isEmpty() || portText.length > 5 || !portText.all { it in '0'..'9' })) return null
            val port = portText?.toInt() ?: -1
            if (host.isEmpty() || port == 0 || port > 65535) return null
            // ASCII letters, digits, dots, hyphens and underscores only. A percent-escape would be
            // decoded, and a Unicode host mapped by OkHttp's UTS-46 rules (which keep ß, where
            // java.net.IDN turns it into ss), into a host other than the one shown to the user.
            if (!host.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it in ".-_" }) return null
            return HttpsURL(uri, host, port)
        }

        private fun origin(url: HttpsURL): String {
            val host = url.host.removePrefix("[").removeSuffix("]")
            val hostPart = if (host.contains(':')) "[$host]" else host
            return if (url.port >= 0) "https://$hostPart:${url.port}" else "https://$hostPart"
        }

        /** Parses a scanned string, or throws [ParseError]. */
        fun parse(string: String): PairingCode {
            val uri = try {
                URI(string)
            } catch (_: URISyntaxException) {
                throw ParseError.MalformedURL
            }
            if (uri.scheme != "iterm2" || uri.host != "pair") {
                throw ParseError.MalformedURL
            }
            val items = parseQuery(uri.rawQuery)
            fun value(name: String): String? = items.firstOrNull { it.first == name }?.second

            val versionString = value("v")
            val version = versionString?.toIntOrNull()
            if (version == null || version !in setOf(DIRECT_VERSION, RESOLVED_VERSION)) {
                throw ParseError.UnsupportedVersion(versionString)
            }
            val protocolString = value("proto")
            if (protocolString != SUPPORTED_PROTOCOL) {
                throw ParseError.UnsupportedProtocol(protocolString)
            }
            val key = value("rs")?.base64UrlToBytesOrNull() ?: throw ParseError.InvalidResponderKey
            if (key.size != 32) throw ParseError.InvalidResponderKey
            val pid = value("pid")
            if (pid.isNullOrEmpty()) throw ParseError.MissingPairingID

            if (version == RESOLVED_VERSION) {
                val resolverRaw = value("resolver") ?: throw ParseError.InvalidResolver
                return PairingCode(key, pid, resolverURL = canonicalResolverURL(resolverRaw))
            }
            val relayOrigin = value("relay")?.let { canonicalRelayOrigin(it) }
            return PairingCode(key, pid, relayOrigin = relayOrigin)
        }

        /**
         * Splits a raw query into percent-decoded name/value pairs. Like
         * URLComponents.queryItems, '+' is left alone rather than read as a space.
         */
        private fun parseQuery(rawQuery: String?): List<Pair<String, String?>> {
            if (rawQuery.isNullOrEmpty()) return emptyList()
            return rawQuery.split('&').map { item ->
                val eq = item.indexOf('=')
                if (eq < 0) {
                    percentDecode(item) to null
                } else {
                    percentDecode(item.substring(0, eq)) to percentDecode(item.substring(eq + 1))
                }
            }
        }

        private fun percentDecode(s: String): String {
            if (!s.contains('%')) return s
            val out = ByteArrayOutputStream()
            var i = 0
            while (i < s.length) {
                val c = s[i]
                if (c == '%' && i + 2 < s.length) {
                    val hi = Character.digit(s[i + 1], 16)
                    val lo = Character.digit(s[i + 2], 16)
                    if (hi >= 0 && lo >= 0) {
                        out.write((hi shl 4) or lo)
                        i += 3
                        continue
                    }
                }
                out.write(c.toString().toByteArray(Charsets.UTF_8))
                i += 1
            }
            return out.toString(Charsets.UTF_8)
        }
    }
}
