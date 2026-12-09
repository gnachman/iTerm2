//
//  SGRReportTests.swift
//  ModernTests
//
//  XTREPORTSGR (CSI Pt ; Pl ; Pb ; Pr # |) reports the graphic rendition shared by the cells of a
//  rectangle as an SGR sequence, as xterm does.
//

import XCTest
@testable import iTerm2SharedARC

final class SGRReportTests: PendingWrapTestCase {
    /// Prints "x" in the top left cell with `sgr` and returns the report for that cell.
    private func reportForCell(withSGR sgr: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) -> String? {
        feed(csi("1;1H") + csi(sgr + "m") + "x" + csi("0m"))
        return report(for: csi("1;1;1;1#|"), file: file, line: line)
    }

    func testNormalForegroundColors() {
        for i in 0..<8 {
            XCTAssertEqual(reportForCell(withSGR: "\(30 + i)"), csi("0;\(30 + i)m"))
        }
    }

    func testBrightForegroundColors() {
        for i in 0..<8 {
            XCTAssertEqual(reportForCell(withSGR: "\(90 + i)"), csi("0;\(90 + i)m"))
        }
    }

    func testNormalBackgroundColors() {
        for i in 0..<8 {
            XCTAssertEqual(reportForCell(withSGR: "\(40 + i)"), csi("0;\(40 + i)m"))
        }
    }

    func testBrightBackgroundColors() {
        for i in 0..<8 {
            XCTAssertEqual(reportForCell(withSGR: "\(100 + i)"), csi("0;\(100 + i)m"))
        }
    }

    func testBrightBackgroundSetByIndex() {
        XCTAssertEqual(reportForCell(withSGR: "48:5:8"), csi("0;100m"))
    }

    // ITU T.416 puts a color space id after the 2. Terminals have no color spaces to name, so
    // the report leaves it empty, as xterm does.

    func testDirectForegroundColorLeavesTheColorSpaceEmpty() {
        XCTAssertEqual(reportForCell(withSGR: "38:2::127:0:255"), csi("0;38:2::127:0:255m"))
    }

    func testDirectBackgroundColorLeavesTheColorSpaceEmpty() {
        XCTAssertEqual(reportForCell(withSGR: "48:2::127:0:255"), csi("0;48:2::127:0:255m"))
    }

    func testDirectColorSetWithAColorSpaceIsReportedWithAnEmptyOne() {
        XCTAssertEqual(reportForCell(withSGR: "38:2:0:127:0:255"), csi("0;38:2::127:0:255m"))
    }

    func testDirectColorSetWithSemicolonsIsReportedWithAnEmptyColorSpace() {
        XCTAssertEqual(reportForCell(withSGR: "38;2;127;0;255"), csi("0;38:2::127:0:255m"))
    }
}
