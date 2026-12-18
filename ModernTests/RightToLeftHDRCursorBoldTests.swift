//
//  RightToLeftHDRCursorBoldTests.swift
//  ModernTests
//
//  The HDR cursor's bold character on a line with right-to-left text, in the legacy renderer.
//  See RightToLeftCursorCharacterTests.swift.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

extension LegacyRightToLeftCursorCharacterTests {
    // With an HDR cursor the character under a block cursor is drawn bold. It is the cursor's own
    // character that is bold: the cursor's cell looks as it does when that letter is bold itself.
    @objc func testHDRCursorBoldsTheCursorsOwnCharacter() {
        let plain = hebrewScreen(firstLetterAttributes: "")
        let bold = hebrewScreen(firstLetterAttributes: "\u{1b}[1m")
        let visual = visualColumnOfFirstLetter(plain)
        XCTAssertNotEqual(visual, 0, "the first letter is not displayed elsewhere")
        var options = Options(hdrHeadroom: Self.hdrHeadroom, boldAllowed: true)
        options.bidi = true
        options.cursorColumn = 0
        // Bold must look different in this font, or the test proves nothing.
        var hidden = options
        hidden.cursorVisible = false
        let plainWithoutCursor = render(plain, cursor: .block, options: hidden)
        let boldWithoutCursor = render(bold, cursor: .block, options: hidden)
        let cell = cellPixels(column: visual)
        XCTAssertTrue(cell.contains { rgbDifference(Self.components(plainWithoutCursor, $0), Self.components(boldWithoutCursor, $0)) > 0.1 },
                      "bold text is not drawn differently")

        let actual = renderExtended(plain, cursor: .block, options: options)
        let expected = renderExtended(bold, cursor: .block, options: options)
        var worst: CGFloat = 0
        var report = ""
        for pixel in cell where rgbDifference(actual(pixel), expected(pixel)) > worst {
            worst = rgbDifference(actual(pixel), expected(pixel))
            report = "\(pixel) is \(actual(pixel)), not \(expected(pixel))"
        }
        XCTAssertLessThan(worst, 0.02, report)
    }

}

// The largest difference between two colors in any component.
private func rgbDifference(_ a: LegacyCursorDrawingTestCase.RGB, _ b: LegacyCursorDrawingTestCase.RGB) -> CGFloat {
    return max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
}
