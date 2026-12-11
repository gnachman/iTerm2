//
//  AppModelBrowserStreamTests.swift
//  iTerm2CompanionTests
//
//  A streamed web browser session is interactive only with a Mac at
//  browserInputRevision: the stream config marks it as a browser, and the Mac's
//  browserEditingChanged events drive the keyboard, and its
//  browserNavigationChanged events drive the browser controls.
//

import XCTest
import CompanionProtocol
@testable import iTerm2Companion

@MainActor
final class AppModelBrowserStreamTests: XCTestCase {
    private func config(streamID: UInt32, isBrowser: Bool) -> CompanionStreamConfig {
        CompanionStreamConfig(streamID: streamID, generationId: 1, codecExtradata: Data(),
                              pixelWidth: 800, pixelHeight: 600, scale: 2, columns: 0, rows: 0,
                              canResize: false, isBrowser: isBrowser)
    }

    private func model(macRevision: Int, streamID: UInt32 = 3) -> AppModel {
        let model = AppModel()
        model.testSetMacRevision(macRevision)
        model.testSetActiveStreamID(streamID)
        return model
    }

    func test_browserStreamIsInteractiveWithCurrentMac() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: true)))
        XCTAssertTrue(model.activeStreamIsBrowser)
        XCTAssertTrue(model.browserInputActive)
    }

    func test_browserStreamIsViewOnlyWithOlderMac() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision - 1)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: true)))
        XCTAssertTrue(model.activeStreamIsBrowser)
        XCTAssertFalse(model.browserInputActive)
    }

    func test_terminalStreamIsNotBrowserInput() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: false)))
        XCTAssertFalse(model.browserInputActive)
    }

    func test_editingFollowsEventsForTheActiveStreamOnly() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: true)))
        model.testHandleHostEvent(.browserEditingChanged(streamID: 3, editing: true))
        XCTAssertTrue(model.activeStreamBrowserEditing)
        // An event for a stream that is no longer being watched is ignored.
        model.testHandleHostEvent(.browserEditingChanged(streamID: 99, editing: false))
        XCTAssertTrue(model.activeStreamBrowserEditing)
        model.testHandleHostEvent(.browserEditingChanged(streamID: 3, editing: false))
        XCTAssertFalse(model.activeStreamBrowserEditing)
    }

    /// The mac reports editing before its first stream config arrives; the config
    /// must not discard it, so a field that already has focus raises the keyboard.
    func test_editingReportedBeforeConfigSurvivesIt() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision)
        model.testHandleHostEvent(.browserEditingChanged(streamID: 3, editing: true))
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: true)))
        XCTAssertTrue(model.activeStreamBrowserEditing)
        XCTAssertTrue(model.browserInputActive)
    }

    func test_streamEndClearsEditing() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: true)))
        model.testHandleHostEvent(.browserEditingChanged(streamID: 3, editing: true))
        model.testHandleHostEvent(.streamEnded(streamID: 3, reason: .sessionClosed))
        XCTAssertFalse(model.activeStreamBrowserEditing)
    }

    func test_navigationFollowsEventsForTheActiveStreamOnly() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: true)))
        XCTAssertNil(model.activeStreamBrowserNavigation)
        let state = CompanionBrowserNavigationState(url: "https://iterm2.com/", title: "iTerm2",
                                                    canGoBack: true, canGoForward: false, isLoading: false)
        model.testHandleHostEvent(.browserNavigationChanged(streamID: 3, state: state))
        XCTAssertEqual(model.activeStreamBrowserNavigation, state)
        let other = CompanionBrowserNavigationState(url: "https://example.com/", title: "",
                                                    canGoBack: false, canGoForward: false, isLoading: true)
        model.testHandleHostEvent(.browserNavigationChanged(streamID: 99, state: other))
        XCTAssertEqual(model.activeStreamBrowserNavigation, state)
    }

    func test_streamEndClearsNavigation() {
        let model = model(macRevision: CompanionProtocolVersion.browserInputRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: true)))
        let state = CompanionBrowserNavigationState(url: "https://iterm2.com/", title: "iTerm2",
                                                    canGoBack: true, canGoForward: false, isLoading: false)
        model.testHandleHostEvent(.browserNavigationChanged(streamID: 3, state: state))
        model.testHandleHostEvent(.streamEnded(streamID: 3, reason: .sessionClosed))
        XCTAssertNil(model.activeStreamBrowserNavigation)
    }

    // MARK: - Row layouts (revision 17)

    private func layout(_ absLine: Int64, _ edges: [Double]) -> CompanionRowLayout {
        CompanionRowLayout(absLine: absLine, edges: edges)
    }

    private func update(_ firstAbsLine: Int64, reset: Bool = false, rows: [CompanionRowLayout] = [],
                        cleared: [Int64] = []) -> CompanionHostMessage {
        .streamRowLayouts(streamID: 3, update: CompanionRowLayoutUpdate(firstAbsLine: firstAbsLine, lineCount: 5,
                                                                        reset: reset, rows: rows, cleared: cleared))
    }

    /// Updates carry only changes: new rows are added, cleared lines lose theirs, and lines that
    /// scrolled out of the live view keep theirs.
    func test_rowLayoutUpdatesApplyChanges() {
        let model = model(macRevision: CompanionProtocolVersion.rowLayoutRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: false)))
        model.testHandleHostEvent(update(10, reset: true, rows: [layout(11, [0, 0.5, 2]), layout(13, [0, 1.5, 2])]))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 11), [0, 0.5, 2])
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 13), [0, 1.5, 2])
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 12))

        model.testHandleHostEvent(update(12, rows: [layout(16, [0, 0.25, 2])], cleared: [13]))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 11), [0, 0.5, 2], "scrolled out, kept")
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 13))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 16), [0, 0.25, 2])

        // A reset replaces everything learned from updates.
        model.testHandleHostEvent(update(12, reset: true, rows: [layout(14, [0, 1, 2])]))
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 11))
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 16))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 14), [0, 1, 2])
    }

    func test_rowLayoutsForAnotherStreamAreIgnored() {
        let model = model(macRevision: CompanionProtocolVersion.rowLayoutRevision)
        model.testHandleHostEvent(.streamRowLayouts(streamID: 99, update: CompanionRowLayoutUpdate(
            firstAbsLine: 0, lineCount: 2, reset: true, rows: [layout(1, [0, 0.5, 2])], cleared: [])))
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 1))
    }

    /// A reflow renumbers absolute lines, so the layouts are dropped with the tiles.
    func test_newGenerationDropsRowLayouts() {
        let model = model(macRevision: CompanionProtocolVersion.rowLayoutRevision)
        model.testHandleHostEvent(.streamConfig(config(streamID: 3, isBrowser: false)))
        model.testHandleHostEvent(update(0, reset: true, rows: [layout(1, [0, 0.5, 2])]))
        var reflowed = config(streamID: 3, isBrowser: false)
        reflowed.generationId = 2
        model.testHandleHostEvent(.streamConfig(reflowed))
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 1))
    }

    /// Clearing scrollback renumbers the live lines. The mac sends their layouts again as a
    /// reset, which can arrive before the shrinking extent; the extent must not wipe them.
    func test_shrinkingExtentKeepsLiveLayoutsSentBeforeIt() {
        let model = model(macRevision: CompanionProtocolVersion.rowLayoutRevision)
        var tall = config(streamID: 3, isBrowser: false)
        tall.rows = 5
        tall.firstAbsLine = 0
        tall.totalLines = 105
        model.testHandleHostEvent(.streamConfig(tall))
        model.testHandleHostEvent(update(100, reset: true, rows: [layout(101, [0, 0.5, 2])]))
        // Cleared: the live lines are now 0..<5, and the reset with their new numbers came first.
        model.testHandleHostEvent(update(0, reset: true, rows: [layout(1, [0, 0.5, 2])]))
        model.testHandleHostEvent(.streamExtent(streamID: 3, firstAbsLine: 0, totalLines: 5))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 1), [0, 0.5, 2])
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 101))
    }

    /// A stream whose live view is lines 100..<105.
    private func modelWithLiveTop100() -> AppModel {
        let model = model(macRevision: CompanionProtocolVersion.rowLayoutRevision)
        var tall = config(streamID: 3, isBrowser: false)
        tall.rows = 5
        tall.firstAbsLine = 0
        tall.totalLines = 105
        model.testHandleHostEvent(.streamConfig(tall))
        return model
    }

    /// The canvas shows an invalidated tile until its replacement arrives, so its layouts stay.
    func test_invalidatedTileKeepsItsLayouts() {
        let model = modelWithLiveTop100()
        model.testCacheHistoryTile(firstAbsLine: 0, lineCount: 50, rowLayouts: [layout(7, [0, 0.5, 2])])
        model.invalidateHistoryTile(firstAbsLine: 0)
        XCTAssertNil(model.cachedHistoryTile(firstAbsLine: 0))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 7), [0, 0.5, 2])
    }

    /// Above the live view a tile's layouts win over the live updates, which the mac stops
    /// correcting once a line scrolls out, even when the tile says the line has none. Live lines
    /// use only the live updates.
    func test_tileLayoutsWinAboveTheLiveView() {
        let model = modelWithLiveTop100()
        model.testHandleHostEvent(update(95, reset: true, rows: [layout(96, [0, 0.5, 2]), layout(97, [0, 1.5, 2]),
                                                                 layout(101, [0, 0.25, 2])]))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 96), [0, 0.5, 2], "no tile yet")
        model.testCacheHistoryTile(firstAbsLine: 50, lineCount: 50, rowLayouts: [layout(97, [0, 0.75, 2])])
        XCTAssertNil(model.rowLayoutEdges(forAbsLine: 96))
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 97), [0, 0.75, 2])
        XCTAssertEqual(model.rowLayoutEdges(forAbsLine: 101), [0, 0.25, 2])
    }

    func test_rowLayoutUpdateNotifiesTheCanvas() {
        let model = modelWithLiveTop100()
        var calls = 0
        model.onRowLayoutsChanged = { calls += 1 }
        model.testHandleHostEvent(update(100, rows: [layout(101, [0, 0.5, 2])]))
        XCTAssertEqual(calls, 1)
        model.testHandleHostEvent(.streamRowLayouts(streamID: 99, update: CompanionRowLayoutUpdate(
            firstAbsLine: 0, lineCount: 2, reset: true, rows: [], cleared: [])))
        XCTAssertEqual(calls, 1, "another stream's update")
    }
}
