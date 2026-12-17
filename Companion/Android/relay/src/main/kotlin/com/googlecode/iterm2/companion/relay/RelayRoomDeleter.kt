package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.base64ToBytesOrNull
import com.googlecode.iterm2.companion.core.pairing.RelayJoin
import com.googlecode.iterm2.companion.core.toBase64

/**
 * The authenticated delete-room call, used at unpair. Proves possession of the
 * room's join key by signing a delete transcript over a fresh single-use
 * challenge. Best effort: the relay's established-room idle TTL bounds
 * retention if this cannot reach the relay. Mirrors RelayRoomDeleter.swift.
 *
 * @param origin the relay origin the room lives on (for resolved pairings, see
 *   [ShardHostResolver.resolveDeleteOrigin]). It is bound into the transcript.
 */
class RelayRoomDeleter(
    private val origin: String,
    private val http: RelayHttpClient = OkHttpRelayHttpClient(origin),
) {
    /**
     * Deletes the room, authenticated by the key derived from [roomSecret].
     * Returns true if the relay wiped the room or it was already gone. Throws
     * [RelayHttpException] on any other rejection, or
     * [com.googlecode.iterm2.companion.core.transport.TransportException.ReResolve]
     * on HTTP 421 (this host no longer owns the room).
     */
    suspend fun deleteRoom(roomName: String, roomSecret: ByteArray): Boolean {
        val challenge = http.fetchChallenge(roomName)
        val challengeBytes = challenge.base64ToBytesOrNull() ?: throw RelayHttpException.MalformedResponse()
        val transcript = RelayJoin.deleteTranscript(challengeBytes, roomName, origin)
        val signature = RelayJoin.sign(roomSecret, transcript).toBase64()
        val response = http.post("/delete", roomName, jsonFields("challenge" to challenge, "signature" to signature))
        return when {
            response.status == 200 -> true
            // Already deleted (by the peer, or a prior attempt that landed): the goal is met.
            response.status == 403 && response.errorMessage == "not established" -> true
            else -> {
                throwIfStaleMapRejection(response.status)
                throw RelayHttpException.Http(response.status, response.errorMessage ?: "")
            }
        }
    }
}
