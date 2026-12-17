package com.googlecode.iterm2.companion.relay

/**
 * Recognizes how a relay treats attestation. Android earns its tickets with
 * [RelayAttestationClient]; this tells a refusal that wants one apart from
 * other failures.
 *
 * How a relay shows it requires attestation (src/room.js in the relay):
 * - A phone joining a room that has no verifier yet, with no ticket, is refused
 *   with “ticket required”. An open-mode relay admits it.
 * - POST /attest answers 400 “attestation disabled” on an open-mode relay before
 *   it looks at the body, and something else on an attested one (400 “bad
 *   json” for an empty body). /attest/challenge answers 200 either way, so it
 *   cannot tell them apart.
 * - POST /register answers 403 “token not attested” or “assertion required”.
 * Joins to an established room are signed and admitted in both modes.
 */
object RelayAttestationSupport {

    enum class Mode {
        /** ATTEST_REQUIRED=false: pairing works from Android. */
        OPEN,

        /** The relay requires an attestation ticket for a fresh pairing. */
        ATTESTATION_REQUIRED,
    }

    /**
     * True when [error] is a join the relay refused because it wanted an
     * attestation ticket (thrown by [TransportConnector.connect]).
     */
    fun isAttestationRequired(error: Throwable): Boolean = RelayAdmissionRefusal.relayError(error) == "ticket required"

    /**
     * Asks the relay whether it requires attestation, without consuming a
     * challenge or making it verify anything: a POST /attest with no body. (No
     * body at all, not even `{}`: an open-mode relay answers without reading
     * the body, and a local `wrangler dev` relay crashes on an unread body.) Throws
     * [com.googlecode.iterm2.companion.core.transport.TransportException.ReResolve]
     * on HTTP 421, [RelayHttpException.Http] for an answer it does not
     * recognize, and the network's IOException if the relay cannot be reached.
     *
     * @param roomName any valid room name; use the pairing's own.
     */
    suspend fun probe(http: RelayHttpClient, roomName: String): Mode {
        val response = http.post("/attest", roomName, null)
        val error = response.errorMessage
        if (response.status == 400 && error == "attestation disabled") return Mode.OPEN
        throwIfStaleMapRejection(response.status)
        // An attested relay goes on to read the body: an empty one is “bad json”
        // (400); a bad challenge would be 403.
        if ((response.status == 400 || response.status == 403) && error != null) return Mode.ATTESTATION_REQUIRED
        throw RelayHttpException.Http(response.status, error ?: "")
    }
}
