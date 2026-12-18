//
//  CompanionClient.swift
//  iTerm2 Companion
//
//  A typed facade over CompanionSession: it turns the companion request/reply
//  enums into async methods the UI can call, and forwards unsolicited host
//  events (deliveries, typing status) to a handler. The wire carries the real
//  model types (Chat, Message) shared with the Mac app.
//

import CoreGraphics
import Foundation
import CompanionProtocol

actor CompanionClient {
    private let session: CompanionSession

    init(session: CompanionSession) {
        self.session = session
    }

    func start(onEvent: @escaping @Sendable (CompanionHostMessage) -> Void,
               onClose: @escaping @Sendable (Error?) -> Void,
               onMedia: (@Sendable (CompanionMediaFrame) -> Void)? = nil) async {
        await session.start(onEvent: onEvent, onClose: onClose, onMedia: onMedia)
    }

    /// Liveness check; throws if the mac does not answer.
    func ping() async throws {
        _ = try await session.request(.ping)
    }

    /// Courier the relay room secret to the mac and wait for its ack (so the
    /// mac holds the key to sign its parks before the phone registers V).
    func registerRoomSecret(_ secret: Data) async throws {
        let reply = try await session.request(.relayRoomSecret(secret))
        switch reply {
        case .relayRoomSecretStored:
            return
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to room-secret courier")
        }
    }

    /// Version handshake: send this build's revision/minimumPeer and evaluate the
    /// mac's reply from the phone's side. Call FIRST, before any other request.
    /// .selfMustUpgrade -> upgrade the phone app; .peerMustUpgrade -> upgrade the
    /// Mac app.
    struct HandshakeResult {
        var compatibility: CompanionProtocolVersion.Compatibility
        /// The mac says the user has opted into phone alerts; if this phone hasn't
        /// been asked for notification permission yet, it should ask.
        var wantsNotificationPermission: Bool
        /// The mac's advertised protocol revision, for feature detection (e.g.
        /// live streaming requires >= CompanionProtocolVersion.streamingRevision).
        var peerRevision: Int

        /// Whether the mac has AI available right now. A pre-13 mac omits the field
        /// (decoded here as nil -> true): it only ever paired with AI on, so
        /// "unknown" means "available" and the phone shows its chat surfaces as
        /// before. When false, the phone disables its chat surfaces with an
        /// explanation and offers only session browsing/video/keyboard.
        var aiAvailable: Bool

        /// Which alerts the phone may answer on the mac, and whether the mac can
        /// serve requests right now. nil from a pre-14 mac, read as "no alerts,
        /// not blocked".
        var macStatus: CompanionMacStatus?

        /// Whether the mac supports live session streaming.
        var supportsStreaming: Bool { peerRevision >= CompanionProtocolVersion.streamingRevision }
    }

    func handshakeVersion() async throws -> HandshakeResult {
        let reply = try await session.request(.hello(revision: CompanionProtocolVersion.current,
                                                     minimumPeer: CompanionProtocolVersion.minimumPeer))
        switch reply {
        case .hello(let revision, let minimumPeer, let wantsNotificationPermission, let aiAvailable, let macStatus):
            return HandshakeResult(
                compatibility: CompanionProtocolVersion.evaluate(peerRevision: revision,
                                                                 peerMinimumPeer: minimumPeer),
                wantsNotificationPermission: wantsNotificationPermission ?? false,
                peerRevision: revision,
                aiAvailable: aiAvailable ?? true,
                macStatus: macStatus)
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to hello")
        }
    }

    func listChatsAndSessions() async throws -> (chats: [CompanionChatListEntry],
                                                 sessions: [CompanionSessionSummary]) {
        let reply = try await session.request(.listChatsAndSessions)
        switch reply {
        case .chatsAndSessions(let chats, let sessions):
            return (chats, sessions)
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to list request")
        }
    }

    func createChat(title: String, mode: CompanionNewChatMode) async throws -> CompanionChatListEntry {
        let reply = try await session.request(.createChat(title: title, mode: mode))
        switch reply {
        case .chatCreated(let entry):
            return entry
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to create request")
        }
    }

    /// Delete a chat. No reply; the mac pushes a fresh chat list (or an
    /// error) afterwards.
    func deleteChat(chatID: String) async throws {
        try await session.send(.deleteChat(chatID: chatID))
    }

    /// Delete messages from a chat (truncate the log from a chosen message
    /// onward, so messageIDs is a suffix). Fire-and-forget, like deleteChat; the
    /// mac echoes a messagesRemoved back. Only send to a mac at
    /// messageDeletionRevision or newer.
    func deleteMessages(chatID: String, messageIDs: [UUID]) async throws {
        try await session.send(.deleteMessages(chatID: chatID, messageIDs: messageIDs))
    }

    /// Mute or unmute a chat. The mac persists the muted set and stops sending
    /// pushes for muted chats. Fire-and-forget, like deleteChat. Only send to a
    /// mac at chatMuteRevision or newer.
    func setChatMuted(chatID: String, muted: Bool) async throws {
        try await session.send(.setChatMuted(chatID: chatID, muted: muted))
    }

    /// Subscribe to a chat and return its existing history.
    func subscribe(chatID: String) async throws -> [Message] {
        let reply = try await session.request(.subscribe(chatID: chatID))
        switch reply {
        case .history(let chatID, let messages, let maxSeq):
            // Viewing a chat == reading it: advance the per-chat push watermark
            // to the chat's tip so the NSE won't re-notify these messages.
            Self.advancePushWatermark(chatID: chatID, toMaxSeq: maxSeq)
            return messages
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to subscribe request")
        }
    }

    /// Max-merge the per-chat push watermark in the App Group (shared with the
    /// NSE). The token is HMAC(roomSecret, chatID), computed the same way the
    /// mac collapses pushes, so the chatID never has to cross to the NSE.
    private static func advancePushWatermark(chatID: String, toMaxSeq maxSeq: Int64) {
        guard let roomSecret = PhoneIdentity.existingRoomSecret(),
              let backing = UserDefaultsWatermarkBacking(appGroup: PhoneIdentity.appGroup) else {
            return
        }
        let token = CompanionCollapseToken.make(roomSecret: roomSecret, chatID: chatID)
        WatermarkStore(backing: backing).advance(token: token, to: maxSeq)
    }

    // (The NSE talks messagesSince over the slim NSEMessagesSince mirror, not
    // this typed client, so there is no CompanionClient.messagesSince.)

    func unsubscribe(chatID: String) async throws {
        try await session.send(.unsubscribe(chatID: chatID))
    }

    func publish(_ message: Message, toChatID chatID: String) async throws {
        try await session.send(.publish(message: message, toChatID: chatID, partial: false))
    }

    func sendSelectSessionResponse(chatID: String,
                                   originalMessage: Message,
                                   sessionGuid: String?,
                                   terminal: Bool) async throws {
        try await session.send(.selectSessionResponse(chatID: chatID,
                                                      originalMessage: originalMessage,
                                                      sessionGuid: sessionGuid,
                                                      terminal: terminal))
    }

    /// Press a button on a modal alert showing on the mac. Fire-and-forget: the
    /// mac reports the outcome through its status (the alert goes away) or a
    /// `.modalAlertAnswerRejected` event.
    func answerModalAlert(alertID: String,
                          buttonIndex: Int,
                          suppress: Bool,
                          inputs: [String: String]) async throws {
        try await session.send(.answerModalAlert(alertID: alertID,
                                                 buttonIndex: buttonIndex,
                                                 suppress: suppress,
                                                 inputs: inputs.isEmpty ? nil : inputs))
    }

    func sendRemoteCommandDecision(chatID: String,
                                   messageUniqueID: UUID,
                                   decision: CompanionRemoteCommandDecision) async throws {
        try await session.send(.remoteCommandDecision(chatID: chatID,
                                                      messageUniqueID: messageUniqueID,
                                                      decision: decision))
    }

    func sendLinkSession(chatID: String, sessionGuid: String, terminal: Bool) async throws {
        try await session.send(.linkSession(chatID: chatID, sessionGuid: sessionGuid, terminal: terminal))
    }

    func resolveMentions(_ identifiers: [String]) async throws -> [CompanionMentionResolution] {
        let reply = try await session.request(.resolveMentions(identifiers: identifiers))
        switch reply {
        case .mentionsResolved(let resolutions):
            return resolutions
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to mention resolution")
        }
    }

    func sessionScreenInfo(guid: String) async throws -> CompanionSessionScreenInfo {
        let reply = try await session.request(.fetchSessionScreenInfo(sessionGuid: guid))
        switch reply {
        case .sessionScreenInfo(let info):
            return info
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to session info request")
        }
    }

    func sessionContent(guid: String, firstLine: Int, lineCount: Int) async throws -> CompanionSessionContent {
        let reply = try await session.request(.fetchSessionContent(sessionGuid: guid,
                                                                   firstLine: firstLine,
                                                                   lineCount: lineCount))
        switch reply {
        case .sessionContent(let content):
            return content
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to session content request")
        }
    }

    /// Fetch a scrollback tile for the live canvas, addressed by absolute line.
    func historyTile(streamID: UInt32, firstAbsLine: Int64, lineCount: Int, generationId: UInt32) async throws -> CompanionHistoryTile {
        let reply = try await session.request(.fetchHistoryTile(streamID: streamID,
                                                                firstAbsLine: firstAbsLine,
                                                                lineCount: lineCount,
                                                                generationId: generationId))
        switch reply {
        case .historyTile(let tile):
            return tile
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to history tile request")
        }
    }

    /// Begin a live video stream of a session. The mac replies with the started
    /// stream, then sends a stream config and a push stream of media frames
    /// (delivered via the onMedia handler passed to start). Streaming requires a
    /// mac at CompanionProtocolVersion.streamingRevision or newer.
    func startSessionStream(guid: String,
                            params: CompanionStreamParams) async throws -> CompanionStreamStarted {
        let reply = try await session.request(.startSessionStream(sessionGuid: guid, params: params))
        switch reply {
        case .streamStarted(let started):
            return started
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to start-stream request")
        }
    }

    /// Stop a live stream. The mac confirms with an unsolicited streamEnded.
    func stopSessionStream(streamID: UInt32) async throws {
        try await session.send(.stopSessionStream(streamID: streamID))
    }

    /// Ask the mac to emit a keyframe now (on resume, or after a decode error).
    func requestStreamKeyframe(streamID: UInt32) async throws {
        try await session.send(.requestKeyframe(streamID: streamID))
    }

    /// Flow-control feedback: the newest media PTS displayed and the decode-queue
    /// depth, so the mac can pace end-to-end.
    func sendStreamAck(streamID: UInt32, lastPTSMilliseconds: UInt64, queueDepth: Int) async throws {
        try await session.send(.streamAck(streamID: streamID,
                                          lastPTSMilliseconds: lastPTSMilliseconds,
                                          queueDepth: queueDepth))
    }

    /// Drive a live-view selection on the mac (begin/move/end at an absolute point).
    func sendSelectionGesture(streamID: UInt32,
                              phase: CompanionSelectionPhase,
                              mode: CompanionSelectionMode,
                              point: CompanionSelectionPoint) async throws {
        try await session.send(.selectionGesture(streamID: streamID, phase: phase,
                                                 mode: mode, point: point))
    }

    /// Clear the live-view selection on the mac.
    func clearSelection(streamID: UInt32) async throws {
        try await session.send(.clearSelection(streamID: streamID))
    }

    /// Translate a live-view scroll gesture into terminal mouse-wheel reports (only
    /// when the stream advertised altScreen + scrollWheelReporting). `up` reveals
    /// older content; `lines` is the notch count.
    func reportScrollWheel(streamID: UInt32, up: Bool, lines: Int) async throws {
        try await session.send(.reportScrollWheel(streamID: streamID, up: up, lines: lines))
    }

    /// Click the web page of a browser stream at an encoded-image pixel (origin at
    /// the top left). Requires a mac at `browserInputRevision`.
    func browserTap(streamID: UInt32, imagePoint: CGPoint) async throws {
        try await session.send(.browserTap(streamID: streamID, x: imagePoint.x, y: imagePoint.y))
    }

    /// Scroll the web page of a browser stream under an encoded-image pixel, moving
    /// its content by `delta` encoded-image pixels (positive is right / down).
    /// Requires a mac at `browserInputRevision`.
    func browserScroll(streamID: UInt32, imagePoint: CGPoint, delta: CGVector) async throws {
        try await session.send(.browserScroll(streamID: streamID,
                                              x: imagePoint.x,
                                              y: imagePoint.y,
                                              deltaX: delta.dx,
                                              deltaY: delta.dy))
    }

    /// Browser controls for a browser stream's page. Each requires a mac at
    /// `browserInputRevision`; the new state arrives as browserNavigationChanged.
    func browserGoBack(streamID: UInt32) async throws {
        try await session.send(.browserGoBack(streamID: streamID))
    }

    func browserGoForward(streamID: UInt32) async throws {
        try await session.send(.browserGoForward(streamID: streamID))
    }

    func browserReload(streamID: UInt32) async throws {
        try await session.send(.browserReload(streamID: streamID))
    }

    func browserStopLoading(streamID: UInt32) async throws {
        try await session.send(.browserStopLoading(streamID: streamID))
    }

    /// Load text typed in the phone's address field: a URL is opened, and anything
    /// else is searched for.
    func browserLoad(streamID: UInt32, text: String) async throws {
        try await session.send(.browserLoad(streamID: streamID, text: text))
    }

    /// Press a button on a streamed session's launch prompt. Requires a mac at
    /// `launchPromptRevision`; the result arrives as launchPromptChanged.
    func answerLaunchPrompt(streamID: UInt32, promptID: String, buttonID: String, text: String?) async throws {
        try await session.send(.answerLaunchPrompt(streamID: streamID,
                                                   promptID: promptID,
                                                   buttonID: buttonID,
                                                   text: text))
    }

    /// Select the entire terminal content.
    func selectAll(streamID: UInt32) async throws {
        try await session.send(.selectAllInStream(streamID: streamID))
    }

    /// Paste text into the session as input.
    func pasteText(sessionGuid: String, text: String) async throws {
        try await session.send(.pasteText(sessionGuid: sessionGuid, text: text))
    }

    /// Inject one key press into the session (from the phone's on-screen keyboard).
    /// The mac runs it through the session's own key mapper before writing to the
    /// task, so control/option encodings honor the profile.
    func sendKey(sessionGuid: String, event: CompanionKeyEvent) async throws {
        try await session.send(.sendKey(sessionGuid: sessionGuid, event: event))
    }

    /// Resize the session's grid to `columns` x `rows` (computed by the phone for
    /// legibility on its screen).
    func resizeSession(sessionGuid: String, columns: Int, rows: Int) async throws {
        try await session.send(.resizeSession(sessionGuid: sessionGuid, columns: columns, rows: rows))
    }

    /// Whether auto-providing this session's terminal state and visible screen to the
    /// AI is already consented for the chat the phone would send to.
    func fetchAutoProvideConsent(sessionGuid: String) async throws -> Bool {
        let reply = try await session.request(.fetchAutoProvideConsent(sessionGuid: sessionGuid))
        switch reply {
        case .autoProvideConsent(let satisfied):
            return satisfied
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to fetchAutoProvideConsent")
        }
    }

    /// Grant "provided automatically" for the given session-bound chat, so its AI
    /// turns include the terminal state and visible screen.
    func grantAutoProvideConsent(chatID: String) async throws {
        try await session.send(.grantAutoProvideConsent(chatID: chatID))
    }

    /// Copy the session's current selection; returns the selected text ("" if none).
    func copySelection(sessionGuid: String) async throws -> String {
        let reply = try await session.request(.copySelection(sessionGuid: sessionGuid))
        switch reply {
        case .selectionText(let text):
            return text
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to copySelection")
        }
    }

    func workgroupInfo(id: String) async throws -> CompanionWorkgroupInfo {
        let reply = try await session.request(.fetchWorkgroupInfo(workgroupID: id))
        switch reply {
        case .workgroupInfo(let info):
            return info
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to workgroup info request")
        }
    }

    func sessionTree() async throws -> CompanionSessionTree {
        let reply = try await session.request(.fetchSessionTree)
        switch reply {
        case .sessionTree(let tree):
            return tree
        case .error(let error):
            throw error
        default:
            throw CompanionError(code: .badRequest, message: "Unexpected reply to session tree request")
        }
    }

    /// Report this device's push capability (and credentials) to the mac.
    func sendPushStatus(authorization: CompanionPushAuthorization,
                        token: Data?,
                        relaySecret: Data?,
                        sandbox: Bool) async throws {
        try await session.send(.pushStatus(authorization: authorization,
                                           token: token,
                                           relaySecret: relaySecret,
                                           sandbox: sandbox))
    }

    /// Answer the mac's notification-permission request.
    func sendNotificationPermissionResponse(requestID: UInt64,
                                            authorization: CompanionPushAuthorization) async throws {
        try await session.send(.notificationPermissionResponse(requestID: requestID,
                                                               authorization: authorization))
    }

    /// Tell the mac this device is unpairing (sent before close()).
    func sendUnpairing() async throws {
        try await session.send(.unpairing)
    }

    func close() async {
        await session.close()
    }
}
