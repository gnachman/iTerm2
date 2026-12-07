//
//  HDRCursorFadeOverBoldColorTests.swift
//  ModernTests
//
//  The color of the letter under an HDR block cursor fading with Smooth Blink when bold text has
//  its own color (a custom Bold color, or “Brighten bold text” for ANSI colors). While the cursor
//  is brighter than white the letter is drawn bold, but its color is mixed toward the cursor's
//  text color from the letter's own color, which it shows once the cursor is gone, never from
//  its bold color. Both renderers do the same, so the letter does not change color when it stops
//  being bold partway through the fade.
//

import XCTest
import AppKit
import simd
@testable import iTerm2SharedARC

// The GPU renderer, through its real per-frame state.
final class MetalHDRCursorFadeOverBoldColorTests: MetalPerFrameStateTestCase {
    private static let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    // An alpha at which the HDR cursor on the test display is brighter than white, so its letter
    // is drawn bold, and one at which it is not.
    private static let boldAlpha = HDRCursorBoldSwitch.justAbove
    private static let regularAlpha = HDRCursorBoldSwitch.justBelow

    // A frame of `screen`, focused, on a display with HDRCursorBoldSwitch's headroom, with the
    // profile's HDR cursor on, bold text drawn bold, and the block cursor fading at `alpha`.
    // `customBoldColor` makes default-colored bold text red; `brightenBold` draws bold ANSI
    // colors in their bright variants.
    private func frame(_ screen: VT100Screen,
                       alpha: CGFloat,
                       customBoldColor: Bool = false,
                       brightenBold: Bool = false) -> iTermMetalPerFrameStateTestHelper {
        let colorMap = Self.makeColorMap()
        colorMap.setColor(Self.red, forKey: kColorMapBold)
        // ANSI red and bright red, which “Brighten bold text” uses for bold red text.
        colorMap.setColor(NSColor(srgbRed: 0.8, green: 0, blue: 0, alpha: 1), forKey: kColorMap8bitBase + 1)
        colorMap.setColor(NSColor(srgbRed: 1, green: 0.6, blue: 0.6, alpha: 1), forKey: kColorMap8bitBase + 9)
        let view = makeView(screen, colorMap: colorMap)
        view.textView.setUseBoldColor(customBoldColor, brighten: brightenBold)
        let helper = view.textView.drawingHelper!
        helper.cursorType = LegacyCursorDrawingTestCase.Cursor.block.type
        helper.cursorSmoothBlink = true
        helper.hdrCursorEnabled = true
        helper.boldAllowed = true
        return iTermMetalPerFrameStateTestHelper(textView: view.textView,
                                                 screen: screen,
                                                 headroom: HDRCursorBoldSwitch.headroom,
                                                 fadeAlpha: alpha)
    }

    private static func mix(_ a: vector_float4, _ b: vector_float4, _ t: CGFloat) -> vector_float4 {
        return simd_mix(a, b, vector_float4(repeating: Float(t)))
    }

    private static func assertClose(_ actual: vector_float4,
                                    _ expected: vector_float4,
                                    _ message: String,
                                    file: StaticString = #filePath,
                                    line: UInt = #line) {
        let difference = simd_reduce_max(simd_abs((actual - expected).xyz))
        XCTAssertLessThan(difference, 0.02, "\(message): \(actual), not \(expected)", file: file, line: line)
    }

    // The cursor's letter, "x", and a copy of it in the next cell that the cursor does not
    // cover, with `attributes` on both.
    private func screenWithLetters(_ attributes: String) -> VT100Screen {
        return screen(withTextAtCursor: attributes + "xx\u{1b}[m")
    }

    // Checks the letter under the cursor at `alpha`: its color is mixed toward the cursor's
    // text color from the color of the same letter beside the cursor, and it is drawn `bold`.
    private func assertCursorLetter(attributes: String,
                                    alpha: CGFloat,
                                    customBoldColor: Bool = false,
                                    brightenBold: Bool = false,
                                    bold: Bool,
                                    file: StaticString = #filePath,
                                    line: UInt = #line) {
        let screen = screenWithLetters(attributes)
        let state = frame(screen, alpha: alpha, customBoldColor: customBoldColor, brightenBold: brightenBold)
        XCTAssertTrue(state.cursorVisible, "the cursor is not drawn", file: file, line: line)
        let row = state.cursorCoord.y
        let column = state.cursorCoord.x
        let ownColor = state.foregroundColor(inRow: row, visualColumn: column + 1)
        let cursorText = state.cursorTextColor
        Self.assertClose(state.foregroundColor(inRow: row, visualColumn: column),
                         Self.mix(ownColor, cursorText, alpha),
                         "alpha \(alpha): the letter on the cursor",
                         file: file, line: line)
        XCTAssertEqual(state.boldnessOfGlyphs(inRow: row)[NSNumber(value: column)]?.boolValue, bold,
                       "alpha \(alpha): the letter on the cursor is not drawn \(bold ? "bold" : "regular")",
                       file: file, line: line)
        XCTAssertEqual(state.boldnessOfGlyphs(inRow: row)[NSNumber(value: column + 1)]?.boolValue, false,
                       "the letter beside the cursor is drawn bold",
                       file: file, line: line)
    }

    // Default-colored text with a red custom Bold color. The letter beside the cursor is white,
    // so the letter on the cursor is mixed from white even while it is drawn bold.
    func testCustomBoldColorWhileTheLetterIsBold() {
        assertCursorLetter(attributes: "", alpha: Self.boldAlpha, customBoldColor: true, bold: true)
    }

    // Once the cursor is no brighter than white the letter is regular and mixed from white, as
    // before.
    func testCustomBoldColorAfterTheLetterStopsBeingBold() {
        assertCursorLetter(attributes: "", alpha: Self.regularAlpha, customBoldColor: true, bold: false)
    }

    // ANSI red text with “Brighten bold text”: the letter is mixed from red, not bright red, while
    // it is drawn bold.
    func testBrightenBoldWhileTheLetterIsBold() {
        assertCursorLetter(attributes: "\u{1b}[31m", alpha: Self.boldAlpha, brightenBold: true, bold: true)
    }

    func testBrightenBoldAfterTheLetterStopsBeingBold() {
        assertCursorLetter(attributes: "\u{1b}[31m", alpha: Self.regularAlpha, brightenBold: true, bold: false)
    }

    // Text that is bold itself keeps its bold color on the cursor: the letter beside the cursor
    // is red, and the letter on the cursor is mixed from red.
    func testBoldTextKeepsItsBoldColor() {
        let screen = screenWithLetters("\u{1b}[1m")
        let state = frame(screen, alpha: Self.boldAlpha, customBoldColor: true)
        let row = state.cursorCoord.y
        let column = state.cursorCoord.x
        let ownColor = state.foregroundColor(inRow: row, visualColumn: column + 1)
        XCTAssertGreaterThan(ownColor.x - ownColor.y, 0.5, "the bold letter beside the cursor is \(ownColor), not red")
        Self.assertClose(state.foregroundColor(inRow: row, visualColumn: column),
                         Self.mix(ownColor, state.cursorTextColor, Self.boldAlpha),
                         "the bold letter on the cursor")
    }
}

// The legacy renderer, which the GPU renderer matches. It draws the letter bold and takes the
// color to mix from the line without the bold attribute.
final class LegacyHDRCursorFadeOverBoldColorTests: LegacyCursorDrawingTestCase {
    private static let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)

    // Default-colored text with a red custom Bold color under an HDR cursor bright enough to
    // draw its letter bold. The letter's color is mixed from white toward the cursor's blue text
    // color, so every pixel of it has as much red as green; a letter mixed from red would have
    // more red than green.
    func testCustomBoldColorWhileTheLetterIsBold() {
        let alpha = HDRCursorBoldSwitch.justAbove
        var options = Options(fadeAlpha: alpha, boldAllowed: true)
        options.hdrHeadroom = HDRCursorBoldSwitch.headroom
        options.boldForeground = Self.red
        let cell = cursorCell()

        // A bold letter without the cursor is red, or the option proves nothing.
        var hidden = options
        hidden.cursorVisible = false
        let bold = render(screen(withTextAtCursor: "\u{1b}[1mx\u{1b}[m"), cursor: .block, options: hidden)
        XCTAssertTrue(cell.contains { Self.components(bold, $0).r - Self.components(bold, $0).g > 0.5 },
                      "bold text is not drawn in the bold color")

        let bitmap = render(screen(withTextAtCursor: "x"), cursor: .block, options: options)
        let expected = Self.mix((1, 1, 1), (0, 0, 1), alpha)
        XCTAssertTrue(cell.contains { Self.close(Self.components(bitmap, $0), expected, 0.06) },
                      "no part of the letter is \(expected)")
        let reddened = cell.filter { Self.components(bitmap, $0).r - Self.components(bitmap, $0).g > 0.06 }
        XCTAssertEqual(reddened, [], "part of the letter is mixed from the bold color")
    }
}

private extension vector_float4 {
    var xyz: vector_float3 { vector_float3(x, y, z) }
}
