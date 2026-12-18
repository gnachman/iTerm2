//
//  SplitPaneFontSizeChangeTests.swift
//  ModernTests
//
//  Changing the font size of one pane refits the window to the tab. The other panes grow with the
//  window, and one that gained a row or column used to keep it after the font changed back, so the
//  window got bigger with every round trip. The pane whose font changed now decides the window's
//  size, as a pane that asks for a size with an escape sequence does.
//

import XCTest
@testable import iTerm2SharedARC

final class SplitPaneFontSizeChangeTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try OnscreenTestGate.skipUnlessEnabled()
        fixture = TerminalWindowTestFixture()
        var frame = fixture.window.frame
        frame.size = NSSize(width: 900, height: 650)
        fixture.window.setFrame(frame, display: true)
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        super.tearDown()
    }

    private var firstSession: PTYSession {
        guard let session = fixture.terminal.currentTab()?.sessions().first as? PTYSession else {
            it_fatalError("No session")
        }
        return session
    }

    // Grows the font, then restores it.
    private func roundTrip(_ session: PTYSession) {
        session.changeFontSizeDirection(1)
        session.changeFontSizeDirection(0)
    }

    private func assertRoundTripsKeepTheWindow(splitVertically: Bool,
                                               file: StaticString = #filePath,
                                               line: UInt = #line) {
        let changing = firstSession
        let other = fixture.split(changing, vertically: splitVertically)
        // The first round trip may fit the window to its panes, removing slack from the split.
        roundTrip(changing)
        let settledFrame = fixture.window.frame
        let settledGrid = VT100GridSize(width: other.columns, height: other.rows)

        for _ in 0..<3 {
            roundTrip(changing)
        }

        XCTAssertEqual(fixture.window.frame, settledFrame, file: file, line: line)
        XCTAssertEqual(other.columns, settledGrid.width, file: file, line: line)
        XCTAssertEqual(other.rows, settledGrid.height, file: file, line: line)
    }

    // A window as tall as it can be, with room to grow wider.
    private func makeWindowFullHeight() {
        guard let screen = fixture.window.screen else {
            it_fatalError("No screen")
        }
        let maxSize = fixture.terminal.maxWindowSize
        let visible = screen.visibleFrame
        fixture.window.setFrame(NSRect(x: visible.minX,
                                       y: visible.maxY - maxSize.height,
                                       width: 700,
                                       height: maxSize.height),
                                display: true)
    }

    // When the window can't grow taller but can grow wider, a bigger font in one pane widens the
    // window instead of taking columns from the other pane.
    private func assertBiggerFontWidensFullHeightWindow(changeLeftPane: Bool,
                                                        file: StaticString = #filePath,
                                                        line: UInt = #line) {
        makeWindowFullHeight()
        let left = firstSession
        let right = fixture.split(left, vertically: true)
        let (changing, other) = changeLeftPane ? (left, right) : (right, left)
        let widthBefore = fixture.window.frame.width
        let otherColumnsBefore = other.columns

        changing.changeFontSizeDirection(1)
        changing.changeFontSizeDirection(1)

        XCTAssertGreaterThan(fixture.window.frame.width, widthBefore, file: file, line: line)
        XCTAssertEqual(other.columns, otherColumnsBefore, file: file, line: line)
    }

    // Snapping to the active pane's cells is for the user dragging the window. A split window's
    // width is no multiple of one pane's cells, so snapping a fitted frame, as AppKit asks the
    // delegate to confirm when it trims a frame taller than the screen, took points from a pane.
    func testSizeIsNotSnappedOutsideLiveResize() {
        let left = firstSession
        _ = fixture.split(left, vertically: true)
        let frame = fixture.window.frame
        for extra in 1...8 {
            let proposal = NSSize(width: frame.width + CGFloat(extra), height: frame.height + CGFloat(extra))
            XCTAssertEqual(fixture.terminal.windowWillResize(fixture.window, to: proposal), proposal,
                           "extra \(extra)")
        }
    }

    func testBiggerFontInRightPaneWidensFullHeightWindow() {
        assertBiggerFontWidensFullHeightWindow(changeLeftPane: false)
    }

    func testBiggerFontInLeftPaneWidensFullHeightWindow() {
        assertBiggerFontWidensFullHeightWindow(changeLeftPane: true)
    }

    // Side by side, the panes share the window's height.
    func testRoundTripsWithPanesSideBySideKeepTheWindow() {
        assertRoundTripsKeepTheWindow(splitVertically: true)
    }

    // Stacked, the panes share the window's width.
    func testRoundTripsWithPanesStackedKeepTheWindow() {
        assertRoundTripsKeepTheWindow(splitVertically: false)
    }
}
