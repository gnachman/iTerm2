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

    // MARK: - Round trips return the window to the size it had before

    private func grow(_ session: PTYSession, steps: Int) {
        for _ in 0..<steps {
            session.changeFontSizeDirection(1)
        }
    }

    private func shrink(_ session: PTYSession, steps: Int) {
        for _ in 0..<steps {
            session.changeFontSizeDirection(-1)
        }
    }

    private func grids(_ sessions: [PTYSession]) -> [String] {
        return sessions.map { "\($0.columns)x\($0.rows)" }
    }

    // Four panes side by side lost a few columns' width with every round trip, because the panes
    // that were not locked could get a point less than they needed and drop a column.
    func testRoundTripsWithFourPanesSideBySideKeepTheWindow() {
        let changing = firstSession
        let second = fixture.split(changing, vertically: true)
        let third = fixture.split(second, vertically: true)
        let fourth = fixture.split(third, vertically: true)
        let sessions = [changing, second, third, fourth]
        let originalFrame = fixture.window.frame
        let originalGrids = grids(sessions)

        for _ in 0..<4 {
            changing.changeFontSizeDirection(1)
            changing.changeFontSizeDirection(-1)
            XCTAssertEqual(fixture.window.frame, originalFrame)
            XCTAssertEqual(grids(sessions), originalGrids)
        }
    }

    // Several steps up and then the same number down, in a pane at the bottom right of a layout
    // with four columns.
    func testMultiStepRoundTripsInNestedLayoutKeepTheWindow() {
        let first = firstSession
        let second = fixture.split(first, vertically: true)
        let third = fixture.split(second, vertically: true)
        let fourth = fixture.split(third, vertically: true)
        let bottomRight = fixture.split(fourth, vertically: false)
        let sessions = [first, second, third, fourth, bottomRight]
        let originalFrame = fixture.window.frame
        let originalGrids = grids(sessions)

        for _ in 0..<3 {
            grow(bottomRight, steps: 4)
            shrink(bottomRight, steps: 4)
            XCTAssertEqual(fixture.window.frame, originalFrame)
            XCTAssertEqual(grids(sessions), originalGrids)
        }
    }

    // When the screen stops the window from growing, the pane whose font grew loses rows. It used to
    // keep losing them after the font shrank back, so the window came back hundreds of points
    // shorter.
    func testRoundTripsClippedByTheScreenKeepTheWindow() throws {
        let screen = try XCTUnwrap(fixture.window.screen)
        let visible = screen.visibleFrame
        var frame = fixture.window.frame
        frame.size.height = visible.height - 20
        frame.origin.y = visible.minY + 10
        fixture.window.setFrame(frame, display: true)

        let changing = firstSession
        let other = fixture.split(changing, vertically: true)
        let sessions = [changing, other]
        let originalFrame = fixture.window.frame
        let originalGrids = grids(sessions)

        for _ in 0..<2 {
            grow(changing, steps: 4)
            shrink(changing, steps: 4)
            XCTAssertEqual(fixture.window.frame.size, originalFrame.size)
            XCTAssertEqual(grids(sessions), originalGrids)
        }
    }

    // Switching a pane between profiles with different fonts and a status bar, as automatic profile
    // switching does, used to shrink the window with every switch.
    func testProfileSwitchRoundTripsKeepTheWindow() {
        let changing = fixture.split(firstSession, vertically: true)
        let sessions = [firstSession, changing]
        let originalFont = iTermProfilePreferences.string(forKey: KEY_NORMAL_FONT, inProfile: changing.profile) ?? "Monaco 12"
        let originalStatusBar = iTermProfilePreferences.bool(forKey: KEY_SHOW_STATUS_BAR, inProfile: changing.profile)
        // The other profile differs in font and in whether it shows a status bar.
        let switchToOther = {
            changing.setSessionSpecificProfileValues([KEY_NORMAL_FONT: "Courier 16",
                                                      KEY_SHOW_STATUS_BAR: !originalStatusBar])
        }
        let switchBack = {
            changing.setSessionSpecificProfileValues([KEY_NORMAL_FONT: originalFont,
                                                      KEY_SHOW_STATUS_BAR: originalStatusBar])
        }
        let originalFrame = fixture.window.frame
        let originalGrids = grids(sessions)

        for _ in 0..<5 {
            switchToOther()
            switchBack()
            XCTAssertEqual(fixture.window.frame, originalFrame)
            XCTAssertEqual(grids(sessions), originalGrids)
        }
    }

    // Moving a pane can turn panes side by side into stacked ones without changing the panes or the
    // window's size. A layout remembered for one shape must not be restored into the other.
    func testSignatureRecordsTheShapeOfTheSplitTree() throws {
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        fixture.split(firstSession, vertically: true)
        let root = try XCTUnwrap(tab.rootView as? NSSplitView)
        let sideBySide = tab.fontChangeLayoutSignature

        root.isVertical = false
        let stacked = tab.fontChangeLayoutSignature
        root.isVertical = true

        XCTAssertNotEqual(stacked, sideBySide)
    }

    // A status bar takes space from its pane's grid, so a layout remembered without one must not
    // be restored for a profile that has one but the same font.
    func testSignatureRecordsStatusBars() throws {
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let changing = fixture.split(firstSession, vertically: true)
        let hasStatusBar = iTermProfilePreferences.bool(forKey: KEY_SHOW_STATUS_BAR, inProfile: changing.profile)
        let before = tab.fontChangeLayoutSignature

        changing.setSessionSpecificProfileValues([KEY_SHOW_STATUS_BAR: !hasStatusBar])

        XCTAssertNotEqual(tab.fontChangeLayoutSignature, before)
    }
}
