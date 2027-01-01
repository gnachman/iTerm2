//
//  WindowTilingSizeTests.swift
//  ModernTests
//
//  When the system tiles a terminal window, the window takes the size of its tile, but no less than
//  its minimum size.
//

import XCTest
@testable import iTerm2SharedARC

final class WindowTilingSizeTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try OnscreenTestGate.skipUnlessEnabled()
        fixture = TerminalWindowTestFixture()
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        super.tearDown()
    }

    private func sizeWhenTiled(_ proposal: NSSize) -> NSSize {
        fixture.window.setValue(1, forKey: "_resizingForTilingCount")
        defer { fixture.window.setValue(0, forKey: "_resizingForTilingCount") }
        return fixture.terminal.windowWillResize(fixture.window, to: proposal)
    }

    func testTileSmallerThanMinimumIsEnlarged() throws {
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        fixture.split(session, vertically: true)
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let titleBarMinimum = NSWindow.minFrameWidth(withTitle: "", styleMask: fixture.window.styleMask)

        let narrow = sizeWhenTiled(NSSize(width: 1, height: 1020))
        XCTAssertGreaterThanOrEqual(narrow.width, max(tab.minSize().width, titleBarMinimum))
        XCTAssertEqual(narrow.height, 1020)

        let short = sizeWhenTiled(NSSize(width: 840, height: 1))
        XCTAssertEqual(short.width, 840)
        XCTAssertGreaterThanOrEqual(short.height,
                                    tab.minSize().height + fixture.terminal.windowDecorationSize().height)
    }

    func testTileIsFilledExactly() throws {
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        fixture.split(session, vertically: true)
        for extra in 0..<8 {
            let proposal = NSSize(width: 840 + CGFloat(extra), height: 510 + CGFloat(extra))
            XCTAssertEqual(sizeWhenTiled(proposal), proposal)
        }
    }
}
