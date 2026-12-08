//
//  PendingWrapReportTests.swift
//  ModernTests
//
//  What the cursor reports say while a wrap is pending, and how restoring a DECCIR with DECRSPS
//  sets a pending wrap. As in xterm, CPR and DECXCPR report the column the cursor is on, which is
//  the last column while a wrap is pending, and DECCIR also sets bit 4 (value 8) of its Sflag byte.
//  xterm sets that bit whenever a wrap is pending, even with autowrap mode off, because the
//  pending wrap is recorded either way and autowrap mode is only checked when the next character
//  is printed.
//

import XCTest
@testable import iTerm2SharedARC

final class PendingWrapReportTests: PendingWrapTestCase {
    // MARK: - CPR and DECXCPR

    func testCPRReportsTheLastColumnWhileAWrapIsPending() {
        fillRow(3)
        XCTAssertEqual(cursorPositionReport(), csi("3;10R"))
    }

    func testDECXCPRReportsTheLastColumnWhileAWrapIsPending() {
        fillRow(3)
        XCTAssertEqual(extendedCursorPositionReport(), csi("?3;10;1R"))
    }

    func testCPRInOriginModeReportsTheLastColumnWhileAWrapIsPending() {
        feed(csi("?6h"))
        fillRow(3)
        XCTAssertEqual(cursorPositionReport(), csi("3;10R"))
    }

    func testCPRAfterCRReportsTheFirstColumn() {
        fillRow(3)
        feed("\r")
        XCTAssertEqual(cursorPositionReport(), csi("3;1R"))
    }

    func testCPRAfterAWrapReportsTheSecondColumnOfTheNextRow() {
        fillRow(3)
        feed("Z")
        XCTAssertEqual(cursorPositionReport(), csi("4;2R"))
    }

    // MARK: - DECCIR

    func testDECCIRReportsAPendingWrap() {
        fillRow(3)
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: true))
    }

    func testDECCIRDoesNotReportAPendingWrapOnTheLastColumnWithoutOne() {
        feed(csi("3;10H"))
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: false))
    }

    func testDECCIRDoesNotReportAPendingWrapAfterCR() {
        fillRow(3)
        feed("\r")
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 1, wrapPending: false))
    }

    func testDECCIRDoesNotReportAPendingWrapAfterCUB() {
        fillRow(3)
        feed(csi("D"))
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: false))
    }

    func testDECCIRDoesNotReportAPendingWrapAfterLF() {
        fillRow(3)
        feed("\n")
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 4, column: 10, wrapPending: false))
    }

    func testDECCIRReportsAPendingWrapAfterHT() {
        fillRow(3)
        feed("\t")
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: true))
    }

    func testDECCIRDoesNotReportAPendingWrapAfterDECRC() {
        fillRow(3)
        feed(esc("7") + csi("1;1H") + esc("8"))
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: false))
    }

    func testDECCIRReportsAPendingWrapWithAutowrapOff() {
        feed(csi("?7l"))
        fillRow(3)
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: true))
    }

    func testDECCIRReportsAPendingWrapAfterAWideCharacterInTheLastTwoColumns() {
        feed(csi("3;9H") + "中")
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 3, column: 10, wrapPending: true))
    }

    // MARK: - DECRSPS

    /// A DECCIR body for DECRSPS (DCS 1 $ t ... ST) that puts the cursor at the 1-based `row` and
    /// `column` with default renditions and character sets, and a pending wrap if `wrapPending`.
    private func restoreCursorInformation(row: Int, column: Int, wrapPending: Bool) -> String {
        let sflag = wrapPending ? "H" : "@"
        return "\u{1b}P1$t\(row);\(column);1;@;@;\(sflag);0;2;O;BBBB\u{1b}\\"
    }

    func testDECRSPSWithTheWrapFlagOnTheLastColumnMakesTheWrapPending() {
        fillRow(3)
        feed(csi("1;1H") + restoreCursorInformation(row: 3, column: 10, wrapPending: true) + "Z")
        XCTAssertEqual(rows[2], "abcdefghij")
        XCTAssertEqual(rows[3], "Z.........")
    }

    func testDECRSPSWithoutTheWrapFlagOnTheLastColumnDoesNotMakeTheWrapPending() {
        fillRow(3)
        feed(restoreCursorInformation(row: 3, column: 10, wrapPending: false) + "Z")
        XCTAssertEqual(rows[2], "abcdefghiZ")
        XCTAssertEqual(rows[3], "..........")
    }

    func testDECCIRRoundTripsThroughDECRSPS() {
        fillRow(3)
        guard let reply = rawCursorInformationReport() else {
            return
        }
        // The reply is DCS 1 $ u <body> ST; DECRSPS takes the same body as DCS 1 $ t <body> ST.
        let restore = reply.replacingOccurrences(of: "\u{1b}P1$u", with: "\u{1b}P1$t")
        feed(csi("1;1H") + restore + "Z")
        XCTAssertEqual(rows[0], "..........")
        XCTAssertEqual(rows[2], "abcdefghij")
        XCTAssertEqual(rows[3], "Z.........")
    }
}
