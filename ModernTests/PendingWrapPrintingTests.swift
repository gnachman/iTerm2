//
//  PendingWrapPrintingTests.swift
//  ModernTests
//
//  How printing sets and consumes a pending wrap when there are no left and right margins:
//  filling the last column, exact-width lines followed by newlines, autowrap mode off, wide and
//  combining characters, insert mode, REP, the bulk-append fast path, and ANSI terminals, which
//  wrap immediately instead of deferring the wrap.
//

import XCTest
@testable import iTerm2SharedARC

final class PendingWrapPrintingTests: PendingWrapTestCase {
    // MARK: - Setting and consuming the wrap

    func testFillingARowDefersTheWrapUntilTheNextCharacter() {
        fillRow(1)
        XCTAssertEqual(rowsWithContinuationMarks[0], "abcdefghij!",
                       "the row is not marked as wrapped until something wraps")
        XCTAssertEqual(rows[1], "..........")

        feed("Z")
        XCTAssertEqual(rowsWithContinuationMarks[0], "abcdefghij+")
        XCTAssertEqual(rowsWithContinuationMarks[1], "Z.........!")
    }

    func testTheCharacterAfterTheWrapGoesToTheSecondColumnOfTheNextRow() {
        fillRow(1)
        feed("ZY")
        XCTAssertEqual(rows[1], "ZY........")
    }

    func testFillingTheBottomRightCellDoesNotScroll() {
        fillRow(5)
        XCTAssertEqual(numberOfScrollbackLines, 0)
        XCTAssertEqual(rows[4], "abcdefghij")

        feed("Z")
        XCTAssertEqual(numberOfScrollbackLines, 1)
        XCTAssertEqual(rows[3], "abcdefghij")
        XCTAssertEqual(rows[4], "Z.........")
    }

    func testCRLFAfterFillingARowDoesNotLeaveABlankRow() {
        fillRow(1)
        feed("\r\nZ")
        XCTAssertEqual(rowsWithContinuationMarks[0], "abcdefghij!")
        XCTAssertEqual(rowsWithContinuationMarks[1], "Z.........!")
    }

    func testCRLFAfterFillingTheBottomRowScrollsOnce() {
        fillRow(5)
        feed("\r\nZ")
        XCTAssertEqual(numberOfScrollbackLines, 1)
        XCTAssertEqual(rows[3], "abcdefghij")
        XCTAssertEqual(rows[4], "Z.........")
    }

    func testExactWidthLinesSeparatedByCRLFLeaveNoBlankLinesInHistory() {
        let lines = (0..<7).map { String(repeating: "\($0)", count: 10) }
        feed(lines.joined(separator: "\r\n"))
        XCTAssertEqual(numberOfScrollbackLines, 2)
        XCTAssertEqual(rowsWithHistory, lines)
    }

    func testExactWidthRunsWithoutNewlinesWrapRowByRow() {
        feed("abcdefghij" + "klmnopqrst")
        XCTAssertEqual(rowsWithContinuationMarks[0], "abcdefghij+")
        XCTAssertEqual(rowsWithContinuationMarks[1], "klmnopqrst!")
        feed("Z")
        XCTAssertEqual(rowsWithContinuationMarks[1], "klmnopqrst+")
        XCTAssertEqual(rows[2], "Z.........")
    }

    func testFillingARowWithOneWriteAtATimeDefersTheWrap() {
        feed(csi("1;1H"))
        for c in "abcdefghij" {
            feed(String(c))
        }
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "..........")
        feed("Z")
        XCTAssertEqual(rows[1], "Z.........")
    }

    func testPositioningOnTheLastColumnAndPrintingOneCharacterMakesTheWrapPending() {
        feed(csi("1;10H") + "j")
        XCTAssertEqual(rows[0], ".........j")
        XCTAssertEqual(rows[1], "..........")
        feed("Z")
        XCTAssertEqual(rows[0], ".........j")
        XCTAssertEqual(rows[1], "Z.........")
    }

    // MARK: - Autowrap mode off

    func testWithAutowrapOffFillingARowLeavesTheCursorOnTheLastColumn() {
        feed(csi("?7l"))
        fillRow(1)
        feed("Z")
        XCTAssertEqual(rows[0], "abcdefghiZ")
        XCTAssertEqual(rows[1], "..........")
    }

    func testWithAutowrapOffExtraCharactersReplaceTheLastColumn() {
        feed(csi("?7l") + csi("1;1H") + "abcdefghijKLM")
        XCTAssertEqual(rows[0], "abcdefghiM")
        XCTAssertEqual(rows[1], "..........")
    }

    func testTurningAutowrapOffWhileAWrapIsPendingMakesTheNextCharacterReplaceTheLastColumn() {
        fillRow(1)
        feed(csi("?7l") + "Z")
        XCTAssertEqual(rows[0], "abcdefghiZ")
        XCTAssertEqual(rows[1], "..........")
    }

    func testTurningAutowrapOffAndOnAgainWhileAWrapIsPendingKeepsTheWrapPending() {
        fillRow(1)
        feed(csi("?7l") + csi("?7h") + "Z")
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "Z.........")
    }

    // MARK: - Wide characters

    func testAWideCharacterInTheLastTwoColumnsMakesTheWrapPending() {
        feed(csi("1;9H") + "中")
        XCTAssertEqual(rows[0], "........?-")
        XCTAssertEqual(rows[1], "..........")
        feed("Z")
        XCTAssertEqual(rows[0], "........?-")
        XCTAssertEqual(rows[1], "Z.........")
    }

    func testAWideCharacterThatDoesNotFitInTheLastColumnWrapsWhole() {
        feed(csi("1;10H") + "中")
        XCTAssertEqual(rowsWithContinuationMarks[0], ".........>>")
        XCTAssertEqual(rows[1], "?-........")
        feed("Z")
        XCTAssertEqual(rows[1], "?-Z.......")
    }

    func testAWideCharacterWhileAWrapIsPendingGoesToTheStartOfTheNextRow() {
        fillRow(1)
        feed("中")
        XCTAssertEqual(rowsWithContinuationMarks[0], "abcdefghij+")
        XCTAssertEqual(rows[1], "?-........")
    }

    // MARK: - Combining characters

    func testACombiningMarkWhileAWrapIsPendingJoinsTheLastCharacter() {
        fillRow(1)
        feed("\u{301}")
        XCTAssertEqual(rows[0], "abcdefghiU", "the mark joins the j in the last column")
        XCTAssertEqual(rows[1], "..........", "and nothing wraps")
        feed("Z")
        XCTAssertEqual(rows[1], "Z.........", "the wrap is still pending after the mark")
    }

    func testACombiningMarkAfterAWideCharacterInTheLastTwoColumnsJoinsIt() {
        feed(csi("1;9H") + "中")
        feed("\u{301}")
        XCTAssertEqual(rows[0], "........U-")
        XCTAssertEqual(rows[1], "..........")
        feed("Z")
        XCTAssertEqual(rows[1], "Z.........")
    }

    // MARK: - Insert mode

    func testInInsertModeTheWrappedCharacterIsInsertedAtTheStartOfTheNextRow() {
        feed(csi("2;1H") + "0123456789")
        fillRow(1)
        feed(csi("4h") + "Z")
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "Z012345678")
    }

    // MARK: - REP

    func testREPWhileAWrapIsPendingRepeatsOnTheNextRow() {
        fillRow(1)
        feed(csi("3b"))
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "jjj.......")
    }

    func testREPThatFillsTheRowMakesTheWrapPending() {
        feed(csi("1;1H") + "a" + csi("9b"))
        XCTAssertEqual(rows[0], "aaaaaaaaaa")
        XCTAssertEqual(rows[1], "..........")
        feed("Z")
        XCTAssertEqual(rows[1], "Z.........")
    }

    // MARK: - Bulk output

    // A large write of ASCII and newlines can take a fast path that appends lines straight to
    // the scrollback. These check that the wrap state going into and coming out of it is right.

    func testBulkOutputAfterAPendingWrapStartsOnTheNextRow() {
        fillRow(1)
        let lines = (0..<30).map { _ in "0123456789" }
        feed(lines.joined(separator: "\r\n"))
        let history = rowsWithHistory
        XCTAssertEqual(history.first, "abcdefghij")
        XCTAssertEqual(history.count, 31)
        XCTAssertEqual(Array(history.dropFirst()), lines)
    }

    func testBulkOutputStartingWithCRLFAfterAPendingWrapLeavesNoBlankRow() {
        fillRow(1)
        let lines = (0..<30).map { _ in "0123456789" }
        feed("\r\n" + lines.joined(separator: "\r\n"))
        let history = rowsWithHistory
        XCTAssertEqual(history.first, "abcdefghij")
        XCTAssertEqual(history.count, 31)
        XCTAssertEqual(Array(history.dropFirst()), lines)
    }

    func testBulkOutputEndingWithAFullRowLeavesTheWrapPending() {
        let lines = (0..<30).map { _ in "0123456789" }
        feed(lines.joined(separator: "\r\n"))
        XCTAssertEqual(rows[4], "0123456789")
        feed("Z")
        XCTAssertEqual(rows[3], "0123456789")
        XCTAssertEqual(rows[4], "Z.........")
    }

    func testBulkOutputOfOneLongWrappedLineLeavesTheWrapPending() {
        feed(String(repeating: "abcdefghij", count: 50))
        XCTAssertEqual(numberOfScrollbackLines, 45)
        XCTAssertEqual(rowsWithContinuationMarks[3], "abcdefghij+")
        XCTAssertEqual(rowsWithContinuationMarks[4], "abcdefghij!")
        feed("Z")
        XCTAssertEqual(numberOfScrollbackLines, 46)
        XCTAssertEqual(rowsWithContinuationMarks[3], "abcdefghij+")
        XCTAssertEqual(rows[4], "Z.........")
    }

    // MARK: - ANSI terminals

    func testAnANSITerminalWrapsAsSoonAsTheLastColumnIsFilled() {
        screen = makeScreen(width: Self.width, height: Self.height, termType: "ANSI")
        fillRow(1)
        XCTAssertEqual(cursorPositionReport(), csi("2;1R"), "the cursor is already on the next row")
        feed("\rZ")
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "Z.........")
    }
}
