//
//  MetalHDRTextUnderFadingCursorTests.swift
//  ModernTests
//
//  HDR Text on the character of a filled block cursor fading with Smooth Blink, in the GPU
//  renderer. The character on an opaque cursor is not HDR text; as the cursor fades out its
//  boost grows to the text's full gain. Whether it is boosted at all is decided against the
//  cell's own background, as for text without a cursor, whatever the cursor's color. The legacy
//  renderer is held to the same numbers by LegacyCursorFadeTests.testHDRTextBoostGrowsDuringTheFade
//  and testHDRTextUnderAWhiteCursorGrowsThroughTheFade.
//
//  These tests draw one glyph through the real text renderer and its fragment shaders into an
//  offscreen texture, nothing on screen, and read the pixels back. The glyph is a solid block
//  that covers its whole cell, so every pixel of it shows the color the shader chose. The
//  cursor's text info is filled as -[iTermMetalDriver configureCursorTextForTextState:...] fills
//  it: the color from the fade, and the gain from iTermHDRTextUnderFadingCursor given the same
//  per-frame values.
//

import XCTest
import Metal
import AppKit
@testable import iTerm2SharedARC

final class MetalHDRTextUnderFadingCursorTests: MetalCursorDrawingTestCase {
    // The HDR text gain and the display's headroom of LegacyCursorDrawingTestCase's HDR tests.
    static let textGain = LegacyCursorDrawingTestCase.hdrHeadroom
    static let headroom = LegacyCursorDrawingTestCase.hdrHeadroom

    // The colors of the shared cursor tests: white text, blue text on the cursor, a green cursor
    // and a black background.
    static let text: RGB = (1, 1, 1)
    static let cursorText: RGB = (0, 0, 1)
    static let cursor: RGB = (0, 1, 0)
    static let background: RGB = (0, 0, 0)

    // The color both renderers give the character on a green block cursor fading at `alpha` over
    // a black cell with HDR Text at a gain of 4 on a display with a headroom of 4: the color
    // between the text's and the cursor text's by the fade alpha, boosted by the cursor's gain.
    // Pinned values follow for a few alphas, so a change to the shared functions cannot move
    // both renderers' expectations together.
    static func expectedCharacter(alpha: CGFloat, color: RGB? = nil) -> RGB {
        let mixed = color ?? LegacyCursorDrawingTestCase.mix(text, cursorText, alpha)
        let gain = HDRTextUnderFadingCursor.gain(textGain: textGain,
                                                 fadeAlpha: alpha,
                                                 cellBackground: [background.r, background.g, background.b])
        let boosted = iTermHDRTextBoostedColor(iTermSRGBColor(r: mixed.r, g: mixed.g, b: mixed.b), gain, headroom)
        return (boosted.r, boosted.g, boosted.b)
    }

    static let pinnedCharacters: [(alpha: CGFloat, color: RGB)] = [
        (1, (0, 0, 1)),
        (0.75, (0.3301, 0.3301, 1.277)),
        (0.5, (0.758, 0.758, 1.4905)),
        (0.25, (1.2605, 1.2605, 1.669)),
    ]

    // MARK: - The shared rules

    func testGainGrowsAsTheCursorFadesOut() {
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: 1), 1)
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: 0.75), 1.75, accuracy: 1e-9)
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: 0.5), 2.5, accuracy: 1e-9)
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: 0), 4)
        // No HDR text means no boost at any alpha.
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 1, fadeAlpha: 0.5), 1)
    }

    func testEligibilityIsDecidedAgainstTheCellsOwnBackground() {
        // A black cell is dark, so the character is boosted by the growing gain.
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: 0.25, cellBackground: [0, 0, 0]), 3.25, accuracy: 1e-9)
        // A light cell is never boosted, as text over it is not.
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: 0.05, cellBackground: [1, 1, 1]), 1)
        // The rule for text in every cell: perceived brightness below one half.
        XCTAssertTrue(HDRTextUnderFadingCursor.isEligible(background: [0.3, 0.3, 0.3]))
        XCTAssertFalse(HDRTextUnderFadingCursor.isEligible(background: [0.7, 0.7, 0.7]))
    }

    func testPinnedCharacterColors() {
        for (alpha, pinned) in Self.pinnedCharacters {
            let expected = Self.expectedCharacter(alpha: alpha)
            XCTAssertTrue(Self.close(expected, pinned, 0.002), "alpha \(alpha): \(expected), not \(pinned)")
        }
    }

    // MARK: - Drawing through the text shaders

    enum GlyphKind {
        case plain
        case underlined
        case underlinedEmoji
    }

    // The red of an underline with its own color.
    static let underlineColor: RGB = (1, 0, 0)

    // Draws a solid glyph in the cursor's cell through the real text renderer, with the cursor's
    // text info filled as the driver fills it for a block cursor fading at `fadeAlpha`.
    func renderGlyph(_ kind: GlyphKind,
                     fadeAlpha: CGFloat,
                     cursorColor: RGB = cursor,
                     hdr: Bool = true,
                     cellPoints: CGSize = MetalCursorDrawingTestCase.cellPoints,
                     cellPointsWithoutSpacing: CGSize? = nil) throws -> Rendered {
        var options = Options(fadeAlpha: fadeAlpha)
        options.cursorVisible = false
        options.cellPoints = cellPoints
        options.cellPointsWithoutSpacing = cellPointsWithoutSpacing
        let frame = try beginFrame(.block, options: options)
        let configuration = frame.configuration
        let frameData = frame.frameData
        frameData.viewportSize = configuration.viewportSize
        frameData.scale = configuration.scale
        frameData.cellSize = configuration.cellSize
        frameData.glyphSize = configuration.glyphSize
        frameData.cellSizeWithoutSpacing = configuration.cellSizeWithoutSpacing
        frameData.gridSize = configuration.gridSize
        // The driver always gives a frame its color space, and the text renderer's
        // configuration requires one.
        frameData.colorSpace = configuration.colorSpace
        frameData.framebufferPixelFormat = .rgba16Float

        let glyphSize = configuration.glyphSize
        let bitmap = iTermCharacterBitmap()
        bitmap.size = glyphSize
        let byteCount = Int(glyphSize.width * glyphSize.height) * 4
        var bytes = [UInt8](repeating: 0xff, count: byteCount)
        if kind != .plain {
            // The underline shader leaves out the parts of an underline next to opaque glyph
            // pixels, as for a descender, so the glyph is see-through in its bottom half, where
            // the underline is.
            for i in (byteCount / 2)..<byteCount {
                bytes[i] = 0
            }
        }
        bitmap.data = NSMutableData(bytes: bytes, length: byteCount)

        let renderer = iTermTextRenderer(device: device)
        // The renderer draws its ASCII glyphs from a texture group even when, as here, the frame
        // has none, so it gets one whose glyphs are the same solid block.
        let font = NSFont(name: "Menlo", size: 12) ?? NSFont.userFixedPitchFont(ofSize: 12)!
        let fontTable = FontTable(ascii: PTYFontInfo(font: font), nonAscii: nil, browserZoom: 1.0)
        let sourceDescriptor = iTermCharacterSourceTestHelper.descriptor(with: fontTable,
                                                                   scale: configuration.scale,
                                                                   glyphSize: glyphSize)
        renderer.setASCIICellSize(configuration.cellSize,
                                  offset: .zero,
                                  descriptor: sourceDescriptor,
                                  creationIdentifier: "MetalHDRTextUnderFadingCursorTests" as NSString) { _, _ in
            return [NSNumber(value: iTermTextureMapMiddleCharacterPart): bitmap]
        }
        let textState = try XCTUnwrap(renderer.createTransientState(forCellConfiguration: configuration,
                                                                    commandBuffer: frame.commandBuffer) as? iTermTextRendererTransientState)
        var hdrInfo = iTermTextHDRInfo()
        hdrInfo.gain = hdr ? Float(Self.textGain) : 1
        hdrInfo.headroom = Float(Self.headroom)
        textState.hdrTextInfo = hdrInfo

        let coord = Self.cursorCoord
        let vector: (RGB) -> vector_float4 = { simd_make_float4(Float($0.r), Float($0.g), Float($0.b), 1) }
        let boxTextColor = LegacyCursorDrawingTestCase.mix(Self.text, Self.cursorText, fadeAlpha)
        let cursorFrame = iTermBlockCursorFrame(configuration, coord, 1, .zero)
        var cursorInfo = iTermTextCursorInfo()
        cursorInfo.rect = simd_make_float4(Float(cursorFrame.minX), Float(cursorFrame.minY),
                                           Float(cursorFrame.maxX), Float(cursorFrame.maxY))
        cursorInfo.color = vector(boxTextColor)
        cursorInfo.enabled = 1
        cursorInfo.hdrGain = Float(HDRTextUnderFadingCursor.gain(textGain: CGFloat(hdrInfo.gain),
                                                                 fadeAlpha: fadeAlpha,
                                                                 cellBackground: [Self.background.r, Self.background.g, Self.background.b]))
        textState.cursorTextInfo = cursorInfo
        // The driver records the column's colors before the cursor changes them.
        var normal = vector(Self.text)
        var normalBackground = vector(Self.background)
        textState.setCursorRow(coord.y,
                               firstColumn: coord.x,
                               count: 1,
                               normalTextColors: &normal,
                               normalBackgroundColors: &normalBackground)

        var descriptor = iTermMetalUnderlineDescriptor()
        descriptor.color = simd_make_float4(0, 0, 0, 0)
        descriptor.offset = 4
        descriptor.thickness = 2
        textState.nonAsciiUnderlineDescriptor = descriptor
        textState.asciiUnderlineDescriptor = descriptor

        let width = Int(configuration.gridSize.width)
        let attributesData = try XCTUnwrap(iTermAttributesData(ofLength: UInt(width * MemoryLayout<iTermMetalGlyphAttributes>.stride)))
        let attributes = attributesData.mutableBytes.bindMemory(to: iTermMetalGlyphAttributes.self, capacity: width)
        for x in 0..<width {
            attributes[x] = iTermMetalGlyphAttributes()
            attributes[x].foregroundColor = vector(Self.text)
            attributes[x].backgroundColor = vector(Self.background)
        }
        let x = Int(coord.x)
        // The per-frame state and the driver give the cursor's column these colors.
        attributes[x].foregroundColor = vector(boxTextColor)
        attributes[x].backgroundColor = vector(LegacyCursorDrawingTestCase.mix(Self.background, cursorColor, fadeAlpha))
        if kind != .plain {
            attributes[x].underlineStyle = iTermMetalGlyphAttributesUnderlineSingle
            attributes[x].hasUnderlineColor = true
            attributes[x].underlineColor = vector(Self.underlineColor)
        }

        let keysData = try XCTUnwrap(iTermGlyphKeyData(ofLength: UInt(MemoryLayout<iTermMetalGlyphKey>.stride)))
        let key = keysData.mutableBytes.bindMemory(to: iTermMetalGlyphKey.self, capacity: 1)
        key.pointee = iTermMetalGlyphKey()
        key.pointee.type = iTermMetalGlyphType.regular
        // A character outside the ASCII range, so the glyph comes from the creation block below.
        key.pointee.payload.regular.code = 0x2588
        key.pointee.payload.regular.drawable = true
        key.pointee.visualColumn = coord.x
        key.pointee.logicalIndex = coord.x

        let emoji = kind == .underlinedEmoji
        textState.setGlyphKeysData(keysData,
                                   glyphKeyCount: 1,
                                   count: 1,
                                   attributesData: attributesData,
                                   row: coord.y,
                                   backgroundColorRLEData: try XCTUnwrap(iTermBackgroundColorRLEsData(ofLength: 0)),
                                   markedRangeOnLine: NSRange(location: NSNotFound, length: 0),
                                   columnEdges: iTermColumnEdgesNone(),
                                   context: textState.poolContext) { _, isEmoji in
            isEmoji.pointee = ObjCBool(emoji)
            return [NSNumber(value: iTermTextureMapMiddleCharacterPart): bitmap]
        }
        textState.willDraw()
        renderer.draw(with: frameData, transientState: textState)
        let rendered = endFrame(frame)
        textState.didComplete()
        return rendered
    }

    // The colors of the pixels the glyph covers.
    private func glyphColors(_ rendered: Rendered) -> [RGB] {
        var result = [RGB]()
        for y in 0..<rendered.height {
            for x in 0..<rendered.width where !Self.close(rendered.color(x, y), Self.background, 0.01) {
                result.append(rendered.color(x, y))
            }
        }
        return result
    }

    private func assertGlyph(_ rendered: Rendered,
                             has expected: RGB,
                             _ label: String,
                             minimumCount: Int = 21,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        let colors = glyphColors(rendered)
        let matching = colors.filter { Self.close($0, expected, 0.01) }
        XCTAssertGreaterThanOrEqual(matching.count, minimumCount,
                             "\(label): no pixel is \(expected); the glyph's brightest is \(colors.max { $0.b + $0.r < $1.b + $1.r }.map { "\($0)" } ?? "missing")",
                             file: file, line: line)
    }

    // The character's own pixels take the cursor's gain at every alpha: none at 1, as on a
    // cursor that does not fade, and more as the cursor fades out.
    func testCharacterOnAFadingCursor() throws {
        for (alpha, pinned) in Self.pinnedCharacters {
            for kind in [GlyphKind.plain, .underlined] {
                assertGlyph(try renderGlyph(kind, fadeAlpha: alpha), has: pinned, "\(kind) alpha \(alpha)")
            }
        }
    }

    // Near the end of the fade the character is as bright as the same text without a cursor,
    // so nothing jumps when the cursor stops being drawn.
    func testCharacterNearTheEndOfTheFadeIsHDRText() throws {
        let alpha: CGFloat = 0.002
        let mixed = LegacyCursorDrawingTestCase.mix(Self.text, Self.cursorText, alpha)
        let fullBoost = iTermHDRTextBoostedColor(iTermSRGBColor(r: mixed.r, g: mixed.g, b: mixed.b), Self.textGain, Self.headroom)
        assertGlyph(try renderGlyph(.plain, fadeAlpha: alpha), has: (fullBoost.r, fullBoost.g, fullBoost.b), "alpha \(alpha)")
    }

    // Over a white cursor at alpha 0.6, the cell's background mixed toward the cursor's color is
    // not dark, but the cell's own background is, so the character is boosted by the growing
    // gain: eligibility does not change partway through the fade.
    func testBoostOverALightMixedBackground() throws {
        let white: RGB = (1, 1, 1)
        let alpha: CGFloat = 0.6
        let mixed = LegacyCursorDrawingTestCase.mix(Self.text, Self.cursorText, alpha)
        let gain = 1 + (Self.textGain - 1) * (1 - alpha)
        let boosted = iTermHDRTextBoostedColor(iTermSRGBColor(r: mixed.r, g: mixed.g, b: mixed.b), gain, Self.headroom)
        assertGlyph(try renderGlyph(.plain, fadeAlpha: alpha, cursorColor: white), has: (boosted.r, boosted.g, boosted.b), "white cursor alpha 0.6")
    }

    // The gain for the character on a fading cursor takes only the pane's text gain, the fade
    // alpha and the cell's own background, never the cursor's color. Over a black cell it grows
    // through the whole fade, up to just above the alpha where the cursor stops being drawn,
    // whatever the cursor's color, so a white cursor, the default, and the light fill Smart
    // Cursor Color picks for light text get the same gain as a green one. Over a white cell
    // there is no boost.
    func testGainOverABlackCellIgnoresTheCursorColor() {
        var black: [CGFloat] = [0, 0, 0]
        let gain: (CGFloat) -> CGFloat = { alpha in
            HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: alpha, cellBackground: &black)
        }
        XCTAssertEqual(gain(1), 1, accuracy: 1e-9)
        XCTAssertEqual(gain(0.75), 1.75, accuracy: 1e-9)
        XCTAssertEqual(gain(0.5), 2.5, accuracy: 1e-9)
        XCTAssertEqual(gain(0.25), 3.25, accuracy: 1e-9)
        // The cursor stops being drawn at alpha 0.001; just above that the gain is the text's.
        XCTAssertEqual(gain(0.002), 3.994, accuracy: 1e-9)
        var white: [CGFloat] = [1, 1, 1]
        XCTAssertEqual(HDRTextUnderFadingCursor.gain(textGain: 4, fadeAlpha: 0.25, cellBackground: &white), 1)
    }

    // Through the text shaders, a white cursor fading over a black cell gives the character the
    // same colors as a green one, which LegacyCursorFadeTests pins for the legacy renderer.
    func testCharacterOnAFadingWhiteCursor() throws {
        for (alpha, pinned) in Self.pinnedCharacters where alpha < 1 {
            assertGlyph(try renderGlyph(.plain, fadeAlpha: alpha, cursorColor: (1, 1, 1)), has: pinned, "alpha \(alpha)")
        }
    }

    // An underline inside the cursor gets the same gain as the character, in the plain and the
    // emoji underline shaders.
    func testUnderlineOnAFadingCursor() throws {
        for kind in [GlyphKind.underlined, .underlinedEmoji] {
            for alpha: CGFloat in [1, 0.5, 0.25] {
                let expected = Self.expectedCharacter(alpha: alpha, color: Self.underlineColor)
                // The underline is 2 pixels tall across the 10 pixels of the cell.
                assertGlyph(try renderGlyph(kind, fadeAlpha: alpha), has: expected, "\(kind) underline alpha \(alpha)", minimumCount: 20)
            }
        }
    }

    // With line spacing of 120% the cursor is the glyphs' height, so the top and bottom of a glyph
    // that fills its cell lie outside the box, over the cell's own black background. Those pixels
    // are ordinary HDR text in the text's own color at every alpha, as the legacy renderer draws
    // them, even when the background mixed toward a white cursor is light: at alpha 1 and 0.6
    // the mixed background is light, at 0.25 it is dark.
    func testGlyphOutsideTheBoxOfALightCursorStaysHDRText() throws {
        let white: RGB = (1, 1, 1)
        let full = iTermHDRTextBoostedColor(iTermSRGBColor(r: Self.text.r, g: Self.text.g, b: Self.text.b), Self.textGain, Self.headroom)
        for alpha: CGFloat in [1, 0.6, 0.25] {
            let rendered = try renderGlyph(.plain,
                                           fadeAlpha: alpha,
                                           cursorColor: white,
                                           cellPoints: CGSize(width: 10, height: 24),
                                           cellPointsWithoutSpacing: CGSize(width: 10, height: 20))
            // The 2 rows above and the 2 below the box, 10 pixels each.
            assertGlyph(rendered, has: (full.r, full.g, full.b), "outside the box at alpha \(alpha)", minimumCount: 40)
        }
    }
}
