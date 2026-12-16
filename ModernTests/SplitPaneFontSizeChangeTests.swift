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

    // Side by side, the panes share the window's height.
    func testRoundTripsWithPanesSideBySideKeepTheWindow() {
        assertRoundTripsKeepTheWindow(splitVertically: true)
    }

    // Stacked, the panes share the window's width.
    func testRoundTripsWithPanesStackedKeepTheWindow() {
        assertRoundTripsKeepTheWindow(splitVertically: false)
    }
}
