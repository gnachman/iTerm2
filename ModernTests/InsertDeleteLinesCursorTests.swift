//
//  InsertDeleteLinesCursorTests.swift
//  ModernTests
//
//  Insert Line (IL, CSI Pn L) and Delete Line (DL, CSI Pn M) act only when the cursor is inside
//  the scroll region, meaning between the top and bottom margins and, when left and right margins
//  are set, between those too. When they act, they move the cursor to the left margin, which is
//  the first column when no left margin is set, as xterm and kitty do. That also cancels a pending
//  wrap. When the cursor is outside the scroll region they do nothing and the cursor stays where it
//  is.
//
//  These tests feed the sequences through the real parser and check the screen and the cursor.
//

import XCTest
@testable import iTerm2SharedARC

final class InsertDeleteLinesCursorTests: XCTestCase {
    private static let width: Int32 = 10
    private static let height: Int32 = 6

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

    /// Screen rows top to bottom, with an empty cell shown as a period.
    private var rows: [String] {
        return screen.compactLineDump().components(separatedBy: "\n")
    }

    private var cursor: VT100GridCoord {
        var result = VT100GridCoordMake(-1, -1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.currentGrid.cursor
        })
        return result
    }

    private static let initialRows = ["aaaaaaaaaa",
                                      "bbbbbbbbbb",
                                      "cccccccccc",
                                      "dddddddddd",
                                      "..........",
                                      ".........."]

    /// Fills the first four rows with a, b, c and d, leaving the last two rows empty.
    private func fillRows() {
        for (i, letter) in ["a", "b", "c", "d"].enumerated() {
            feed(csi("\(i + 1);1H") + String(repeating: letter, count: Int(Self.width)))
        }
        XCTAssertEqual(rows, Self.initialRows, "precondition")
    }

    /// Asserts that the cursor is at the 0-based column `x` and row `y`.
    private func assertCursor(x: Int32,
                              y: Int32,
                              _ message: String,
                              file: StaticString = #filePath,
                              line: UInt = #line) {
        XCTAssertEqual(cursor.x, x, message, file: file, line: line)
        XCTAssertEqual(cursor.y, y, file: file, line: line)
    }

    // MARK: - Insert Line

    func testILMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;5H") + csi("L"))
        XCTAssertEqual(rows, ["aaaaaaaaaa",
                              "..........",
                              "bbbbbbbbbb",
                              "cccccccccc",
                              "dddddddddd",
                              ".........."])
        assertCursor(x: 0, y: 1, "IL should move the cursor to the first column")
    }

    func testILWithCountOfZeroMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;5H") + csi("0L"))
        XCTAssertEqual(rows[1], "..........", "one line should be inserted")
        XCTAssertEqual(rows[2], "bbbbbbbbbb")
        assertCursor(x: 0, y: 1, "IL 0 should move the cursor to the first column")
    }

    func testILWithHugeCountMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;5H") + csi("2147483639L"))
        XCTAssertEqual(rows, ["aaaaaaaaaa",
                              "..........",
                              "..........",
                              "..........",
                              "..........",
                              ".........."])
        assertCursor(x: 0, y: 1, "IL should move the cursor to the first column")
    }

    // While a wrap is pending, IL still acts on the cursor's row. Moving the cursor to the first
    // column cancels the wrap, so the next character goes in the first column of the new blank
    // line.
    func testILWithWrapPendingMovesTheCursorToTheFirstColumnOfTheInsertedLine() {
        fillRows()
        feed(csi("2;1H") + "bbbbbbbbbb")
        assertCursor(x: Self.width, y: 1, "precondition: the wrap is pending")
        feed(csi("L"))
        XCTAssertEqual(rows[1], "..........", "one line should be inserted")
        XCTAssertEqual(rows[2], "bbbbbbbbbb")
        assertCursor(x: 0, y: 1, "IL should move the cursor to the first column")
        feed("Z")
        XCTAssertEqual(rows[1], "Z.........", "the next character should go in the first column")
        XCTAssertEqual(rows[2], "bbbbbbbbbb")
    }

    // With origin mode on, cursor positions count from the top margin. IL moves the cursor to
    // the first column of the screen, which is also the left margin since none is set.
    func testILInTheScrollRegionWithOriginModeMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;4r") + csi("?6h") + csi("1;5H"))
        assertCursor(x: 4, y: 1, "precondition: the first row of the region is the second row")
        feed(csi("L"))
        XCTAssertEqual(rows, ["aaaaaaaaaa",
                              "..........",
                              "bbbbbbbbbb",
                              "cccccccccc",
                              "..........",
                              ".........."],
                       "the line pushed past the bottom margin should be lost")
        assertCursor(x: 0, y: 1, "IL should move the cursor to the first column")
    }

    // Below the bottom margin the cursor is outside the scroll region, so IL does nothing and
    // the cursor stays where it is.
    func testILBelowTheScrollRegionDoesNothing() {
        fillRows()
        feed(csi("1;3r") + csi("5;5H"))
        assertCursor(x: 4, y: 4, "precondition")
        feed(csi("L"))
        XCTAssertEqual(rows, Self.initialRows)
        assertCursor(x: 4, y: 4, "the cursor should not move")
    }

    // With left and right margins at columns 3 and 8, IL shifts only those columns and moves
    // the cursor to the left margin, as xterm does.
    func testILWithLeftAndRightMarginsMovesTheCursorToTheLeftMargin() {
        fillRows()
        feed(csi("?69h") + csi("3;8s") + csi("2;5H"))
        assertCursor(x: 4, y: 1, "precondition")
        feed(csi("L"))
        XCTAssertEqual(rows[1], "bb......bb", "only the columns between the margins should move")
        XCTAssertEqual(rows[2], "ccbbbbbbcc")
        assertCursor(x: 2, y: 1, "IL should move the cursor to the left margin")
    }

    // Right of the right margin the cursor is outside the scroll region, so IL does nothing and
    // the cursor stays where it is.
    func testILRightOfTheRightMarginDoesNothing() {
        fillRows()
        feed(csi("?69h") + csi("3;8s") + csi("2;10H"))
        assertCursor(x: 9, y: 1, "precondition")
        feed(csi("L"))
        XCTAssertEqual(rows, Self.initialRows)
        assertCursor(x: 9, y: 1, "the cursor should not move")
    }

    // MARK: - Delete Line

    func testDLMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;5H") + csi("M"))
        XCTAssertEqual(rows, ["aaaaaaaaaa",
                              "cccccccccc",
                              "dddddddddd",
                              "..........",
                              "..........",
                              ".........."])
        assertCursor(x: 0, y: 1, "DL should move the cursor to the first column")
    }

    func testDLWithCountOfZeroMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;5H") + csi("0M"))
        XCTAssertEqual(rows[1], "cccccccccc", "one line should be deleted")
        assertCursor(x: 0, y: 1, "DL 0 should move the cursor to the first column")
    }

    func testDLWithHugeCountMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;5H") + csi("2147483639M"))
        XCTAssertEqual(rows, ["aaaaaaaaaa",
                              "..........",
                              "..........",
                              "..........",
                              "..........",
                              ".........."])
        assertCursor(x: 0, y: 1, "DL should move the cursor to the first column")
    }

    // While a wrap is pending, DL still acts on the cursor's row. Moving the cursor to the first
    // column cancels the wrap, so the next character replaces the first character of the line
    // that moved up.
    func testDLWithWrapPendingMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;1H") + "bbbbbbbbbb")
        assertCursor(x: Self.width, y: 1, "precondition: the wrap is pending")
        feed(csi("M"))
        XCTAssertEqual(rows[1], "cccccccccc", "one line should be deleted")
        assertCursor(x: 0, y: 1, "DL should move the cursor to the first column")
        feed("Z")
        XCTAssertEqual(rows[1], "Zccccccccc", "the next character should go in the first column")
        XCTAssertEqual(rows[2], "dddddddddd")
    }

    func testDLInTheScrollRegionWithOriginModeMovesTheCursorToTheFirstColumn() {
        fillRows()
        feed(csi("2;4r") + csi("?6h") + csi("1;5H"))
        assertCursor(x: 4, y: 1, "precondition: the first row of the region is the second row")
        feed(csi("M"))
        XCTAssertEqual(rows, ["aaaaaaaaaa",
                              "cccccccccc",
                              "dddddddddd",
                              "..........",
                              "..........",
                              ".........."],
                       "a blank line should come in at the bottom margin")
        assertCursor(x: 0, y: 1, "DL should move the cursor to the first column")
    }

    func testDLBelowTheScrollRegionDoesNothing() {
        fillRows()
        feed(csi("1;3r") + csi("5;5H"))
        assertCursor(x: 4, y: 4, "precondition")
        feed(csi("M"))
        XCTAssertEqual(rows, Self.initialRows)
        assertCursor(x: 4, y: 4, "the cursor should not move")
    }

    func testDLWithLeftAndRightMarginsMovesTheCursorToTheLeftMargin() {
        fillRows()
        feed(csi("?69h") + csi("3;8s") + csi("2;5H"))
        assertCursor(x: 4, y: 1, "precondition")
        feed(csi("M"))
        XCTAssertEqual(rows[1], "bbccccccbb", "only the columns between the margins should move")
        XCTAssertEqual(rows[2], "ccddddddcc")
        assertCursor(x: 2, y: 1, "DL should move the cursor to the left margin")
    }

    func testDLRightOfTheRightMarginDoesNothing() {
        fillRows()
        feed(csi("?69h") + csi("3;8s") + csi("2;10H"))
        assertCursor(x: 9, y: 1, "precondition")
        feed(csi("M"))
        XCTAssertEqual(rows, Self.initialRows)
        assertCursor(x: 9, y: 1, "the cursor should not move")
    }
}
