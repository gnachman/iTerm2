//
//  CompanionEnvelopeForwardCompatTests.swift
//  iTerm2 ModernTests
//
//  Forward compatibility: a message type a build does not recognize (sent by a
//  newer peer) must NOT fail the whole envelope decode. Swift's synthesized enum
//  Codable throws on an unknown case, so CompanionEnvelope decodes an unknown
//  payload into `.unsupported` while preserving the requestID, letting the
//  receiver reply with a correlated error instead of dropping the frame.
//

import XCTest
@testable import iTerm2SharedARC

final class CompanionEnvelopeForwardCompatTests: XCTestCase {
    private func decoder() -> JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d
    }
    private func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; return e
    }

    func testUnknownClientMessageDecodesToUnsupportedKeepingRequestID() throws {
        // A payload case this build doesn't have (a future phone's message type).
        let json = #"{"requestID":42,"payload":{"someFutureMessage":{"x":1}}}"#.data(using: .utf8)!
        let env = try decoder().decode(ClientEnvelope.self, from: json)
        XCTAssertEqual(env.requestID, 42, "requestID must survive so the host can reply with an error")
        guard case .unsupported = env.payload else {
            return XCTFail("an unknown message type must decode to .unsupported")
        }
    }

    func testUnknownHostMessageDecodesToUnsupported() throws {
        let json = #"{"payload":{"brandNewEvent":{}}}"#.data(using: .utf8)!
        let env = try decoder().decode(HostEnvelope.self, from: json)
        XCTAssertNil(env.requestID)
        guard case .unsupported = env.payload else {
            return XCTFail("an unknown host message must decode to .unsupported")
        }
    }

    func testKnownMessageStillRoundTrips() throws {
        // The lenient decode must not weaken decoding of recognized messages.
        let original = ClientEnvelope(requestID: 7,
                                      payload: .hello(revision: 3, minimumPeer: 2))
        let data = try encoder().encode(original)
        let decoded = try decoder().decode(ClientEnvelope.self, from: data)
        XCTAssertEqual(decoded.requestID, 7)
        guard case let .hello(revision, minimumPeer) = decoded.payload else {
            return XCTFail("expected .hello, got \(decoded.payload)")
        }
        XCTAssertEqual(revision, 3)
        XCTAssertEqual(minimumPeer, 2)
    }

    func testMalformedBodyOfKnownCaseThrowsRatherThanUnsupported() throws {
        // The regression this guards: an older build receiving a KNOWN case whose
        // body it can't decode (here .history with a bad Message in the array, as
        // from a newer Mac with a new content variant) must THROW so the read loop
        // drops-and-logs the frame and the request times out - NOT collapse the
        // whole reply to .unsupported, which would fail the entire chat open.
        let json = #"{"requestID":3,"payload":{"history":{"chatID":"c","messages":[{"not":"a real message"}],"maxSeq":5}}}"#
            .data(using: .utf8)!
        XCTAssertThrowsError(try decoder().decode(HostEnvelope.self, from: json)) { error in
            XCTAssertTrue(error is DecodingError, "a known case with a bad body must surface a DecodingError, got \(error)")
        }
    }

    func testKnownNoArgumentCaseDecodes() throws {
        // A no-associated-value case (encoded as {"pong":{}}) must decode to the
        // real case, not .unsupported - guards against a forgotten knownPayloadKeys
        // entry for argument-free cases.
        let json = #"{"requestID":1,"payload":{"pong":{}}}"#.data(using: .utf8)!
        let env = try decoder().decode(HostEnvelope.self, from: json)
        guard case .pong = env.payload else {
            return XCTFail("expected .pong, got \(env.payload)")
        }
    }

    func testExplicitUnsupportedRoundTrips() throws {
        // A peer that literally sends .unsupported must decode back to it (the
        // discriminator "unsupported" is a known key).
        let data = try encoder().encode(HostEnvelope(requestID: 9, payload: .unsupported))
        let decoded = try decoder().decode(HostEnvelope.self, from: data)
        XCTAssertEqual(decoded.requestID, 9)
        guard case .unsupported = decoded.payload else {
            return XCTFail("expected .unsupported, got \(decoded.payload)")
        }
    }

    func testFramedTurnLifecycleWithUnknownEventPreservesFrame() throws {
        // A turnLifecycle whose event value a newer peer added must decode into the
        // REAL case with event .unknownFuture - not throw (which, for a KNOWN
        // discriminator, propagates a DecodingError and drops the whole frame per
        // testMalformedBodyOfKnownCaseThrowsRatherThanUnsupported) and not collapse
        // to .unsupported. Guards TurnEvent.init(from:) staying lenient at the wire
        // level: reverting it to throw-on-unknown fails HERE.
        let json = #"{"payload":{"turnLifecycle":{"event":"pausedInFuture","chatID":"c"}}}"#.data(using: .utf8)!
        let env = try decoder().decode(HostEnvelope.self, from: json)
        guard case let .turnLifecycle(event, chatID) = env.payload else {
            return XCTFail("expected .turnLifecycle, got \(env.payload)")
        }
        XCTAssertEqual(event, .unknownFuture)
        XCTAssertEqual(chatID, "c")
    }

    // MARK: knownPayloadKeys exhaustiveness
    //
    // The envelope decoder maps any discriminator NOT in knownPayloadKeys to
    // .unsupported. If a case were added but its key omitted from the set, this
    // same build would drop the real (legit) payload as "unsupported". These
    // tests are the only mechanism that fails when a case is added without
    // updating the set: clientKey/hostKey are EXHAUSTIVE switches (a new case
    // breaks the build there), the representative arrays drive them, and the set
    // of representative keys is asserted EQUAL to knownPayloadKeys.

    private static let sampleMessage = Message(
        chatID: "c", author: .agent, content: .markdown("x"),
        sentDate: Date(timeIntervalSince1970: 0),
        uniqueID: UUID(uuidString: "550E8400-E29B-41D4-A716-446655440000")!)

    // CompanionError lives in CompanionProtocol, which this target can't link, so
    // build the .error representative by decoding rather than naming the type.
    private static let sampleErrorMessage: CompanionHostMessage = {
        // A single unlabeled associated value encodes under "_0".
        let json = #"{"payload":{"error":{"_0":{"code":"internalError","message":"x"}}}}"#.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        // swiftlint:disable:next force_try
        return (try! decoder.decode(HostEnvelope.self, from: json)).payload
    }()

    private func discriminator<T: Encodable>(_ value: T) throws -> String {
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder().encode(value)) as? [String: Any])
        XCTAssertEqual(obj.count, 1, "a synthesized enum value encodes under exactly one key")
        return try XCTUnwrap(obj.keys.first)
    }

    /// One representative value per CompanionClientMessage case.
    private static let clientReps: [CompanionClientMessage] = [
        .unsupported,
        .hello(revision: 1, minimumPeer: 1),
        .listChatsAndSessions,
        .createChat(title: "t", mode: .orchestrator),
        .deleteChat(chatID: "c"),
        .setChatMuted(chatID: "c", muted: true),
        .subscribe(chatID: "c"),
        .unsubscribe(chatID: "c"),
        .publish(message: sampleMessage, toChatID: "c", partial: false),
        .deleteMessages(chatID: "c", messageIDs: []),
        .selectSessionResponse(chatID: "c", originalMessage: sampleMessage, sessionGuid: nil, terminal: false),
        .remoteCommandDecision(chatID: "c", messageUniqueID: UUID(), decision: .allowOnce),
        .linkSession(chatID: "c", sessionGuid: "s", terminal: false),
        .resolveMentions(identifiers: []),
        .fetchSessionScreenInfo(sessionGuid: "s"),
        .fetchSessionContent(sessionGuid: "s", firstLine: 0, lineCount: 1),
        .fetchHistoryTile(streamID: 1, firstAbsLine: 2, lineCount: 3, generationId: 4),
        .fetchWorkgroupInfo(workgroupID: "w"),
        .fetchSessionTree,
        .pushStatus(authorization: .authorized, token: nil, relaySecret: nil, sandbox: false),
        .notificationPermissionResponse(requestID: 1, authorization: .authorized),
        .ping,
        .relayRoomSecret(Data()),
        .messagesSince(collapseToken: "t", seq: 0, limit: 1, nonce: nil),
        .syncSince(messageSeq: 0, alertSeq: 0, limit: 1, nonce: nil),
        .unpairing,
        .startSessionStream(sessionGuid: "s",
                            params: CompanionStreamParams(supportedCodecs: [.hevc],
                                                          maxFrameRate: 30,
                                                          maxBitrate: 500_000)),
        .stopSessionStream(streamID: 1),
        .requestKeyframe(streamID: 1),
        .updateStreamParams(streamID: 1,
                            params: CompanionStreamParams(supportedCodecs: [.hevc, .h264],
                                                          maxFrameRate: 60,
                                                          maxBitrate: nil)),
        .streamAck(streamID: 1, lastPTSMilliseconds: 0, queueDepth: 0),
        .reportScrollWheel(streamID: 1, up: true, lines: 3),
        .selectionGesture(streamID: 1, phase: .begin, mode: .character,
                          point: CompanionSelectionPoint(absLine: 0, column: 0)),
        .clearSelection(streamID: 1),
        .copySelection(sessionGuid: "g"),
        .selectAllInStream(streamID: 1),
        .pasteText(sessionGuid: "g", text: "x"),
        .sendKey(sessionGuid: "g", event: CompanionKeyEvent(key: .text("x"))),
        .resizeSession(sessionGuid: "g", columns: 80, rows: 24),
        .fetchAutoProvideConsent(sessionGuid: "g"),
        .grantAutoProvideConsent(chatID: "c"),
        .answerModalAlert(alertID: "a", buttonIndex: 0, suppress: false),
        .browserTap(streamID: 1, x: 2, y: 3),
        .browserScroll(streamID: 1, x: 2, y: 3, deltaX: 4, deltaY: 5),
        .browserGoBack(streamID: 1),
        .browserGoForward(streamID: 1),
        .browserReload(streamID: 1),
        .browserStopLoading(streamID: 1),
        .browserLoad(streamID: 1, text: "t"),
        .answerLaunchPrompt(streamID: 1, promptID: "p", buttonID: "b", text: nil),
    ]

    /// EXHAUSTIVE: a new case breaks the build here. When it does, add a branch,
    /// a `clientReps` entry, and a `knownPayloadKeys` entry (the tests enforce the
    /// last two match).
    private func clientKey(_ m: CompanionClientMessage) -> String {
        switch m {
        case .unsupported: return "unsupported"
        case .hello: return "hello"
        case .listChatsAndSessions: return "listChatsAndSessions"
        case .createChat: return "createChat"
        case .deleteChat: return "deleteChat"
        case .setChatMuted: return "setChatMuted"
        case .subscribe: return "subscribe"
        case .unsubscribe: return "unsubscribe"
        case .publish: return "publish"
        case .deleteMessages: return "deleteMessages"
        case .selectSessionResponse: return "selectSessionResponse"
        case .remoteCommandDecision: return "remoteCommandDecision"
        case .linkSession: return "linkSession"
        case .resolveMentions: return "resolveMentions"
        case .fetchSessionScreenInfo: return "fetchSessionScreenInfo"
        case .fetchSessionContent: return "fetchSessionContent"
        case .fetchHistoryTile: return "fetchHistoryTile"
        case .fetchWorkgroupInfo: return "fetchWorkgroupInfo"
        case .fetchSessionTree: return "fetchSessionTree"
        case .pushStatus: return "pushStatus"
        case .notificationPermissionResponse: return "notificationPermissionResponse"
        case .ping: return "ping"
        case .relayRoomSecret: return "relayRoomSecret"
        case .messagesSince: return "messagesSince"
        case .syncSince: return "syncSince"
        case .unpairing: return "unpairing"
        case .startSessionStream: return "startSessionStream"
        case .stopSessionStream: return "stopSessionStream"
        case .requestKeyframe: return "requestKeyframe"
        case .updateStreamParams: return "updateStreamParams"
        case .streamAck: return "streamAck"
        case .reportScrollWheel: return "reportScrollWheel"
        case .selectionGesture: return "selectionGesture"
        case .clearSelection: return "clearSelection"
        case .copySelection: return "copySelection"
        case .selectAllInStream: return "selectAllInStream"
        case .pasteText: return "pasteText"
        case .sendKey: return "sendKey"
        case .resizeSession: return "resizeSession"
        case .fetchAutoProvideConsent: return "fetchAutoProvideConsent"
        case .grantAutoProvideConsent: return "grantAutoProvideConsent"
        case .answerModalAlert: return "answerModalAlert"
        case .browserTap: return "browserTap"
        case .browserScroll: return "browserScroll"
        case .browserGoBack: return "browserGoBack"
        case .browserGoForward: return "browserGoForward"
        case .browserReload: return "browserReload"
        case .browserStopLoading: return "browserStopLoading"
        case .browserLoad: return "browserLoad"
        case .answerLaunchPrompt: return "answerLaunchPrompt"
        }
    }

    private static let hostReps: [CompanionHostMessage] = [
        .unsupported,
        .hello(revision: 1, minimumPeer: 1, wantsNotificationPermission: false, aiAvailable: true,
               macStatus: nil),
        .chatsAndSessions(chats: [], sessions: []),
        .chatCreated(entry: CompanionChatListEntry(chat: Chat(title: "t", permissions: ""), snippet: nil)),
        .history(chatID: "c", messages: [], maxSeq: 0),
        .delivery(message: sampleMessage, chatID: "c", partial: false),
        .messagesRemoved(chatID: "c", messageIDs: []),
        .typingStatus(isTyping: true, participant: .agent, chatID: "c"),
        .mentionsResolved([]),
        .sessionScreenInfo(CompanionSessionScreenInfo(guid: "s", name: "n", lineCount: 0, columns: 0,
                                                      width: 0, lineHeight: 0, scale: 1)),
        .sessionContent(CompanionSessionContent(guid: "s", firstLine: 0, lineCount: 0, pngData: Data())),
        .historyTile(CompanionHistoryTile(streamID: 1, generationId: 2, firstAbsLine: 3, lineCount: 4,
                                          windowFirstAbsLine: 3, windowLineCount: 10, pngData: Data())),
        .streamExtent(streamID: 1, firstAbsLine: 2, totalLines: 3),
        .workgroupInfo(CompanionWorkgroupInfo(workgroupID: "w", name: "n", members: [])),
        .sessionTree(CompanionSessionTree(windows: [])),
        .pong,
        .relayRoomSecretStored,
        .chatListChanged(chats: []),
        .requestNotificationPermission(requestID: 1),
        .unpaired,
        .messagesSince(chatName: "", previews: [], maxSeq: 0, truncated: false, reset: false),
        syncSinceRep,
        sampleErrorMessage,
        .streamStarted(CompanionStreamStarted(streamID: 1, codec: .hevc)),
        .streamConfig(CompanionStreamConfig(streamID: 1, generationId: 0, codecExtradata: Data(),
                                            pixelWidth: 100, pixelHeight: 50, scale: 2,
                                            columns: 80, rows: 25)),
        .streamEnded(streamID: 1, reason: .stoppedByClient),
        .selectionText(text: "x"),
        .selectionRange(streamID: 1, range: CompanionSelectionRange(
            start: CompanionSelectionPoint(absLine: 0, column: 0),
            end: CompanionSelectionPoint(absLine: 1, column: 2))),
        .autoProvideConsent(satisfied: true),
        .turnLifecycle(event: .started, chatID: "c"),
        .aiAvailabilityChanged(available: false),
        .macStatusChanged(status: CompanionMacStatus(modalAlerts: [], mainBlocked: false)),
        .modalAlertAnswerRejected(alertID: "a"),
        .browserEditingChanged(streamID: 1, editing: true),
        .browserNavigationChanged(streamID: 1,
                                  state: CompanionBrowserNavigationState(url: "u", title: "t", canGoBack: true,
                                                                         canGoForward: false, isLoading: false)),
        .launchPromptChanged(streamID: 1, prompt: nil),
        .streamRowLayouts(streamID: 1,
                          update: CompanionRowLayoutUpdate(firstAbsLine: 10, lineCount: 2, reset: false,
                                                           rows: [CompanionRowLayout(absLine: 11, edges: [0, 0.5, 2])],
                                                           cleared: [12])),
    ]

    /// The .syncSince representative is built by DECODING rather than a literal, so
    /// this test target need not link the CompanionProtocol package that now owns
    /// CompanionSyncItem: the empty [CompanionSyncItem] is instantiated inside
    /// iTerm2SharedARC's decoder, not in this object file.
    private static let syncSinceRep: CompanionHostMessage = {
        let json = #"{"syncSince":{"items":[],"maxMessageSeq":0,"maxAlertSeq":0,"messageReset":false,"alertReset":false,"truncated":false}}"#
        return try! JSONDecoder().decode(CompanionHostMessage.self, from: Data(json.utf8))
    }()

    /// EXHAUSTIVE: see clientKey.
    private func hostKey(_ m: CompanionHostMessage) -> String {
        switch m {
        case .unsupported: return "unsupported"
        case .hello: return "hello"
        case .chatsAndSessions: return "chatsAndSessions"
        case .chatCreated: return "chatCreated"
        case .history: return "history"
        case .delivery: return "delivery"
        case .messagesRemoved: return "messagesRemoved"
        case .typingStatus: return "typingStatus"
        case .mentionsResolved: return "mentionsResolved"
        case .sessionScreenInfo: return "sessionScreenInfo"
        case .sessionContent: return "sessionContent"
        case .historyTile: return "historyTile"
        case .streamExtent: return "streamExtent"
        case .workgroupInfo: return "workgroupInfo"
        case .sessionTree: return "sessionTree"
        case .pong: return "pong"
        case .relayRoomSecretStored: return "relayRoomSecretStored"
        case .chatListChanged: return "chatListChanged"
        case .requestNotificationPermission: return "requestNotificationPermission"
        case .unpaired: return "unpaired"
        case .messagesSince: return "messagesSince"
        case .syncSince: return "syncSince"
        case .error: return "error"
        case .streamStarted: return "streamStarted"
        case .streamConfig: return "streamConfig"
        case .streamEnded: return "streamEnded"
        case .selectionText: return "selectionText"
        case .selectionRange: return "selectionRange"
        case .autoProvideConsent: return "autoProvideConsent"
        case .turnLifecycle: return "turnLifecycle"
        case .aiAvailabilityChanged: return "aiAvailabilityChanged"
        case .macStatusChanged: return "macStatusChanged"
        case .modalAlertAnswerRejected: return "modalAlertAnswerRejected"
        case .browserEditingChanged: return "browserEditingChanged"
        case .browserNavigationChanged: return "browserNavigationChanged"
        case .launchPromptChanged: return "launchPromptChanged"
        case .streamRowLayouts: return "streamRowLayouts"
        }
    }

    func testClientKnownPayloadKeysMatchEveryCase() throws {
        for rep in Self.clientReps {
            // The encoded wire key must equal the declared (switch) key...
            XCTAssertEqual(try discriminator(rep), clientKey(rep))
            // ...and every case must be in knownPayloadKeys (else it would decode
            // to .unsupported on this same build).
            XCTAssertTrue(CompanionClientMessage.knownPayloadKeys.contains(clientKey(rep)),
                          "\(clientKey(rep)) missing from CompanionClientMessage.knownPayloadKeys")
        }
        XCTAssertEqual(Set(Self.clientReps.map { clientKey($0) }),
                       CompanionClientMessage.knownPayloadKeys,
                       "representatives and knownPayloadKeys must match exactly")
    }

    func testHostKnownPayloadKeysMatchEveryCase() throws {
        for rep in Self.hostReps {
            XCTAssertEqual(try discriminator(rep), hostKey(rep))
            XCTAssertTrue(CompanionHostMessage.knownPayloadKeys.contains(hostKey(rep)),
                          "\(hostKey(rep)) missing from CompanionHostMessage.knownPayloadKeys")
        }
        XCTAssertEqual(Set(Self.hostReps.map { hostKey($0) }),
                       CompanionHostMessage.knownPayloadKeys,
                       "representatives and knownPayloadKeys must match exactly")
    }
}
