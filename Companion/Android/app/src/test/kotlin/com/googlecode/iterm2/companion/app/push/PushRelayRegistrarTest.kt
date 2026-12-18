package com.googlecode.iterm2.companion.app.push

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PushRelayRegistrarTest {
    private val webpush = PushRelayRegistrar.WebPush("https://ntfy.sh/upX?up=1", "key", "auth")
    private val tried = mutableListOf<String>()

    private fun registrar(vararg replies: Pair<Int?, String>) = PushRelayRegistrar(listOf("https://a", "https://b")) { url, json ->
        tried += url
        assertTrue(json.contains("\"secretHash\""))
        replies[tried.size - 1]
    }

    @Test
    fun aDownPrimaryFailsOverToTheSecond() = runBlocking {
        assertTrue(registrar(null to "timeout", 200 to "{\"ok\":true}").register("ab".repeat(32), ByteArray(32), webpush))
        assertEquals(listOf("https://a/register", "https://b/register"), tried)
    }

    @Test
    fun theRelaysOwn400IsFinal() = runBlocking {
        assertFalse(registrar(400 to "{\"error\":\"bad webpush subscription\"}", 200 to "").register("ab".repeat(32), ByteArray(32), webpush))
        assertEquals(listOf("https://a/register"), tried)
    }

    @Test
    fun aProxys400FailsOver() = runBlocking {
        assertTrue(registrar(400 to "<html>bad gateway</html>", 200 to "").register("ab".repeat(32), ByteArray(32), webpush))
        assertEquals(2, tried.size)
    }

    @Test
    fun aRateLimitFailsOver() = runBlocking {
        assertTrue(registrar(429 to "{\"error\":\"rate limited\"}", 200 to "").register("ab".repeat(32), ByteArray(32), webpush))
    }
}
