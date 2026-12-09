//
//  RectangleOriginModeTests.swift
//  ModernTests
//
//  In origin mode, the rectangle of DECFRA, DECERA and DECCARA is relative to the margins and
//  each corner is clamped to them, as in xterm, so a rectangle cannot reach outside the margins.
//

import XCTest
@testable import iTerm2SharedARC

final class RectangleOriginModeTests: PendingWrapTestCase {
    /// Fills the screen with letters, sets margins at rows and columns 2 through 5, and turns on
    /// origin mode.
    private func prepare() {
        for row in 1...5 {
            feed(csi("\(row);1H") + "abcdefghij")
        }
        feed(csi("?69h") + csi("2;5s") + csi("2;5r") + csi("?6h"))
    }

    private func finish() {
        feed(csi("?6l") + csi("r") + csi("?69l"))
    }

    func testDECFRAInsideTheMarginsIsRelativeToThem() {
        prepare()
        feed(csi("37;1;1;2;2$x"))
        finish()
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "a%%defghij")
        XCTAssertEqual(rows[2], "a%%defghij")
        XCTAssertEqual(rows[3], "abcdefghij")
    }

    func testDECFRAReachingPastTheMarginsIsClampedToThem() {
        prepare()
        // Rows and columns 5 through 8 of the region are 6 through 9 on the screen; clamped
        // to the margins, that is the single cell at row 5, column 5.
        feed(csi("37;5;5;8;8$x"))
        finish()
        XCTAssertEqual(rows[3], "abcdefghij")
        XCTAssertEqual(rows[4], "abcd%fghij")
    }

    func testDECERAReachingPastTheMarginsIsClampedToThem() {
        prepare()
        feed(csi("3;3;9;9$z"))
        finish()
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[3], "abc  fghij")
        XCTAssertEqual(rows[4], "abc  fghij")
    }

    func testDECCARAReachingPastTheMarginsIsClampedToThem() {
        prepare()
        feed(csi("4;4;9;9;1$r"))
        finish()
        let codes = { (row: Int, column: Int) -> String? in
            self.report(for: self.csi("\(row);\(column);\(row);\(column)#|"))
        }
        XCTAssertEqual(codes(5, 5), csi("0;1m"))
        XCTAssertEqual(codes(5, 6), csi("0m"))
        XCTAssertEqual(codes(4, 5), csi("0m"))
    }
}
