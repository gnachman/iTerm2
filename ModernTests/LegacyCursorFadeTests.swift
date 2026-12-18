//
//  LegacyCursorFadeTests.swift
//  ModernTests
//
//  A block cursor fading with Smooth Blink in the legacy renderer, which must look as it does in
//  the GPU renderer: the cell's background mixed toward the cursor's color, and the character
//  drawn once, opaque, in a color between its displayed color and the cursor's text color, both
//  by the fade alpha; anything already drawn under the cursor (a cursor guide, for example) shows
//  through; an HDR cursor keeps its HDR white scaled by the fade alpha. Neither end of the fade
//  jumps, and cursors that do not fade are drawn as before. MetalCursorFadeTests holds the GPU
//  renderer to the same background values.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

class LegacyCursorFadeTests: LegacyCursorDrawingTestCase {
    // The fade alphas the tests check. At 1 the cursor is not fading.
    static let fadeAlphas: [CGFloat] = [1, 0.75, 0.5, 0.25, 0.05]

    // The colors the GPU renderer gives the cell of a block cursor fading at `alpha`: its
    // background mixed toward the cursor's color, and its character in a color between its
    // displayed color and the cursor's text color, both by the fade alpha.
    static func expectedFade(alpha: CGFloat, selected: Bool) -> (background: RGB, glyph: RGB) {
        let cursor: RGB = (0, 1, 0)
        let cursorText: RGB = (0, 0, 1)
        let background: RGB = selected ? (0.4, 0.4, 0.4) : (0, 0, 0)
        let text: RGB = selected ? (1, 1, 0) : (1, 1, 1)
        return (mix(background, cursor, alpha), mix(text, cursorText, alpha))
    }

    // The background at the cell's top left corner, which the square does not cover.
    private func corner(_ bitmap: NSBitmapImageRep) -> RGB {
        let cell = cursorCell()
        return Self.components(bitmap, Pixel(x: cell[0].x + 1, y: cell[0].y + 1))
    }

    // Checks the background and the solid part of a black square in the cursor's cell at each
    // fade alpha.
    private func assertFade(text: String, selected: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let screen = screen(withTextAtCursor: text)
        for alpha in Self.fadeAlphas {
            let bitmap = render(screen, cursor: .block, options: Options(fadeAlpha: alpha, selected: selected))
            let expected = Self.expectedFade(alpha: alpha, selected: selected)
            let background = corner(bitmap)
            XCTAssertTrue(Self.close(background, expected.background, 0.04),
                          "\(text) selected=\(selected) alpha \(alpha): the background is \(background), not \(expected.background)",
                          file: file, line: line)
            let glyph = cursorCell().filter { Self.close(Self.components(bitmap, $0), expected.glyph, 0.06) }
            XCTAssertGreaterThan(glyph.count, 3,
                                 "\(text) selected=\(selected) alpha \(alpha): no part of the character is \(expected.glyph)",
                                 file: file, line: line)
        }
    }

    func testPlainText() {
        assertFade(text: "\u{25A0}", selected: false)
    }

    func testSelectedText() {
        assertFade(text: "\u{25A0}", selected: true)
    }

    func testBoldText() {
        assertFade(text: "\u{1b}[1m\u{25A0}\u{1b}[m", selected: false)
    }

    // With Highlight Cursor Line on, the fading cursor is mixed over the guide's tint, as in the
    // GPU renderer (MetalCursorFadeTests draws the same guide): the guide, white at 0.25 over
    // black, shows through the cell.
    func testCursorGuideShowsThrough() {
        let screen = screen(withTextAtCursor: "")
        for alpha: CGFloat in [0.75, 0.25, 0.05] {
            let bitmap = render(screen, cursor: .block, options: Options(fadeAlpha: alpha, cursorGuide: true))
            let expected = Self.mix((0.25, 0.25, 0.25), (0, 1, 0), alpha)
            XCTAssertTrue(Self.close(corner(bitmap), expected, 0.04), "alpha \(alpha): \(corner(bitmap)), not \(expected)")
        }
    }

    // An HDR block cursor keeps its HDR white scaled by the fade alpha, as the GPU renderer draws
    // it: alpha times the white over black.
    func testHDRCursor() {
        let screen = screen(withTextAtCursor: "")
        let cell = cursorCell()
        for alpha: CGFloat in [1, 0.99, 0.5] {
            let color = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: alpha, hdrHeadroom: Self.hdrHeadroom))
            let value = alpha * Self.hdrWhite
            let pixel = color(Pixel(x: cell[0].x + 1, y: cell[0].y + 1))
            XCTAssertTrue(Self.close(pixel, (value, value, value), 0.04), "alpha \(alpha): \(pixel), not \(value)")
        }
    }

    // Minimum contrast changes the color of dark text on a dark background. The fading cursor's
    // character starts from the color the text pass shows: the same character in the next cell,
    // with no cursor on it.
    func testMinimumContrast() {
        let screen = screen(withTextAtCursor: "\u{25A0}\u{25A0}")
        let alpha: CGFloat = 0.05
        let bitmap = render(screen,
                            cursor: .block,
                            options: Options(fadeAlpha: alpha,
                                             foreground: NSColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1),
                                             minimumContrast: 1))
        let neighbor = cursorCell().map { Pixel(x: $0.x + Int(Self.cellSize.width), y: $0.y) }
        // The brightest pixel of each square is a solid one.
        func brightness(_ c: RGB) -> CGFloat {
            return c.r + c.g + c.b
        }
        func brightest(_ pixels: [Pixel]) -> RGB {
            var best: RGB = (0, 0, 0)
            for pixel in pixels {
                let c = Self.components(bitmap, pixel)
                if brightness(c) > brightness(best) {
                    best = c
                }
            }
            return best
        }
        let own = brightest(neighbor)
        XCTAssertGreaterThan(own.r, 0.3, "minimum contrast did not lighten the text")
        let expected = Self.mix(own, (0, 0, 1), alpha)
        let glyph = cursorCell().filter { Self.close(Self.components(bitmap, $0), expected, 0.06) }
        XCTAssertGreaterThan(glyph.count, 3, "no part of the character is \(expected); the text pass shows \(own)")
    }

    // MARK: - Every pixel of the cell, as the GPU renderer draws it

    // The fade alphas the pixel-by-pixel tests check.
    static let formulaAlphas: [CGFloat] = [0.99, 0.75, 0.5, 0.25, 0.01]

    // The largest difference between two colors in any component.
    static func difference(_ a: RGB, _ b: RGB) -> CGFloat {
        return max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
    }

    // The GPU renderer draws each glyph pixel of a fading block cursor's cell once, with the
    // glyph's coverage c, in a color G between the character's displayed color and the cursor's
    // text color by the fade alpha, over B, the cell under the cursor's fill at that alpha:
    // c·G + (1 - c)·B. The legacy renderer draws the character once over the fill in G, so every
    // pixel must lie between B and G. With `exact`, a pixel the glyph covers fully must also be
    // G, and an edge pixel within 0.06 of c·G + (1 - c)·B. That holds when font smoothing is off.
    // With font smoothing on, Core Graphics thickens a glyph by an amount that depends on its
    // color, so a glyph drawn in G covers other pixels than the same glyph in its own color; the
    // largest deviations are printed either way.
    //
    // `text` is written at the cursor's cell on an otherwise empty screen. c comes from the same
    // screen drawn with no cursor, from the red component, in which the text's color differs
    // from the background's. B comes from an empty screen drawn with the same fading cursor.
    private func assertEveryPixelMatchesTheGPU(_ text: String,
                                               options base: Options = Options(),
                                               alphas: [CGFloat] = formulaAlphas,
                                               exact: Bool = true,
                                               file: StaticString = #filePath,
                                               line: UInt = #line) {
        let screen = screen(withTextAtCursor: text)
        let empty = makeScreen()
        let foreground: RGB = base.selected ? (1, 1, 0) : (1, 1, 1)
        let cursorText: RGB = (0, 0, 1)
        var hidden = base
        hidden.cursorVisible = false
        let plain = render(screen, cursor: .block, options: hidden)
        let emptyPlain = render(empty, cursor: .block, options: hidden)
        let cell = cellPixels(column: Self.cursorCoord.x, cellSize: base.cellSize, scale: base.scale)
        func coverage(_ pixel: Pixel) -> CGFloat {
            let background = Self.components(emptyPlain, pixel)
            return (Self.components(plain, pixel).r - background.r) / (foreground.r - background.r)
        }
        XCTAssertTrue(cell.contains { coverage($0) > 0.995 },
                      "\(text): no pixel is fully covered by the character", file: file, line: line)
        for alpha in alphas {
            var options = base
            options.fadeAlpha = alpha
            let fading = render(screen, cursor: .block, options: options)
            let emptyFading = render(empty, cursor: .block, options: options)
            let glyph = Self.mix(foreground, cursorText, alpha)
            var worstInterior: CGFloat = 0
            var worstEdge: CGFloat = 0
            var interiorReport = ""
            var edgeReport = ""
            var outside = [String]()
            for pixel in cell {
                let c = coverage(pixel)
                let under = Self.components(emptyFading, pixel)
                let actual = Self.components(fading, pixel)
                if c > 0.995 {
                    let difference = Self.difference(actual, glyph)
                    if difference > worstInterior {
                        worstInterior = difference
                        interiorReport = "\(pixel) is \(actual), not \(glyph)"
                    }
                    continue
                }
                let expected = Self.mix(under, glyph, c)
                let difference = Self.difference(actual, expected)
                if difference > worstEdge {
                    worstEdge = difference
                    edgeReport = "\(pixel) with coverage \(c) is \(actual), not \(expected)"
                }
                func between(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> Bool {
                    return v >= min(a, b) - 0.02 && v <= max(a, b) + 0.02
                }
                if !(between(actual.r, under.r, glyph.r) && between(actual.g, under.g, glyph.g) && between(actual.b, under.b, glyph.b)) {
                    outside.append("\(pixel) is \(actual), outside \(under) to \(glyph)")
                }
            }
            print("CURSOR-FADE-DEVIATION \(name) \(text.debugDescription) alpha \(alpha): interior \(worstInterior) \(interiorReport); edge \(worstEdge) \(edgeReport)")
            if exact {
                XCTAssertLessThan(worstInterior, 0.02, "\(text) alpha \(alpha): \(interiorReport)", file: file, line: line)
                XCTAssertLessThan(worstEdge, 0.06, "\(text) alpha \(alpha): \(edgeReport)", file: file, line: line)
            }
            XCTAssertTrue(outside.isEmpty, "\(text) alpha \(alpha): \(outside.prefix(3))", file: file, line: line)
        }
    }

    // The pixels of `cells` cells at `column` on the cursor's row, at `scale` pixels per point.
    private func cellPixels(column: Int32, cells: Int = 1, cellSize: NSSize, scale: Int) -> [Pixel] {
        return cellPixels(column: column, cells: cells, cellSize: cellSize).flatMap { point in
            (0..<scale).flatMap { dy in
                (0..<scale).map { dx in Pixel(x: point.x * scale + dx, y: point.y * scale + dy) }
            }
        }
    }

    // Options with font smoothing off: thin strokes always on, which turns smoothing off for
    // grayscale antialiasing.
    private func withoutSmoothing(_ options: Options = Options()) -> Options {
        var result = options
        result.thinStrokes = iTermThinStrokesSetting(rawValue: 3)!
        return result
    }

    func testEveryPixelOfPlainText() {
        assertEveryPixelMatchesTheGPU("e", options: withoutSmoothing())
    }

    func testEveryPixelOfBoldText() {
        assertEveryPixelMatchesTheGPU("\u{1b}[1me\u{1b}[m", options: withoutSmoothing())
    }

    func testEveryPixelOfSelectedText() {
        assertEveryPixelMatchesTheGPU("e", options: withoutSmoothing(Options(selected: true)))
    }

    func testEveryPixelOfUnderlinedText() {
        assertEveryPixelMatchesTheGPU("\u{1b}[4me\u{1b}[m", options: withoutSmoothing())
    }

    func testEveryPixelOfStruckThroughText() {
        assertEveryPixelMatchesTheGPU("\u{1b}[9me\u{1b}[m", options: withoutSmoothing())
    }

    // A rounded box-drawing corner, which the renderer draws as a path instead of a glyph.
    func testEveryPixelOfABoxDrawingCharacter() {
        assertEveryPixelMatchesTheGPU("\u{256D}", options: withoutSmoothing())
    }

    // Cell spacing of 120%: the cursor's fill is the glyphs' height, shorter than the cell. The
    // character is drawn in G in the whole cell, as on a cursor that does not fade.
    func testEveryPixelWithTallerCells() {
        assertEveryPixelMatchesTheGPU("e", options: withoutSmoothing(Options(cellSize: NSSize(width: 10, height: 24),
                                                                             cellSizeWithoutSpacing: NSSize(width: 10, height: 20))))
    }

    func testEveryPixelAtTwiceTheScale() {
        assertEveryPixelMatchesTheGPU("e", options: withoutSmoothing(Options(scale: 2)))
    }

    // Each thin strokes setting, at 1x and 2x. Where smoothing stays off (always; Retina only at
    // 2x) the result is exact. Where it is on, or where the choice depends on the colors (dark
    // backgrounds only) and so can change once during the fade as the glyph's color moves from
    // its own toward the cursor's text color, each glyph must still be drawn once, and the
    // deviations are printed.
    func testEveryPixelWithEachThinStrokesSetting() {
        let cases: [(setting: Int, scale: Int, exact: Bool)] = [
            (0, 1, false), (0, 2, false),
            (1, 1, false), (1, 2, false),
            (2, 1, false), (2, 2, false),
            (3, 1, true), (3, 2, true),
            (4, 1, false), (4, 2, true),
        ]
        for testCase in cases {
            var options = Options(scale: testCase.scale)
            options.thinStrokes = iTermThinStrokesSetting(rawValue: testCase.setting)!
            print("CURSOR-FADE-THIN-STROKES setting \(testCase.setting) scale \(testCase.scale)")
            assertEveryPixelMatchesTheGPU("e", options: options, exact: testCase.exact)
        }
    }

    // An emoji keeps its own colors under a block cursor, steady or fading, as in the GPU
    // renderer, instead of taking the cursor's text color.
    func testEmojiKeepsItsColors() {
        let screen = screen(withTextAtCursor: "\u{1F600}")
        for alpha: CGFloat? in [nil, 0.5] {
            let bitmap = render(screen, cursor: .block, options: Options(fadeAlpha: alpha))
            let yellow = cursorCell(width: 2).filter { pixel in
                let c = Self.components(bitmap, pixel)
                return c.r > 0.6 && c.g > 0.45 && c.b < 0.3
            }
            XCTAssertGreaterThan(yellow.count, 10, "alpha \(String(describing: alpha)): the emoji is not yellow")
        }
    }

    // MARK: - Cursors that do not fade

    // A helper that counts how often the character's displayed color is asked for, which happens
    // only on the path a fading block cursor takes.
    final class CountingHelper: FadingHelper {
        var displayedColorRequests = 0
        override func displayedTextColorOfCursorCell() -> NSColor? {
            displayedColorRequests += 1
            return super.displayedTextColorOfCursorCell()
        }
    }

    override func makeHelper() -> iTermTextDrawingHelper {
        return CountingHelper()
    }

    // A block cursor that does not fade (Smooth Blink off, blinking or not, or Smooth Blink at
    // full opacity) and underline and bar cursors, fading or not, never take the fading path, so
    // the text pass draws the cursor's cell and the cursor draws its character as before. The
    // fading block cursor is checked too, to show that the count works.
    func testOnlyAFadingBlockCursorTakesTheFadingPath() {
        let screen = screen(withTextAtCursor: "e")
        let cases: [(Cursor, Options, Bool)] = [
            (.block, Options(), false),
            (.block, Options(blinking: true), false),
            (.block, Options(fadeAlpha: 1), false),
            (.hollow, Options(fadeAlpha: 0.5), false),
            (.underline, Options(fadeAlpha: 0.5), false),
            (.bar, Options(fadeAlpha: 0.5), false),
            (.underline, Options(), false),
            (.bar, Options(), false),
            (.block, Options(fadeAlpha: 0.5), true),
        ]
        for (cursor, options, fades) in cases {
            let prepared = prepare(screen, cursor: cursor, images: false, options: options)
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: prepared.width, pixelsHigh: prepared.height,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            draw(prepared, in: NSGraphicsContext(bitmapImageRep: bitmap)!, virtualOffset: 0)
            let requests = (prepared.helper as! CountingHelper).displayedColorRequests
            XCTAssertEqual(requests > 0, fades, "\(cursor) \(options.fadeAlpha.map { "\($0)" } ?? "steady") blinking=\(options.blinking)")
        }
    }

    // MARK: - No jump at either end of a fade

    // Just short of the end of a fade in, the cell looks as it does under the same cursor at
    // full opacity, which is drawn as a cursor without Smooth Blink.
    func testAlmostOpaqueFadeLooksLikeTheSteadyCursor() {
        for text in ["e", "\u{1b}[4me\u{1b}[m", "\u{256D}"] {
            let screen = screen(withTextAtCursor: text)
            let steady = render(screen, cursor: .block, options: Options(fadeAlpha: 1))
            let fading = render(screen, cursor: .block, options: Options(fadeAlpha: 0.999))
            assertCellsMatch(fading, steady, "\(text) alpha 0.999 against the steady cursor")
        }
    }

    // Just short of the end of a fade out, the cell looks as it does with no cursor. A cursor
    // whose alpha is 0.001 or less is not drawn at all.
    func testAlmostTransparentFadeLooksLikeNoCursor() {
        for text in ["e", "\u{1b}[4me\u{1b}[m", "\u{256D}"] {
            let screen = screen(withTextAtCursor: text)
            let none = render(screen, cursor: .block, options: Options(cursorVisible: false))
            for alpha: CGFloat in [0.001, 0.002] {
                let fading = render(screen, cursor: .block, options: Options(fadeAlpha: alpha))
                assertCellsMatch(fading, none, "\(text) alpha \(alpha) against no cursor")
            }
        }
    }

    // With HDR Text on, the character under a cursor that does not fade is not HDR text, and the
    // character under a fading cursor gets the text's boost back as the cursor fades out, so
    // neither end of the fade jumps and no edge is drawn twice.
    func testHDRText() {
        let screen = screen(withTextAtCursor: "e")
        var hdr = Options(hdrText: true)
        hdr.cursorVisible = false
        let none = renderExtended(screen, cursor: .block, options: hdr)
        var plainOptions = Options()
        plainOptions.cursorVisible = false
        let unboosted = renderExtended(screen, cursor: .block, options: plainOptions)
        let cell = cursorCell()
        XCTAssertTrue(cell.contains { Self.difference(none($0), unboosted($0)) > 0.1 }, "HDR text did not boost the text")
        func assertMatch(_ a: (Pixel) -> RGB, _ b: (Pixel) -> RGB, _ label: String) {
            var worst: CGFloat = 0
            var report = ""
            for pixel in cell where Self.difference(a(pixel), b(pixel)) > worst {
                worst = Self.difference(a(pixel), b(pixel))
                report = "\(pixel) is \(a(pixel)), not \(b(pixel))"
            }
            XCTAssertLessThan(worst, 0.02, "\(label): \(report)")
        }
        let steadyWithHDR = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 1, hdrText: true))
        let steadyWithout = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 1))
        assertMatch(steadyWithHDR, steadyWithout, "steady cursor with HDR Text against without")
        assertMatch(renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 0.999, hdrText: true)),
                    steadyWithHDR,
                    "alpha 0.999 against the steady cursor")
        assertMatch(renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 0.002, hdrText: true)),
                    none,
                    "alpha 0.002 against no cursor")
    }

    // Between the ends of the fade, the character under a fading cursor with HDR Text has the
    // color MetalHDRTextUnderFadingCursorTests holds the GPU renderer to for the same colors,
    // gain and headroom: the mix of the text's and the cursor text's colors by the fade alpha,
    // boosted by a gain that grows from 1 at alpha 1 to the text's gain as the alpha nears 0.
    func testHDRTextBoostGrowsDuringTheFade() {
        let screen = screen(withTextAtCursor: "\u{25A0}")
        for (alpha, pinned) in MetalHDRTextUnderFadingCursorTests.pinnedCharacters {
            let expected = MetalHDRTextUnderFadingCursorTests.expectedCharacter(alpha: alpha)
            XCTAssertTrue(Self.close(expected, pinned, 0.002), "alpha \(alpha): \(expected), not \(pinned)")
            let rendered = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: alpha, hdrText: true))
            let cell = cursorCell()
            let matching = cell.filter { Self.close(rendered($0), expected, 0.02) }
            let brightest = cell.map(rendered).max { $0.r + $0.b < $1.r + $1.b }.map { "\($0)" } ?? "missing"
            XCTAssertGreaterThan(matching.count, 3, "alpha \(alpha): no part of the character is \(expected); the brightest pixel is \(brightest)")
        }
    }

    // Whether HDR Text may brighten the character under a fading cursor is decided against the
    // cell's own background, as for text without a cursor, and not against the background mixed
    // toward the cursor's color. Under a white cursor over a black cell the character is boosted
    // by the same growing gain as under a green one, so its brightness has no step partway
    // through the fade: the colors are the ones MetalHDRTextUnderFadingCursorTests pins.
    func testHDRTextUnderAWhiteCursorGrowsThroughTheFade() {
        let screen = screen(withTextAtCursor: "\u{25A0}")
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let cell = cursorCell()
        for (alpha, pinned) in MetalHDRTextUnderFadingCursorTests.pinnedCharacters where alpha < 1 {
            let rendered = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: alpha, hdrText: true, cursorColor: white))
            let matching = cell.filter { Self.close(rendered($0), pinned, 0.02) }
            let brightest = cell.map(rendered).max { $0.r + $0.b < $1.r + $1.b }.map { "\($0)" } ?? "missing"
            XCTAssertGreaterThan(matching.count, 3, "alpha \(alpha): no part of the character is \(pinned); the brightest pixel is \(brightest)")
        }
        // Neither end of the fade jumps: the renderer stops drawing the cursor at alpha 0.001.
        var hidden = Options(hdrText: true, cursorColor: white)
        hidden.cursorVisible = false
        let none = renderExtended(screen, cursor: .block, options: hidden)
        let nearlyGone = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 0.002, hdrText: true, cursorColor: white))
        let steady = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 1, hdrText: true, cursorColor: white))
        let nearlySteady = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 0.999, hdrText: true, cursorColor: white))
        let worstAtTheEnd = cell.map { Self.difference(nearlyGone($0), none($0)) }.max() ?? 0
        let worstAtTheStart = cell.map { Self.difference(nearlySteady($0), steady($0)) }.max() ?? 0
        XCTAssertLessThan(worstAtTheEnd, 0.02, "alpha 0.002 against no cursor")
        XCTAssertLessThan(worstAtTheStart, 0.02, "alpha 0.999 against the steady cursor")
    }

    // With Smart Cursor Color the cursor's fill comes from the character, and the boost of the
    // character under the fading cursor still depends only on the cell's own background: at
    // alpha 0.75 its solid pixels are their color without HDR Text boosted by a gain of 1.75.
    func testHDRTextUnderAFadingSmartCursor() {
        let screen = screen(withTextAtCursor: "\u{25A0}")
        let alpha: CGFloat = 0.75
        let plain = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: alpha, smartCursorColor: true))
        let hdr = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: alpha, hdrText: true, smartCursorColor: true))
        let gain = 1 + (Self.hdrHeadroom - 1) * (1 - alpha)
        XCTAssertEqual(gain, 1.75, accuracy: 1e-9)
        // The square's solid pixels are the ones it covers fully: white with no cursor.
        let none = renderExtended(screen, cursor: .block, options: Options(cursorVisible: false))
        let solid = cursorCell().filter { none($0).r > 0.995 }
        XCTAssertGreaterThan(solid.count, 3)
        for pixel in solid {
            let unboosted = plain(pixel)
            let boosted = iTermHDRTextBoostedColor(iTermSRGBColor(r: unboosted.r, g: unboosted.g, b: unboosted.b), gain, Self.hdrHeadroom)
            let expected: RGB = (boosted.r, boosted.g, boosted.b)
            XCTAssertTrue(Self.close(hdr(pixel), expected, 0.02), "\(pixel) is \(hdr(pixel)), not \(expected), from \(unboosted)")
        }
    }

    private func assertCellsMatch(_ a: NSBitmapImageRep,
                                  _ b: NSBitmapImageRep,
                                  _ label: String,
                                  column: Int32 = cursorCoord.x,
                                  cells: Int = 1,
                                  tolerance: CGFloat = 0.02,
                                  file: StaticString = #filePath,
                                  line: UInt = #line) {
        var worst: CGFloat = 0
        var report = ""
        for pixel in cellPixels(column: column, cells: cells) {
            let difference = Self.difference(Self.components(a, pixel), Self.components(b, pixel))
            if difference > worst {
                worst = difference
                report = "\(pixel) is \(Self.components(a, pixel)), not \(Self.components(b, pixel))"
            }
        }
        XCTAssertLessThan(worst, tolerance, "\(label): \(report)", file: file, line: line)
    }

    // MARK: - What else is in the cell

    // Faint text is drawn translucent over its cell. Under a fading cursor its character is drawn
    // in a color that starts from the faint color as the text pass shows it, so it neither
    // disappears with the fill nor jumps at either end.
    func testFaintText() {
        let screen = screen(withTextAtCursor: "\u{1b}[2me\u{1b}[m")
        let none = render(screen, cursor: .block, options: Options(cursorVisible: false))
        assertCellsMatch(render(screen, cursor: .block, options: Options(fadeAlpha: 0.002)), none,
                         "faint text at alpha 0.002 against no cursor")
        assertCellsMatch(render(screen, cursor: .block, options: Options(fadeAlpha: 0.999)),
                         render(screen, cursor: .block, options: Options(fadeAlpha: 1)),
                         "faint text at alpha 0.999 against the steady cursor")
    }

    // A glyph wider than its cell reaches into the empty cell after it, where the cursor waits
    // after typed text. The overhang is drawn over the fill, so it neither disappears with the
    // fill nor jumps at either end of the fade.
    func testOverhangIntoAnEmptyCursorCell() {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + "WW")
        feed(screen, gotoCursor)
        let font = NSFont.userFixedPitchFont(ofSize: 20)!
        let none = render(screen, cursor: .block, options: Options(cursorVisible: false, font: font))
        let empty = makeScreen()
        let overhang = cellPixels(column: Self.cursorCoord.x).filter { Self.components(none, $0).r > 0.3 }
        XCTAssertFalse(overhang.isEmpty, "the glyph does not reach into the next cell")
        let half = render(screen, cursor: .block, options: Options(fadeAlpha: 0.5, font: font))
        let fillOnly = render(empty, cursor: .block, options: Options(fadeAlpha: 0.5, font: font))
        for pixel in overhang {
            XCTAssertGreaterThan(Self.components(half, pixel).r, Self.components(fillOnly, pixel).r + 0.1,
                                 "\(pixel): the overhang is missing at alpha 0.5")
        }
        assertCellsMatch(render(screen, cursor: .block, options: Options(fadeAlpha: 0.002, font: font)), none,
                         "alpha 0.002 against no cursor")
        assertCellsMatch(render(screen, cursor: .block, options: Options(fadeAlpha: 0.999, font: font)),
                         render(screen, cursor: .block, options: Options(fadeAlpha: 1, font: font)),
                         "alpha 0.999 against the steady cursor")
    }

    // The GPU renderer draws every glyph pixel inside a filled block cursor's cell in the cursor's
    // text color, whichever cell the glyph belongs to, so the part of a W that reaches into an
    // empty cursor cell is drawn over the cursor. On a steady cursor it is blue over the green
    // fill; at fade alpha 0.5 its solid pixels are white mixed halfway toward blue. Font smoothing
    // is off, because it thickens a glyph by an amount that depends on its color.
    func testOverhangIntoAnEmptyCursorCellIsDrawnOverTheCursor() {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + "WW")
        feed(screen, gotoCursor)
        let font = NSFont.userFixedPitchFont(ofSize: 20)!
        let none = render(screen, cursor: .block, options: withoutSmoothing(Options(cursorVisible: false, font: font)))
        let solid = cellPixels(column: Self.cursorCoord.x).filter { Self.components(none, $0).r > 0.95 }
        XCTAssertFalse(solid.isEmpty, "the glyph does not cover any pixel of the next cell fully")

        let steady = render(screen, cursor: .block, options: withoutSmoothing(Options(font: font)))
        for pixel in solid {
            let color = Self.components(steady, pixel)
            XCTAssertTrue(Self.close(color, (0, 0, 1), 0.05),
                          "\(pixel) on the steady cursor is \(color), not the cursor's text color")
        }
        let half = render(screen, cursor: .block, options: withoutSmoothing(Options(fadeAlpha: 0.5, font: font)))
        let expected = Self.mix((1, 1, 1), (0, 0, 1), 0.5)
        for pixel in solid {
            let color = Self.components(half, pixel)
            XCTAssertTrue(Self.close(color, expected, 0.05), "\(pixel) at alpha 0.5 is \(color), not \(expected)")
        }
    }

    // The same for a cursor cell that holds a space, a concealed (SGR 8) letter, or a blinking
    // letter in the phase where it is hidden. The text pass draws no glyph in any of them, but the
    // GPU renderer still mixes the cell's own text color toward the cursor's text color by the
    // fade alpha for the overhang, so at alpha 0.5 its solid pixels are white mixed halfway toward
    // blue, and do not stay the cursor's text color.
    func testOverhangIntoAnInvisibleCursorCharacter() {
        let font = NSFont.userFixedPitchFont(ofSize: 20)!
        for (label, cell, blinkedOut) in [("space", " ", false),
                                          ("concealed letter", "\u{1b}[8mx\u{1b}[m", false),
                                          ("blinked-out letter", "\u{1b}[5mx\u{1b}[m", true)] {
            let screen = makeScreen()
            feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + "WW" + cell)
            feed(screen, gotoCursor)
            var hidden = withoutSmoothing(Options(cursorVisible: false, font: font))
            hidden.blinkedOut = blinkedOut
            let none = render(screen, cursor: .block, options: hidden)
            let solid = cellPixels(column: Self.cursorCoord.x).filter { Self.components(none, $0).r > 0.95 }
            XCTAssertFalse(solid.isEmpty, "\(label): the glyph does not cover any pixel of the next cell fully")
            var options = withoutSmoothing(Options(fadeAlpha: 0.5, font: font))
            options.blinkedOut = blinkedOut
            let half = render(screen, cursor: .block, options: options)
            let expected = Self.mix((1, 1, 1), (0, 0, 1), 0.5)
            let wrong = solid.filter { !Self.close(Self.components(half, $0), expected, 0.05) }
            XCTAssertTrue(wrong.isEmpty,
                          "\(label): \(wrong.count) of \(solid.count) pixels are not \(expected), such as \(wrong.first.map { "\($0) \(Self.components(half, $0))" } ?? "")")
        }
    }

    // Every thin strokes setting, at 1x and 2x, with a light cursor over a dark cell and a dark
    // cursor over a light one: no jump at either end of the fade. Where the choice of thin
    // strokes depends on the colors it may change once during the fade; the largest change
    // between alphas 0.05 apart is printed so that such a change can be seen.
    func testThinStrokesAtBothEndsOfTheFade() {
        let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        for setting in 0...4 {
            for scale in [1, 2] {
                for lightCursor in [true, false] {
                    let text = lightCursor ? "e" : "\u{1b}[107me\u{1b}[m"
                    let screen = screen(withTextAtCursor: text)
                    var base = Options(scale: scale)
                    base.thinStrokes = iTermThinStrokesSetting(rawValue: setting)!
                    base.darkCursor = !lightCursor
                    if !lightCursor {
                        base.foreground = black
                    }
                    func rendered(_ alpha: CGFloat?, visible: Bool = true) -> NSBitmapImageRep {
                        var options = base
                        options.fadeAlpha = alpha
                        options.cursorVisible = visible
                        return render(screen, cursor: .block, options: options)
                    }
                    let label = "thin strokes \(setting) scale \(scale) \(lightCursor ? "light cursor" : "dark cursor")"
                    assertScaledCellsMatch(rendered(0.999), rendered(1), scale: scale, "\(label): alpha 0.999 against steady")
                    assertScaledCellsMatch(rendered(0.002), rendered(nil, visible: false), scale: scale, "\(label): alpha 0.002 against none")
                    var previous = rendered(0.05)
                    var biggest: (jump: CGFloat, alpha: CGFloat) = (0, 0)
                    for step in 2...19 {
                        let alpha = CGFloat(step) * 0.05
                        let current = rendered(alpha)
                        var jump: CGFloat = 0
                        for pixel in cellPixels(column: Self.cursorCoord.x, cellSize: base.cellSize, scale: scale) {
                            jump = max(jump, Self.difference(Self.components(current, pixel), Self.components(previous, pixel)))
                        }
                        if jump > biggest.jump {
                            biggest = (jump, alpha)
                        }
                        previous = current
                    }
                    print("CURSOR-FADE-THIN-STROKES-STEP \(label): largest change \(biggest.jump) at alpha \(biggest.alpha)")
                }
            }
        }
    }

    private func assertScaledCellsMatch(_ a: NSBitmapImageRep,
                                        _ b: NSBitmapImageRep,
                                        scale: Int,
                                        _ label: String,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        var worst: CGFloat = 0
        var report = ""
        for pixel in cellPixels(column: Self.cursorCoord.x, cellSize: Self.cellSize, scale: scale) {
            let difference = Self.difference(Self.components(a, pixel), Self.components(b, pixel))
            if difference > worst {
                worst = difference
                report = "\(pixel) is \(Self.components(a, pixel)), not \(Self.components(b, pixel))"
            }
        }
        XCTAssertLessThan(worst, 0.02, "\(label): \(report)", file: file, line: line)
    }

    // Underline and bar cursors fading over a red cell or a cursor guide are mixed with what is
    // there, as the GPU renderer mixes them (MetalCursorFadeTests checks the same values).
    func testUnderlineAndBarCursorsMixWithWhatIsUnderThem() {
        let red: RGB = (1, 0, 0)
        for cursor in [Cursor.underline, .bar] {
            let redCell = screen(withTextAtCursor: "\u{1b}[41m \u{1b}[m")
            let steady = render(redCell, cursor: cursor, options: Options(fadeAlpha: 1))
            let covered = cellPixels(column: Self.cursorCoord.x).filter { Self.isCursorColor(Self.components(steady, $0)) }
            XCTAssertFalse(covered.isEmpty, "\(cursor): no cursor drawn")
            let half = render(redCell, cursor: cursor, options: Options(fadeAlpha: 0.5))
            for pixel in covered {
                let expected = Self.mix(red, (0, 1, 0), 0.5)
                XCTAssertTrue(Self.close(Self.components(half, pixel), expected, 0.04),
                              "\(cursor) over red at \(pixel): \(Self.components(half, pixel)), not \(expected)")
            }
            // The guide is brighter along the edges of its row, so the value under each pixel is
            // read from the guide drawn without a cursor.
            let emptyCell = screen(withTextAtCursor: "")
            let overGuide = render(emptyCell, cursor: cursor, options: Options(fadeAlpha: 0.5, cursorGuide: true))
            // A cursor at alpha 0.001 has faded away and is not drawn, but its guide is.
            let guideOnly = render(emptyCell, cursor: cursor, options: Options(fadeAlpha: 0.001, cursorGuide: true))
            for pixel in covered {
                let expected = Self.mix(Self.components(guideOnly, pixel), (0, 1, 0), 0.5)
                XCTAssertTrue(Self.close(Self.components(overGuide, pixel), expected, 0.04),
                              "\(cursor) over the guide at \(pixel): \(Self.components(overGuide, pixel)), not \(expected)")
            }
        }
    }

    // A cursor text color outside sRGB, here Display P3 red, is not clamped while the cursor
    // fades: just short of full opacity the character matches the steady cursor's.
    func testDisplayP3CursorTextColor() {
        let p3Red = NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)
        let screen = screen(withTextAtCursor: "\u{25A0}")
        let steady = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 1, cursorTextColor: p3Red))
        let fading = renderExtended(screen, cursor: .block, options: Options(fadeAlpha: 0.999, cursorTextColor: p3Red))
        let cell = cursorCell()
        XCTAssertTrue(cell.contains { steady($0).g < -0.05 }, "the steady character is not outside sRGB")
        var worst: CGFloat = 0
        var report = ""
        for pixel in cell where Self.difference(fading(pixel), steady(pixel)) > worst {
            worst = Self.difference(fading(pixel), steady(pixel))
            report = "\(pixel) is \(fading(pixel)), not \(steady(pixel))"
        }
        XCTAssertLessThan(worst, 0.02, report)
    }

    // MARK: - The character the cursor draws matches what the text pass draws

    // Fading at an alpha near 0, the cursor's cells must look like the same cells with no
    // cursor, within what the cursor's alpha of 0.01 itself changes: the character the cursor
    // draws in its cell must be the glyphs the text pass would have drawn there. A character
    // drawn one cell off, or shaped differently, leaves glyph pixels where there were none.
    private func assertCursorCharacterMatchesTheTextPass(_ text: String,
                                                         cursorColumn: Int32,
                                                         cells: Int = 1,
                                                         font: NSFont? = nil,
                                                         asciiLigatures: Bool = false,
                                                         selectedColumns: ClosedRange<Int32>? = nil,
                                                         file: StaticString = #filePath,
                                                         line: UInt = #line) {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + text)
        var options = Options(fadeAlpha: 0.01, font: font, asciiLigatures: asciiLigatures, cursorColumn: cursorColumn)
        options.selectedColumns = selectedColumns
        let fading = render(screen, cursor: .block, options: options)
        options.cursorVisible = false
        let plain = render(screen, cursor: .block, options: options)
        assertCellsMatch(fading, plain, "\(text) cursor at \(cursorColumn)",
                         column: cursorColumn, cells: cells, file: file, line: line)
    }

    // The cell left of the cursor is the right half of a double-width character.
    func testCursorCharacterAfterADoubleWidthCharacter() {
        assertCursorCharacterMatchesTheTextPass("\u{4E2D}\u{25A0}", cursorColumn: 2)
        assertCursorCharacterMatchesTheTextPass("\u{4E2D}a", cursorColumn: 2)
        assertCursorCharacterMatchesTheTextPass("\u{4E2D}\u{6587}", cursorColumn: 2, cells: 2)
    }

    func testCursorCharacterOnADoubleWidthCharacter() {
        assertCursorCharacterMatchesTheTextPass("ab\u{4E2D}", cursorColumn: 2, cells: 2)
    }

    func testCursorCharacterAfterAnEmoji() {
        assertCursorCharacterMatchesTheTextPass("\u{1F600}a", cursorColumn: 2)
    }

    func testCursorCharacterInTheFirstAndLastColumns() {
        assertCursorCharacterMatchesTheTextPass("abcdef", cursorColumn: 0)
        assertCursorCharacterMatchesTheTextPass("abcdef", cursorColumn: 5)
    }

    // A font that joins "ffi" into fewer than three glyphs.
    private func ligatureFont() throws -> NSFont {
        let candidates = ["Times New Roman", "Times", "Helvetica Neue", "Hoefler Text"]
        return try XCTUnwrap(candidates.lazy.compactMap { NSFont(name: $0, size: 14) }.first { font in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "ffi", attributes: [.font: font]))
            return CTLineGetGlyphCount(line) < 3
        }, "No installed font has an ffi ligature")
    }

    // A ligature of three characters with the cursor on its last one: the character the cursor
    // draws must be the ligature the text pass drew, not the last two characters shaped alone.
    func testCursorCharacterOnALigature() throws {
        assertCursorCharacterMatchesTheTextPass("abffi", cursorColumn: 4, font: try ligatureFont(), asciiLigatures: true)
    }

    // A selection on the "ff" before the cursor's "i" does not change the character the cursor
    // draws: the cursor draws its line in one color without the selection's edge, and the
    // result must match the text pass.
    func testCursorCharacterOnALigatureNextToASelection() throws {
        assertCursorCharacterMatchesTheTextPass("abffi",
                                                cursorColumn: 4,
                                                font: try ligatureFont(),
                                                asciiLigatures: true,
                                                selectedColumns: 2...3)
    }

    // On a line of right-to-left text with the cursor logically past its end, the cursor sits on
    // the screen cell of the last letter, so it fades from that letter's color, here red.
    func testCursorCharacterAfterARightToLeftLine() {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + "\u{1b}[31m\u{05E9}\u{05DC}\u{05D5}\u{05DD}\u{1b}[m")
        var options = Options(fadeAlpha: 0.01, cursorColumn: 4)
        options.bidi = true
        let prepared = prepare(screen, cursor: .block, images: false, options: options)
        let visual = prepared.helper.coordinateByTransformingScreenCoordinate(forRTL: VT100GridCoord(x: 4, y: Self.cursorCoord.y))
        XCTAssertNotEqual(visual.x, 4, "the cursor is not moved onto the line's text; the test is meaningless")
        let fading = render(screen, cursor: .block, options: options)
        options.cursorVisible = false
        let plain = render(screen, cursor: .block, options: options)
        assertCellsMatch(fading, plain, "right-to-left line, cursor past its end", column: 0, cells: Int(Self.columns))
    }

    // With minimum contrast, the character's color is judged against its cell's background. On a
    // line of right-to-left black text on white with the cursor logically past its end, the
    // cursor sits on the last letter, whose cell is white, so the fading character starts from
    // the black the text pass draws there and not from a color lightened against the black of
    // the empty cell past the end of the line.
    func testMinimumContrastAfterARightToLeftLine() {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + "\u{1b}[107;30m\u{05E9}\u{05DC}\u{05D5}\u{05DD}\u{1b}[m")
        var options = Options(fadeAlpha: 0.01, minimumContrast: 1, cursorColumn: 4)
        options.bidi = true
        let fading = render(screen, cursor: .block, options: options)
        options.cursorVisible = false
        let plain = render(screen, cursor: .block, options: options)
        assertCellsMatch(fading, plain, "right-to-left black on white, cursor past its end", column: 0, cells: Int(Self.columns))
    }

    // The compositing operation the fade switches to does not outlive the cursor: after the
    // screen is drawn, the context's operation, and how a half-transparent fill drawn with it
    // lands on an opaque pixel, are the same as after drawing with a cursor that is not fading.
    func testFadeLeavesTheCompositingOperationAsItWas() {
        let screen = screen(withTextAtCursor: "")
        let probe = NSRect(x: 0, y: 0, width: 1, height: 1)
        func drawProbe(fadeAlpha: CGFloat?) -> (NSCompositingOperation, CGFloat) {
            var operation = NSCompositingOperation.clear
            let bitmap = render(screen, cursor: .block, options: Options(fadeAlpha: fadeAlpha)) {
                operation = NSGraphicsContext.current?.compositingOperation ?? .clear
                // An opaque pixel first, then a half-transparent fill over it with the context's
                // operation: copy leaves the pixel half transparent, source-over leaves it opaque.
                NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).set()
                probe.fill(using: .copy)
                NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5).set()
                NSBezierPath(rect: probe).fill()
            }
            return (operation, Self.alpha(bitmap, Pixel(x: 0, y: 0)))
        }
        let steady = drawProbe(fadeAlpha: nil)
        let fading = drawProbe(fadeAlpha: 0.5)
        XCTAssertEqual(fading.0, steady.0)
        XCTAssertEqual(fading.1, steady.1, accuracy: 0.02)
    }
}

// The same tests far down a session with scrollback, with each frame redrawing only the rows
// around the cursor, as the view redraws a blinking cursor.
final class LegacyCursorFadePartialRedrawTests: LegacyCursorFadeTests {
    override class var rows: Int32 { 14 }
    override class var cursorCoord: VT100GridCoord { VT100GridCoord(x: 2, y: 10) }
    override class var scrollbackLines: Int32 { 5 }

    override func setUp() {
        super.setUp()
        redrawsOnlyAroundTheCursor = true
    }
}
