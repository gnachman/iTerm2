//
//  LegacyHDRTextClampTests.swift
//  ModernTests
//
//  HDR text in the legacy renderer must reach the same brightness as in the GPU renderer, also
//  at gains where the boosted color is more than 1.0 above the normal color. A view's drawRect:
//  context clamps the components of a color to 1.0 when the color is set, while plusLighter
//  still builds up sums above 1.0 in the extended-range backing store. These tests draw into a
//  floating-point bitmap in plain sRGB, which behaves the same way, and compare it with a
//  bitmap in extended sRGB, which does not clamp and so shows the brightness the boost aims for.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class LegacyHDRTextClampTests: LegacyCursorDrawingTestCase {
    // White at this gain is about 3.29 when encoded, so the boost adds about 2.29 to white.
    private static let maximumGain = iTermHDRTextMaximumBrightness

    // The brightest red value in the cell at cursorCoord.
    private func brightestRed(_ pixels: (Pixel) -> RGB) -> CGFloat {
        return cursorCell().map { pixels($0).r }.max() ?? 0
    }

    // The brightest red in the cell holding `text` with HDR text at `gain`, drawn into a context
    // that clamps set colors and into one that does not.
    private func brightestRed(text: String,
                              gain: CGFloat,
                              boldAllowed: Bool = false) -> (clamping: CGFloat, extended: CGFloat) {
        let screen = screen(withTextAtCursor: text)
        var options = Options(cursorVisible: false)
        options.hdrText = true
        options.hdrTextBrightness = gain
        options.boldAllowed = boldAllowed
        let clamping = renderExtended(screen, cursor: .block, options: options, colorSpaceName: CGColorSpace.sRGB)
        let extended = renderExtended(screen, cursor: .block, options: options)
        return (brightestRed(clamping), brightestRed(extended))
    }

    private func assertClampingMatchesExtended(text: String,
                                               gain: CGFloat = maximumGain,
                                               boldAllowed: Bool = false,
                                               file: StaticString = #filePath,
                                               line: UInt = #line) {
        let red = brightestRed(text: text, gain: gain, boldAllowed: boldAllowed)
        XCTAssertGreaterThan(red.extended, 1.5,
                             "\(text.debugDescription) at gain \(gain) is not HDR text at all",
                             file: file, line: line)
        XCTAssertEqual(red.clamping, red.extended, accuracy: 0.01,
                       "\(text.debugDescription) at gain \(gain): the brightest red is \(red.clamping) in a context that clamps set colors, but \(red.extended) without the clamp",
                       file: file, line: line)
    }

    // A filled square in white reaches white encoded at the maximum gain: 16 times reference
    // white in linear light, 1.055 * 16^(1/2.4) - 0.055 when encoded. This is what the GPU
    // renderer draws.
    func testWhiteAtMaximumGainReachesFullBrightness() {
        let red = brightestRed(text: "\u{25A0}", gain: Self.maximumGain)
        let expected = 1.055 * pow(16, 1 / 2.4) - 0.055
        XCTAssertEqual(red.extended, expected, accuracy: 0.01)
        XCTAssertEqual(red.clamping, expected, accuracy: 0.01)
    }

    func testASCIIText() {
        assertClampingMatchesExtended(text: "W")
    }

    func testNonASCIIText() {
        assertClampingMatchesExtended(text: "\u{25A0}")
    }

    func testBoldText() {
        assertClampingMatchesExtended(text: "\u{1B}[1mW", boldAllowed: true)
    }

    func testBoldTextDrawnWithoutBoldFont() {
        assertClampingMatchesExtended(text: "\u{1B}[1mW", boldAllowed: false)
    }

    // Orange needs three passes for red and two for green at the maximum gain, and none for
    // blue, so each of the three channels must reach the same value with and without the clamp,
    // and that value must be the channel brightened 16 times in linear light.
    func testColoredText() {
        let screen = screen(withTextAtCursor: "\u{1B}[38;2;255;128;0m\u{25A0}")
        var options = Options(cursorVisible: false)
        options.hdrText = true
        options.hdrTextBrightness = Self.maximumGain
        options.trueColorText = true
        let clamping = renderExtended(screen, cursor: .block, options: options, colorSpaceName: CGColorSpace.sRGB)
        let extended = renderExtended(screen, cursor: .block, options: options)
        let cell = cursorCell()
        let brightest = { (pixels: (Pixel) -> RGB, channel: (RGB) -> CGFloat) -> CGFloat in
            return cell.map { channel(pixels($0)) }.max() ?? 0
        }
        // sRGB encoding and decoding, written out here so the expected values do not come from
        // the code under test.
        let linear = { (encoded: CGFloat) -> CGFloat in
            encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        let encode = { (light: CGFloat) -> CGFloat in
            light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055
        }
        let gain = Self.maximumGain
        let channels: [(name: String, value: (RGB) -> CGFloat, expected: CGFloat)] = [
            ("red", { $0.r }, encode(gain * linear(1))),
            ("green", { $0.g }, encode(gain * linear(128.0 / 255.0))),
            ("blue", { $0.b }, 0)
        ]
        for channel in channels {
            let withClamp = brightest(clamping, channel.value)
            let withoutClamp = brightest(extended, channel.value)
            XCTAssertEqual(withClamp, withoutClamp, accuracy: 0.01,
                           "The brightest \(channel.name) is \(withClamp) in a context that clamps set colors, but \(withoutClamp) without the clamp")
            XCTAssertEqual(withClamp, channel.expected, accuracy: 0.01,
                           "The brightest \(channel.name) is \(withClamp), not \(channel.expected)")
        }
        // Red needs three passes and green two, so the channels really take different numbers
        // of passes.
        XCTAssertGreaterThan(channels[0].expected, 3)
        XCTAssertGreaterThan(channels[1].expected, 1.5)
    }

    func testBoxDrawingCharacter() {
        assertClampingMatchesExtended(text: "\u{2588}")
    }

    func testUnderline() {
        assertClampingMatchesExtended(text: "\u{1B}[4m ")
    }

    func testCurlyUnderline() {
        assertClampingMatchesExtended(text: "\u{1B}[4:3m ")
    }

    func testStrikethrough() {
        assertClampingMatchesExtended(text: "\u{1B}[9m ")
    }

    // Across the range of gains, including those where the boost fits in one pass, the result
    // does not depend on whether the context clamps set colors.
    func testGainsAcrossTheRange() {
        for gain: CGFloat in [3, 4.95, 8, 16] {
            assertClampingMatchesExtended(text: "\u{25A0}", gain: gain)
        }
    }
}
