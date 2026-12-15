//
//  DECFRADefaultCharacterTests.swift
//  ModernTests
//
//  DECFRA (CSI Pch ; Pt ; Pl ; Pb ; Pr $ x) with the character omitted or 0 fills with spaces,
//  as in xterm.
//

import XCTest
@testable import iTerm2SharedARC

final class DECFRADefaultCharacterTests: PendingWrapTestCase {
    private func fillCorners() {
        feed(csi("1;1H") + "1" + csi("1;10H") + "2" + csi("5;1H") + "3" + csi("5;10H") + "4")
    }

    func testOmittedCharacterFillsTheScreenWithSpaces() {
        fillCorners()
        feed(csi("$x"))
        XCTAssertEqual(rows, Array(repeating: "          ", count: 5))
    }

    func testZeroCharacterFillsTheScreenWithSpaces() {
        fillCorners()
        feed(csi("0$x"))
        XCTAssertEqual(rows, Array(repeating: "          ", count: 5))
    }

    func testOmittedCharacterWithARectangleFillsOnlyIt() {
        feed(csi("1;1H") + "abcdefghij")
        feed(csi(";1;3;1;5$x"))
        XCTAssertEqual(rows[0], "ab   fghij")
    }

    func testAControlCharacterIsStillIgnored() {
        feed(csi("1;1H") + "abcdefghij")
        feed(csi("10;1;3;1;5$x"))
        XCTAssertEqual(rows[0], "abcdefghij")
    }
}
