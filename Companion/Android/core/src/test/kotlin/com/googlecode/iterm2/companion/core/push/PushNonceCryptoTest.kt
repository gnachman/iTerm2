package com.googlecode.iterm2.companion.core.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PushNonceCryptoTest {
    private val roomSecret = ByteArray(32) { it.toByte() }

    /** Sealed by CryptoKit (CompanionPushNonceCrypto.seal) with this secret and a nonce of twelve 7s. */
    private val sealed = "BwcHBwcHBwcHBwcHv/KAT5eLeppxbOVQKwTRIFcaqObIVa4rCzuQHA=="

    @Test
    fun opensWhatTheMacSealed() {
        assertEquals("abc123-nonce", PushNonceCrypto.open(sealed, roomSecret))
    }

    @Test
    fun anotherRoomsSecretDoesNotOpenIt() {
        assertNull(PushNonceCrypto.open(sealed, ByteArray(32)))
    }

    @Test
    fun garbageDoesNotOpen() {
        assertNull(PushNonceCrypto.open("not base64!", roomSecret))
        assertNull(PushNonceCrypto.open("AAAA", roomSecret))
    }
}
