//
//  CursorPositionPastRightEdgeTests.swift
//  ModernTests
//
//  Absolute horizontal positioning (CUP, HVP, CHA and HPA) with a column past the right edge of
//  the screen puts the cursor on the last column, as xterm's CursorSet does, and leaves no wrap
//  pending: the next printed character lands in the last column of the same row. Positioning the
//  cursor never makes a wrap pending. In origin mode the column counts from the left
//  margin and stops at the right margin; outside origin mode the left and right margins are
//  ignored and the column stops at the last column of the screen. These tests feed the sequences
//  through the real parser on a ten-column screen and check where the printed characters go and
//  which rows are marked as soft-wrapped.
//

import XCTest
@testable import iTerm2SharedARC

final class CursorPositionPastRightEdgeTests: XCTestCase {
    private static let width: Int32 = 10
    private static let height: Int32 = 4

    private var session = FakeSession()
    private var screen: VT100Screen!

    override func setUp() {
        super.setUp()
        session = FakeSession()
        session.configuration.unicodeVersion = 9
        session.configuration.maxScrollbackLines = 1000
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(Self.width,
                                               height: Self.height,
                                               mutableState: mutableState)
        })
        self.screen = screen
    }

    override func tearDown() {
        screen = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Feeds a string through the real parser and executes the resulting tokens.
    private func feed(_ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
    }

    private func csi(_ s: String) -> String {
        return "\u{1b}[" + s
    }

    /// The first two rows, with an empty cell shown as a period and each row followed by `+` when
    /// it is soft-wrapped onto the next row or `!` when it is not.
    private var firstTwoRows: String {
        let lines = screen.immutableState.currentGrid.compactLineDumpWithContinuationMarks()
            .components(separatedBy: "\n")
        return lines.prefix(2).joined(separator: "\n")
    }

    private var cursor: VT100GridCoord {
        var result = VT100GridCoordMake(-1, -1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.currentGrid.cursor
        })
        return result
    }

    /// Feeds `positioning`, asserts that the cursor is on the last column of the first row, then
    /// prints Z and Y and asserts that Z replaced the last column of the first row and that only
    /// Y wrapped onto the second row.
    private func assertPositionsOnLastColumn(_ positioning: String,
                                             file: StaticString = #filePath,
                                             line: UInt = #line) {
        feed(positioning)
        XCTAssertEqual(cursor.x, Self.width - 1,
                       "the cursor should be on the last column with no wrap pending",
                       file: file, line: line)
        XCTAssertEqual(cursor.y, 0, file: file, line: line)
        feed("ZY")
        XCTAssertEqual(firstTwoRows,
                       ".........Z+\n" +
                       "Y.........!",
                       "Z should land in the last column of the first row and Y should wrap",
                       file: file, line: line)
    }

    // MARK: - Past the right edge, outside origin mode

    func testCUPOneColumnPastTheRightEdge() {
        assertPositionsOnLastColumn(csi("1;11H"))
    }

    func testCUPFarPastTheRightEdge() {
        assertPositionsOnLastColumn(csi("1;999H"))
    }

    func testHVPOneColumnPastTheRightEdge() {
        assertPositionsOnLastColumn(csi("1;11f"))
    }

    func testCHAPastTheRightEdge() {
        assertPositionsOnLastColumn(csi("1;1H") + csi("999G"))
    }

    func testCHAOneColumnPastTheRightEdge() {
        assertPositionsOnLastColumn(csi("1;1H") + csi("11G"))
    }

    func testHPAPastTheRightEdge() {
        assertPositionsOnLastColumn(csi("1;1H") + csi("11`"))
    }

    // Outside origin mode the left and right margins do not limit absolute positioning, so the
    // cursor goes to the last column of the screen, past the right margin.
    func testCUPPastTheRightEdgeWithMarginsOutsideOriginMode() {
        feed(csi("?69h") + csi("3;8s") + csi("1;11H"))
        XCTAssertEqual(cursor.x, Self.width - 1,
                       "the cursor should be on the last column with no wrap pending")
        XCTAssertEqual(cursor.y, 0)
        feed("Z")
        XCTAssertEqual(firstTwoRows,
                       ".........Z!\n" +
                       "..........!")
    }

    // MARK: - Past the right edge, in origin mode

    func testCUPPastTheRightEdgeInOriginMode() {
        assertPositionsOnLastColumn(csi("?6h") + csi("1;11H"))
    }

    func testHVPPastTheRightEdgeInOriginMode() {
        assertPositionsOnLastColumn(csi("?6h") + csi("1;11f"))
    }

    func testCHAPastTheRightEdgeInOriginMode() {
        assertPositionsOnLastColumn(csi("?6h") + csi("999G"))
    }

    // In origin mode with left and right margins at columns 3 and 8, a column past the right
    // edge stops at the right margin.
    func testCUPPastTheRightEdgeInOriginModeWithMargins() {
        feed(csi("?69h") + csi("3;8s") + csi("?6h") + csi("1;99H"))
        XCTAssertEqual(cursor.x, 7, "the cursor should stop at the right margin")
        XCTAssertEqual(cursor.y, 0)
    }

    // MARK: - On the last column

    // Moving to the last column and printing there makes a wrap pending, so the next character
    // goes to the start of the next row and the first row is soft-wrapped.
    func testCUPToTheLastColumnThenPrintingWrapsOnTheNextCharacter() {
        assertPositionsOnLastColumn(csi("1;10H"))
    }

    func testCHAToTheLastColumnThenPrintingWrapsOnTheNextCharacter() {
        assertPositionsOnLastColumn(csi("1;1H") + csi("10G"))
    }
}
