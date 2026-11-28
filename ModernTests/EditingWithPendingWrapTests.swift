//
//  EditingWithPendingWrapTests.swift
//  ModernTests
//
//  After a character is printed in the last column, the next printed character wraps to the next
//  line; until then the wrap is pending, and iTerm2 holds the cursor one position past the right
//  edge. xterm keeps its cursor on the last column with a separate flag, and its DCH (CSI P), ICH
//  (CSI @) and ECH (CSI X) act on the last column and cancel the pending wrap, so the next printed
//  character lands in the last column instead of on the next line. DCH and ICH do nothing when
//  the cursor is outside the left and right margins; ECH has no margin check. These tests feed
//  the sequences through the real parser and check the screen and where the next character goes.
//

import XCTest
@testable import iTerm2SharedARC

final class EditingWithPendingWrapTests: XCTestCase {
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

    /// Prints ten letters on the first row, filling it, so that a wrap is pending.
    private func fillFirstRow() {
        feed(csi("1;1H") + "abcdefghij")
        XCTAssertEqual(rows[0], "abcdefghij", "precondition")
        XCTAssertEqual(cursor.x, Self.width, "precondition: the wrap is pending")
        XCTAssertEqual(cursor.y, 0, "precondition")
    }

    /// Asserts that the first row is `expected` and that the cursor is on the last column of the
    /// first row, then prints Z and asserts that it replaced the last column of the first row
    /// rather than wrapping to the second row.
    private func assertEditedLastColumn(_ expected: String,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        XCTAssertEqual(rows[0], expected, "row after the edit", file: file, line: line)
        XCTAssertEqual(cursor.x, Self.width - 1, "the wrap should be cancelled", file: file, line: line)
        XCTAssertEqual(cursor.y, 0, file: file, line: line)
        feed("Z")
        XCTAssertEqual(rows[0], String(expected.dropLast()) + "Z",
                       "the next character should land in the last column", file: file, line: line)
        XCTAssertEqual(rows[1], "..........", "nothing should wrap to the next row", file: file, line: line)
    }

    // MARK: - Wrap pending at the right edge, no margins

    func testDCHWithWrapPendingDeletesTheLastColumn() {
        fillFirstRow()
        feed(csi("P"))
        assertEditedLastColumn("abcdefghi.")
    }

    func testDCHWithLargeCountAndWrapPendingDeletesOnlyTheLastColumn() {
        fillFirstRow()
        feed(csi("3P"))
        assertEditedLastColumn("abcdefghi.")
    }

    func testECHWithWrapPendingErasesTheLastColumn() {
        fillFirstRow()
        feed(csi("X"))
        assertEditedLastColumn("abcdefghi.")
    }

    func testECHWithLargeCountAndWrapPendingErasesOnlyTheLastColumn() {
        fillFirstRow()
        feed(csi("3X"))
        assertEditedLastColumn("abcdefghi.")
    }

    func testICHWithWrapPendingInsertsAtTheLastColumn() {
        fillFirstRow()
        feed(csi("@"))
        assertEditedLastColumn("abcdefghi.")
    }

    // MARK: - Left and right margins, the right margin on the last column

    /// Sets left and right margins at columns 3 and 10 (1-based) and fills the first row from
    /// column 1, so that the wrap is pending at the right margin, which is the last column.
    private func fillFirstRowWithRightMarginOnLastColumn() {
        feed(csi("?69h") + csi("3;10s"))
        fillFirstRow()
    }

    func testDCHWithWrapPendingAtRightMarginOnLastColumn() {
        fillFirstRowWithRightMarginOnLastColumn()
        feed(csi("P"))
        assertEditedLastColumn("abcdefghi.")
    }

    func testECHWithWrapPendingAtRightMarginOnLastColumn() {
        fillFirstRowWithRightMarginOnLastColumn()
        feed(csi("X"))
        assertEditedLastColumn("abcdefghi.")
    }

    func testICHWithWrapPendingAtRightMarginOnLastColumn() {
        fillFirstRowWithRightMarginOnLastColumn()
        feed(csi("@"))
        assertEditedLastColumn("abcdefghi.")
    }

    // MARK: - Wrap pending at the right edge, outside the left and right margins

    /// Prints six letters, sets left and right margins at columns 1 and 5 (1-based), moves to
    /// column 7, which is outside them, and prints to the right edge, so that the wrap is pending in the last
    /// column, outside the margins.
    private func fillFirstRowOutsideMargins() {
        feed(csi("1;1H") + "abcdef" + csi("?69h") + csi("1;5s") + csi("1;7H") + "ghij")
        XCTAssertEqual(rows[0], "abcdefghij", "precondition")
        XCTAssertEqual(cursor.x, Self.width, "precondition: the wrap is pending")
    }

    // DCH does nothing outside the margins and the wrap stays pending, so the next character
    // wraps to the next row.
    func testDCHWithWrapPendingOutsideMarginsDoesNothing() {
        fillFirstRowOutsideMargins()
        feed(csi("P"))
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(cursor.x, Self.width)
        feed("Z")
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "Z.........")
    }

    func testICHWithWrapPendingOutsideMarginsDoesNothing() {
        fillFirstRowOutsideMargins()
        feed(csi("@"))
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(cursor.x, Self.width)
        feed("Z")
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "Z.........")
    }

    // ECH has no margin check: it erases the last column and cancels the wrap.
    func testECHWithWrapPendingOutsideMarginsErasesTheLastColumn() {
        fillFirstRowOutsideMargins()
        feed(csi("X"))
        assertEditedLastColumn("abcdefghi.")
    }

    // MARK: - Ordinary cases, with no wrap pending

    func testDCHInsideTheLine() {
        fillFirstRow()
        feed(csi("1;3H") + csi("P"))
        XCTAssertEqual(rows[0], "abdefghij.")
        XCTAssertEqual(cursor.x, 2)
    }

    func testECHInsideTheLine() {
        fillFirstRow()
        feed(csi("1;3H") + csi("X"))
        XCTAssertEqual(rows[0], "ab.defghij")
        XCTAssertEqual(cursor.x, 2)
    }

    func testICHInsideTheLine() {
        fillFirstRow()
        feed(csi("1;3H") + csi("@"))
        XCTAssertEqual(rows[0], "ab.cdefghi")
        XCTAssertEqual(cursor.x, 2)
    }

    // With the cursor moved onto the last column and no wrap pending, DCH deletes the last column
    // and the next character lands there.
    func testDCHOnTheLastColumnWithoutWrapPending() {
        fillFirstRow()
        feed(csi("1;10H") + csi("P"))
        assertEditedLastColumn("abcdefghi.")
    }
}
