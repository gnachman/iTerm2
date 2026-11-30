//
//  EraseWithPendingWrapTests.swift
//  ModernTests
//
//  After a character is printed in the last column, the next printed character wraps to the next
//  line; until then the wrap is pending, and iTerm2 holds the cursor one position past the right
//  edge. xterm keeps its cursor on the last column with a separate flag. Its Erase in Line (EL,
//  CSI K) and Erase in Display (ED, CSI J) act from the last column and clear the pending wrap,
//  so the next printed character lands in the last column instead of on the next line:
//
//  - EL 0 and ED 0 erase from the last column to the end and always clear the wrap, even when
//    protected cells are honored.
//  - EL 1, EL 2, ED 1 and ED 2 clear the wrap whenever they erase a cell. When protected cells are
//    honored and every cell in the range is protected, nothing is erased and the wrap stays
//    pending.
//  - ED 3 erases only the scrollback and leaves the wrap pending.
//
//  These tests feed the sequences through the real parser and check the screen and where the next
//  character goes.
//

import XCTest
@testable import iTerm2SharedARC

final class EraseWithPendingWrapTests: XCTestCase {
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

    /// Prints `chunks`, which together must be ten columns wide, starting at the first column of
    /// `row` (0-based), so that a wrap is pending at the end of that row. Each chunk is fed and
    /// executed separately, so that a protection change in one chunk is in effect when the parser
    /// converts the characters of the next.
    private func fillRow(_ row: Int32, with chunks: [String] = ["abcdefghij"]) {
        feed(csi("\(row + 1);1H"))
        for chunk in chunks {
            feed(chunk)
        }
        XCTAssertEqual(cursor.x, Self.width, "precondition: the wrap is pending")
        XCTAssertEqual(cursor.y, row, "precondition")
    }

    /// Asserts that `row` (0-based) reads `expected` and that the cursor is on its last column,
    /// then prints Z and asserts that Z replaced the last column of that row rather than wrapping
    /// to the next row, and that the next row reads `nextRow`.
    private func assertWrapCancelled(row: Int32,
                                     expected: String,
                                     nextRow: String = "..........",
                                     file: StaticString = #filePath,
                                     line: UInt = #line) {
        let r = Int(row)
        XCTAssertEqual(rows[r], expected, "row after the erase", file: file, line: line)
        XCTAssertEqual(cursor.x, Self.width - 1, "the wrap should be cancelled", file: file, line: line)
        XCTAssertEqual(cursor.y, row, file: file, line: line)
        feed("Z")
        XCTAssertEqual(rows[r], String(expected.dropLast()) + "Z",
                       "the next character should land in the last column", file: file, line: line)
        XCTAssertEqual(rows[r + 1], nextRow, "nothing should wrap to the next row", file: file, line: line)
    }

    /// Asserts that the first row still reads `expected`, that the wrap is still pending, and
    /// that the next printed character goes to the start of the second row.
    private func assertWrapStillPending(_ expected: String,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        XCTAssertEqual(rows[0], expected, file: file, line: line)
        XCTAssertEqual(cursor.x, Self.width, "the wrap should still be pending", file: file, line: line)
        feed("Z")
        XCTAssertEqual(rows[0], expected, file: file, line: line)
        XCTAssertEqual(rows[1], "Z.........", file: file, line: line)
    }

    // MARK: - Erase in Line

    func testEL0WithWrapPendingErasesTheLastColumn() {
        fillRow(0)
        feed(csi("K"))
        assertWrapCancelled(row: 0, expected: "abcdefghi.")
    }

    func testEL0WithExplicitParameterAndWrapPendingErasesTheLastColumn() {
        fillRow(0)
        feed(csi("0K"))
        assertWrapCancelled(row: 0, expected: "abcdefghi.")
    }

    func testEL1WithWrapPendingErasesTheWholeLineAndCancelsTheWrap() {
        fillRow(0)
        feed(csi("1K"))
        assertWrapCancelled(row: 0, expected: "..........")
    }

    func testEL2WithWrapPendingErasesTheWholeLineAndCancelsTheWrap() {
        fillRow(0)
        feed(csi("2K"))
        assertWrapCancelled(row: 0, expected: "..........")
    }

    // MARK: - Erase in Display

    func testED0WithWrapPendingErasesTheLastColumnAndBelow() {
        feed(csi("3;1H") + "xyz")
        fillRow(0)
        feed(csi("J"))
        assertWrapCancelled(row: 0, expected: "abcdefghi.")
        XCTAssertEqual(rows[2], "..........", "the rows below should be erased")
    }

    func testED1WithWrapPendingErasesAboveAndCancelsTheWrap() {
        feed(csi("1;1H") + "xyz" + csi("3;1H") + "uvw")
        fillRow(1)
        feed(csi("1J"))
        XCTAssertEqual(rows[0], "..........", "the row above should be erased")
        assertWrapCancelled(row: 1, expected: "..........", nextRow: "uvw.......")
    }

    // xterm treats ED 1 from the last cell of the screen as ED 2.
    func testED1WithWrapPendingAtTheBottomRightErasesTheScreenAndCancelsTheWrap() {
        feed(csi("1;1H") + "xyz")
        fillRow(Self.height - 1)
        feed(csi("1J"))
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[Int(Self.height) - 1], "..........")
        XCTAssertEqual(cursor.x, Self.width - 1, "the wrap should be cancelled")
        XCTAssertEqual(cursor.y, Self.height - 1)
        feed("Z")
        XCTAssertEqual(rows[Int(Self.height) - 1], ".........Z",
                       "the next character should land in the last column without scrolling")
        XCTAssertEqual(rows[Int(Self.height) - 2], "..........")
    }

    func testED2WithWrapPendingErasesTheScreenAndCancelsTheWrap() {
        feed(csi("3;1H") + "xyz")
        fillRow(0)
        feed(csi("2J"))
        XCTAssertEqual(rows[2], "..........")
        assertWrapCancelled(row: 0, expected: "..........")
    }

    // ED 3 erases only the scrollback, and xterm leaves the wrap pending.
    func testED3WithWrapPendingKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("3J"))
        assertWrapStillPending("abcdefghij")
    }

    // MARK: - Selective Erase in Display and erases that honor protection

    func testDECSED0WithWrapPendingErasesTheLastColumn() {
        fillRow(0)
        feed(csi("?J"))
        assertWrapCancelled(row: 0, expected: "abcdefghi.")
    }

    // DECSCA puts the screen in DEC protected mode whatever its parameter, so DECSED 2 erases
    // through the path that honors protection. None of these characters is protected, so all of
    // them are erased to spaces and the wrap is cleared.
    func testDECSED2InDECProtectedModeWithWrapPendingCancelsTheWrap() {
        fillRow(0, with: [csi("0\"q"), "abcdefghij"])
        feed(csi("?2J"))
        assertWrapCancelled(row: 0, expected: "          ", nextRow: "          ")
    }

    // When every cell DECSED 1 would erase is protected, nothing is erased and the wrap stays
    // pending. The characters are not ASCII so that they take the general printing path, which
    // applies the protection attribute. The line dump shows each of them as a question mark.
    func testDECSED1WithWrapPendingAndEveryCellProtectedKeepsTheWrapPending() {
        fillRow(0, with: [csi("1\"q"), "\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}\u{e9}", csi("0\"q")])
        feed(csi("?1J"))
        assertWrapStillPending("??????????")
    }

    // MARK: - Erase in Line in ISO protected mode

    // ESC V followed by ESC W puts the screen in ISO protected mode without protecting anything,
    // so EL 0 erases through the path that honors protection. EL 0 erases the last column to a
    // space and clears the wrap.
    func testEL0InISOProtectedModeWithWrapPendingErasesTheLastColumn() {
        fillRow(0, with: ["abcdefghi", "\u{1b}V", "\u{1b}W", "j"])
        feed(csi("K"))
        assertWrapCancelled(row: 0, expected: "abcdefghi ")
    }
}
