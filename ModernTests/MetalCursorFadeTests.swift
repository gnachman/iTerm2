//
//  MetalCursorFadeTests.swift
//  ModernTests
//
//  The GPU renderer's block cursor fading with Smooth Blink, held to the same background values
//  as LegacyCursorFadeTests: the cell's background mixed toward the cursor's color by the fade
//  alpha, the real cursor guide renderer's tint showing through, and an HDR white scaled by the
//  fade alpha. The character's color comes from iTermMetalPerFrameState, which needs a text view,
//  so it is not checked here.
//

import XCTest
import Metal
import AppKit
@testable import iTerm2SharedARC

final class MetalCursorFadeTests: MetalCursorDrawingTestCase {
    // A pixel in the middle of the cursor.
    private func middleOfCursor(options: Options) throws -> (Int, Int) {
        let with = try renderCursor(.block, options: options)
        var hidden = options
        hidden.cursorVisible = false
        let pixels = changedPixels(with, try renderCursor(.block, options: hidden))
        return try XCTUnwrap(pixels.isEmpty ? nil : pixels[pixels.count / 2])
    }

    func testBackground() throws {
        for selected in [false, true] {
            let background: RGB = selected ? (0.4, 0.4, 0.4) : (0, 0, 0)
            let (x, y) = try middleOfCursor(options: Options(background: background))
            for alpha in LegacyCursorFadeTests.fadeAlphas {
                let expected = LegacyCursorFadeTests.expectedFade(alpha: alpha, selected: selected).background
                let rendered = try renderCursor(.block, options: Options(fadeAlpha: alpha, background: background))
                XCTAssertTrue(Self.close(rendered.color(x, y), expected, 0.03),
                              "selected=\(selected) alpha \(alpha): \(rendered.color(x, y)), not \(expected)")
            }
        }
    }

    // B in LegacyCursorFadeTests' pixel-by-pixel tests: at each of their alphas, every pixel the
    // cursor covers is the background mixed toward the cursor's color by the alpha, and every
    // other pixel is the background, also with the cell spacing of 120% those tests use, where
    // the cursor is the glyphs' height. The glyphs' colors come from iTermMetalPerFrameState,
    // which needs a text view, so G is not checked here.
    func testEveryPixelUnderTheFadingCursor() throws {
        let background: RGB = (0, 0, 0)
        let cursor: RGB = (0, 1, 0)
        for taller in [false, true] {
            var base = Options()
            if taller {
                base.cellPoints = CGSize(width: 10, height: 24)
                base.cellPointsWithoutSpacing = CGSize(width: 10, height: 20)
            }
            var hidden = base
            hidden.cursorVisible = false
            let covered = changedPixels(try renderCursor(.block, options: base), try renderCursor(.block, options: hidden))
            let rows = Set(covered.map(\.1))
            XCTAssertEqual(rows.count, 20, "taller=\(taller): the cursor is not the glyphs' height")
            let coveredSet = Set(covered.map { $0.0 * 100_000 + $0.1 })
            for alpha in LegacyCursorFadeTests.formulaAlphas {
                var options = base
                options.fadeAlpha = alpha
                let rendered = try renderCursor(.block, options: options)
                var worst: CGFloat = 0
                var report = ""
                for y in 0..<rendered.height {
                    for x in 0..<rendered.width {
                        let expected = coveredSet.contains(x * 100_000 + y) ? LegacyCursorDrawingTestCase.mix(background, cursor, alpha) : background
                        let actual = rendered.color(x, y)
                        let difference = LegacyCursorFadeTests.difference(actual, expected)
                        if difference > worst {
                            worst = difference
                            report = "(\(x),\(y)) is \(actual), not \(expected)"
                        }
                    }
                }
                XCTAssertLessThan(worst, 0.03, "taller=\(taller) alpha \(alpha): \(report)")
            }
        }
    }

    // Underline and bar cursors fading over a red cell or the cursor guide are mixed with what is
    // there by the fade alpha, the values LegacyCursorFadeTests holds the legacy renderer to.
    func testUnderlineAndBarCursorsMixWithWhatIsUnderThem() throws {
        let red: RGB = (1, 0, 0)
        for cursor in [Cursor.underline, .bar] {
            var base = Options(background: red)
            var hidden = base
            hidden.cursorVisible = false
            let covered = changedPixels(try renderCursor(cursor, options: base), try renderCursor(cursor, options: hidden))
            XCTAssertFalse(covered.isEmpty, "\(cursor): no cursor drawn")
            base.fadeAlpha = 0.5
            let half = try renderCursor(cursor, options: base)
            let expected = LegacyCursorDrawingTestCase.mix(red, (0, 1, 0), 0.5)
            for (x, y) in covered {
                XCTAssertTrue(Self.close(half.color(x, y), expected, 0.03), "\(cursor) over red at (\(x),\(y)): \(half.color(x, y)), not \(expected)")
            }
            // The guide is brighter along the edges of its row, so the value under each pixel is
            // read from the guide drawn without a cursor.
            var overGuide = Options(fadeAlpha: 0.5)
            overGuide.cursorGuideColor = LegacyCursorDrawingTestCase.cursorGuideColor
            let guided = try renderCursor(cursor, options: overGuide)
            var guideOnly = overGuide
            guideOnly.cursorVisible = false
            let guide = try renderCursor(cursor, options: guideOnly)
            for (x, y) in covered {
                let expectedOverGuide = LegacyCursorDrawingTestCase.mix(guide.color(x, y), (0, 1, 0), 0.5)
                XCTAssertTrue(Self.close(guided.color(x, y), expectedOverGuide, 0.03),
                              "\(cursor) over the guide at (\(x),\(y)): \(guided.color(x, y)), not \(expectedOverGuide)")
            }
        }
    }

    // The GPU renderer's real cursor guide (white at 0.25, the legacy test's guide), drawn under
    // the cursor as the driver draws it, shows through the fading cursor.
    func testCursorGuideShowsThrough() throws {
        let guideColor = LegacyCursorDrawingTestCase.cursorGuideColor
        let guide: RGB = (0.25, 0.25, 0.25)
        var guideOptions = Options()
        guideOptions.cursorGuideColor = guideColor
        let (x, y) = try middleOfCursor(options: guideOptions)
        for alpha: CGFloat in [0.75, 0.25, 0.05] {
            let expected = LegacyCursorDrawingTestCase.mix(guide, (0, 1, 0), alpha)
            var options = Options(fadeAlpha: alpha)
            options.cursorGuideColor = guideColor
            let rendered = try renderCursor(.block, options: options)
            XCTAssertTrue(Self.close(rendered.color(x, y), expected, 0.03), "alpha \(alpha): \(rendered.color(x, y)), not \(expected)")
        }
    }

    func testHDRCursor() throws {
        let (x, y) = try middleOfCursor(options: Options())
        for alpha: CGFloat in [1, 0.99, 0.5] {
            let rendered = try renderCursor(.block, options: Options(fadeAlpha: alpha, hdrHeadroom: LegacyCursorDrawingTestCase.hdrHeadroom))
            let value = alpha * LegacyCursorDrawingTestCase.hdrWhite
            XCTAssertTrue(Self.close(rendered.color(x, y), (value, value, value), 0.03), "alpha \(alpha): \(rendered.color(x, y)), not \(value)")
        }
    }
}
