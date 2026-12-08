//
//  PendingWrapMarginTests.swift
//  ModernTests
//
//  Pending wraps with left and right margins (DECLRMM and DECSLRM) set to columns 3 through 6
//  (0-based 2 through 5) on a 10-column screen, so the right margin is not the last column.
//
//  kitty has no left and right margins, so the expected behavior is xterm's, except that a wrap
//  pending at the right margin otherwise acts as one at the right edge does (see
//  PendingWrapCursorMotionTests, which follows kitty): a step left cancels it and stays on the
//  right margin, and DECRC restores the cursor there with nothing pending.
//
//  Printing at the right margin makes a wrap pending with the cursor still on the right margin,
//  and the wrap goes to the left margin of the next row. A
//  cursor placed right of the right margin is in an ordinary column outside the margins: text
//  printed there runs to the right edge of the screen, and when it wraps it also goes to the left
//  margin of the next row. Text printed starting left of the left margin wraps at the right
//  margin.
//
//  Most tests start from `fillMarginRow`, which leaves the row reading "01abcd6789" with
//  "abcd" filling the margins and a wrap pending at the right margin.
//

import XCTest
@testable import iTerm2SharedARC

final class PendingWrapMarginTests: PendingWrapTestCase {
    /// Writes "0123456789" on the 1-based `row`, sets the margins to columns 3 through 6, and
    /// prints "abcd" from the left margin, so a wrap is pending at the right margin.
    private func fillMarginRow(_ row: Int, file: StaticString = #filePath, line: UInt = #line) {
        feed(csi("\(row);1H") + "0123456789")
        setLeftRightMargins(3, 6)
        feed(csi("\(row);3H") + "abcd")
        XCTAssertEqual(rows[row - 1], "01abcd6789", "precondition", file: file, line: line)
    }

    // MARK: - Setting and consuming the wrap

    func testTheWrapGoesToTheLeftMarginOfTheNextRow() {
        fillMarginRow(3)
        feed("Z")
        XCTAssertEqual(rows[2], "01abcd6789")
        XCTAssertEqual(rows[3], "..Z.......")
    }

    func testPrintingAtTheRightMarginMakesTheWrapPending() {
        setLeftRightMargins(3, 6)
        feed(csi("3;6H") + "ZY")
        XCTAssertEqual(rows[2], ".....Z....")
        XCTAssertEqual(rows[3], "..Y.......")
    }

    func testAPendingWrapOnTheBottomRowScrollsOnlyTheMargins() {
        feed(csi("1;1H") + "0123456789")
        fillMarginRow(5)
        feed("Z")
        XCTAssertEqual(numberOfScrollbackLines, 0)
        XCTAssertEqual(rows[0], "01....6789")
        XCTAssertEqual(rows[3], "..abcd....")
        XCTAssertEqual(rows[4], "01Z...6789")
    }

    func testTextStartedLeftOfTheLeftMarginWrapsAtTheRightMargin() {
        setLeftRightMargins(3, 6)
        feed(csi("1;1H") + "abcdefgh")
        XCTAssertEqual(rows[0], "abcdef....")
        XCTAssertEqual(rows[1], "..gh......")
    }

    func testWithAutowrapOffExtraCharactersReplaceTheRightMarginColumn() {
        feed(csi("3;1H") + "0123456789")
        setLeftRightMargins(3, 6)
        feed(csi("?7l") + csi("3;3H") + "abcdef")
        XCTAssertEqual(rows[2], "01abcf6789")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Right of the right margin

    func testPrintingRightOfTheRightMarginDoesNotWrap() {
        fillMarginRow(3)
        feed(csi("3;7H") + "Z")
        XCTAssertEqual(rows[2], "01abcdZ789")
        XCTAssertEqual(rows[3], "..........")
        feed("Y")
        XCTAssertEqual(rows[2], "01abcdZY89")
        XCTAssertEqual(rows[3], "..........")
    }

    func testPrintingAfterCHARightOfTheRightMarginDoesNotWrap() {
        fillMarginRow(3)
        feed(csi("7G") + "Z")
        XCTAssertEqual(rows[2], "01abcdZ789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCPRRightOfTheRightMarginReportsTheColumn() {
        fillMarginRow(3)
        feed(csi("3;7H"))
        XCTAssertEqual(cursorPositionReport(), csi("3;7R"))
    }

    func testTextRightOfTheRightMarginWrapsAtTheEdgeToTheLeftMargin() {
        fillMarginRow(3)
        feed(csi("3;7H") + "WXYZ")
        XCTAssertEqual(rows[2], "01abcdWXYZ")
        XCTAssertEqual(rows[3], "..........")
        XCTAssertEqual(cursorPositionReport(), csi("3;10R"))
        feed("V")
        XCTAssertEqual(rows[3], "..V.......")
    }

    /// The wrap skips the columns left of the left margin, so the two rows are not one line.
    func testAWrapAtTheEdgeToTheLeftMarginEndsTheLineHard() {
        fillMarginRow(3)
        feed(csi("3;7H") + "WXYZV")
        XCTAssertEqual(rowsWithContinuationMarks[2], "01abcdWXYZ!")
        XCTAssertEqual(rowsWithContinuationMarks[3], "..V.......!")
    }

    // ANSI terminals (TERM containing “ansi”) wrap as soon as the last column is printed, without
    // a pending wrap.

    func testInAnANSITerminalTextRightOfTheRightMarginWrapsToTheLeftMarginAndEndsTheLineHard() {
        screen = makeScreen(width: Self.width, height: Self.height, termType: "ansi")
        // Not fillMarginRow: in an ANSI terminal, filling the whole row would wrap and mark the
        // row as continuing before the margins are set.
        setLeftRightMargins(3, 6)
        feed(csi("3;7H") + "WXYZ")
        XCTAssertEqual(rowsWithContinuationMarks[2], "......WXYZ!")
        XCTAssertEqual(cursorPositionReport(), csi("4;3R"))
        feed("V")
        XCTAssertEqual(rowsWithContinuationMarks[3], "..V.......!")
    }

    func testInAnANSITerminalWithTheRightMarginOnTheLastColumnAWrapEndsTheLineHard() {
        screen = makeScreen(width: Self.width, height: Self.height, termType: "ansi")
        setLeftRightMargins(3, 10)
        feed(csi("3;3H") + "abcdefghZ")
        XCTAssertEqual(rowsWithContinuationMarks[2], "..abcdefgh!")
        XCTAssertEqual(rowsWithContinuationMarks[3], "..Z.......!")
    }

    func testInAnANSITerminalWithoutMarginsAWrapContinuesTheLine() {
        screen = makeScreen(width: Self.width, height: Self.height, termType: "ansi")
        feed(csi("3;1H") + "abcdefghijZ")
        XCTAssertEqual(rowsWithContinuationMarks[2], "abcdefghij+")
        XCTAssertEqual(rowsWithContinuationMarks[3], "Z.........!")
    }

    func testCRAfterFillingRightOfTheRightMarginMovesToTheLeftMargin() {
        fillMarginRow(3)
        feed(csi("3;7H") + "WXYZ" + "\rV")
        XCTAssertEqual(rows[2], "01VbcdWXYZ")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Reports

    func testCPRReportsTheRightMarginColumn() {
        fillMarginRow(3)
        XCTAssertEqual(cursorPositionReport(), csi("3;6R"))
    }

    func testDECXCPRReportsTheRightMarginColumn() {
        fillMarginRow(3)
        XCTAssertEqual(extendedCursorPositionReport(), csi("?3;6;1R"))
    }

    func testCPRInOriginModeReportsTheColumnRelativeToTheLeftMargin() {
        feed(csi("3;1H") + "0123456789")
        setLeftRightMargins(3, 6)
        feed(csi("?6h") + csi("3;1H") + "abcd")
        XCTAssertEqual(rows[2], "01abcd6789", "precondition")
        XCTAssertEqual(cursorPositionReport(), csi("3;4R"))
    }

    func testDECCIRReportsAPendingWrapAtTheRightMargin() {
        fillMarginRow(3)
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 6, wrapPending: true))
    }

    func testDECCIRDoesNotReportAPendingWrapRightOfTheRightMargin() {
        fillMarginRow(3)
        feed(csi("3;7H"))
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 7, wrapPending: false))
    }

    func testDECCIRReportsAPendingWrapAtTheEdgeRightOfTheRightMargin() {
        fillMarginRow(3)
        feed(csi("3;7H") + "WXYZ")
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: true))
    }

    // MARK: - Carriage return and line feeds

    func testCRMovesToTheLeftMargin() {
        fillMarginRow(3)
        feed("\rZ")
        XCTAssertEqual(rows[2], "01Zbcd6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testLFMovesDownOnTheRightMarginAndCancelsTheWrap() {
        fillMarginRow(3)
        feed("\nZ")
        XCTAssertEqual(rows[2], "01abcd6789")
        XCTAssertEqual(rows[3], ".....Z....")
        XCTAssertEqual(rows[4], "..........")
    }

    func testRIMovesUpOnTheRightMarginAndCancelsTheWrap() {
        fillMarginRow(3)
        feed(esc("M") + "Z")
        XCTAssertEqual(rows[1], ".....Z....")
        XCTAssertEqual(rows[2], "01abcd6789")
    }

    func testNELMovesToTheLeftMarginOfTheNextRow() {
        fillMarginRow(3)
        feed(esc("E") + "Z")
        XCTAssertEqual(rows[3], "..Z.......")
    }

    // MARK: - Cursor motion

    func testCUBCancelsTheWrapOnTheRightMargin() {
        fillMarginRow(3)
        feed(csi("D") + "Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUFStaysOnTheRightMargin() {
        fillMarginRow(3)
        feed(csi("C") + "Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUUMovesUpOnTheRightMargin() {
        fillMarginRow(3)
        feed(csi("A") + "Z")
        XCTAssertEqual(rows[1], ".....Z....")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUDMovesDownOnTheRightMargin() {
        fillMarginRow(3)
        feed(csi("B") + "Z")
        XCTAssertEqual(rows[3], ".....Z....")
        XCTAssertEqual(rows[4], "..........")
    }

    func testVPAMovesToAnotherRowOnTheRightMargin() {
        fillMarginRow(3)
        feed(csi("4d") + "Z")
        XCTAssertEqual(rows[3], ".....Z....")
        XCTAssertEqual(rows[4], "..........")
    }

    func testBSCancelsTheWrapOnTheRightMargin() {
        fillMarginRow(3)
        feed("\u{08}Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testBSWithReverseWraparoundCancelsTheWrapOnTheRightMargin() {
        fillMarginRow(3)
        feed(csi("?45h") + "\u{08}Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testHTStopsAtTheRightMarginAndLeavesTheWrapPending() {
        fillMarginRow(3)
        feed("\tZ")
        XCTAssertEqual(rows[2], "01abcd6789")
        XCTAssertEqual(rows[3], "..Z.......")
    }

    func testDECFIScrollsTheMarginsLeftAndLeavesTheWrapPending() {
        fillMarginRow(3)
        feed(esc("9") + "Z")
        XCTAssertEqual(rows[2], "01bcd.6789")
        XCTAssertEqual(rows[3], "..Z.......")
    }

    func testDECBICancelsTheWrapOnTheRightMargin() {
        fillMarginRow(3)
        feed(esc("6") + "Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Saving and restoring the cursor

    func testDECRCRestoresTheRightMarginWithoutAPendingWrap() {
        fillMarginRow(3)
        feed(esc("7") + csi("1;1H") + esc("8"))
        XCTAssertEqual(cursorPositionReport(), csi("3;6R"))
        feed("Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECRCOfACursorSavedRightOfTheRightMarginDoesNotMakeAWrapPending() {
        fillMarginRow(3)
        feed(csi("3;7H") + esc("7") + csi("1;1H") + esc("8") + "Z")
        XCTAssertEqual(rows[2], "01abcdZ789")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Editing

    func testDCHDeletesTheRightMarginColumn() {
        fillMarginRow(3)
        feed(csi("P"))
        XCTAssertEqual(rows[2], "01abc.6789")
        feed("Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testICHInsertsAtTheRightMarginColumn() {
        fillMarginRow(3)
        feed(csi("@"))
        XCTAssertEqual(rows[2], "01abc.6789")
        feed("Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testECHErasesTheRightMarginColumn() {
        fillMarginRow(3)
        feed(csi("X"))
        XCTAssertEqual(rows[2], "01abc.6789")
        feed("Z")
        XCTAssertEqual(rows[2], "01abcZ6789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testEL1ErasesThroughTheRightMarginColumn() {
        fillMarginRow(3)
        feed(csi("1K"))
        XCTAssertEqual(rows[2], "......6789")
    }

    func testDECSEL1ErasesThroughTheRightMarginColumn() {
        fillMarginRow(3)
        feed(csi("?1K"))
        // Selective erase leaves spaces, where EL leaves empty cells.
        XCTAssertEqual(rows[2], "      6789")
    }

    func testDECSED1ErasesThroughTheRightMarginColumn() {
        feed(csi("1;1H") + "0123456789")
        fillMarginRow(3)
        feed(csi("?1J"))
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[2], "......6789")
    }

    func testED1ErasesThroughTheRightMarginColumn() {
        feed(csi("1;1H") + "0123456789")
        fillMarginRow(3)
        feed(csi("1J"))
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[2], "......6789")
    }

    /// EL 0 never erases the cell holding the character that made the wrap pending (see
    /// EraseWithPendingWrapTests), so here it keeps the right margin column and, because EL is
    /// not limited by the margins, erases everything right of it.
    func testEL0KeepsTheRightMarginColumnAndErasesTheRest() {
        fillMarginRow(3)
        feed(csi("K"))
        XCTAssertEqual(rows[2], "01abcd....")
    }

    /// DECSEL 0 keeps the right margin column, as EL 0 does.
    func testDECSEL0KeepsTheRightMarginColumnAndErasesTheRest() {
        fillMarginRow(3)
        feed(csi("?K"))
        // Selective erase leaves spaces, where EL leaves empty cells.
        XCTAssertEqual(rows[2], "01abcd    ")
    }

    func testEL2ErasesTheWholeRow() {
        fillMarginRow(3)
        feed(csi("2K"))
        XCTAssertEqual(rows[2], "..........")
    }

    func testILMovesTheMarginsDownAndMovesToTheLeftMargin() {
        fillMarginRow(3)
        feed(csi("L"))
        XCTAssertEqual(rows[2], "01....6789")
        XCTAssertEqual(rows[3], "..abcd....")
        feed("Z")
        XCTAssertEqual(rows[2], "01Z...6789")
    }

    func testDLMovesTheMarginsUpAndMovesToTheLeftMargin() {
        fillMarginRow(3)
        feed(csi("M"))
        XCTAssertEqual(rows[2], "01....6789")
        feed("Z")
        XCTAssertEqual(rows[2], "01Z...6789")
    }

    // MARK: - Changing the margins

    func testTurningOffLeftRightMarginModeKeepsTheWrapPending() {
        fillMarginRow(3)
        feed(csi("?69l") + "Z")
        XCTAssertEqual(rows[2], "01abcd6789")
        XCTAssertEqual(rows[3], "Z.........")
    }

    func testSettingTheMarginsAgainHomesTheCursorAndCancelsTheWrap() {
        fillMarginRow(3)
        feed(csi("3;6s") + "Z")
        XCTAssertEqual(rows[0], "Z.........")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Wide and combining characters

    func testAWideCharacterThatDoesNotFitAtTheRightMarginWrapsToTheLeftMargin() {
        setLeftRightMargins(3, 6)
        feed(csi("1;6H") + "中")
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[1], "..?-......")
    }

    func testAWideCharacterWhileAWrapIsPendingAtTheRightMarginGoesToTheLeftMargin() {
        fillMarginRow(3)
        feed("中")
        XCTAssertEqual(rows[2], "01abcd6789")
        XCTAssertEqual(rows[3], "..?-......")
    }

    func testACombiningMarkWhileAWrapIsPendingAtTheRightMarginJoinsTheLastCharacter() {
        fillMarginRow(3)
        feed("\u{301}")
        XCTAssertEqual(rows[2], "01abcU6789")
        XCTAssertEqual(rows[3], "..........")
        feed("Z")
        XCTAssertEqual(rows[3], "..Z.......")
    }

    /// A character at the right margin that widens by absorbing a later write no longer fits in
    /// the margins, so it must end up where it would have if both halves had arrived in one
    /// write: at the left margin of the next row.
    func testACharacterThatWidensAtTheRightMarginWrapsLikeOneWrite() {
        setLeftRightMargins(3, 6)
        feed(csi("1;3H") + "abc\u{2764}\u{FE0F}")
        let oneWrite = rows

        screen = makeScreen(width: Self.width, height: Self.height)
        setLeftRightMargins(3, 6)
        feed(csi("1;3H") + "abc\u{2764}")
        feed("\u{FE0F}")
        XCTAssertEqual(rows, oneWrite)
        XCTAssertEqual(rows[1], "..U-......")
    }

    // MARK: - The cursor position seen outside the terminal emulator

    /// The renderer, shell integration, the API and the other code outside the terminal emulator
    /// read the screen's 1-based cursorX and expect the cursor just past the last character
    /// printed. While a wrap is pending at the right margin, that is the column after the margin,
    /// which is also where the cursor is drawn.
    func testTheScreenCursorIsAfterTheRightMarginWhileAWrapIsPendingThere() {
        fillMarginRow(3)
        XCTAssertEqual(screen.cursorX(), 7)
        XCTAssertEqual(screen.cursorY(), 3)
    }

    func testTheScreenCursorIsOnTheColumnAfterTheRightMarginWhenItIsReallyThere() {
        fillMarginRow(3)
        feed(csi("3;7H"))
        XCTAssertEqual(screen.cursorX(), 7)
        XCTAssertEqual(screen.cursorY(), 3)
    }

    // MARK: - Saving the grid

    private func encodedCurrentGrid() -> [AnyHashable: Any] {
        var result = [AnyHashable: Any]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
            mutableState.currentGrid.encode(encoder)
            result = encoder.mutableDictionary as! [AnyHashable: Any]
        })
        return result
    }

    private func append(_ string: String, to grid: VT100Grid) {
        let sca = screenCharArrayWithDefaultStyle(string, eol: EOL_HARD)
        grid.appendChars(atCursor: sca.line,
                         length: sca.length,
                         scrollingInto: nil,
                         unlimitedScrollback: false,
                         useScrollbackWithRegion: false,
                         wraparound: true,
                         ansi: false,
                         insert: false,
                         externalAttributeIndex: nil,
                         rtlUpdate: .none,
                         bidiDirection: .default,
                         dwcFree: false)
    }

    func testAPendingWrapAtTheRightMarginSurvivesSavingTheGrid() {
        fillMarginRow(3)
        let restored = VT100Grid(dictionary: encodedCurrentGrid(), delegate: nil)!
        append("Z", to: restored)
        let restoredRows = restored.compactLineDump().components(separatedBy: "\n")
        XCTAssertEqual(restoredRows[2], "01abcd6789")
        XCTAssertEqual(restoredRows[3], "..Z.......")
    }

    func testACursorReallyRightOfTheRightMarginSurvivesSavingTheGridWithoutAPendingWrap() {
        fillMarginRow(3)
        feed(csi("3;7H"))
        let restored = VT100Grid(dictionary: encodedCurrentGrid(), delegate: nil)!
        append("Z", to: restored)
        let restoredRows = restored.compactLineDump().components(separatedBy: "\n")
        XCTAssertEqual(restoredRows[2], "01abcdZ789")
        XCTAssertEqual(restoredRows[3], "..........")
    }

    // MARK: - Right margin on the last column

    // With the right margin on the last column, a pending wrap is a cursor past the right edge,
    // with no separate flag, and it still goes to the left margin.

    func testWithTheRightMarginOnTheLastColumnTheWrapGoesToTheLeftMargin() {
        setLeftRightMargins(3, 10)
        feed(csi("3;3H") + "abcdefghZ")
        XCTAssertEqual(rows[2], "..abcdefgh")
        XCTAssertEqual(rows[3], "..Z.......")
    }

    func testWithTheRightMarginOnTheLastColumnTextStartedLeftOfTheLeftMarginWrapsToTheLeftMargin() {
        setLeftRightMargins(3, 10)
        feed(csi("3;1H") + "0123456789Z")
        XCTAssertEqual(rows[2], "0123456789")
        XCTAssertEqual(rows[3], "..Z.......")
    }

    func testWithTheRightMarginOnTheLastColumnAWrapOnTheBottomRowScrollsOnlyTheMargins() {
        feed(csi("1;1H") + "0123456789")
        setLeftRightMargins(3, 10)
        feed(csi("5;3H") + "abcdefghZ")
        XCTAssertEqual(numberOfScrollbackLines, 0)
        XCTAssertEqual(rows[0], "01........")
        XCTAssertEqual(rows[3], "..abcdefgh")
        XCTAssertEqual(rows[4], "..Z.......")
    }

    func testWithTheRightMarginOnTheLastColumnDECCIRReportsThePendingWrap() {
        setLeftRightMargins(3, 10)
        feed(csi("3;3H") + "abcdefgh")
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: true))
    }

    func testWithTheRightMarginOnTheLastColumnTurningOffMarginsWrapsToTheFirstColumn() {
        setLeftRightMargins(3, 10)
        feed(csi("3;3H") + "abcdefgh" + csi("?69l") + "Z")
        XCTAssertEqual(rows[2], "..abcdefgh")
        XCTAssertEqual(rows[3], "Z.........")
    }
}
