//
//  PendingWrapCursorMotionTests.swift
//  ModernTests
//
//  What cursor motion, scrolling, saving and restoring the cursor, and resets do to a pending wrap
//  when there are no left and right margins. The expected behavior is kitty's, which is iTerm2's
//  reference for terminal emulation, and xterm's for what kitty lacks (double-width lines, DECFI
//  and DECBI). Nearly every operation that moves the cursor clears the pending wrap. The
//  exceptions, which leave it pending, are HT, SU, SD, DECFI at the right edge, and changes to
//  autowrap mode. A step left counts from one column past the last, so CUB 1, BS and DECBI cancel
//  the wrap and stay on the last column. A saved cursor does not keep the pending wrap: DECRC
//  restores it on the last column with nothing pending.
//
//  Each test fills the third row with "abcdefghij" (unless it says otherwise), applies the
//  operation, and prints Z to show where the cursor is and whether the wrap is still pending.
//

import XCTest
@testable import iTerm2SharedARC

final class PendingWrapCursorMotionTests: PendingWrapTestCase {
    // MARK: - Carriage return and line feeds

    func testCRMovesToTheFirstColumn() {
        fillRow(3)
        feed("\rZ")
        XCTAssertEqual(rows[2], "Zbcdefghij")
        XCTAssertEqual(rows[3], "..........")
    }

    func testLFMovesDownAndCancelsTheWrap() {
        fillRow(3)
        feed("\nZ")
        XCTAssertEqual(rowsWithContinuationMarks[2], "abcdefghij!")
        XCTAssertEqual(rows[3], ".........Z")
        XCTAssertEqual(rows[4], "..........")
    }

    func testLFOnTheBottomRowScrollsAndCancelsTheWrap() {
        fillRow(5)
        feed("\nZ")
        XCTAssertEqual(numberOfScrollbackLines, 1)
        XCTAssertEqual(rowsWithContinuationMarks[3], "abcdefghij!")
        XCTAssertEqual(rows[4], ".........Z")
    }

    func testINDMovesDownAndCancelsTheWrap() {
        fillRow(3)
        feed(esc("D") + "Z")
        XCTAssertEqual(rows[2], "abcdefghij")
        XCTAssertEqual(rows[3], ".........Z")
    }

    func testVTMovesDownAndCancelsTheWrap() {
        fillRow(3)
        feed("\u{0B}Z")
        XCTAssertEqual(rows[3], ".........Z")
    }

    func testFFMovesDownAndCancelsTheWrap() {
        fillRow(3)
        feed("\u{0C}Z")
        XCTAssertEqual(rows[3], ".........Z")
    }

    func testNELMovesToTheStartOfTheNextRow() {
        fillRow(3)
        feed(esc("E") + "Z")
        XCTAssertEqual(rowsWithContinuationMarks[2], "abcdefghij!")
        XCTAssertEqual(rows[3], "Z.........")
    }

    func testRIMovesUpAndCancelsTheWrap() {
        fillRow(3)
        feed(esc("M") + "Z")
        XCTAssertEqual(rows[1], ".........Z")
        XCTAssertEqual(rows[2], "abcdefghij")
        XCTAssertEqual(rows[3], "..........")
    }

    func testRIOnTheTopRowScrollsDownAndCancelsTheWrap() {
        fillRow(1)
        feed(esc("M") + "Z")
        XCTAssertEqual(rows[0], ".........Z")
        XCTAssertEqual(rows[1], "abcdefghij")
        XCTAssertEqual(rows[2], "..........")
    }

    // MARK: - Relative motion

    func testCUUMovesUpOnTheLastColumn() {
        fillRow(3)
        feed(csi("A") + "Z")
        XCTAssertEqual(rows[1], ".........Z")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUDMovesDownOnTheLastColumn() {
        fillRow(3)
        feed(csi("B") + "Z")
        XCTAssertEqual(rows[3], ".........Z")
        XCTAssertEqual(rows[4], "..........")
    }

    func testCUFStaysOnTheLastColumn() {
        fillRow(3)
        feed(csi("C") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUFWithALargeCountStaysOnTheLastColumn() {
        fillRow(3)
        feed(csi("50C") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    /// As in kitty, the cursor counts as one column past the last one, so one step left cancels
    /// the wrap and stays on the last column.
    func testCUBCancelsTheWrapOnTheLastColumn() {
        fillRow(3)
        feed(csi("D") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUBByThreeMovesTwoColumnsLeftOfTheLastColumn() {
        fillRow(3)
        feed(csi("3D") + "Z")
        XCTAssertEqual(rows[2], "abcdefgZij")
    }

    func testCUBWithReverseWraparoundCancelsTheWrapOnTheLastColumn() {
        fillRow(3)
        feed(csi("?45h") + csi("D") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUBByTwoWithReverseWraparoundMovesOneColumn() {
        fillRow(3)
        feed(csi("?45h") + csi("2D") + "Z")
        XCTAssertEqual(rows[2], "abcdefghZj")
    }

    func testBSCancelsTheWrapOnTheLastColumn() {
        fillRow(3)
        feed("\u{08}Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testBSWithReverseWraparoundCancelsTheWrapOnTheLastColumn() {
        fillRow(3)
        feed(csi("?45h") + "\u{08}Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testTwoBSsMoveOneColumnLeftOfTheLastColumn() {
        fillRow(3)
        feed("\u{08}\u{08}Z")
        XCTAssertEqual(rows[2], "abcdefghZj")
    }

    func testHPRStaysOnTheLastColumn() {
        fillRow(3)
        feed(csi("a") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testVPRMovesDownOnTheLastColumn() {
        fillRow(3)
        feed(csi("e") + "Z")
        XCTAssertEqual(rows[3], ".........Z")
        XCTAssertEqual(rows[4], "..........")
    }

    func testCNLMovesToTheStartOfTheNextRow() {
        fillRow(3)
        feed(csi("E") + "Z")
        XCTAssertEqual(rows[3], "Z.........")
    }

    func testCPLMovesToTheStartOfThePreviousRow() {
        fillRow(3)
        feed(csi("F") + "Z")
        XCTAssertEqual(rows[1], "Z.........")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Absolute motion

    func testCUPToTheSamePositionCancelsTheWrap() {
        fillRow(3)
        feed(csi("3;10H") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCUPPastTheRightEdgeCancelsTheWrap() {
        fillRow(3)
        feed(csi("3;99H") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testHVPCancelsTheWrap() {
        fillRow(3)
        feed(csi("3;10f") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCHAToTheLastColumnCancelsTheWrap() {
        fillRow(3)
        feed(csi("10G") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCHAToTheFirstColumn() {
        fillRow(3)
        feed(csi("1G") + "Z")
        XCTAssertEqual(rows[2], "Zbcdefghij")
    }

    func testHPAToTheLastColumnCancelsTheWrap() {
        fillRow(3)
        feed(csi("10`") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testVPAMovesToAnotherRowOnTheLastColumn() {
        fillRow(3)
        feed(csi("4d") + "Z")
        XCTAssertEqual(rows[3], ".........Z")
        XCTAssertEqual(rows[4], "..........")
    }

    func testVPAToTheSameRowCancelsTheWrap() {
        fillRow(3)
        feed(csi("3d") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Tabs

    func testHTLeavesTheWrapPending() {
        fillRow(3)
        feed("\tZ")
        XCTAssertEqual(rows[2], "abcdefghij")
        XCTAssertEqual(rows[3], "Z.........")
    }

    func testCBTMovesToThePreviousTabStopAndCancelsTheWrap() {
        fillRow(3)
        feed(csi("Z") + "Z")
        XCTAssertEqual(rows[2], "abcdefghZj")
        XCTAssertEqual(rows[3], "..........")
    }

    func testCBTThenCRCancelsTheWrapAtTheFirstColumn() {
        fillRow(3)
        feed(csi("Z") + "\rZ")
        XCTAssertEqual(rows[2], "Zbcdefghij")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Saving and restoring the cursor

    /// As in kitty, a restored cursor is on the last column with no wrap pending.
    func testDECRCRestoresTheLastColumnWithoutAPendingWrap() {
        fillRow(3)
        feed(esc("7") + csi("1;1H") + esc("8") + "Z")
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECRCAfterPrintingElsewhereRestoresTheLastColumnWithoutAPendingWrap() {
        fillRow(3)
        feed(esc("7") + csi("1;1H") + "xyz" + esc("8") + "Z")
        XCTAssertEqual(rows[0], "xyz.......")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testANSIRestoreCursorRestoresTheLastColumnWithoutAPendingWrap() {
        fillRow(3)
        feed(csi("s") + csi("1;1H") + csi("u") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECRCOfACursorSavedWithoutAPendingWrapCancelsTheWrap() {
        feed(csi("2;5H") + esc("7"))
        fillRow(3)
        feed(esc("8") + "Z")
        XCTAssertEqual(rows[1], "....Z.....")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECRCOfACursorSavedOnTheLastColumnWithoutAPendingWrapCancelsTheWrap() {
        feed(csi("3;10H") + esc("7"))
        fillRow(3)
        feed(esc("8") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testMode1048RestoresTheLastColumnWithoutAPendingWrap() {
        fillRow(3)
        feed(csi("?1048h") + csi("1;1H") + csi("?1048l") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    /// Entering the alternate screen with mode 1049 homes the cursor, as in kitty.
    func testEnteringTheAlternateScreenWithMode1049HomesTheCursor() {
        fillRow(3)
        feed(csi("?1049h") + "Z")
        XCTAssertEqual(rows[0], "Z.........")
        XCTAssertEqual(rows[1], "..........")
    }

    func testLeavingTheAlternateScreenWithMode1049RestoresTheLastColumnWithoutAPendingWrap() {
        fillRow(3)
        feed(csi("?1049h") + csi("1;1H") + "xyz" + csi("?1049l") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Scrolling and line editing

    func testSUScrollsAndLeavesTheWrapPending() {
        fillRow(3)
        feed(csi("S") + "Z")
        XCTAssertEqual(rows[1], "abcdefghij")
        XCTAssertEqual(rows[2], "..........")
        XCTAssertEqual(rows[3], "Z.........")
    }

    func testSDScrollsAndLeavesTheWrapPending() {
        fillRow(3)
        feed(csi("T") + "Z")
        XCTAssertEqual(rows[2], "..........")
        XCTAssertEqual(rows[3], "Zbcdefghij")
    }

    func testILMovesToTheFirstColumnAndCancelsTheWrap() {
        fillRow(3)
        feed(csi("L") + "Z")
        XCTAssertEqual(rows[2], "Z.........")
        XCTAssertEqual(rows[3], "abcdefghij")
    }

    func testDLMovesToTheFirstColumnAndCancelsTheWrap() {
        feed(csi("4;1H") + "0123456789")
        fillRow(3)
        feed(csi("M") + "Z")
        XCTAssertEqual(rows[2], "Z123456789")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECFIScrollsLeftAndLeavesTheWrapPending() {
        fillRow(3)
        feed(esc("9") + "Z")
        XCTAssertEqual(rows[2], "bcdefghij.")
        XCTAssertEqual(rows[3], "Z.........")
    }

    /// kitty has no DECBI; away from the left margin it is one step left, so it acts as CUB 1 does.
    func testDECBICancelsTheWrapOnTheLastColumn() {
        fillRow(3)
        feed(esc("6") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECBIWithReverseWraparoundCancelsTheWrapOnTheLastColumn() {
        fillRow(3)
        feed(csi("?45h") + esc("6") + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Margins and resets

    func testDECSTBMHomesTheCursorAndCancelsTheWrap() {
        fillRow(3)
        feed(csi("1;5r") + "Z")
        XCTAssertEqual(rows[0], "Z.........")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECALNHomesTheCursorAndCancelsTheWrap() {
        fillRow(3)
        feed(esc("#8") + "Z")
        XCTAssertEqual(rows[0], "ZEEEEEEEEE")
        XCTAssertEqual(rows[3], "EEEEEEEEEE")
    }

    func testRISHomesTheCursorAndCancelsTheWrap() {
        fillRow(3)
        feed(esc("c") + "Z")
        XCTAssertEqual(rows[0], "Z.........")
        XCTAssertEqual(rows[3], "..........")
    }

    // MARK: - Double-width lines

    func testFillingADoubleWidthLineDefersTheWrap() {
        feed(csi("1;1H") + esc("#6") + "abcde")
        XCTAssertEqual(rows[0], "a|b|c|d|e|")
        XCTAssertEqual(rows[1], "..........")
        feed("Z")
        XCTAssertEqual(rows[0], "a|b|c|d|e|")
        XCTAssertEqual(rows[1], "Z.........")
    }

    func testCUBOnAFilledDoubleWidthLineCancelsTheWrapOnTheLastCharacter() {
        feed(csi("1;1H") + esc("#6") + "abcde" + csi("D") + "Z")
        XCTAssertEqual(rows[0], "a|b|c|d|Z|")
        XCTAssertEqual(rows[1], "..........")
    }

    func testCROnAFilledDoubleWidthLineMovesToTheFirstColumn() {
        feed(csi("1;1H") + esc("#6") + "abcde" + "\rZ")
        XCTAssertEqual(rows[0], "Z|b|c|d|e|")
        XCTAssertEqual(rows[1], "..........")
    }
}

/// Reverse wraparound on an 80-column screen, from esctest's test_BS_AfterNoWrappedInlines.
final class PendingWrapReverseWrapTests: PendingWrapTestCase {
    override class var width: Int32 { 80 }
    override class var height: Int32 { 25 }

    func testManyBackspacesWithReverseWraparoundGoBackAcrossRows() {
        let fill = String(repeating: "*", count: 78) + "\n"
        feed(csi("?7h") + csi("?45h") + csi("3;1H") + fill + fill + csi("5;5H"))
        feed(String(repeating: "\u{08}", count: 160))
        XCTAssertEqual(cursorPositionReport(), csi("3;5R"))
    }
}
