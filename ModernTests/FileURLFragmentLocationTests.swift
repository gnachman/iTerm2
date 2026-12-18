//
//  FileURLFragmentLocationTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

final class FileURLFragmentLocationTests: XCTestCase {
    private func parse(_ fragment: String) -> (String?, String?)? {
        guard let location = iTermFileURLFragmentLocation(fragment: fragment) else {
            return nil
        }
        return (location.lineNumber, location.columnNumber)
    }

    private func assertParses(_ fragment: String,
                              line: String,
                              column: String?,
                              file: StaticString = #filePath,
                              lineNumber: UInt = #line) {
        guard let (actualLine, actualColumn) = parse(fragment) else {
            XCTFail("Failed to parse \(fragment)", file: file, line: lineNumber)
            return
        }
        XCTAssertEqual(actualLine, line, file: file, line: lineNumber)
        XCTAssertEqual(actualColumn, column, file: file, line: lineNumber)
    }

    func testBareLine() {
        assertParses("10", line: "10", column: nil)
    }

    func testBareLineAndColumn() {
        assertParses("10:5", line: "10", column: "5")
    }

    func testGitHubLine() {
        assertParses("L10", line: "10", column: nil)
    }

    func testGitHubRange() {
        assertParses("L10-L20", line: "10", column: nil)
    }

    func testGitHubRangeWithoutSecondL() {
        assertParses("L10-20", line: "10", column: nil)
    }

    func testGitHubLineWithColonColumn() {
        assertParses("L10:5", line: "10", column: "5")
    }

    func testGitHubLineWithCColumn() {
        assertParses("L10C5", line: "10", column: "5")
    }

    func testGitHubRangeWithColumns() {
        assertParses("L10C5-L20C3", line: "10", column: "5")
    }

    func testBareRange() {
        assertParses("10-20", line: "10", column: nil)
    }

    func testAnchorIsNotALocation() {
        XCTAssertNil(parse("installation"))
    }

    func testAnchorStartingWithLIsNotALocation() {
        XCTAssertNil(parse("Lists"))
    }

    func testTrailingGarbageIsNotALocation() {
        XCTAssertNil(parse("10abc"))
    }

    func testEmptyIsNotALocation() {
        XCTAssertNil(parse(""))
    }

    func testNonASCIIDigitsAreNotALocation() {
        XCTAssertNil(parse("١٠"))
    }
}
