package com.googlecode.iterm2.companion.app.identity

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PhoneIdentityTest {
    @Test
    fun aReconnectNeverMintsAKey() {
        val storage = FakeSecretStorage()
        val identity = PhoneIdentity(storage)
        try {
            identity.keyPair(createIfMissing = false)
            fail("expected UnreadableSecretException")
        } catch (_: UnreadableSecretException) {
        }
        assertEquals(0, storage.writes)
    }

    @Test
    fun deletingEverythingRemovesThePairingBeforeTheKey() {
        val storage = FakeSecretStorage()
        val identity = PhoneIdentity(storage)
        identity.keyPair()
        identity.deleteAll()
        assertEquals(PhoneIdentity.PAIRING_CODE_ACCOUNT, storage.deleted.first())
        assertEquals(PhoneIdentity.NOISE_STATIC_ACCOUNT, storage.deleted.last())
        assertTrue(storage.items.isEmpty())
    }

    @Test
    fun mintsOnceAndThenReuses() {
        val storage = FakeSecretStorage()
        val identity = PhoneIdentity(storage)
        val secret = identity.roomSecret()
        assertArrayEquals(secret, identity.roomSecret())
        assertArrayEquals(identity.keyPair().privateKey, identity.keyPair().privateKey)
        assertEquals(2, storage.writes)
    }

    @Test
    fun unreadableKeysAreNeverReplaced() {
        val storage = FakeSecretStorage()
        val identity = PhoneIdentity(storage)
        identity.roomSecret()
        identity.keyPair()
        storage.unreadable += storage.items.keys
        val writes = storage.writes
        for (attempt in listOf<() -> Unit>({ identity.roomSecret() }, { identity.keyPair() }, { identity.existingRoomSecret() })) {
            try {
                attempt()
                fail("expected UnreadableSecretException")
            } catch (_: UnreadableSecretException) {
            }
        }
        assertEquals(writes, storage.writes)
    }

    @Test
    fun wrongSizedKeyIsUnreadableNotReplaced() {
        val storage = FakeSecretStorage()
        storage.items["relay-room-secret"] = ByteArray(31)
        try {
            PhoneIdentity(storage).roomSecret()
            fail("expected UnreadableSecretException")
        } catch (_: UnreadableSecretException) {
        }
        assertEquals(31, storage.items["relay-room-secret"]!!.size)
    }

    @Test
    fun unreadablePairingStateReadsAsAbsent() {
        val storage = FakeSecretStorage()
        storage.unreadable += listOf("pairing-code", "relay-registered-room")
        val identity = PhoneIdentity(storage)
        assertNull(identity.pairingCode())
        assertNull(identity.registeredRoomName())
    }
}
