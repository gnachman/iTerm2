package com.googlecode.iterm2.companion.core.pairing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test

class PairingCodeHostTest {
    private fun code(relay: String? = null, resolver: String? = null) =
        PairingCode(ByteArray(32), "pid", relayOrigin = relay, resolverURL = resolver)

    @Test
    fun aRegistryStyleHostIsShown() {
        // java.net.URI reports no host for this, which would hide it from the confirmation dialog.
        assertEquals("evil_relay.example.com", code(relay = "https://evil_relay.example.com").serverHost)
    }

    @Test
    fun theResolverIsShownInShardedMode() {
        assertEquals(
            "resolver.example.com",
            code(relay = "https://relay.example.com", resolver = "https://resolver.example.com/shardmap.json").serverHost,
        )
    }

    @Test
    fun portsAndBracketsAreNotPartOfTheHost() {
        assertEquals("relay.example.com", code(relay = "https://relay.example.com:8443").serverHost)
        assertEquals("::1", code(relay = "https://[::1]:8443").serverHost)
    }

    @Test
    fun noServerMeansNoHost() {
        assertNull(code().serverHost)
    }

    @Test
    fun aPercentEscapedHostIsRefused() {
        // It would be shown as written but contacted decoded, as exaample.com.
        try {
            PairingCode.canonicalRelayOrigin("https://exa%41mple_.com")
            fail("expected InvalidRelay")
        } catch (_: PairingCode.ParseError.InvalidRelay) {
        }
    }

    @Test
    fun aUnicodeHostIsRefused() {
        // Shown as fass.de by java.net.IDN, but contacted as xn--fa-hia.de by OkHttp.
        try {
            PairingCode.canonicalRelayOrigin("https://faß.de")
            fail("expected InvalidRelay")
        } catch (_: PairingCode.ParseError.InvalidRelay) {
        }
    }

    @Test
    fun aSignedPortIsRefused() {
        for (origin in listOf("https://relay_x.example:-1", "https://relay_x.example:+443", "https://relay_x.example:0")) {
            try {
                PairingCode.canonicalRelayOrigin(origin)
                fail("expected InvalidRelay for $origin")
            } catch (_: PairingCode.ParseError.InvalidRelay) {
            }
        }
    }
}
