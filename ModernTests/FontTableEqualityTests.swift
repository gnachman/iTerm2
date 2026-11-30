//
//  FontTableEqualityTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

/// Tests that two font tables compare equal only when their fonts and font
/// configuration are the same and their browser zooms are the same within
/// FontTable.browserZoomTolerance.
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

    /// A session that has zoomed in nine steps from 100% holds the zoom
    /// reached by adding 0.05 to 1.0 nine times, one step at a time, which
    /// is 1.4500000000000004. The session stores that zoom in its profile
    /// multiplied by 100, and a table built from the profile divides it by
    /// 100, which yields 1.4500000000000002. Both tables mean 145%.
    func testZoomThatWentThroughTheProfileIsEqualToTheOriginal() {
        let zoom: CGFloat = 1.4500000000000004
        let profile: [AnyHashable: Any] = [KEY_USE_NONASCII_FONT: false,
                                           KEY_BROWSER_ZOOM: zoom * 100.0]
        let fromProfile = FontTable.fontTable(forProfile: profile)
        XCTAssertEqual(fromProfile.browserZoom, 1.4500000000000002)
        XCTAssertNotEqual(fromProfile.browserZoom, zoom)

        let original = FontTable(ascii: fromProfile.asciiFont, nonAscii: nil, browserZoom: zoom)
        XCTAssertTrue(original.isEqual(fromProfile))
        XCTAssertTrue(fromProfile.isEqual(original))
    }

    /// Zooming in five steps from 100% sums 0.05 five times, which yields
    /// 1.2500000000000002 rather than 1.25. Both tables mean 125%.
    func testZoomReachedByStepsIsEqualToTheZoomItShouldReach() {
        var stepped = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0)
        for _ in 0..<5 {
            stepped = stepped.fontTable(grownBy: 1)
        }
        XCTAssertEqual(stepped.browserZoom, 1.2500000000000002)
        XCTAssertNotEqual(stepped.browserZoom, 1.25)

        let literal = FontTable(ascii: stepped.asciiFont, nonAscii: nil, browserZoom: 1.25)
        XCTAssertTrue(stepped.isEqual(literal))
        XCTAssertTrue(literal.isEqual(stepped))
    }

    func testZoomsOneStepApartAreNotEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.05)
        XCTAssertFalse(a.isEqual(b))
        XCTAssertFalse(b.isEqual(a))
    }

    func testZoomsDifferingByJustMoreThanTheToleranceAreNotEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0006)
        XCTAssertFalse(a.isEqual(b))
        XCTAssertFalse(b.isEqual(a))
    }

    func testZoomsDifferingByJustLessThanTheToleranceAreEqual() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0)
        let b = FontTable(ascii: asciiFontInfo(), nonAscii: nil, browserZoom: 1.0004)
        XCTAssertTrue(a.isEqual(b))
        XCTAssertTrue(b.isEqual(a))
    }

    func testTableIsEqualToItself() {
        let a = FontTable(ascii: asciiFontInfo(), nonAscii: nonASCIIFontInfo(), browserZoom: 1.25)
        XCTAssertTrue(a.isEqual(a))
        XCTAssertEqual(a.hash, a.hash)
    }
}
