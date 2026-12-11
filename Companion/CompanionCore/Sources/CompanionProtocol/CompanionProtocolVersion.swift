//
//  CompanionProtocolVersion.swift
//  CompanionCore
//
//  App-level compatibility between the Mac app and the phone app, enforced AFTER
//  the Noise channel is up (the transport/pairing version checks are separate).
//  Each build advertises two integers:
//    - revision: this build's companion-protocol revision (bump on any breaking
//      change to the app<->phone contract).
//    - minimumPeer: the oldest peer revision this build can talk to.
//  The two sides exchange these in a hello handshake; each evaluates from its own
//  side and, if incompatible, tells the user which app to upgrade. During early
//  development you force lockstep by setting minimumPeer == revision and bumping
//  both each release.
//
//  This is a single dedicated integer, NOT CFBundleVersion: the Mac and phone
//  build numbers are independent sequences, so comparing those would be
//  meaningless.
//

import Foundation

public enum CompanionProtocolVersion {
    /// This build's companion-protocol revision. BUMP on any breaking change to
    /// the app<->phone message contract.
    ///
    /// Revision 2 adds the contentless-wakeup push: a single content-free wakeup
    /// (the all-zeros CompanionPushWakeup.collapseSentinel) drives a unified
    /// syncSince fetch covering chat messages AND terminal alerts, replacing the
    /// per-chat collapse-token push. See docs/companion-push-relay.md.
    ///
    /// Revision 3 adds live session streaming (startSessionStream and the binary
    /// media channel). It is additive and backward-compatible: control frames are
    /// unchanged on the wire, so minimumPeer stays at 1 and a peer offers
    /// streaming only when the other side advertises at least `streamingRevision`.
    ///
    /// Revision 4 adds per-stream screen geometry (cellGeometry in streamConfig,
    /// generationId + liveTop in the media frame header) so the phone can map a
    /// touch to a terminal cell. Still additive: the geometry fields are optional /
    /// version-negotiated, so older peers stream without selection.
    ///
    /// Revision 5 adds per-chat muting (setChatMuted, the muted flag on chat-list
    /// entries). By itself that is additive: an older mac ignores the message and
    /// omits the flag, so the phone offers muting only when the mac advertises at
    /// least `chatMuteRevision`.
    ///
    /// Revision 5 also moves the companion relays (the push relay and the main
    /// pairing/transport relay) to new addresses. Every build before this one has
    /// the old relays hardcoded and registers / parks on servers that are going
    /// away, so a cross-revision pairing cannot actually deliver pushes or, once
    /// the old relay is retired, even connect. This is a HARD incompatibility, not
    /// a gracefully-degradable feature, so minimumPeer is raised to 5 to refuse
    /// any peer that predates the move.
    ///
    /// Revision 6 adds phone-driven session resize (the resizeSession message,
    /// which the mac drives into -[PTYSession reallySetCellSize:]). It is additive
    /// and backward-compatible: an older mac decodes the unknown message as
    /// `.unsupported` and ignores it, so minimumPeer stays at 5 and the phone
    /// offers the resize control only when the mac advertises at least
    /// `sessionResizeRevision`.
    ///
    /// Revision 7 adds the auto-provide consent flow (fetchAutoProvideConsent /
    /// grantAutoProvideConsent and the autoProvideConsent reply) so the phone can ask,
    /// before sending, to include a session's terminal state and visible screen with
    /// AI messages. Additive: an older mac ignores the unknown messages, so the phone
    /// offers the consent prompt only when the mac advertises at least
    /// `autoProvideConsentRevision`.
    ///
    /// Revision 8 adds the explicit turn-lifecycle event (turnLifecycle: started /
    /// ended), so the phone drives its reply notification off explicit turn
    /// boundaries instead of inferring them from typing-status edges (a mid-turn
    /// park toggles typing and would otherwise corrupt the notification). Additive:
    /// an older peer decodes the unknown message as `.unsupported` and ignores it,
    /// so minimumPeer stays 5; the mac keeps emitting typing edges so a pre-8 phone
    /// infers boundaries exactly as before, and only a peer at `turnLifecycleRevision`
    /// consumes turnLifecycle (see peerConsumesTurnLifecycle).
    ///
    /// Revision 9 adds alternate-screen awareness to the live view: streamConfig
    /// carries altScreen + scrollWheelReporting, so the phone hides scrollback while
    /// a full-screen app is up and translates scroll gestures into the new
    /// reportScrollWheel message when the app has mouse reporting on. Additive: the
    /// config fields are optional (older mac -> decode false -> unchanged behavior)
    /// and reportScrollWheel decodes as `.unsupported` on an older mac, which never
    /// advertises scrollWheelReporting so the phone never sends it. minimumPeer stays
    /// 5; the two config booleans self-gate the feature, so no dedicated revision
    /// constant is needed.
    ///
    /// Revision 10 adds phone-driven keyboard input (the sendKey message, which the
    /// mac runs through the target session's own key mapper before writeTask:, so
    /// control/option encodings honor the profile and special keys honor the
    /// terminal's cursor/keypad/key-reporting modes). Additive and
    /// backward-compatible: an older mac decodes the unknown message as
    /// `.unsupported` and ignores it, so minimumPeer stays at 5 and the phone shows
    /// its on-screen keyboard only when the mac advertises at least
    /// `keyInputRevision`.
    ///
    /// Revision 11 moved everyone off the direct main relay
    /// (https://relay.iterm2.com) onto the sharded resolver. An un-upgraded peer
    /// stays on the direct relay and therefore cannot rendezvous on the shard host
    /// the upgraded peer resolves to, so this is a HARD incompatibility like the
    /// revision-5 relay move, not a gracefully-degradable feature. minimumPeer is
    /// raised to 11 to refuse any peer that predates the resolver (a revision-10
    /// peer has no resolver support at all).
    ///
    /// Revision 12 adds message deletion (the messagesRemoved host event and the
    /// deleteMessages client message), so an edit/delete truncation on either the
    /// Mac or the phone reflects on the other while both are connected. Additive
    /// and backward-compatible: an older peer decodes the unknown message as
    /// `.unsupported` and ignores it, so minimumPeer stays at 11. Each direction
    /// self-gates on `messageDeletionRevision` (see peerConsumesMessageDeletion) -
    /// the mac forwards messagesRemoved only to a phone that understands it, and
    /// the phone offers Delete only to a mac that does. An un-upgraded phone still
    /// reconciles a Mac-side deletion on its next reconnect via the messagesSince
    /// seq-reset path.
    ///
    /// Revision 13 decouples the companion from AI: the mac can now pair and serve
    /// a phone (session browsing, live video, keyboard input) even when AI is
    /// unavailable. The mac advertises AI availability in its hello
    /// (`aiAvailable`) and pushes a live `aiAvailabilityChanged` event when the
    /// user toggles AI mid-session, so the phone disables its chat surfaces with an
    /// explanation instead of assuming AI is present. Additive and
    /// backward-compatible: the hello field is optional (a pre-13 mac omits it, and
    /// since a pre-13 mac only ever paired with AI on, the phone reads the absence
    /// as "available"), and the new host event decodes as `.unsupported` on a
    /// pre-13 phone. minimumPeer stays at 11. Each side self-gates on
    /// `aiDecouplingRevision`: the mac sends the typed `.aiUnavailable` error only
    /// to a phone that can decode it (an older phone gets a generic error instead).
    ///
    /// Revision 14 lets the phone see and answer modal alerts showing on the mac,
    /// and tells it when the mac cannot serve requests. A modal alert can stop the
    /// mac's main thread from serving anything until it is dismissed; the mac's
    /// connection now survives that, and reports it. The mac's hello reply gains
    /// `macStatus` (the alerts the phone may answer, and whether the main thread is
    /// blocked), with a live `macStatusChanged` event when either changes. The
    /// phone presses a button with `answerModalAlert`; the mac sends
    /// `modalAlertAnswerRejected` if it could not. Additive and backward-compatible:
    /// the hello field is optional and omitted for an older phone, the new host
    /// events decode as `.unsupported` on a pre-14 phone, and a pre-14 mac answers
    /// the new client message with an error it never has cause to receive (the
    /// phone only answers alerts a mac told it about). minimumPeer stays at 11.
    /// Each side self-gates on `modalAlertRevision`.
    ///
    /// Revision 15 makes a streamed web browser session interactive. The stream
    /// config gains `isBrowser`; the phone sends `browserTap` and `browserScroll`
    /// for a browser stream, and the mac pushes `browserEditingChanged` so the
    /// phone raises its keyboard when a text field on the page has focus. Typed
    /// keys keep using `sendKey`, which a revision-15 mac delivers to the page.
    /// For browser controls, the phone sends `browserGoBack`, `browserGoForward`,
    /// `browserReload`, `browserStopLoading`, and `browserLoad`, and the mac
    /// pushes `browserNavigationChanged` with the page's address, title, and
    /// history state.
    /// Additive and backward-compatible: the config field decodes as false on an
    /// older mac, the new client messages decode as `.unsupported` on an older
    /// mac (the phone only sends them to a mac at this revision), and the mac
    /// sends `browserEditingChanged` and `browserNavigationChanged` only to a
    /// phone at this revision.
    /// minimumPeer stays at 11. Each side self-gates on `browserInputRevision`.
    ///
    /// Revision 16 lets the phone start a streamed session that is waiting for
    /// the user to start its program: a workgroup's Diff member waiting for
    /// changes, or its Code Review member waiting for a prompt. On the mac these
    /// are panels over the session that the video does not show. The mac pushes
    /// `launchPromptChanged` with the panel's text, text field, and buttons, and
    /// the phone presses one with `answerLaunchPrompt`. Additive and
    /// backward-compatible: the mac sends `launchPromptChanged` only to a phone
    /// at this revision, and the phone only answers prompts a mac told it about.
    /// minimumPeer stays at 11. Each side self-gates on `launchPromptRevision`.
    ///
    /// Revision 17 tells the phone where a row's columns are when they are not one
    /// cell each, which is how the mac draws words in scripts like Devanagari when
    /// its naturalWidthComplexScripts setting is on. History tiles gain an optional
    /// `rowLayouts`, and the mac sends `streamRowLayouts` when the live lines'
    /// layouts change. The phone maps touches, handles and the magnifier through
    /// them. Additive and backward-compatible: an older phone ignores the tile
    /// field, and the mac sends `streamRowLayouts` only to a phone at this
    /// revision; an older mac sends neither, and the phone keeps treating every
    /// column as one cell. minimumPeer stays at 11. The mac self-gates on
    /// `rowLayoutRevision`.
    public static let current = 17

    /// The oldest peer revision this build accepts. Raised to 11 (lockstep with
    /// `current`) for the sharded resolver: peers older than revision 11 stay on
    /// the direct relay (https://relay.iterm2.com) and cannot rendezvous with an
    /// upgraded peer that has moved to the sharded resolver, so they are refused
    /// with an upgrade wall rather than allowed to pair into a broken state. See
    /// CompanionPushRegistry.peerRevision.
    public static let minimumPeer = 11

    /// The first revision that supports live session streaming. A peer offers
    /// streaming only when the other side advertises at least this revision;
    /// otherwise it uses the static PNG-tile session view.
    public static let streamingRevision = 3

    /// The first revision that carries screen geometry with the stream (cell size,
    /// margins, generationId, liveTop). The phone offers touch selection only when
    /// the mac advertises at least this revision.
    public static let selectionGeometryRevision = 4

    /// The first revision whose phone maps columns through row layouts (history
    /// tiles' rowLayouts and the streamRowLayouts event). The mac sends
    /// streamRowLayouts only to a phone at least at this revision.
    public static let rowLayoutRevision = 17

    /// The minimum peer revision that understands the contentless wakeup + unified
    /// syncSince (and therefore terminal alerts). Below this, the mac sends the
    /// legacy per-chat collapse push and the alert UI is disabled.
    public static let contentlessWakeupRevision = 2

    /// The first revision whose mac persists per-chat mute state (setChatMuted and
    /// the muted flag on chat-list entries). The phone offers the mute UI only when
    /// the mac advertises at least this revision.
    public static let chatMuteRevision = 5

    /// The first revision whose mac can resize a session on the phone's behalf
    /// (the resizeSession message). The phone offers the resize control only when
    /// the mac advertises at least this revision; an older mac would silently
    /// ignore the message.
    public static let sessionResizeRevision = 6

    /// The first revision whose mac supports the auto-provide consent flow
    /// (fetchAutoProvideConsent / grantAutoProvideConsent). The phone offers the
    /// consent prompt only when the mac advertises at least this revision.
    public static let autoProvideConsentRevision = 7

    /// The revision that carries the explicit turn-lifecycle event (turnLifecycle:
    /// started / ended), decoupling turn boundaries from the typing-status spinner
    /// hint so a mid-turn park can no longer corrupt the phone's reply
    /// notification. A peer at this revision drives its reply notification off these
    /// boundaries; below it, both sides fall back to typing-edge inference, and the
    /// mac emits typing edges regardless so older phones keep working. Additive
    /// either way (an unknown message decodes to `.unsupported`), so minimumPeer
    /// stays 5.
    public static let turnLifecycleRevision = 8

    /// The first revision whose mac can inject phone-driven keyboard input (the
    /// sendKey message). The phone shows its on-screen keyboard for a session only
    /// when the mac advertises at least this revision; an older mac would silently
    /// ignore the message, leaving dead keys.
    public static let keyInputRevision = 10

    /// The first revision that carries message deletion (the messagesRemoved host
    /// event and the deleteMessages client message). Each direction consumes it
    /// only when BOTH peers are at least here (see peerConsumesMessageDeletion):
    /// the mac forwards messagesRemoved only to such a phone, and the phone offers
    /// Delete only to such a mac. Below it, an edit/delete stays local and the
    /// phone reconciles on reconnect via the messagesSince seq reset.
    public static let messageDeletionRevision = 12

    /// The first revision that carries AI-decoupling: the mac advertises AI
    /// availability in its hello (`aiAvailable`) and emits the live
    /// `aiAvailabilityChanged` event, and understands the typed `.aiUnavailable`
    /// error code. The mac sends `.aiUnavailable` (rather than a generic error) for
    /// an AI-only request only to a phone at least here; the phone gates its
    /// chat-disabled UI on the mac's advertised AI availability, which older macs
    /// (always AI-on when paired) implicitly report as available.
    public static let aiDecouplingRevision = 13

    /// The first revision that carries the mac's status: `macStatus` in the hello
    /// reply, the `macStatusChanged` and `modalAlertAnswerRejected` host events,
    /// and the `answerModalAlert` client message. The mac sends its status only to
    /// a phone at least here; the phone shows mac alerts, and holds its request
    /// timeouts while the mac reports itself blocked, only for a mac at least
    /// here.
    public static let modalAlertRevision = 14

    /// The first revision that carries browser input: `isBrowser` in the stream
    /// config, the `browserTap` and `browserScroll` client messages, the
    /// `browserEditingChanged` host event, and `sendKey` delivery to a web page.
    /// The phone offers tap, scroll, and keyboard input on a browser stream only
    /// for a mac at least here; the mac sends `browserEditingChanged` only to a
    /// phone at least here.
    public static let browserInputRevision = 15

    /// The first revision that carries launch prompts: the `launchPromptChanged`
    /// host event and the `answerLaunchPrompt` client message. The mac sends
    /// `launchPromptChanged` only to a phone at least here.
    public static let launchPromptRevision = 16

    /// The verdict of a version handshake, from the evaluating side's view.
    public enum Compatibility: Equatable {
        /// Both sides are in range; proceed.
        case compatible
        /// The PEER (the other app) is too old for us; the user must upgrade it.
        case peerMustUpgrade
        /// WE are too old for the peer; the user must upgrade this app.
        case selfMustUpgrade
    }

    /// Evaluate compatibility given the peer's advertised (revision, minimumPeer).
    /// Defaults use this build's own values.
    public static func evaluate(localRevision: Int = current,
                                localMinimumPeer: Int = minimumPeer,
                                peerRevision: Int,
                                peerMinimumPeer: Int) -> Compatibility {
        // If WE predate what the peer requires, we must upgrade. Checked first so
        // that when both are simultaneously out of range we tell the user to
        // upgrade the app they are looking at (resolving the standoff locally on
        // each side toward "upgrade me").
        if localRevision < peerMinimumPeer { return .selfMustUpgrade }
        // If the PEER predates what we require, they must upgrade.
        if peerRevision < localMinimumPeer { return .peerMustUpgrade }
        return .compatible
    }
}
