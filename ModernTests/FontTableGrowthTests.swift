//
//  FontTableGrowthTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

/// Tests that growing a font table, as Make Text Bigger and Make Text Smaller
/// do, grows the special exceptions in the configuration string that callers
/// save to the profile, and not only in the table's own configuration.
final class FontTableGrowthTests: XCTestCase {
    // One special exception with its own point size and one without.
    private let configString = """
        {"entries":[{"start":57344,"count":16,"fontName":"Monaco","pointSize":12},\
        {"start":57600,"count":16,"fontName":"Menlo"}],"version":2}
        """

    private func table() -> FontTable {
        return FontTable(defaultFont: PTYFontInfo(font: NSFont.userFixedPitchFont(ofSize: 12)!),
                         nonAsciiFont: PTYFontInfo(font: NSFont.userFixedPitchFont(ofSize: 12)!),
                         configString: configString,
                         browserZoom: 1.0)
    }

    private func entries(of table: FontTable) throws -> [FontTable.Entry] {
        let string = try XCTUnwrap(table.configString)
        return try XCTUnwrap(FontTable.Config(string: string)).entries
    }

    func testGrowingGrowsSavedSpecialExceptionPointSize() throws {
        let grown = try entries(of: table().fontTable(grownBy: 2))
        XCTAssertEqual(grown.count, 2)
        XCTAssertEqual(grown.first { $0.fontName == "Monaco" }?.pointSize, 14)
        // An exception without its own size follows the main font, so it stays without one.
        let menlo = try XCTUnwrap(grown.first { $0.fontName == "Menlo" })
        XCTAssertNil(menlo.pointSize)
    }

    func testShrinkingShrinksSavedSpecialExceptionPointSize() throws {
        let shrunk = try entries(of: table().fontTable(grownBy: -1))
        XCTAssertEqual(shrunk.first { $0.fontName == "Monaco" }?.pointSize, 11)
    }

    // Shrinking a special exception's own size stops at 2 points, the
    // smallest size the main and non-ASCII fonts take, instead of going to
    // zero or below.
    func testShrinkingStopsSpecialExceptionPointSizeAtTwo() throws {
        let shrunk = try entries(of: table().fontTable(grownBy: -11))
        XCTAssertEqual(shrunk.first { $0.fontName == "Monaco" }?.pointSize, 2)
        let shrunkFurther = try entries(of: table().fontTable(grownBy: -20))
        XCTAssertEqual(shrunkFurther.first { $0.fontName == "Monaco" }?.pointSize, 2)
    }

    // Growing a special exception's own size stops at 200 points, the
    // largest size the main and non-ASCII fonts take.
    func testGrowingStopsSpecialExceptionPointSizeAt200() throws {
        let grown = try entries(of: table().fontTable(grownBy: 250))
        XCTAssertEqual(grown.first { $0.fontName == "Monaco" }?.pointSize, 200)
    }

    // Growing by zero returns the table unchanged, with its original string.
    func testGrowingByZeroKeepsTheConfigurationString() {
        let original = table()
        XCTAssertEqual(original.fontTable(grownBy: 0).configString, configString)
    }
}
