//
//  FontTableEqualityTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

/// Tests that two font tables compare equal only when their fonts, font
/// configuration and browser zoom are all the same.
final class FontTableEqualityTests: XCTestCase {
    private func asciiFontInfo() -> PTYFontInfo {
        return PTYFontInfo(font: NSFont.userFixedPitchFont(ofSize: 12)!)
    }

    private func nonASCIIFontInfo() -> PTYFontInfo {
        return PTYFontInfo(font: NSFont.userFixedPitchFont(ofSize: 14)!)
    }

    func testTablesWithoutNonASCIIFontDifferingOnlyInZoomAreNotEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 2.0)
        XCTAssertFalse(a.isEqual(b))
        XCTAssertFalse(b.isEqual(a))
    }

    func testTablesWithoutNonASCIIFontDifferingOnlyInZoomThatRoundsAlikeAreNotEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.25)
        XCTAssertFalse(a.isEqual(b))
        XCTAssertFalse(b.isEqual(a))
    }

    func testTablesWithNonASCIIFontDifferingOnlyInZoomThatRoundsAlikeAreNotEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 1.0)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 1.25)
        XCTAssertFalse(a.isEqual(b))
        XCTAssertFalse(b.isEqual(a))
    }

    func testTablesWithNonASCIIFontDifferingOnlyInZoomAreNotEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 1.0)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 2.0)
        XCTAssertFalse(a.isEqual(b))
        XCTAssertFalse(b.isEqual(a))
    }

    func testIdenticalTablesWithoutNonASCIIFontAreEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.25)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.25)
        XCTAssertTrue(a.isEqual(b))
        XCTAssertTrue(b.isEqual(a))
    }

    func testIdenticalTablesWithNonASCIIFontAreEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 1.25)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 1.25)
        XCTAssertTrue(a.isEqual(b))
        XCTAssertTrue(b.isEqual(a))
    }

    func testTableIsEqualToItself() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 1.25)
        XCTAssertTrue(a.isEqual(a))
        XCTAssertEqual(a.hash, a.hash)
    }
}
