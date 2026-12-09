//
//  StreamModeAttributeChangeTests.swift
//  ModernTests
//
//  In stream mode (DECSACE 0 or 1, the default), DECCARA and DECRARA change the cells that hold
//  characters and leave unoccupied cells, which were never written or were erased, alone, as DEC
//  STD 070 says and xterm does. In rectangle mode (DECSACE 2) they change every cell.
//

import XCTest
@testable import iTerm2SharedARC

final class StreamModeAttributeChangeTests: PendingWrapTestCase {
    private func sgr(row: Int, column: Int,
                     file: StaticString = #filePath, line: UInt = #line) -> String? {
        report(for: csi("\(row);\(column);\(row);\(column)#|"), file: file, line: line)
    }

    func testDECCARAInStreamModeLeavesUnoccupiedCellsAlone() {
        feed(csi("1;1H") + "ab")
        feed(csi("1;1;2;5;4$r"))
        XCTAssertEqual(sgr(row: 1, column: 2), csi("0;4m"))
        XCTAssertEqual(sgr(row: 1, column: 4), csi("0m"))
        XCTAssertEqual(sgr(row: 2, column: 2), csi("0m"))
    }

    func testDECCARAInStreamModeChangesSpaces() {
        feed(csi("1;1H") + "a b")
        feed(csi("1;1;1;3;4$r"))
        XCTAssertEqual(sgr(row: 1, column: 2), csi("0;4m"))
    }

    func testDECCARAInStreamModeLeavesErasedCellsAlone() {
        feed(csi("1;1H") + "abcde" + csi("1;3H") + csi("K"))
        feed(csi("1;1;1;5;4$r"))
        XCTAssertEqual(sgr(row: 1, column: 2), csi("0;4m"))
        XCTAssertEqual(sgr(row: 1, column: 4), csi("0m"))
    }

    func testDECRARAInStreamModeLeavesUnoccupiedCellsAlone() {
        feed(csi("1;1H") + "ab")
        feed(csi("1;1;2;5;4$t"))
        XCTAssertEqual(sgr(row: 1, column: 2), csi("0;4m"))
        XCTAssertEqual(sgr(row: 1, column: 4), csi("0m"))
        XCTAssertEqual(sgr(row: 2, column: 2), csi("0m"))
    }

    func testDECCARAInRectangleModeChangesUnoccupiedCells() {
        feed(csi("1;1H") + "ab")
        feed(csi("2*x") + csi("1;1;2;5;4$r") + csi("*x"))
        XCTAssertEqual(sgr(row: 1, column: 2), csi("0;4m"))
        XCTAssertEqual(sgr(row: 1, column: 4), csi("0;4m"))
        XCTAssertEqual(sgr(row: 2, column: 2), csi("0;4m"))
    }

    func testDECRARAInRectangleModeChangesUnoccupiedCells() {
        feed(csi("2*x") + csi("1;1;2;5;4$t") + csi("*x"))
        XCTAssertEqual(sgr(row: 2, column: 2), csi("0;4m"))
    }

    // DECRARA with 0 reverses bold, underline, blink and inverse, as in the VT420 and xterm.

    func testDECRARAWithZeroReversesAllFourAttributes() {
        feed(csi("1;1H") + csi("1;4m") + "a" + csi("0m") + csi("5;7m") + "b" + csi("0m"))
        feed(csi("1;1;1;2;0$t"))
        XCTAssertEqual(sgr(row: 1, column: 1), csi("0;39;49;5;7m"))
        XCTAssertEqual(sgr(row: 1, column: 2), csi("0;1;4m"))
    }
}
