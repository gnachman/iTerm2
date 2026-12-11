//
//  CompanionStreamMessagesTests.swift
//  iTerm2 ModernTests
//
//  Round-trip coverage for the live-stream control messages: every associated
//  value (codec lists, optional bitrate, binary codec extradata, geometry,
//  end reason) must survive encode/decode so the Mac host and iOS app agree.
//

import XCTest
@testable import iTerm2SharedARC

final class CompanionStreamMessagesTests: XCTestCase {
    private func decoder() -> JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d
    }
    private func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; return e
    }

    private func roundTripClient(_ payload: CompanionClientMessage) throws -> CompanionClientMessage {
        let data = try encoder().encode(ClientEnvelope(requestID: 1, payload: payload))
        return try decoder().decode(ClientEnvelope.self, from: data).payload
    }
    private func roundTripHost(_ payload: CompanionHostMessage) throws -> CompanionHostMessage {
        let data = try encoder().encode(HostEnvelope(requestID: nil, payload: payload))
        return try decoder().decode(HostEnvelope.self, from: data).payload
    }

    func testStartSessionStreamRoundTrip() throws {
        let params = CompanionStreamParams(supportedCodecs: [.hevc, .h264],
                                           maxFrameRate: 30,
                                           maxBitrate: 500_000)
        guard case let .startSessionStream(guid, decoded) =
                try roundTripClient(.startSessionStream(sessionGuid: "abc", params: params)) else {
            return XCTFail("expected .startSessionStream")
        }
        XCTAssertEqual(guid, "abc")
        XCTAssertEqual(decoded, params)
    }

    func testUpdateStreamParamsPreservesNilBitrate() throws {
        let params = CompanionStreamParams(supportedCodecs: [.hevc], maxFrameRate: 60, maxBitrate: nil)
        guard case let .updateStreamParams(streamID, decoded) =
                try roundTripClient(.updateStreamParams(streamID: 7, params: params)) else {
            return XCTFail("expected .updateStreamParams")
        }
        XCTAssertEqual(streamID, 7)
        XCTAssertNil(decoded.maxBitrate)
        XCTAssertEqual(decoded, params)
    }

    func testStreamAckRoundTrip() throws {
        guard case let .streamAck(streamID, pts, depth) =
                try roundTripClient(.streamAck(streamID: 3, lastPTSMilliseconds: 123456789, queueDepth: 4)) else {
            return XCTFail("expected .streamAck")
        }
        XCTAssertEqual(streamID, 3)
        XCTAssertEqual(pts, 123456789)
        XCTAssertEqual(depth, 4)
    }

    func testStreamStartedRoundTrip() throws {
        guard case let .streamStarted(started) =
                try roundTripHost(.streamStarted(CompanionStreamStarted(streamID: 9, codec: .hevc))) else {
            return XCTFail("expected .streamStarted")
        }
        XCTAssertEqual(started, CompanionStreamStarted(streamID: 9, codec: .hevc))
    }

    func testStreamConfigRoundTripPreservesExtradata() throws {
        let config = CompanionStreamConfig(streamID: 9, generationId: 2,
                                           codecExtradata: Data([0x01, 0x02, 0x03, 0xFF]),
                                           pixelWidth: 1280, pixelHeight: 720, scale: 2,
                                           columns: 120, rows: 40)
        guard case let .streamConfig(decoded) = try roundTripHost(.streamConfig(config)) else {
            return XCTFail("expected .streamConfig")
        }
        XCTAssertEqual(decoded, config)
        XCTAssertEqual(decoded.codecExtradata, Data([0x01, 0x02, 0x03, 0xFF]))
        XCTAssertNil(decoded.cellGeometry, "geometry omitted stays nil")
    }

    func testStreamConfigRoundTripWithCellGeometry() throws {
        let geometry = CompanionCellGeometry(cellWidth: 14.5, cellHeight: 30, leftMargin: 0, topMargin: 0)
        let config = CompanionStreamConfig(streamID: 9, generationId: 2,
                                           codecExtradata: Data([0xAA]),
                                           pixelWidth: 1280, pixelHeight: 720, scale: 2,
                                           columns: 120, rows: 40,
                                           cellGeometry: geometry)
        guard case let .streamConfig(decoded) = try roundTripHost(.streamConfig(config)) else {
            return XCTFail("expected .streamConfig")
        }
        XCTAssertEqual(decoded, config)
        XCTAssertEqual(decoded.cellGeometry, geometry)
    }

    func testStreamRowLayoutsRoundTrip() throws {
        let update = CompanionRowLayoutUpdate(firstAbsLine: 5, lineCount: 3, reset: true,
                                              rows: [CompanionRowLayout(absLine: 7, edges: [0, 0.75, 1.5, 3])],
                                              cleared: [6])
        guard case let .streamRowLayouts(streamID, decoded) =
                try roundTripHost(.streamRowLayouts(streamID: 4, update: update)) else {
            return XCTFail("expected .streamRowLayouts")
        }
        XCTAssertEqual(streamID, 4)
        XCTAssertEqual(decoded, update)
    }

    // A tile from a mac before revision 17 has no rowLayouts; it decodes as nil, which the phone
    // reads as "this mac reports none", not as "no line in the tile has one".
    func testHistoryTileFromOlderMacHasNoRowLayouts() throws {
        let json = #"{"streamID":1,"generationId":2,"firstAbsLine":3,"lineCount":4,"windowFirstAbsLine":0,"windowLineCount":9,"pngData":""}"#
        let tile = try JSONDecoder().decode(CompanionHistoryTile.self, from: Data(json.utf8))
        XCTAssertNil(tile.rowLayouts)
        XCTAssertEqual(tile.lineCount, 4)
    }

    // An older phone's tile type has no rowLayouts, and must still decode a new mac's tile.
    func testHistoryTileWithRowLayoutsDecodesWithoutThem() throws {
        struct OlderHistoryTile: Decodable {
            var streamID: UInt32
            var firstAbsLine: Int64
            var lineCount: Int
            var pngData: Data
        }
        let tile = CompanionHistoryTile(streamID: 1, generationId: 2, firstAbsLine: 3, lineCount: 4,
                                        windowFirstAbsLine: 0, windowLineCount: 9, pngData: Data([1]),
                                        rowLayouts: [CompanionRowLayout(absLine: 4, edges: [0, 2])])
        let data = try JSONEncoder().encode(tile)
        XCTAssertEqual(try JSONDecoder().decode(CompanionHistoryTile.self, from: data), tile)
        let older = try JSONDecoder().decode(OlderHistoryTile.self, from: data)
        XCTAssertEqual(older.firstAbsLine, 3)
        XCTAssertEqual(older.lineCount, 4)
    }

    func testStreamEndedRoundTrip() throws {
        guard case let .streamEnded(streamID, reason) =
                try roundTripHost(.streamEnded(streamID: 5, reason: .superseded)) else {
            return XCTFail("expected .streamEnded")
        }
        XCTAssertEqual(streamID, 5)
        XCTAssertEqual(reason, .superseded)
    }

    func testSelectionGestureRoundTrip() throws {
        let point = CompanionSelectionPoint(absLine: 9_000_000_000, column: 37)
        guard case let .selectionGesture(streamID, phase, mode, decoded) =
                try roundTripClient(.selectionGesture(streamID: 4, phase: .move,
                                                      mode: .word, point: point)) else {
            return XCTFail("expected .selectionGesture")
        }
        XCTAssertEqual(streamID, 4)
        XCTAssertEqual(phase, .move)
        XCTAssertEqual(mode, .word)
        XCTAssertEqual(decoded, point)
    }

    func testClearSelectionRoundTrip() throws {
        guard case let .clearSelection(streamID) =
                try roundTripClient(.clearSelection(streamID: 8)) else {
            return XCTFail("expected .clearSelection")
        }
        XCTAssertEqual(streamID, 8)
    }

    func testCopySelectionRoundTrip() throws {
        guard case let .copySelection(guid) =
                try roundTripClient(.copySelection(sessionGuid: "S-1")) else {
            return XCTFail("expected .copySelection")
        }
        XCTAssertEqual(guid, "S-1")
    }

    func testSelectionTextRoundTrip() throws {
        guard case let .selectionText(text) =
                try roundTripHost(.selectionText(text: "hello “world”")) else {
            return XCTFail("expected .selectionText")
        }
        XCTAssertEqual(text, "hello “world”")
    }

    func testSendKeyTextRoundTrip() throws {
        let event = CompanionKeyEvent(key: .text("ls -la\n"))
        guard case let .sendKey(guid, decoded) =
                try roundTripClient(.sendKey(sessionGuid: "S-1", event: event)) else {
            return XCTFail("expected .sendKey")
        }
        XCTAssertEqual(guid, "S-1")
        XCTAssertEqual(decoded, event)
        XCTAssertEqual(decoded.key, .text("ls -la\n"))
        XCTAssertTrue(decoded.modifiers.isEmpty)
    }

    func testSendKeySpecialWithModifiersRoundTrip() throws {
        let event = CompanionKeyEvent(key: .special(.left),
                                      modifiers: CompanionKeyModifiers(control: false,
                                                                       shift: true,
                                                                       leftOption: false,
                                                                       rightOption: true))
        guard case let .sendKey(guid, decoded) =
                try roundTripClient(.sendKey(sessionGuid: "S-2", event: event)) else {
            return XCTFail("expected .sendKey")
        }
        XCTAssertEqual(guid, "S-2")
        XCTAssertEqual(decoded.key, .special(.left))
        XCTAssertTrue(decoded.modifiers.rightOption)
        XCTAssertTrue(decoded.modifiers.shift)
        XCTAssertFalse(decoded.modifiers.control)
        XCTAssertFalse(decoded.modifiers.leftOption)
    }

    // A host predating firstAbsLine/totalLines omits those keys. Synthesized
    // Decodable would throw keyNotFound (dropping the config -> black view); the
    // custom decoder must fall back to 0 so the stream still configures.
    func testStreamConfigDecodesWithoutHistoryExtentKeys() throws {
        let json = """
        {"streamID":7,"generationId":1,"codecExtradata":"",
         "pixelWidth":800,"pixelHeight":500,"scale":2.0,"columns":80,"rows":25}
        """
        let config = try decoder().decode(CompanionStreamConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.streamID, 7)
        XCTAssertEqual(config.columns, 80)
        XCTAssertEqual(config.rows, 25)
        XCTAssertEqual(config.firstAbsLine, 0)
        XCTAssertEqual(config.totalLines, 0)
        XCTAssertNil(config.cellGeometry)
        // A host predating the resize feature omits canResize; it decodes as nil.
        XCTAssertNil(config.canResize)
        // A host predating alt-screen awareness omits these; they decode as false, so
        // the phone shows scrollback and never sends wheel input, exactly as before.
        XCTAssertFalse(config.altScreen)
        XCTAssertFalse(config.scrollWheelReporting)
        // A host predating browser input omits isBrowser; the phone treats the
        // stream as a terminal, exactly as before.
        XCTAssertFalse(config.isBrowser)
    }

    func testStreamConfigRoundTripsIsBrowser() throws {
        let original = CompanionStreamConfig(streamID: 7, generationId: 3, codecExtradata: Data([1, 2]),
                                             pixelWidth: 800, pixelHeight: 500, scale: 2, columns: 0, rows: 0,
                                             canResize: false, isBrowser: true)
        let decoded = try decoder().decode(CompanionStreamConfig.self, from: try encoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.isBrowser)
    }

    func testBrowserTapRoundTrip() throws {
        guard case let .browserTap(streamID, x, y) =
                try roundTripClient(.browserTap(streamID: 4, x: 10.5, y: 20.25)) else {
            return XCTFail("expected .browserTap")
        }
        XCTAssertEqual(streamID, 4)
        XCTAssertEqual(x, 10.5)
        XCTAssertEqual(y, 20.25)
    }

    func testBrowserScrollRoundTrip() throws {
        guard case let .browserScroll(streamID, x, y, deltaX, deltaY) =
                try roundTripClient(.browserScroll(streamID: 4, x: 1, y: 2, deltaX: -3.5, deltaY: 40)) else {
            return XCTFail("expected .browserScroll")
        }
        XCTAssertEqual(streamID, 4)
        XCTAssertEqual(x, 1)
        XCTAssertEqual(y, 2)
        XCTAssertEqual(deltaX, -3.5)
        XCTAssertEqual(deltaY, 40)
    }

    func testBrowserEditingChangedRoundTrip() throws {
        for editing in [true, false] {
            guard case let .browserEditingChanged(streamID, decoded) =
                    try roundTripHost(.browserEditingChanged(streamID: 9, editing: editing)) else {
                return XCTFail("expected .browserEditingChanged")
            }
            XCTAssertEqual(streamID, 9)
            XCTAssertEqual(decoded, editing)
        }
    }

    func testSessionSummaryRoundTripsIsBrowser() throws {
        let original = CompanionSessionSummary(guid: "g", name: "Docs", subtitle: "", isBrowser: true)
        let decoded = try decoder().decode(CompanionSessionSummary.self, from: try encoder().encode(original))
        XCTAssertEqual(decoded, original)
    }

    /// A Mac that predates isBrowser omits it, and the session is a terminal.
    func testSessionSummaryWithoutIsBrowserIsATerminal() throws {
        let json = #"{"guid":"g","name":"zsh","subtitle":"~"}"#
        let decoded = try decoder().decode(CompanionSessionSummary.self, from: Data(json.utf8))
        XCTAssertEqual(decoded, CompanionSessionSummary(guid: "g", name: "zsh", subtitle: "~"))
    }

    func testBrowserNavigationRequestsRoundTrip() throws {
        guard case .browserGoBack(4) = try roundTripClient(.browserGoBack(streamID: 4)) else {
            return XCTFail("expected .browserGoBack")
        }
        guard case .browserGoForward(4) = try roundTripClient(.browserGoForward(streamID: 4)) else {
            return XCTFail("expected .browserGoForward")
        }
        guard case .browserReload(4) = try roundTripClient(.browserReload(streamID: 4)) else {
            return XCTFail("expected .browserReload")
        }
        guard case .browserStopLoading(4) = try roundTripClient(.browserStopLoading(streamID: 4)) else {
            return XCTFail("expected .browserStopLoading")
        }
        guard case let .browserLoad(streamID, text) =
                try roundTripClient(.browserLoad(streamID: 4, text: "iterm2 “docs”")) else {
            return XCTFail("expected .browserLoad")
        }
        XCTAssertEqual(streamID, 4)
        XCTAssertEqual(text, "iterm2 “docs”")
    }

    func testBrowserNavigationChangedRoundTrip() throws {
        let state = CompanionBrowserNavigationState(url: "https://iterm2.com/", title: "iTerm2",
                                                    canGoBack: true, canGoForward: false, isLoading: true)
        guard case let .browserNavigationChanged(streamID, decoded) =
                try roundTripHost(.browserNavigationChanged(streamID: 9, state: state)) else {
            return XCTFail("expected .browserNavigationChanged")
        }
        XCTAssertEqual(streamID, 9)
        XCTAssertEqual(decoded, state)
    }

    /// Fields added to the navigation state later must not break an older phone,
    /// and missing ones decode as empty or false.
    func testBrowserNavigationStateDecodesLeniently() throws {
        let json = #"{"url":"https://example.com/","futureField":1}"#
        let decoded = try decoder().decode(CompanionBrowserNavigationState.self, from: Data(json.utf8))
        XCTAssertEqual(decoded, CompanionBrowserNavigationState(url: "https://example.com/", title: "",
                                                                canGoBack: false, canGoForward: false,
                                                                isLoading: false))
    }

    func testLaunchPromptChangedRoundTrip() throws {
        let prompt = CompanionLaunchPrompt(
            id: "p1",
            title: "",
            body: "",
            textLabel: "Code review prompt:",
            text: "Review “this”",
            savedTexts: [CompanionLaunchPrompt.SavedText(name: "Default", text: "Look for bugs")],
            buttons: [CompanionLaunchPrompt.Button(id: "start", title: "Start", isDefault: true, isCancel: false)])
        guard case let .launchPromptChanged(streamID, decoded) =
                try roundTripHost(.launchPromptChanged(streamID: 9, prompt: prompt)) else {
            return XCTFail("expected .launchPromptChanged")
        }
        XCTAssertEqual(streamID, 9)
        XCTAssertEqual(decoded, prompt)

        // nil means the prompt went away, and must survive the trip as nil.
        guard case let .launchPromptChanged(_, gone) =
                try roundTripHost(.launchPromptChanged(streamID: 9, prompt: nil)) else {
            return XCTFail("expected .launchPromptChanged")
        }
        XCTAssertNil(gone)
    }

    func testAnswerLaunchPromptRoundTrip() throws {
        guard case let .answerLaunchPrompt(streamID, promptID, buttonID, text) =
                try roundTripClient(.answerLaunchPrompt(streamID: 4, promptID: "p1", buttonID: "start",
                                                        text: "line one\nline two")) else {
            return XCTFail("expected .answerLaunchPrompt")
        }
        XCTAssertEqual(streamID, 4)
        XCTAssertEqual(promptID, "p1")
        XCTAssertEqual(buttonID, "start")
        XCTAssertEqual(text, "line one\nline two")

        guard case let .answerLaunchPrompt(_, _, _, noText) =
                try roundTripClient(.answerLaunchPrompt(streamID: 4, promptID: "p2", buttonID: "runAnyway",
                                                        text: nil)) else {
            return XCTFail("expected .answerLaunchPrompt")
        }
        XCTAssertNil(noText)
    }

    /// Fields added to the prompt later must not break an older phone, and
    /// missing ones decode as empty.
    func testLaunchPromptDecodesLeniently() throws {
        let json = #"{"id":"p","buttons":[{"id":"runAnyway","futureField":1}],"futureField":2}"#
        let decoded = try decoder().decode(CompanionLaunchPrompt.self, from: Data(json.utf8))
        XCTAssertEqual(decoded, CompanionLaunchPrompt(
            id: "p", title: "", body: "", textLabel: nil, text: "", savedTexts: [],
            buttons: [CompanionLaunchPrompt.Button(id: "runAnyway", title: "", isDefault: false, isCancel: false)]))
    }

    func testStreamConfigRoundTripsHistoryExtent() throws {
        let original = CompanionStreamConfig(streamID: 7, generationId: 3, codecExtradata: Data([1, 2]),
                                             pixelWidth: 800, pixelHeight: 500, scale: 2, columns: 80, rows: 25,
                                             firstAbsLine: 1234, totalLines: 5678, canResize: false)
        let data = try encoder().encode(original)
        let decoded = try decoder().decode(CompanionStreamConfig.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.canResize, false)
    }

    // The host hello carries aiAvailable (revision 13+). Both truth values must
    // survive a round trip so the phone can read the mac's real AI state.
    func testHostHelloRoundTripsAIAvailable() throws {
        for value in [true, false] {
            guard case let .hello(revision, minimumPeer, wants, aiAvailable, _) =
                    try roundTripHost(.hello(revision: 13, minimumPeer: 11,
                                             wantsNotificationPermission: true,
                                             aiAvailable: value,
                                             macStatus: nil)) else {
                return XCTFail("expected .hello")
            }
            XCTAssertEqual(revision, 13)
            XCTAssertEqual(minimumPeer, 11)
            XCTAssertEqual(wants, true)
            XCTAssertEqual(aiAvailable, value)
        }
    }

    // The unsolicited aiAvailabilityChanged event round-trips both truth values so
    // a connected phone can flip its chat surfaces live when the mac toggles AI.
    func testAIAvailabilityChangedRoundTrip() throws {
        for value in [true, false] {
            guard case let .aiAvailabilityChanged(available) =
                    try roundTripHost(.aiAvailabilityChanged(available: value)) else {
                return XCTFail("expected .aiAvailabilityChanged")
            }
            XCTAssertEqual(available, value)
        }
    }

    // A pre-13 mac omits aiAvailable (and wantsNotificationPermission). Synthesized
    // Decodable decodes an absent optional as nil rather than throwing, and the
    // phone reads nil as "AI available" (a pre-13 mac only ever paired with AI on).
    // This is the backward-compatibility contract that keeps existing users
    // unaffected.
    func testLegacyHostHelloDecodesWithoutAIAvailable() throws {
        let json = """
        {"payload":{"hello":{"revision":11,"minimumPeer":11}}}
        """
        let decoded = try decoder().decode(HostEnvelope.self, from: Data(json.utf8)).payload
        guard case let .hello(revision, minimumPeer, wants, aiAvailable, macStatus) = decoded else {
            return XCTFail("expected .hello")
        }
        XCTAssertEqual(revision, 11)
        XCTAssertEqual(minimumPeer, 11)
        XCTAssertNil(wants)
        XCTAssertNil(aiAvailable, "an absent aiAvailable decodes as nil (read as available)")
        XCTAssertNil(macStatus, "an absent macStatus decodes as nil (read as not blocked, no alerts)")
    }

    // MARK: Mac status (revision 14)

    private func sampleAlert(id: String = "A1") -> CompanionModalAlert {
        return CompanionModalAlert(
            id: id,
            heading: "Enable Command Safety Checking?",
            body: "Body text",
            buttons: [.init(title: "OK", isCancel: false, isDestructive: false, rememberable: true),
                      .init(title: "Delete", isCancel: false, isDestructive: true, rememberable: false),
                      .init(title: "Cancel", isCancel: true, isDestructive: false, rememberable: false)],
            suppressionLabel: "Remember my choice",
            hasAccessory: true,
            isAppModal: true)
    }

    // The host hello carries the mac's status so the phone knows it before it
    // sends the requests that would time out against a blocked mac.
    func testHostHelloRoundTripsMacStatus() throws {
        let status = CompanionMacStatus(modalAlerts: [sampleAlert()], mainBlocked: true)
        guard case let .hello(_, _, _, _, macStatus) =
                try roundTripHost(.hello(revision: 14, minimumPeer: 11,
                                         wantsNotificationPermission: nil,
                                         aiAvailable: true,
                                         macStatus: status)) else {
            return XCTFail("expected .hello")
        }
        XCTAssertEqual(macStatus, status)
    }

    func testMacStatusChangedRoundTrip() throws {
        for status in [CompanionMacStatus(modalAlerts: [], mainBlocked: false),
                       CompanionMacStatus(modalAlerts: [], mainBlocked: true),
                       CompanionMacStatus(modalAlerts: [sampleAlert(id: "A1"), sampleAlert(id: "A2")],
                                          mainBlocked: true)] {
            guard case let .macStatusChanged(decoded) = try roundTripHost(.macStatusChanged(status: status)) else {
                return XCTFail("expected .macStatusChanged")
            }
            XCTAssertEqual(decoded, status)
        }
    }

    func testModalAlertAnswerRejectedRoundTrip() throws {
        guard case let .modalAlertAnswerRejected(alertID) =
                try roundTripHost(.modalAlertAnswerRejected(alertID: "A1")) else {
            return XCTFail("expected .modalAlertAnswerRejected")
        }
        XCTAssertEqual(alertID, "A1")
    }

    func testAnswerModalAlertRoundTrip() throws {
        let data = try encoder().encode(ClientEnvelope(
            requestID: nil, payload: .answerModalAlert(alertID: "A1", buttonIndex: 2, suppress: true,
                                                       inputs: ["spaces": "8"])))
        guard case let .answerModalAlert(alertID, buttonIndex, suppress, inputs) =
                try decoder().decode(ClientEnvelope.self, from: data).payload else {
            return XCTFail("expected .answerModalAlert")
        }
        XCTAssertEqual(alertID, "A1")
        XCTAssertEqual(buttonIndex, 2)
        XCTAssertTrue(suppress)
        XCTAssertEqual(inputs, ["spaces": "8"])
    }

    func testSuppressionDefaultRoundTripsAndDefaultsToOff() throws {
        var alert = sampleAlert()
        alert.suppressionDefault = true
        let status = CompanionMacStatus(modalAlerts: [alert], mainBlocked: false)
        guard case let .macStatusChanged(decoded) = try roundTripHost(.macStatusChanged(status: status)) else {
            return XCTFail("expected .macStatusChanged")
        }
        XCTAssertEqual(decoded.modalAlerts.first?.suppressionDefault, true)

        let bare = try decoder().decode(CompanionMacStatus.self, from: Data(#"{"modalAlerts":[{"id":"A1"}]}"#.utf8))
        XCTAssertEqual(bare.modalAlerts.first?.suppressionDefault, false)
    }

    func testButtonNotOfferedRoundTripsAndButtonsAreOfferedByDefault() throws {
        var alert = sampleAlert()
        alert.buttons = [.init(title: "OK", isCancel: false, isDestructive: false, rememberable: false),
                         .init(title: "Password Manager", isCancel: false, isDestructive: false, rememberable: false,
                               offered: false)]
        let status = CompanionMacStatus(modalAlerts: [alert], mainBlocked: false)
        guard case let .macStatusChanged(decoded) = try roundTripHost(.macStatusChanged(status: status)) else {
            return XCTFail("expected .macStatusChanged")
        }
        XCTAssertEqual(decoded.modalAlerts.first?.buttons.map { $0.offered }, [true, false])

        let bare = try decoder().decode(CompanionMacStatus.self,
                                        from: Data(#"{"modalAlerts":[{"id":"A1","buttons":[{"title":"OK"}]}]}"#.utf8))
        XCTAssertEqual(bare.modalAlerts.first?.buttons.map { $0.offered }, [true])
    }

    func testSecretInputKindRoundTrips() throws {
        var alert = sampleAlert()
        alert.inputs = [.init(id: "password", label: "Password:", kind: CompanionModalAlert.Input.secretKind, value: "")]
        let status = CompanionMacStatus(modalAlerts: [alert], mainBlocked: true)
        guard case let .macStatusChanged(decoded) = try roundTripHost(.macStatusChanged(status: status)) else {
            return XCTFail("expected .macStatusChanged")
        }
        XCTAssertEqual(decoded.modalAlerts.first?.inputs.first?.kind, "secret")
    }

    func testModalAlertSessionGuidsRoundTripAndDefaultToNone() throws {
        var alert = sampleAlert()
        alert.sessionGuids = ["session-1"]
        let status = CompanionMacStatus(modalAlerts: [alert], mainBlocked: false)
        guard case let .macStatusChanged(decoded) = try roundTripHost(.macStatusChanged(status: status)) else {
            return XCTFail("expected .macStatusChanged")
        }
        XCTAssertEqual(decoded.modalAlerts.first?.sessionGuids, ["session-1"])

        let bare = try decoder().decode(CompanionMacStatus.self, from: Data(#"{"modalAlerts":[{"id":"A1"}]}"#.utf8))
        XCTAssertEqual(bare.modalAlerts.first?.sessionGuids, [])
    }

    // An answer to an alert that asks for nothing carries no inputs, and one
    // sent without the field at all still decodes.
    func testAnswerModalAlertWithoutInputs() throws {
        let json = """
        {"payload":{"answerModalAlert":{"alertID":"A1","buttonIndex":0,"suppress":false}}}
        """
        guard case let .answerModalAlert(_, _, _, inputs) =
                try decoder().decode(ClientEnvelope.self, from: Data(json.utf8)).payload else {
            return XCTFail("expected .answerModalAlert")
        }
        XCTAssertNil(inputs)
    }

    // The values an alert asks for travel with it, and survive a mac that sends
    // a kind this phone has not heard of.
    func testModalAlertInputsRoundTripAndTolerateUnknownFields() throws {
        var alert = sampleAlert()
        alert.inputs = [
            .init(id: "name", label: nil, kind: CompanionModalAlert.Input.textKind, value: ""),
            .init(id: "spaces", label: "Tab size in spaces:", kind: CompanionModalAlert.Input.integerKind,
                  value: "4", minimum: 0, maximum: 100),
        ]
        let status = CompanionMacStatus(modalAlerts: [alert], mainBlocked: false)
        guard case let .macStatusChanged(decoded) = try roundTripHost(.macStatusChanged(status: status)) else {
            return XCTFail("expected .macStatusChanged")
        }
        XCTAssertEqual(decoded, status)

        let json = """
        {"modalAlerts":[{"id":"A1","inputs":[{"id":"x","kind":"slider","future":1}]}]}
        """
        let future = try decoder().decode(CompanionMacStatus.self, from: Data(json.utf8))
        XCTAssertEqual(future.modalAlerts.first?.inputs,
                       [.init(id: "x", label: nil, kind: "slider", value: "")])
    }

    // A status from a future mac that drops or adds fields must still decode,
    // with safe defaults, rather than taking the whole hello down with it: an
    // alert with no flags is a plain app-modal alert, a button with no flags is
    // an ordinary button, and a status with no fields is "nothing to report".
    func testMacStatusDecodesWithMissingFields() throws {
        let json = """
        {"modalAlerts":[{"id":"A1","buttons":[{"title":"OK","futureFlag":true}],"futureField":1}]}
        """
        let status = try decoder().decode(CompanionMacStatus.self, from: Data(json.utf8))
        XCTAssertFalse(status.mainBlocked)
        XCTAssertEqual(status.modalAlerts, [CompanionModalAlert(
            id: "A1", heading: "", body: "",
            buttons: [.init(title: "OK", isCancel: false, isDestructive: false, rememberable: false)],
            suppressionLabel: nil, hasAccessory: false, isAppModal: true)])

        let empty = try decoder().decode(CompanionMacStatus.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, CompanionMacStatus(modalAlerts: [], mainBlocked: false))
    }
}
