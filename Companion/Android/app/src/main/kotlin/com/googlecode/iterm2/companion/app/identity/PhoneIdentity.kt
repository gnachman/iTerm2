package com.googlecode.iterm2.companion.app.identity

import com.googlecode.iterm2.companion.core.noise.NoiseKeyPair
import com.googlecode.iterm2.companion.core.pairing.PairingCode
import kotlinx.serialization.json.Json
import java.security.SecureRandom

/**
 * The phone's long-lived key material and pairing state. Mirrors
 * PhoneIdentity.swift: a Noise static keypair, the relay room secret, the
 * stored pairing code, and which room has a registered verifier.
 *
 * An item that exists but can't be read throws [UnreadableSecretException]
 * rather than being replaced: the Mac pins the Noise key and the relay pins a
 * verifier derived from the room secret, so a silent replacement would break
 * the pairing for good. A fresh pairing deletes everything first.
 */
class PhoneIdentity(private val store: SecretStorage) {
    private val random = SecureRandom()

    /**
     * This phone's Noise static identity. A fresh pairing creates it on first use. A reconnect
     * passes [createIfMissing] false: the Mac pinned the old key, so a new one could never connect.
     */
    fun keyPair(createIfMissing: Boolean = true): NoiseKeyPair {
        loadKey(NOISE_STATIC_ACCOUNT)?.let { return NoiseKeyPair.fromPrivateKey(it) }
        if (!createIfMissing) {
            throw UnreadableSecretException(NOISE_STATIC_ACCOUNT, IllegalStateException("missing"))
        }
        val generated = NoiseKeyPair.generate()
        store.store(NOISE_STATIC_ACCOUNT, generated.privateKey)
        return generated
    }

    fun deleteKeyPair() = store.delete(NOISE_STATIC_ACCOUNT)

    /**
     * Deletes everything. The pairing code goes first: if the process dies partway, the next
     * launch must find no pairing rather than a pairing whose key is gone.
     */
    fun deleteAll() {
        deletePairingCode()
        deleteRegisteredRoomName()
        deleteRoomSecret()
        deletePushRelaySecret()
        deleteKeyPair()
    }

    /**
     * The secret that lets the paired Mac push to this phone: the relay keeps its hash, and
     * only the Mac holds it. Minted on first use; a new pairing gets a new one, so a Mac
     * unpaired from can't push any more.
     */
    fun pushRelaySecret(): ByteArray = loadKey(PUSH_SECRET_ACCOUNT) ?: randomSecret().also { store.store(PUSH_SECRET_ACCOUNT, it) }

    /**
     * The id the relay files this phone under, standing in for an APNs device token. Like that
     * token it outlives pairings, so registering for a new Mac overwrites the old Mac's record
     * (and its secret) rather than leaving it to deliver for months.
     */
    fun pushToken(): ByteArray = loadKey(PUSH_TOKEN_ACCOUNT) ?: randomSecret().also { store.store(PUSH_TOKEN_ACCOUNT, it) }

    fun deletePushRelaySecret() = store.delete(PUSH_SECRET_ACCOUNT)

    /** The relay room secret, minted on first use. */
    fun roomSecret(): ByteArray = existingRoomSecret() ?: randomSecret().also { store.store(ROOM_SECRET_ACCOUNT, it) }

    fun existingRoomSecret(): ByteArray? = loadKey(ROOM_SECRET_ACCOUNT)

    fun deleteRoomSecret() = store.delete(ROOM_SECRET_ACCOUNT)

    /** The stored pairing, or null when there is none or it can't be read. */
    fun pairingCode(): PairingCode? =
        loadOrNull(PAIRING_CODE_ACCOUNT)?.let {
            try {
                json.decodeFromString(PairingCode.serializer(), it.toString(Charsets.UTF_8))
            } catch (e: Exception) {
                BuddyLog.log("PhoneIdentity: stored pairing code is unreadable: $e")
                null
            }
        }

    fun storePairingCode(code: PairingCode) =
        store.store(PAIRING_CODE_ACCOUNT, json.encodeToString(PairingCode.serializer(), code).toByteArray(Charsets.UTF_8))

    fun deletePairingCode() = store.delete(PAIRING_CODE_ACCOUNT)

    /** The room whose verifier this phone registered with the relay, if any. */
    fun registeredRoomName(): String? = loadOrNull(REGISTERED_ROOM_ACCOUNT)?.toString(Charsets.UTF_8)

    fun storeRegisteredRoomName(roomName: String) =
        store.store(REGISTERED_ROOM_ACCOUNT, roomName.toByteArray(Charsets.UTF_8))

    fun deleteRegisteredRoomName() = store.delete(REGISTERED_ROOM_ACCOUNT)

    /** A 32-byte key, or null when absent. A key of the wrong size is unreadable, never replaced. */
    private fun loadKey(account: String): ByteArray? {
        val bytes = store.load(account) ?: return null
        if (bytes.size != KEY_SIZE) {
            throw UnreadableSecretException(account, IllegalStateException("${bytes.size} bytes, expected $KEY_SIZE"))
        }
        return bytes
    }

    /** For items whose loss only costs a fallback path, never a key. */
    private fun loadOrNull(account: String): ByteArray? =
        try {
            store.load(account)
        } catch (e: UnreadableSecretException) {
            null
        }

    private fun randomSecret(): ByteArray = ByteArray(KEY_SIZE).also { random.nextBytes(it) }

    internal companion object {
        const val KEY_SIZE = 32
        const val NOISE_STATIC_ACCOUNT = "noise-static-private-key"
        const val ROOM_SECRET_ACCOUNT = "relay-room-secret"
        const val PAIRING_CODE_ACCOUNT = "pairing-code"
        const val REGISTERED_ROOM_ACCOUNT = "relay-registered-room"
        const val PUSH_SECRET_ACCOUNT = "push-relay-secret"
        const val PUSH_TOKEN_ACCOUNT = "push-relay-token"
        val json = Json { ignoreUnknownKeys = true }
    }
}
