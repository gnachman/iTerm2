//
//  LegacyPasswordKeyOrderTests.swift
//  ModernTests
//
//  At a password prompt the cursor is replaced by a key image. The GPU renderer draws the key
//  after the text, a cursor guide drawn above the text and the kitty images over the text,
//  whatever the cursor's type. The legacy renderer must draw it at the same point, so that the
//  text in the cell and a translucent guide do not cover it for an underline or bar cursor.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class LegacyPasswordKeyOrderTests: LegacyCursorDrawingTestCase {
    // The key images are found in the bundle of the helper's class, so the helper must be the
    // app's own class, not a subclass defined in the tests.
    override func makeHelper() -> iTermTextDrawingHelper {
        return iTermTextDrawingHelper()
    }

    // A translucent cursor guide, which with native Powerline glyphs is drawn above the text.
    private var options: Options {
        var options = Options()
        options.passwordInput = true
        options.cursorGuide = true
        options.nativePowerlineGlyphs = true
        return options
    }

    // The largest difference between the cursor's cell in `a` and in `b`, and where it is.
    private func worstDifference(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> (CGFloat, String) {
        var worst: CGFloat = 0
        var report = ""
        for pixel in cursorCell() {
            let x = Self.components(a, pixel)
            let y = Self.components(b, pixel)
            let difference = max(abs(x.r - y.r), abs(x.g - y.g), abs(x.b - y.b))
            if difference > worst {
                worst = difference
                report = "\(pixel) is \(x), not \(y)"
            }
        }
        return (worst, report)
    }

    private func assertKeyIsDrawnAsForABlockCursor(_ cursor: Cursor, file: StaticString = #filePath, line: UInt = #line) {
        // A red letter on a white background in the cursor's cell. Over a light cell the key is
        // the dark one, which the letter and the guide would visibly change if drawn over it.
        let screen = screen(withTextAtCursor: "\u{1b}[31;107mW\u{1b}[m")
        let block = render(screen, cursor: .block, options: options)
        var withoutKey = options
        withoutKey.passwordInput = false
        withoutKey.cursorVisible = false
        let (keyDifference, _) = worstDifference(block, render(screen, cursor: .block, options: withoutKey))
        XCTAssertGreaterThan(keyDifference, 0.2, "no key was drawn", file: file, line: line)
        let (worst, report) = worstDifference(render(screen, cursor: cursor, options: options), block)
        XCTAssertLessThan(worst, 0.02, "the key is not drawn over the text and the guide: \(report)", file: file, line: line)
    }

    func testUnderlineCursorKeyIsDrawnOverTheTextAndTheGuide() {
        assertKeyIsDrawnAsForABlockCursor(.underline)
    }

    func testBarCursorKeyIsDrawnOverTheTextAndTheGuide() {
        assertKeyIsDrawnAsForABlockCursor(.bar)
    }
}
