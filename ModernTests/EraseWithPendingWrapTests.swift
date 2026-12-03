//
//  EraseWithPendingWrapTests.swift
//  ModernTests
//
//  After a character is printed in the last column, the next printed character wraps to the next
//  line; until then the wrap is pending, and iTerm2 holds the cursor one position past the right
//  edge. Erase in Line (EL, CSI K), Erase in Display (ED, CSI J), Selective Erase in Display
//  (DECSED, CSI ? J) and Selective Erase in Line (DECSEL, CSI ? K) never clear a pending wrap, as
//  in kitty: after any of them, the next printed character goes to the start of the next line.
//  These tests cover every mode of EL, ED, DECSED and DECSEL.
//
//  - EL 0 and DECSEL 0 erase nothing while a wrap is pending, so the last column keeps its
//    character. GNU grep sends SGR 0 and EL 0 right after a colored match, and when the match
//    ends in the last column, erasing the last column would remove the match's final character.
//  - EL 1, EL 2, DECSEL 1, DECSEL 2, ED 1 and ED 2 erase the whole cursor row, and the ED forms
//    erase the rows above or the whole screen as well.
//  - ED 0 and DECSED 0 erase every row below the cursor's row and nothing on it, as in kitty, so
//    the last column keeps its character. On the last row they erase nothing.
//  - ED 3 erases only the scrollback.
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

    /// Asserts that `row` (0-based) reads `expected` after the erase and that the wrap is still
    /// pending on that row, then prints Z and asserts that `row` is unchanged and that the row
    /// below it reads `nextRowAfterZ`, which holds Z in its first column.
    private func assertWrapStillPending(_ expected: String,
                                        row: Int32 = 0,
                                        nextRowAfterZ: String = "Z.........",
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        let r = Int(row)
        XCTAssertEqual(rows[r], expected, "row after the erase", file: file, line: line)
        XCTAssertEqual(cursor.x, Self.width, "the wrap should still be pending", file: file, line: line)
        XCTAssertEqual(cursor.y, row, file: file, line: line)
        feed("Z")
        XCTAssertEqual(rows[r], expected, "printing should not change the erased row", file: file, line: line)
        XCTAssertEqual(rows[r + 1], nextRowAfterZ,
                       "the next character should go to the start of the next row", file: file, line: line)
    }

    // MARK: - Erase in Line

    func testEL0WithWrapPendingErasesNothingAndKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("K"))
        assertWrapStillPending("abcdefghij")
    }

    func testEL0WithExplicitParameterAndWrapPendingErasesNothingAndKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("0K"))
        assertWrapStillPending("abcdefghij")
    }

    func testEL1WithWrapPendingErasesTheWholeLineAndKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("1K"))
        assertWrapStillPending("..........")
    }

    func testEL2WithWrapPendingErasesTheWholeLineAndKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("2K"))
        assertWrapStillPending("..........")
    }

    // This is what `printf '%*s\n' "$COLUMNS" foo | grep --color=always foo` sends: GNU grep
    // wraps the match in SGR 01;31 and EL 0, then SGR 0 and EL 0, and the terminal driver turns
    // the newline into a carriage return and a line feed. The match ends in the last column, so
    // the second EL 0 arrives with a wrap pending and must not erase the final "o".
    func testGrepColoredMatchEndingInTheLastColumnKeepsItsLastCharacter() {
        fillRow(0, with: ["       ", csi("01;31m") + csi("K") + "foo"])
        feed(csi("m") + csi("K"))
        XCTAssertEqual(rows[0], "       foo", "the match should be intact after SGR 0 and EL 0")
        XCTAssertEqual(cursor.x, Self.width, "the wrap should still be pending")
        XCTAssertEqual(cursor.y, 0)
        feed("\r\nbar")
        XCTAssertEqual(rows[0], "       foo")
        XCTAssertEqual(rows[1], "bar.......", "the next line should start at the first column")
        XCTAssertEqual(rows[2], "..........")
    }

    // MARK: - Erase in Display

    // While a wrap is pending, the cursor is past the end of its row, so ED 0 erases every row
    // below and nothing on the cursor's row, and the wrap stays pending.
    func testED0WithWrapPendingErasesOnlyTheRowsBelowAndKeepsTheWrapPending() {
        feed(csi("3;1H") + "xyz")
        fillRow(0)
        feed(csi("J"))
        XCTAssertEqual(rows[2], "..........", "the rows below should be erased")
        assertWrapStillPending("abcdefghij")
    }

    func testED0WithExplicitParameterAndWrapPendingErasesOnlyTheRowsBelow() {
        feed(csi("3;1H") + "xyz")
        fillRow(0)
        feed(csi("0J"))
        XCTAssertEqual(rows[2], "..........", "the rows below should be erased")
        assertWrapStillPending("abcdefghij")
    }

    // On the last row there is no row below, so ED 0 erases nothing at all. The wrap stays
    // pending, so Z scrolls the screen up by one row and lands at the start of the new bottom row.
    func testED0WithWrapPendingOnTheLastRowErasesNothing() {
        feed(csi("1;1H") + "xyz")
        fillRow(Self.height - 1)
        feed(csi("J"))
        XCTAssertEqual(rows[0], "xyz.......", "the rows above should be left alone")
        XCTAssertEqual(rows[Int(Self.height) - 1], "abcdefghij", "the cursor's row should be left alone")
        XCTAssertEqual(cursor.x, Self.width, "the wrap should still be pending")
        XCTAssertEqual(cursor.y, Self.height - 1)
        feed("Z")
        XCTAssertEqual(rows[Int(Self.height) - 2], "abcdefghij")
        XCTAssertEqual(rows[Int(Self.height) - 1], "Z.........",
                       "the next character should go to the start of a new bottom row")
    }

    // Without a pending wrap, ED 0 from the last column erases that column and every row below.
    func testED0FromTheLastColumnWithoutAPendingWrapErasesTheLastColumn() {
        feed(csi("3;1H") + "xyz")
        fillRow(0)
        feed(csi("1;10H"))
        XCTAssertEqual(cursor.x, Self.width - 1, "precondition: no wrap is pending")
        feed(csi("J"))
        XCTAssertEqual(rows[0], "abcdefghi.")
        XCTAssertEqual(rows[2], "..........", "the rows below should be erased")
        XCTAssertEqual(cursor.x, Self.width - 1, "the cursor should not move")
        XCTAssertEqual(cursor.y, 0)
    }

    // ESC V followed by ESC W puts the screen in ISO protected mode without protecting anything,
    // so ED 0 erases through the path that honors protection. As on the other path, ED 0 leaves
    // the cursor's row alone while a wrap is pending and erases the rows below to spaces.
    func testED0InISOProtectedModeWithWrapPendingErasesOnlyTheRowsBelow() {
        feed(csi("3;1H") + "xyz")
        fillRow(0, with: ["abcdefghi", "\u{1b}V", "\u{1b}W", "j"])
        feed(csi("J"))
        XCTAssertEqual(rows[2], "          ", "the rows below should be erased")
        assertWrapStillPending("abcdefghij", nextRowAfterZ: "Z         ")
    }

    // ED 1 erases every row above the cursor and the whole cursor row, and the wrap stays
    // pending, so Z replaces the first character of the row below.
    func testED1WithWrapPendingErasesAboveAndKeepsTheWrapPending() {
        feed(csi("1;1H") + "xyz" + csi("3;1H") + "uvw")
        fillRow(1)
        feed(csi("1J"))
        XCTAssertEqual(rows[0], "..........", "the row above should be erased")
        assertWrapStillPending("..........", row: 1, nextRowAfterZ: "Zvw.......")
    }

    // From the bottom row, ED 1 erases the whole screen. The wrap stays pending, so Z scrolls the
    // screen up by one row and lands at the start of the new bottom row.
    func testED1WithWrapPendingAtTheBottomRightErasesTheScreenAndKeepsTheWrapPending() {
        feed(csi("1;1H") + "xyz")
        fillRow(Self.height - 1)
        feed(csi("1J"))
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[Int(Self.height) - 1], "..........")
        XCTAssertEqual(cursor.x, Self.width, "the wrap should still be pending")
        XCTAssertEqual(cursor.y, Self.height - 1)
        feed("Z")
        XCTAssertEqual(rows[Int(Self.height) - 2], "..........")
        XCTAssertEqual(rows[Int(Self.height) - 1], "Z.........",
                       "the next character should go to the start of a new bottom row")
    }

    // ED 2 erases the whole screen and the wrap stays pending.
    func testED2WithWrapPendingErasesTheScreenAndKeepsTheWrapPending() {
        feed(csi("3;1H") + "xyz")
        fillRow(0)
        feed(csi("2J"))
        XCTAssertEqual(rows[2], "..........")
        assertWrapStillPending("..........")
    }

    // ED 3 erases only the scrollback and leaves the wrap pending.
    func testED3WithWrapPendingKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("3J"))
        assertWrapStillPending("abcdefghij")
    }

    // MARK: - Selective Erase in Display and erases that honor protection

    // Like ED 0, DECSED 0 leaves the cursor's row alone while a wrap is pending, erases the rows
    // below, and keeps the wrap pending.
    func testDECSED0WithWrapPendingErasesOnlyTheRowsBelowAndKeepsTheWrapPending() {
        feed(csi("3;1H") + "xyz")
        fillRow(0)
        feed(csi("?J"))
        XCTAssertEqual(rows[2], "..........", "the rows below should be erased")
        assertWrapStillPending("abcdefghij")
    }

    // DECSCA puts the screen in DEC protected mode whatever its parameter, so DECSED 0 erases
    // through the path that honors protection. Nothing is protected, so the rows below are erased
    // to spaces, and the cursor's row is left alone while the wrap is pending.
    func testDECSED0InDECProtectedModeWithWrapPendingErasesOnlyTheRowsBelow() {
        feed(csi("3;1H") + "xyz")
        fillRow(0, with: [csi("0\"q"), "abcdefghij"])
        feed(csi("?J"))
        XCTAssertEqual(rows[2], "          ", "the rows below should be erased")
        assertWrapStillPending("abcdefghij", nextRowAfterZ: "Z         ")
    }

    // DECSCA puts the screen in DEC protected mode whatever its parameter, so DECSED 2 erases
    // through the path that honors protection. None of these characters is protected, so all of
    // them are erased to spaces, including the row below, and the wrap stays pending.
    func testDECSED2InDECProtectedModeWithWrapPendingKeepsTheWrapPending() {
        fillRow(0, with: [csi("0\"q"), "abcdefghij"])
        feed(csi("?2J"))
        assertWrapStillPending("          ", nextRowAfterZ: "Z         ")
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
    // so EL 0 erases through the path that honors protection. As on the other path, EL 0 leaves
    // the last column alone and keeps the wrap pending.
    func testEL0InISOProtectedModeWithWrapPendingErasesNothingAndKeepsTheWrapPending() {
        fillRow(0, with: ["abcdefghi", "\u{1b}V", "\u{1b}W", "j"])
        feed(csi("K"))
        assertWrapStillPending("abcdefghij")
    }

    // MARK: - Selective Erase in Line

    // Like EL 0, DECSEL 0 leaves the last column alone while a wrap is pending.
    func testDECSEL0WithWrapPendingErasesNothingAndKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("?K"))
        assertWrapStillPending("abcdefghij")
    }

    // None of these characters is protected, so DECSEL 2 erases all of them to spaces.
    func testDECSEL2WithWrapPendingErasesTheLineAndKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("?2K"))
        assertWrapStillPending("          ")
    }

    // fillRow prints unprotected characters, so DECSEL 1 erases every one of them to a space, from
    // the first column through the last.
    func testDECSEL1WithWrapPendingErasesTheLineAndKeepsTheWrapPending() {
        fillRow(0)
        feed(csi("?1K"))
        assertWrapStillPending("          ")
    }

    // Each row stores one cell more than the screen is wide, and that cell holds the row's
    // end-of-line code. While a wrap is pending the cursor is in that cell's column, but DECSEL 1
    // must erase only the visible columns and leave the hard end of line in place, so that the
    // row is not later joined to the next one as if it had wrapped.
    func testDECSEL1WithWrapPendingKeepsTheRowsHardEndOfLine() {
        fillRow(0)
        XCTAssertEqual(continuationCode(row: 0), unichar(EOL_HARD), "precondition")
        feed(csi("?1K"))
        feed("\r\n")
        XCTAssertEqual(continuationCode(row: 0), unichar(EOL_HARD),
                       "DECSEL 1 should not overwrite the end-of-line code")
    }

    /// The code stored in the cell just past the last column of `row`, which says how the row
    /// ends (a hard end of line, a soft wrap, or a double-width filler).
    private func continuationCode(row: Int32) -> unichar {
        var result: unichar = 0
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let line = mutableState.currentGrid.immutableScreenChars(atLineNumber: row)!
            result = line[Int(Self.width)].code
        })
        return result
    }
}
