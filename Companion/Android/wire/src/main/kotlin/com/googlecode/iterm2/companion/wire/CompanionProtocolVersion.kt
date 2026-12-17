package com.googlecode.iterm2.companion.wire

/**
 * App-level compatibility between the Mac app and the phone app, checked with
 * the hello handshake after the Noise channel is up. Port of CompanionCore's
 * CompanionProtocolVersion; see that file for the history of each revision.
 */
object CompanionProtocolVersion {
    /** This build's companion-protocol revision. */
    const val CURRENT = 17

    /** The oldest peer revision this build accepts. */
    const val MINIMUM_PEER = 11

    const val STREAMING_REVISION = 3
    const val SELECTION_GEOMETRY_REVISION = 4
    const val ROW_LAYOUT_REVISION = 17
    const val CONTENTLESS_WAKEUP_REVISION = 2
    const val CHAT_MUTE_REVISION = 5
    const val SESSION_RESIZE_REVISION = 6
    const val AUTO_PROVIDE_CONSENT_REVISION = 7
    const val TURN_LIFECYCLE_REVISION = 8
    const val KEY_INPUT_REVISION = 10
    const val MESSAGE_DELETION_REVISION = 12
    const val AI_DECOUPLING_REVISION = 13
    const val MODAL_ALERT_REVISION = 14
    const val BROWSER_INPUT_REVISION = 15
    const val LAUNCH_PROMPT_REVISION = 16

    /** The verdict of a version handshake, from the evaluating side's view. */
    enum class Compatibility {
        /** Both sides are in range. */
        COMPATIBLE,

        /** The other app is too old for us; the user must upgrade it. */
        PEER_MUST_UPGRADE,

        /** This app is too old for the peer; the user must upgrade it. */
        SELF_MUST_UPGRADE,
    }

    /**
     * Evaluates compatibility given the peer's advertised revision and minimum.
     * When both sides are out of range, this side is told to upgrade itself.
     */
    fun evaluate(
        peerRevision: Int,
        peerMinimumPeer: Int,
        localRevision: Int = CURRENT,
        localMinimumPeer: Int = MINIMUM_PEER,
    ): Compatibility {
        if (localRevision < peerMinimumPeer) return Compatibility.SELF_MUST_UPGRADE
        if (peerRevision < localMinimumPeer) return Compatibility.PEER_MUST_UPGRADE
        return Compatibility.COMPATIBLE
    }
}
