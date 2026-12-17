//
//  AndroidWireGoldenTests.swift
//  iTerm2 ModernTests
//
//  Golden fixtures that pin the Android client's wire module
//  (Companion/Android/wire) to the Swift application protocol. This test builds
//  an envelope for every CompanionClientMessage and CompanionHostMessage case,
//  plus the main Message content variants, encodes each one with the production
//  encoder (WireCoding), and compares the result with
//  Companion/Android/wire/src/test/resources/golden/messages.json. The Kotlin
//  tests decode every fixture, re-encode it, and expect the same JSON, so a
//  change on either side that alters the wire format fails one of the two suites.
//
//  JSON is compared after parsing, because key order is not stable.
//
//  To regenerate after an intentional protocol change, pass the variable through
//  xcodebuild's TEST_RUNNER_ prefix (xcodebuild strips the prefix and hands the
//  rest to the test process):
//      TEST_RUNNER_REGENERATE_ANDROID_GOLDENS=1 tools/run_tests.expect ModernTests/AndroidWireGoldenTests
//  then run the Kotlin tests: (cd Companion/Android && ./gradlew :wire:test)
//
//  When you add a case to CompanionClientMessage, CompanionHostMessage,
//  Message.Content, ClientLocal.Action, or RemoteCommand.Content, add a fixture
//  here (testFixturesCoverEveryCase fails until you do) and teach the Kotlin
//  model about it.
//

import CompanionProtocol
import Foundation
import XCTest
@testable import iTerm2SharedARC

final class AndroidWireGoldenTests: XCTestCase {
    private static var goldenURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // ModernTests
            .deletingLastPathComponent()  // repository root
            .appendingPathComponent("Companion/Android/wire/src/test/resources/golden/messages.json")
    }

    private struct Fixture {
        var name: String
        var direction: String
        var json: Any
    }

    // MARK: - Sample values

    private let uuid1 = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let uuid2 = UUID(uuidString: "A1B2C3D4-E5F6-4711-8899-AABBCCDDEEFF")!
    private let uuid3 = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!
    private let date1 = Date(timeIntervalSince1970: 1_700_000_000.25)
    private let date2 = Date(timeIntervalSince1970: 1_700_000_123)
    private let bytes = Data([0, 1, 2, 250, 251, 252, 253, 254, 255])

    private func llmMessage(_ body: LLM.Message.Body, role: LLM.Role? = .assistant) -> LLM.Message {
        LLM.Message(role: role, body: body)
    }

    private var functionCall: LLM.FunctionCall {
        LLM.FunctionCall(name: "execute_command", arguments: #"{"command":"ls"}"#, id: "call_1",
                         thoughtSignature: "sig")
    }

    private var functionCallID: LLM.Message.FunctionCallID {
        LLM.Message.FunctionCallID(callID: "call_1", itemID: "item_1")
    }

    private var fileAttachment: LLM.Message.Attachment {
        LLM.Message.Attachment(inline: false, id: "file_1",
                               type: .file(.init(name: "notes.txt", content: bytes,
                                                 mimeType: "text/plain", localPath: "/tmp/notes.txt")))
    }

    private var statusAttachment: LLM.Message.Attachment {
        LLM.Message.Attachment(inline: true, id: "status_1",
                               type: .statusUpdate(.multipart([.webSearchStarted,
                                                               .webSearchFinished("kotlin"),
                                                               .webSearchFinished(nil),
                                                               .codeInterpreterStarted,
                                                               .codeInterpreterFinished,
                                                               .reasoningSummaryUpdate("thinking")])))
    }

    private func message(_ content: Message.Content, author: Participant = .agent) -> Message {
        Message(chatID: "chat-1", author: author, content: content, sentDate: date1, uniqueID: uuid1)
    }

    private var fullMessage: Message {
        var m = Message(chatID: "chat-1", author: .user, content: .plainText("Hello “world”", context: "ctx"),
                        sentDate: date2, uniqueID: uuid2)
        m.inResponseTo = "resp-0"
        m.responseID = "resp-1"
        m.agentReasoning = "because"
        m.firstBlobRef = "blob-1"
        m.configuration = Message.Configuration(hostedWebSearchEnabled: true,
                                                vectorStoreIDs: ["vs_1", "vs_2"],
                                                model: "gpt-x",
                                                shouldThink: true,
                                                reasoningEffort: .high,
                                                serviceTier: .default)
        return m
    }

    private var watcher: WorkgroupWatcher {
        WorkgroupWatcher(watcherID: "w1", sessionGUID: "s1", workgroupID: "wg1", workgroupName: "Team",
                         roleID: "r1", roleName: "Coder", targetState: .idle, registeredAt: date1,
                         mode: .timer, condition: "done", notifyUser: true, fireDate: date2, note: "n",
                         screenReadConsented: false,
                         tmuxPane: TmuxPaneIdentity(tmuxSessionGUID: "tmux-1", pane: 3))
    }

    private var chat: Chat {
        var c = Chat(id: "chat-1", title: "Build", creationDate: date1, lastModifiedDate: date2,
                     permissions: "perm")
        c.orchestrationEnabled = true
        c.terminalSessionGuid = "term-1"
        c.browserSessionGuid = "browser-1"
        c.vectorStore = "vs"
        c.modelName = "model"
        c.modelVendor = 2
        c.blobProtocol = 1
        c.claimedScopes = ["session:abc", "wg-1"]
        c.watchers = [watcher]
        c.icon = bytes
        return c
    }

    private var minimalChat: Chat {
        Chat(id: "chat-2", title: "Plain", creationDate: date1, lastModifiedDate: date1, permissions: "")
    }

    private func explanationRequest() throws -> AIExplanationRequest {
        let located = iTermCodableLocatedString(
            iTermLocatedString(string: "error: text file busy",
                               gridCoords: GridCoordArray([VT100GridCoord(x: 0, y: 4),
                                                           VT100GridCoord(x: 1, y: 4)])))
        let locatedJSON = try JSONSerialization.jsonObject(with: WireCoding.encode(located))
        // AIExplanationRequest has no accessible memberwise initializer (its
        // userInfo box is private), so build it the way the phone receives it.
        let dict: [String: Any] = ["command": "make",
                                   "truncated": true,
                                   "originalString": locatedJSON,
                                   "question": "Why?",
                                   "subjectMatter": "build output",
                                   "url": "https://example.com/build?id=1",
                                   "context": ["sessionID": "s1", "baseOffset": 42]]
        var request = try WireCoding.decode(AIExplanationRequest.self,
                                            from: JSONSerialization.data(withJSONObject: dict))
        request.userInfo = ["key": "value"] as NSDictionary
        return request
    }

    private func explanationResponse() throws -> ExplanationResponse {
        var response = ExplanationResponse(mainResponse: "It is busy.", request: try explanationRequest())
        response.rawResponse = "<raw>"
        response.unparsed = "rest"
        response.annotations = [Annotation(line: 0, utf16OffsetInLine: 7, utf16Length: 4,
                                           note: "The file is in use", annotatedText: "text")]
        return response
    }

    private func sessionSummary(_ guid: String, browser: Bool = false) -> CompanionSessionSummary {
        CompanionSessionSummary(guid: guid, name: "zsh", subtitle: "~/src", isBrowser: browser)
    }

    private var modalAlert: CompanionModalAlert {
        CompanionModalAlert(id: "alert-1",
                            heading: "Close window?",
                            body: "A job is running.",
                            buttons: [.init(title: "OK", isCancel: false, isDestructive: true, rememberable: true),
                                      .init(title: "Cancel", isCancel: true, isDestructive: false,
                                            rememberable: false, offered: false)],
                            suppressionLabel: "Don’t ask again",
                            inputs: [.init(id: "name", label: "Name", kind: "text", value: "x"),
                                     .init(id: "count", label: nil, kind: "integer", value: "3",
                                           minimum: 1, maximum: 10)],
                            hasAccessory: true,
                            isAppModal: false,
                            sessionGuids: ["s1"],
                            suppressionDefault: true)
    }

    private var streamParams: CompanionStreamParams {
        CompanionStreamParams(supportedCodecs: [.hevc, .h264], maxFrameRate: 30, maxBitrate: 2_000_000,
                              maxMediaFrameVersion: 2)
    }

    private var rowLayout: CompanionRowLayout {
        CompanionRowLayout(absLine: 9_000_000_000, edges: [0, 0.5, 1.75, 3])
    }

    // MARK: - Fixtures

    private func makeFixtures() throws -> [Fixture] {
        var fixtures = [Fixture]()

        func add<P: CompanionMessagePayload>(_ name: String, _ direction: String, _ envelope: CompanionEnvelope<P>) throws {
            let data = try WireCoding.encode(envelope)
            fixtures.append(Fixture(name: name, direction: direction,
                                    json: try JSONSerialization.jsonObject(with: data)))
        }
        func client(_ name: String, _ payload: CompanionClientMessage, requestID: UInt64? = 7) throws {
            try add("client.\(name)", "client", ClientEnvelope(requestID: requestID, payload: payload))
        }
        func host(_ name: String, _ payload: CompanionHostMessage, requestID: UInt64? = nil) throws {
            try add("host.\(name)", "host", HostEnvelope(requestID: requestID, payload: payload))
        }
        func content(_ name: String, _ content: Message.Content, author: Participant = .agent) throws {
            try host("delivery.content.\(name)", .delivery(message: message(content, author: author),
                                                             chatID: "chat-1", partial: false))
        }

        // Client messages, in declaration order.
        try client("unsupported", .unsupported)
        try client("hello", .hello(revision: 17, minimumPeer: 11), requestID: 1)
        try client("listChatsAndSessions", .listChatsAndSessions)
        try client("createChat.orchestrator", .createChat(title: "New", mode: .orchestrator))
        try client("createChat.session", .createChat(title: "New", mode: .session(guid: "s1")))
        try client("deleteChat", .deleteChat(chatID: "chat-1"))
        try client("deleteMessages", .deleteMessages(chatID: "chat-1", messageIDs: [uuid1, uuid2]))
        try client("setChatMuted", .setChatMuted(chatID: "chat-1", muted: true))
        try client("subscribe", .subscribe(chatID: "chat-1"))
        try client("unsubscribe", .unsubscribe(chatID: "chat-1"), requestID: nil)
        try client("publish", .publish(message: fullMessage, toChatID: "chat-1", partial: false))
        try client("publish.text", .publish(message: message(.plainText("hi", context: nil), author: .user),
                                            toChatID: "chat-1", partial: true))
        try client("selectSessionResponse", .selectSessionResponse(chatID: "chat-1",
                                                                   originalMessage: fullMessage,
                                                                   sessionGuid: "s1", terminal: true))
        try client("selectSessionResponse.decline", .selectSessionResponse(chatID: "chat-1",
                                                                           originalMessage: fullMessage,
                                                                           sessionGuid: nil, terminal: false))
        try client("remoteCommandDecision", .remoteCommandDecision(chatID: "chat-1", messageUniqueID: uuid1,
                                                                   decision: .allowAlways))
        try client("linkSession", .linkSession(chatID: "chat-1", sessionGuid: "s1", terminal: true))
        try client("resolveMentions", .resolveMentions(identifiers: ["s1", "session:abc", "wg-1"]))
        try client("fetchSessionScreenInfo", .fetchSessionScreenInfo(sessionGuid: "s1"))
        try client("fetchSessionContent", .fetchSessionContent(sessionGuid: "s1", firstLine: 10, lineCount: 20))
        try client("fetchHistoryTile", .fetchHistoryTile(streamID: 4_000_000_000, firstAbsLine: 9_000_000_000,
                                                         lineCount: 64, generationId: 3))
        try client("fetchWorkgroupInfo", .fetchWorkgroupInfo(workgroupID: "wg-1"))
        try client("fetchSessionTree", .fetchSessionTree)
        try client("pushStatus", .pushStatus(authorization: .authorized, token: bytes,
                                             relaySecret: Data([9, 8, 7]), sandbox: true))
        try client("pushStatus.denied", .pushStatus(authorization: .denied, token: nil, relaySecret: nil,
                                                    sandbox: false))
        try client("notificationPermissionResponse",
                   .notificationPermissionResponse(requestID: 18_000_000_000_000_000_000,
                                                   authorization: .notDetermined))
        try client("ping", .ping)
        try client("relayRoomSecret", .relayRoomSecret(bytes))
        try client("messagesSince", .messagesSince(collapseToken: "abcdef", seq: 12, limit: 5, nonce: "n1"))
        try client("messagesSince.noNonce", .messagesSince(collapseToken: "abcdef", seq: 0, limit: 5, nonce: nil))
        try client("syncSince", .syncSince(messageSeq: 3, alertSeq: 4, limit: 50, nonce: "n2"))
        try client("unpairing", .unpairing)
        try client("startSessionStream", .startSessionStream(sessionGuid: "s1", params: streamParams))
        try client("startSessionStream.minimal",
                   .startSessionStream(sessionGuid: "s1",
                                       params: CompanionStreamParams(supportedCodecs: [.h264], maxFrameRate: 12.5,
                                                                     maxBitrate: nil)))
        try client("stopSessionStream", .stopSessionStream(streamID: 5))
        try client("requestKeyframe", .requestKeyframe(streamID: 5))
        try client("updateStreamParams", .updateStreamParams(streamID: 5, params: streamParams))
        try client("streamAck", .streamAck(streamID: 5, lastPTSMilliseconds: 123_456_789_012, queueDepth: 2))
        try client("reportScrollWheel", .reportScrollWheel(streamID: 5, up: true, lines: 3))
        try client("selectionGesture", .selectionGesture(streamID: 5, phase: .begin, mode: .smart,
                                                         point: CompanionSelectionPoint(absLine: 100, column: 7)))
        try client("clearSelection", .clearSelection(streamID: 5))
        try client("copySelection", .copySelection(sessionGuid: "s1"))
        try client("selectAllInStream", .selectAllInStream(streamID: 5))
        try client("pasteText", .pasteText(sessionGuid: "s1", text: "echo ‘hi’\n"))
        try client("sendKey.text", .sendKey(sessionGuid: "s1", event: CompanionKeyEvent(key: .text("a"))))
        try client("sendKey.special", .sendKey(sessionGuid: "s1", event: CompanionKeyEvent(
            key: .special(.pageDown),
            modifiers: CompanionKeyModifiers(control: true, shift: false, leftOption: true, rightOption: false))))
        try client("resizeSession", .resizeSession(sessionGuid: "s1", columns: 80, rows: 24))
        try client("fetchAutoProvideConsent", .fetchAutoProvideConsent(sessionGuid: "s1"))
        try client("grantAutoProvideConsent", .grantAutoProvideConsent(chatID: "chat-1"))
        try client("answerModalAlert", .answerModalAlert(alertID: "alert-1", buttonIndex: 1, suppress: true,
                                                         inputs: ["name": "Bob"]))
        try client("answerModalAlert.noInputs", .answerModalAlert(alertID: "alert-1", buttonIndex: 0,
                                                                  suppress: false))
        try client("browserTap", .browserTap(streamID: 5, x: 10.5, y: 20))
        try client("browserScroll", .browserScroll(streamID: 5, x: 1, y: 2, deltaX: -3.25, deltaY: 4))
        try client("browserGoBack", .browserGoBack(streamID: 5))
        try client("browserGoForward", .browserGoForward(streamID: 5))
        try client("browserReload", .browserReload(streamID: 5))
        try client("browserStopLoading", .browserStopLoading(streamID: 5))
        try client("browserLoad", .browserLoad(streamID: 5, text: "iterm2.com"))
        try client("answerLaunchPrompt", .answerLaunchPrompt(streamID: 5, promptID: "p1", buttonID: "b1",
                                                             text: "review this"))
        try client("answerLaunchPrompt.noText", .answerLaunchPrompt(streamID: 5, promptID: "p1", buttonID: "b2",
                                                                    text: nil))

        // Host messages, in declaration order.
        try host("unsupported", .unsupported, requestID: 3)
        try host("hello", .hello(revision: 17, minimumPeer: 11, wantsNotificationPermission: true,
                                 aiAvailable: false,
                                 macStatus: CompanionMacStatus(modalAlerts: [modalAlert], mainBlocked: true)),
                 requestID: 1)
        try host("hello.minimal", .hello(revision: 12, minimumPeer: 11, wantsNotificationPermission: nil,
                                         aiAvailable: nil, macStatus: nil), requestID: 1)
        try host("chatsAndSessions", .chatsAndSessions(
            chats: [CompanionChatListEntry(chat: chat, snippet: "Last", muted: true),
                    CompanionChatListEntry(chat: minimalChat, snippet: nil, muted: nil)],
            sessions: [sessionSummary("s1"), sessionSummary("s2", browser: true)]), requestID: 2)
        try host("chatCreated", .chatCreated(entry: CompanionChatListEntry(chat: minimalChat, snippet: nil,
                                                                          muted: false)), requestID: 2)
        try host("history", .history(chatID: "chat-1",
                                     messages: [fullMessage, message(.markdown("# Title"))],
                                     maxSeq: 77), requestID: 4)
        try host("delivery", .delivery(message: fullMessage, chatID: "chat-1", partial: true))
        try host("messagesRemoved", .messagesRemoved(chatID: "chat-1", messageIDs: [uuid1]))
        try host("typingStatus", .typingStatus(isTyping: true, participant: .agent, chatID: "chat-1"))
        try host("turnLifecycle.started", .turnLifecycle(event: .started, chatID: "chat-1"))
        try host("turnLifecycle.ended", .turnLifecycle(event: .ended, chatID: "chat-1"))
        try host("mentionsResolved", .mentionsResolved([
            CompanionMentionResolution(identifier: "s1", displayName: "zsh", sessionGuid: "s1", workgroupID: nil),
            CompanionMentionResolution(identifier: "wg-1", displayName: "Team", sessionGuid: "s2",
                                       workgroupID: "wg-1"),
            CompanionMentionResolution(identifier: "gone", displayName: nil, sessionGuid: nil, workgroupID: nil),
        ]), requestID: 5)
        try host("sessionScreenInfo", .sessionScreenInfo(CompanionSessionScreenInfo(
            guid: "s1", name: "zsh", lineCount: 1000, columns: 80, width: 642.5, lineHeight: 17, scale: 2)),
                 requestID: 6)
        try host("sessionContent", .sessionContent(CompanionSessionContent(guid: "s1", firstLine: 10,
                                                                          lineCount: 20, pngData: bytes)),
                 requestID: 6)
        try host("historyTile", .historyTile(CompanionHistoryTile(
            streamID: 4_000_000_000, generationId: 3, firstAbsLine: 9_000_000_000, lineCount: 64,
            windowFirstAbsLine: 8_999_999_000, windowLineCount: 5000, pngData: bytes, rowLayouts: [rowLayout])),
                 requestID: 6)
        try host("historyTile.noLayouts", .historyTile(CompanionHistoryTile(
            streamID: 1, generationId: 1, firstAbsLine: 0, lineCount: 0, windowFirstAbsLine: 0,
            windowLineCount: 0, pngData: Data())), requestID: 6)
        try host("workgroupInfo", .workgroupInfo(CompanionWorkgroupInfo(
            workgroupID: "wg-1", name: "Team",
            members: [CompanionWorkgroupMember(roleName: "Coder", sessionGuid: "s1", sessionName: "zsh",
                                               statusText: "busy", detailText: "compiling", state: .working),
                      CompanionWorkgroupMember(roleName: "Review", sessionGuid: nil, sessionName: nil,
                                               statusText: nil, detailText: nil, state: .unknown)])),
                 requestID: 6)
        try host("sessionTree", .sessionTree(CompanionSessionTree(windows: [
            .init(title: "Window 1", tabs: [
                .init(title: "Tab 1", panes: [
                    .init(session: sessionSummary("s1"), peers: []),
                    .init(session: sessionSummary("s2"),
                          peers: [.init(roleName: "Code Review", session: sessionSummary("s3"))]),
                ]),
            ]),
        ])), requestID: 6)
        try host("pong", .pong, requestID: 9)
        try host("relayRoomSecretStored", .relayRoomSecretStored, requestID: 9)
        try host("chatListChanged", .chatListChanged(chats: [CompanionChatListEntry(chat: chat, snippet: "s",
                                                                                   muted: nil)]))
        try host("requestNotificationPermission",
                 .requestNotificationPermission(requestID: 18_000_000_000_000_000_000))
        try host("unpaired", .unpaired)
        try host("messagesSince", .messagesSince(
            chatName: "Build",
            previews: [CompanionMessagePreview(uniqueID: uuid1, author: .agent, body: "Done"),
                       CompanionMessagePreview(uniqueID: uuid2, author: .user, body: "Thanks")],
            maxSeq: 12, truncated: true, reset: false), requestID: 10)
        try host("syncSince", .syncSince(
            items: [.message(CompanionSyncMessageItem(chatID: "chat-1", chatName: "Build", uniqueID: uuid1,
                                                      author: "agent", body: "Done", seq: 5)),
                    .alert(CompanionSyncAlertItem(alertID: uuid2, threadKey: "s1", title: "Mark Set",
                                                  body: "Bell", seq: 6)),
                    .unsupported],
            maxMessageSeq: 5, maxAlertSeq: 6, messageReset: false, alertReset: true, truncated: false),
                 requestID: 11)
        try host("error", .error(CompanionError(code: .aiUnavailable, message: "AI is off")), requestID: 12)
        try host("error.unknownChat", .error(CompanionError(code: .unknownChat, message: "No such chat")))
        try host("streamStarted", .streamStarted(CompanionStreamStarted(streamID: 5, codec: .hevc)),
                 requestID: 13)
        try host("streamConfig", .streamConfig(CompanionStreamConfig(
            streamID: 5, generationId: 2, codecExtradata: bytes, pixelWidth: 1920, pixelHeight: 1080,
            scale: 2, columns: 120, rows: 40,
            cellGeometry: CompanionCellGeometry(cellWidth: 16, cellHeight: 34.5, leftMargin: 0, topMargin: 0),
            firstAbsLine: 9_000_000_000, totalLines: 300, canResize: true, altScreen: true,
            scrollWheelReporting: true, isBrowser: true)))
        try host("streamConfig.minimal", .streamConfig(CompanionStreamConfig(
            streamID: 5, generationId: 1, codecExtradata: Data([1]), pixelWidth: 100, pixelHeight: 50,
            scale: 1.5, columns: 10, rows: 5)))
        try host("streamEnded", .streamEnded(streamID: 5, reason: .dataLimitReached))
        try host("streamExtent", .streamExtent(streamID: 5, firstAbsLine: 100, totalLines: 200))
        try host("selectionText", .selectionText(text: "selected"), requestID: 14)
        try host("selectionRange", .selectionRange(streamID: 5, range: CompanionSelectionRange(
            start: CompanionSelectionPoint(absLine: 1, column: 2),
            end: CompanionSelectionPoint(absLine: 3, column: 4))))
        try host("selectionRange.none", .selectionRange(streamID: 5, range: nil))
        try host("autoProvideConsent", .autoProvideConsent(satisfied: true), requestID: 15)
        try host("aiAvailabilityChanged", .aiAvailabilityChanged(available: false))
        try host("macStatusChanged", .macStatusChanged(status: CompanionMacStatus(
            modalAlerts: [modalAlert,
                          CompanionModalAlert(id: "alert-2", heading: "", body: "", buttons: [],
                                              suppressionLabel: nil, hasAccessory: false, isAppModal: true)],
            mainBlocked: false)))
        try host("modalAlertAnswerRejected", .modalAlertAnswerRejected(alertID: "alert-1"))
        try host("browserEditingChanged", .browserEditingChanged(streamID: 5, editing: true))
        try host("browserNavigationChanged", .browserNavigationChanged(
            streamID: 5, state: CompanionBrowserNavigationState(url: "https://iterm2.com/", title: "iTerm2",
                                                                canGoBack: true, canGoForward: false,
                                                                isLoading: true)))
        try host("launchPromptChanged", .launchPromptChanged(streamID: 5, prompt: CompanionLaunchPrompt(
            id: "p1", title: "Code Review", body: "Waiting for a prompt", textLabel: "Prompt", text: "draft",
            savedTexts: [.init(name: "Default", text: "Review the diff")],
            buttons: [.init(id: "b1", title: "Start", isDefault: true, isCancel: false),
                      .init(id: "b2", title: "Cancel", isDefault: false, isCancel: true)])))
        try host("launchPromptChanged.none", .launchPromptChanged(streamID: 5, prompt: nil))
        try host("streamRowLayouts", .streamRowLayouts(streamID: 5, update: CompanionRowLayoutUpdate(
            firstAbsLine: 100, lineCount: 40, reset: true, rows: [rowLayout], cleared: [101, 102])))

        // Message content variants, each delivered in a host .delivery.
        try content("plainText", .plainText("Hello", context: "extra"), author: .user)
        try content("plainText.noContext", .plainText("Hello", context: nil), author: .user)
        try content("markdown", .markdown("**bold** and `code`"))
        try content("explanationRequest", .explanationRequest(request: try explanationRequest()), author: .user)
        var update = ExplanationResponse.Update(final: false, messageID: uuid3)
        update.annotations = try explanationResponse().annotations
        update.mainResponse = "partial"
        try content("explanationResponse", .explanationResponse(try explanationResponse(), update,
                                                                markdown: "It is busy."))
        try content("explanationResponse.noUpdate", .explanationResponse(try explanationResponse(), nil,
                                                                         markdown: ""))
        try content("remoteCommandRequest.classic", .remoteCommandRequest(
            .classic(RemoteCommand(llmMessage: llmMessage(.functionCall(functionCall, id: functionCallID)),
                                   content: .executeCommand(.init(command: "ls -la")))),
            safe: true))
        try content("remoteCommandRequest.external", .remoteCommandRequest(
            .external(ExternalRemoteCommand(llmMessage: llmMessage(.functionCall(functionCall, id: nil)),
                                            name: "send_text", argsJSON: #"{"text":"hi"}"#,
                                            markdownDescription: "Send *hi*")),
            safe: nil))
        try content("watcherEvent", .watcherEvent(StatusUpdate(
            watcherID: "w1", workgroupID: "wg-1", workgroupName: "Team", roleID: "r1", roleName: "Coder",
            reason: .stateReached, stateReached: "idle", timestamp: date1, detail: "Coder is idle",
            pushed: true, screenLastChanged: "< 1 min ago")), author: .user)
        try content("watcherEvent.minimal", .watcherEvent(StatusUpdate(
            watcherID: "w2", workgroupID: "wg-1", workgroupName: "Team", roleID: "r1", roleName: "Coder",
            reason: .watchTimedOut, stateReached: "", timestamp: date2, detail: "Gave up")), author: .user)
        try content("remoteCommandResponse.success", .remoteCommandResponse(.success("total 0"), uuid1,
                                                                            "execute_command", functionCallID),
                    author: .user)
        try content("remoteCommandResponse.failure", .remoteCommandResponse(
            .failure(AIError("Too big", type: .requestTooLarge)), uuid2, "get_screen_contents", nil),
                    author: .user)
        try content("selectSessionRequest", .selectSessionRequest(fullMessage, terminal: true))
        let actions: [(String, ClientLocal.Action)] = [
            ("pickingSession", .pickingSession),
            ("executingCommand", .executingCommand(RemoteCommand(
                llmMessage: llmMessage(.functionCall(functionCall, id: functionCallID)),
                content: .getScreenContents(.init(lines: 25))))),
            ("notice", .notice("Heads up")),
            ("streamingChanged", .streamingChanged(.stoppedAutomatically)),
            ("offerLink", .offerLink(terminal: true, guid: "s1", name: "zsh")),
            ("offerLink.noName", .offerLink(terminal: false, guid: "b1", name: nil)),
            ("offerOrchestration", .offerOrchestration),
            ("permissions", .permissions(terminal: true, guid: "s1")),
            ("workgroupPermissionRequest", .workgroupPermissionRequest(requestID: "req-1", workgroupID: "wg-1",
                                                                       workgroupName: "Team",
                                                                       summary: "Send text")),
            ("enableOrchestrationRequest", .enableOrchestrationRequest(requestID: "req-2")),
            ("orchestrationPermissionGranted", .orchestrationPermissionGranted(scope: "session:s1", name: "zsh")),
        ]
        for (name, action) in actions {
            try content("clientLocal.\(name)", .clientLocal(ClientLocal(action: action)))
        }
        try content("renameChat", .renameChat("New title"))
        try content("append", .append(string: "chunk", uuid: uuid1))
        try content("appendAttachment", .appendAttachment(attachment: fileAttachment, uuid: uuid1))
        try content("commit", .commit(uuid1))
        try content("userCommand.stop", .userCommand(.stop), author: .user)
        try content("userCommand.workgroupPermissionResponse",
                    .userCommand(.workgroupPermissionResponse(requestID: "req-1", approved: true)), author: .user)
        try content("userCommand.enableOrchestrationResponse",
                    .userCommand(.enableOrchestrationResponse(requestID: "req-2", approved: false)), author: .user)
        try content("userCommand.revokeOrchestrationPermission",
                    .userCommand(.revokeOrchestrationPermission(scope: "wg-1")), author: .user)
        // One element: a Set's array order is not stable.
        try content("setPermissions", .setPermissions([.writeToFilesystem]), author: .user)
        try content("vectorStoreCreated", .vectorStoreCreated(id: "vs_1"))
        try content("terminalCommand", .terminalCommand(TerminalCommand(
            username: "george", hostname: "mac", directory: "/tmp", command: "false", output: "",
            exitCode: 1, url: URL(string: "file://mac/tmp")!)))
        try content("terminalCommand.aborted", .terminalCommand(TerminalCommand(
            username: nil, hostname: nil, directory: nil, command: "sleep 100", output: "^C",
            exitCode: nil, url: URL(string: "file:///tmp")!)))
        try content("multipart", .multipart([.plainText("plain"),
                                             .markdown("*md*"),
                                             .attachment(LLM.Message.Attachment(inline: true, id: "ci_1",
                                                                                type: .code("print(1)"))),
                                             .attachment(statusAttachment),
                                             .attachment(fileAttachment),
                                             .attachment(LLM.Message.Attachment(
                                                inline: false, id: "f2",
                                                type: .fileID(id: "file-abc", name: "report.pdf"))),
                                             .context("user context")],
                                            vectorStoreID: "vs_1"))
        try content("multipart.noVectorStore", .multipart([], vectorStoreID: nil))
        try content("unsupported", .unsupported)

        // Every RemoteCommand.Content case, with Swift's default arguments.
        for rc in RemoteCommand.Content.allCases {
            let payload = RemoteCommandPayload.classic(RemoteCommand(llmMessage: llmMessage(.uninitialized),
                                                                     content: rc))
            try content("remoteCommand.\(Self.discriminator(of: rc))", .remoteCommandRequest(payload, safe: false))
        }

        // LLM.Message bodies, carried by an external remote command.
        let bodies: [(String, LLM.Message)] = [
            ("uninitialized", llmMessage(.uninitialized, role: nil)),
            ("text", LLM.Message(role: .user, body: .text("hello"), reasoningContent: "r",
                                 reasoningItems: [LLM.ReasoningItem(id: "rs_1", encryptedContent: "enc",
                                                                    summary: ["one", "two"]),
                                                  LLM.ReasoningItem(id: "rs_2", encryptedContent: nil)])),
            ("functionCall.streaming", llmMessage(.functionCall(LLM.FunctionCall(), id: nil))),
            ("functionOutput", LLM.Message(role: .function,
                                           body: .functionOutput(name: "fn", output: "out", id: functionCallID))),
            ("functionOutput.noID", LLM.Message(role: .system,
                                                body: .functionOutput(name: "fn", output: "out", id: nil))),
            ("attachment", llmMessage(.attachment(fileAttachment))),
            ("multipart", llmMessage(.multipart([.text("a"), .attachment(statusAttachment),
                                                 .functionCall(functionCall, id: functionCallID)]))),
        ]
        for (name, llm) in bodies {
            try content("llmBody.\(name)", .remoteCommandRequest(
                .external(ExternalRemoteCommand(llmMessage: llm, name: "tool", argsJSON: "{}",
                                                markdownDescription: "Tool")),
                safe: nil))
        }
        return fixtures
    }

    private static func discriminator(of value: some Encodable) throws -> String {
        let object = try JSONSerialization.jsonObject(with: WireCoding.encode(value)) as! [String: Any]
        return object.keys.first!
    }

    // MARK: - Tests

    func testGoldenMessagesMatchSwift() throws {
        let fixtures = try makeFixtures()
        XCTAssertEqual(Set(fixtures.map(\.name)).count, fixtures.count, "fixture names must be unique")
        let array: [[String: Any]] = fixtures.map { ["name": $0.name, "direction": $0.direction, "json": $0.json] }
        let data = try JSONSerialization.data(withJSONObject: array,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        if ProcessInfo.processInfo.environment["REGENERATE_ANDROID_GOLDENS"] != nil {
            try FileManager.default.createDirectory(at: Self.goldenURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try (data + Data("\n".utf8)).write(to: Self.goldenURL)
            return
        }
        let existing = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.goldenURL)) as! NSArray
        let current = try JSONSerialization.jsonObject(with: data) as! NSArray
        XCTAssertEqual(existing, current,
                       "Android wire goldens are stale. Regenerate with " +
                       "TEST_RUNNER_REGENERATE_ANDROID_GOLDENS=1 tools/run_tests.expect ModernTests/AndroidWireGoldenTests")
    }

    /// Fails when a case is added to a Swift enum without a fixture.
    func testFixturesCoverEveryCase() throws {
        let fixtures = try makeFixtures()
        func payloadKeys(_ direction: String) -> Set<String> {
            Set(fixtures.filter { $0.direction == direction }.compactMap {
                (($0.json as? [String: Any])?["payload"] as? [String: Any])?.keys.first
            })
        }
        XCTAssertEqual(payloadKeys("client"), CompanionClientMessage.knownPayloadKeys)
        XCTAssertEqual(payloadKeys("host"), CompanionHostMessage.knownPayloadKeys)

        // Walk every fixture for Message objects and collect their content and
        // client-local action discriminators.
        var contentKeys = Set<String>()
        var actionKeys = Set<String>()
        var remoteCommandKeys = Set<String>()
        func walk(_ value: Any) {
            if let dict = value as? [String: Any] {
                if dict["chatID"] != nil, dict["sentDate"] != nil,
                   let content = dict["content"] as? [String: Any], let key = content.keys.first {
                    contentKeys.insert(key)
                    if key == "clientLocal",
                       let body = content[key] as? [String: Any],
                       let clientLocal = body["_0"] as? [String: Any],
                       let action = clientLocal["action"] as? [String: Any],
                       let actionKey = action.keys.first {
                        actionKeys.insert(actionKey)
                    }
                }
                if dict["llmMessage"] != nil, dict["kind"] == nil,
                   let content = dict["content"] as? [String: Any], let key = content.keys.first {
                    remoteCommandKeys.insert(key)
                }
                dict.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        fixtures.forEach { walk($0.json) }
        XCTAssertEqual(contentKeys, Message.Content.knownContentKeys)
        XCTAssertEqual(actionKeys, ClientLocal.Action.knownActionKeys)
        XCTAssertEqual(remoteCommandKeys,
                       Set(try RemoteCommand.Content.allCases.map { try Self.discriminator(of: $0) }))
    }
}
