//
//  NSColorLabColorTests.swift
//  ModernTests
//
//  -[NSColor labColor] converts a color to CIE L*a*b* through its sRGB components. The expected
//  values are the standard D65 conversions of the sRGB primaries.
//

import XCTest
@testable import iTerm2SharedARC

final class NSColorLabColorTests: XCTestCase {
    private func assertLab(_ color: NSColor,
                           l: CGFloat, a: CGFloat, b: CGFloat,
                           file: StaticString = #filePath, line: UInt = #line) {
        let lab = color.labColor()
        XCTAssertEqual(lab.l, l, accuracy: 0.5, "L*", file: file, line: line)
        XCTAssertEqual(lab.a, a, accuracy: 0.5, "a*", file: file, line: line)
        XCTAssertEqual(lab.b, b, accuracy: 0.5, "b*", file: file, line: line)
    }

    func testPureGreen() {
        assertLab(NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), l: 87.73, a: -86.18, b: 83.18)
    }

    func testPureBlue() {
        assertLab(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), l: 32.30, a: 79.19, b: -107.86)
    }

    // Red and the grays do not depend on the order of green and blue.
    func testPureRedAndGray() {
        assertLab(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), l: 53.24, a: 80.09, b: 67.20)
        assertLab(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1), l: 53.39, a: 0, b: 0)
    }

    // Converting to L*a*b* and back gives the original color.
    func testRoundTrip() throws {
        let color = NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1)
        let back = try XCTUnwrap(NSColor.withLABColor(color.labColor()).usingColorSpace(.sRGB))
        XCTAssertEqual(back.redComponent, 0.2, accuracy: 0.01)
        XCTAssertEqual(back.greenComponent, 0.5, accuracy: 0.01)
        XCTAssertEqual(back.blueComponent, 0.9, accuracy: 0.01)
    }
}
