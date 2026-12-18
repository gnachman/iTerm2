//
//  CursorGuideAboveTextTests.swift
//  ModernTests
//
//  The cursor guide (Highlight Cursor Line) drawn above the text, as both renderers draw it with
//  built-in Powerline glyphs on and a guide whose alpha is at or below
//  iTermCursorGuideAlphaThreshold. The legacy renderer draws the block cursor after the guide, so
//  the cursor's cell shows the cursor untinted, and a cursor fading with Smooth Blink is mixed
//  over the guide. The GPU renderer draws a filled block cursor before the text, so it draws the
//  guide's part inside the cursor's frame before the cursor and the rest after the text. Both
//  classes here hold their renderer to the same values: every pixel the cursor covers is the
//  guide alone mixed toward the cursor's green by the fade alpha, and every other pixel is the
//  guide alone.
//
//  The GPU tests draw the real cursor guide and cursor renderers in the order iTermMetalDriver
//  draws them, with the placement and the clipping from iTermCursorGuideLayering, which the
//  driver calls with the same values. The text is not drawn; the cells are empty.
//

import XCTest
import Metal
import AppKit
@testable import iTerm2SharedARC

// CURSOR_BOX, CURSOR_UNDERLINE and CURSOR_VERTICAL in iTermCursor.h.
private let boxCursorType = ITermCursorType(rawValue: 2)!
private let underlineCursorType = ITermCursorType(rawValue: 0)!
private let barCursorType = ITermCursorType(rawValue: 1)!

final class MetalCursorGuideAboveTextTests: MetalCursorDrawingTestCase {
    private static let green: RGB = (0, 1, 0)

    // Draws the guide and the cursor in the driver's order. With the cursor hidden only the
    // guide is drawn.
    private func render(_ cursor: Cursor,
                        guideBelowText: Bool = false,
                        guide: Bool = true,
                        options: Options) throws -> Rendered {
        let frame = try beginFrame(cursor, options: options)
        let type: ITermCursorType
        switch cursor {
        case .block, .hollow: type = boxCursorType
        case .underline, .underlineShadow: type = underlineCursorType
        case .bar, .barShadow: type = barCursorType
        }
        let placement = CursorGuideLayering.placement(guideBelowText: guideBelowText,
                                                      cursorType: type,
                                                      frameOnly: cursor == .hollow,
                                                      visible: options.cursorVisible,
                                                      password: false,
                                                      copyMode: false)
        let guideRenderer = try XCTUnwrap(iTermCursorGuideRenderer(device: device))
        guideRenderer.enabled = true
        guideRenderer.setColor(LegacyCursorDrawingTestCase.cursorGuideColor)
        let guideState = try XCTUnwrap(guideRenderer.createTransientState(forCellConfiguration: frame.configuration,
                                                                          commandBuffer: frame.commandBuffer) as? iTermCursorGuideRendererTransientState)
        guideState.setRow(Self.cursorCoord.y)
        let drawGuide = {
            if guide {
                guideRenderer.draw(with: frame.frameData, transientState: guideState)
            }
        }
        let cursorFrame = frame.renderer.viewportFrame(with: frame.cursorState)
        let viewportSize = CGSize(width: CGFloat(frame.configuration.viewportSize.x),
                                  height: CGFloat(frame.configuration.viewportSize.y))
        let drawsBeforeText = (cursor == .block || cursor == .underline || cursor == .bar)

        // Before the text: the guide below the text, or its part under the block cursor.
        switch placement {
        case .belowText:
            drawGuide()
        case .aboveText:
            break
        case .aboveTextAroundBlockCursor:
            // As the driver does: the guide drawn once, clipped to the cursor's frame.
            var inside = CursorGuideLayering.scissorRect(inside: cursorFrame, viewportSize: viewportSize)
            guideState.setScissorRects(&inside, count: 1)
            drawGuide()
            guideState.setScissorRects(nil, count: 0)
        }
        if options.cursorVisible && drawsBeforeText {
            frame.renderer.draw(with: frame.frameData, transientState: frame.cursorState)
        }
        // After the text and the images over it: the guide above the text, or the rest of it.
        switch placement {
        case .belowText:
            break
        case .aboveText:
            drawGuide()
        case .aboveTextAroundBlockCursor:
            // As the driver does: the guide drawn once, in the rectangles around the cursor's frame.
            var outside = [MTLScissorRect](repeating: MTLScissorRect(), count: Int(iTermCursorGuideMaximumScissorRects))
            let count = CursorGuideLayering.scissorRects(outside: cursorFrame, viewportSize: viewportSize, result: &outside)
            guideState.setScissorRects(outside, count: Int32(count))
            drawGuide()
            guideState.setScissorRects(nil, count: 0)
        }
        if options.cursorVisible && !drawsBeforeText {
            frame.renderer.draw(with: frame.frameData, transientState: frame.cursorState)
        }
        return endFrame(frame)
    }

    // Checks every pixel: the ones the cursor covers are the guide alone mixed toward the
    // cursor's green by `alpha`, and the rest are the guide alone.
    private func assertCursorOverGuide(_ cursor: Cursor,
                                       guideBelowText: Bool = false,
                                       base: Options,
                                       alphas: [CGFloat],
                                       _ label: String) throws {
        var hidden = base
        hidden.cursorVisible = false
        let covered = changedPixels(try render(cursor, guide: false, options: base),
                                    try render(cursor, guide: false, options: hidden))
        XCTAssertFalse(covered.isEmpty, "\(label): no cursor drawn")
        let coveredSet = Set(covered.map { $0.0 * 100_000 + $0.1 })
        let guideOnly = try render(cursor, guideBelowText: guideBelowText, options: hidden)
        for alpha in alphas {
            var options = base
            options.fadeAlpha = alpha
            let rendered = try render(cursor, guideBelowText: guideBelowText, options: options)
            var worst: CGFloat = 0
            var report = ""
            for y in 0..<rendered.height {
                for x in 0..<rendered.width {
                    let under = guideOnly.color(x, y)
                    let expected = coveredSet.contains(x * 100_000 + y) ? LegacyCursorDrawingTestCase.mix(under, Self.green, alpha) : under
                    let actual = rendered.color(x, y)
                    let difference = max(abs(actual.r - expected.r), abs(actual.g - expected.g), abs(actual.b - expected.b))
                    if difference > worst {
                        worst = difference
                        report = "(\(x),\(y)) is \(actual), not \(expected)"
                    }
                }
            }
            XCTAssertLessThan(worst, 0.03, "\(label) alpha \(alpha): \(report)")
        }
    }

    // A focused block cursor covers the guide drawn above the text, untinted, and a cursor
    // fading with Smooth Blink is mixed over the guide, as in the legacy renderer.
    func testBlockCursorIsDrawnOverTheGuideAboveTheText() throws {
        try assertCursorOverGuide(.block, base: Options(), alphas: [1, 0.5, 0.2], "block")
    }

    // With spacing of 120% the cursor is the glyphs' height, so the guide shows above and below
    // it in its column.
    func testBlockCursorWithLineSpacing() throws {
        var base = Options()
        base.cellPoints = CGSize(width: 10, height: 24)
        base.cellPointsWithoutSpacing = CGSize(width: 10, height: 20)
        try assertCursorOverGuide(.block, base: base, alphas: [1, 0.5], "taller")
    }

    // A double-width cursor and a Retina scale.
    func testDoubleWidthBlockCursorOnRetina() throws {
        var base = Options()
        base.doubleWidth = true
        base.scale = 2
        try assertCursorOverGuide(.block, base: base, alphas: [1, 0.5], "double width at 2x")
    }

    // The hollow box of an unfocused window is drawn after the guide in both renderers.
    func testHollowBoxIsDrawnOverTheGuide() throws {
        try assertCursorOverGuide(.hollow, base: Options(), alphas: [1], "hollow")
    }

    // The guide below the text, the default, is drawn whole under every cursor.
    func testGuideBelowTheTextIsUnderTheBlockCursor() throws {
        try assertCursorOverGuide(.block, guideBelowText: true, base: Options(), alphas: [1, 0.5], "below the text")
    }

    // Which cursors the guide is split around, given the values the driver passes.
    func testPlacement() {
        func placement(belowText: Bool = false,
                       type: ITermCursorType = boxCursorType,
                       frameOnly: Bool = false,
                       visible: Bool = true,
                       password: Bool = false,
                       copyMode: Bool = false) -> CursorGuidePlacement {
            return CursorGuideLayering.placement(guideBelowText: belowText,
                                                 cursorType: type,
                                                 frameOnly: frameOnly,
                                                 visible: visible,
                                                 password: password,
                                                 copyMode: copyMode)
        }
        XCTAssertEqual(placement(), .aboveTextAroundBlockCursor)
        XCTAssertEqual(placement(belowText: true), .belowText)
        XCTAssertEqual(placement(belowText: true, frameOnly: true), .belowText)
        XCTAssertEqual(placement(frameOnly: true), .aboveText)
        XCTAssertEqual(placement(visible: false), .aboveText)
        XCTAssertEqual(placement(password: true), .aboveText)
        XCTAssertEqual(placement(copyMode: true), .aboveText)
        XCTAssertEqual(placement(type: underlineCursorType), .aboveText)
        XCTAssertEqual(placement(type: barCursorType), .aboveText)
    }

    // A guide drawn in the rectangles around the cursor's frame sets the scissor rectangle back to
    // the whole viewport afterward, so a later draw in the same encoder reaches the pixels the
    // clipped draw left out: here the guide drawn again, unclipped, tints the cursor's frame once.
    func testScissorIsResetAfterAClippedDraw() throws {
        func render(clippedFirst: Bool) throws -> Rendered {
            let frame = try beginFrame(.block, options: Options())
            let guideRenderer = try XCTUnwrap(iTermCursorGuideRenderer(device: device))
            guideRenderer.enabled = true
            guideRenderer.setColor(LegacyCursorDrawingTestCase.cursorGuideColor)
            let guideState = try XCTUnwrap(guideRenderer.createTransientState(forCellConfiguration: frame.configuration,
                                                                              commandBuffer: frame.commandBuffer) as? iTermCursorGuideRendererTransientState)
            guideState.setRow(Self.cursorCoord.y)
            if clippedFirst {
                let cursorFrame = frame.renderer.viewportFrame(with: frame.cursorState)
                let viewportSize = CGSize(width: CGFloat(frame.configuration.viewportSize.x),
                                          height: CGFloat(frame.configuration.viewportSize.y))
                var outside = [MTLScissorRect](repeating: MTLScissorRect(), count: Int(iTermCursorGuideMaximumScissorRects))
                let count = CursorGuideLayering.scissorRects(outside: cursorFrame, viewportSize: viewportSize, result: &outside)
                guideState.setScissorRects(outside, count: Int32(count))
                guideRenderer.draw(with: frame.frameData, transientState: guideState)
                guideState.setScissorRects(nil, count: 0)
            }
            guideRenderer.draw(with: frame.frameData, transientState: guideState)
            return endFrame(frame)
        }
        let once = try render(clippedFirst: false)
        let afterClipped = try render(clippedFirst: true)
        let frame = try beginFrame(.block, options: Options())
        let cursorFrame = frame.renderer.viewportFrame(with: frame.cursorState)
        _ = endFrame(frame)
        // The middle of the cursor's frame, in the texture's rows, which count from the top.
        let x = Int(cursorFrame.midX)
        let y = Int(CGFloat(once.height) - cursorFrame.midY)
        XCTAssertFalse(Self.close(once.color(x, y), (0, 0, 0), 0.01), "the guide does not cover the cursor's frame")
        XCTAssertTrue(Self.close(afterClipped.color(x, y), once.color(x, y), 0.01),
                      "the unclipped draw after a clipped one left (\(x),\(y)) at \(afterClipped.color(x, y)), not \(once.color(x, y))")
    }

    // The rectangles outside a frame and the one inside it cover every pixel of the viewport
    // exactly once, for frames on whole and fractional pixels and at the viewport's edges.
    func testScissorRectsPartitionTheViewport() {
        let viewport = vector_uint2(40, 30)
        let frames = [CGRect(x: 10, y: 5, width: 8, height: 12),
                      CGRect(x: 10.5, y: 5.25, width: 8, height: 12),
                      CGRect(x: 0, y: 0, width: 8, height: 30),
                      CGRect(x: 35, y: 20, width: 10, height: 20)]
        for frame in frames {
            var counts = [Int](repeating: 0, count: 40 * 30)
            let size = CGSize(width: CGFloat(viewport.x), height: CGFloat(viewport.y))
            var outside = [MTLScissorRect](repeating: MTLScissorRect(), count: Int(iTermCursorGuideMaximumScissorRects))
            let count = CursorGuideLayering.scissorRects(outside: frame, viewportSize: size, result: &outside)
            let rects = [CursorGuideLayering.scissorRect(inside: frame, viewportSize: size)] + outside.prefix(count)
            for rect in rects {
                for y in rect.y..<(rect.y + rect.height) {
                    for x in rect.x..<(rect.x + rect.width) {
                        counts[y * 40 + x] += 1
                    }
                }
            }
            XCTAssertEqual(Set(counts), [1], "\(frame)")
        }
    }
}

final class LegacyCursorGuideAboveTextTests: LegacyCursorDrawingTestCase {
    private static let green: RGB = (0, 1, 0)

    // The same check as MetalCursorGuideAboveTextTests makes: the pixels the cursor covers are
    // the guide alone mixed toward the cursor's green by the fade alpha, and the rest are the
    // guide alone.
    private func assertCursorOverGuide(_ cursor: Cursor,
                                       nativePowerlineGlyphs: Bool = true,
                                       base: Options,
                                       alphas: [CGFloat?],
                                       _ label: String) {
        let screen = screen(withTextAtCursor: "")
        // A cursor at alpha 0.001 has faded away and is not drawn, but its guide is.
        var hidden = base
        hidden.fadeAlpha = 0.001
        let covered = Set(changedPixels(render(screen, cursor: cursor, options: base),
                                        render(screen, cursor: cursor, options: hidden)))
        XCTAssertFalse(covered.isEmpty, "\(label): no cursor drawn")
        var guideOptions = hidden
        guideOptions.cursorGuide = true
        guideOptions.nativePowerlineGlyphs = nativePowerlineGlyphs
        let guideOnly = render(screen, cursor: cursor, options: guideOptions)
        for alpha in alphas {
            var options = base
            options.fadeAlpha = alpha
            options.cursorGuide = true
            options.nativePowerlineGlyphs = nativePowerlineGlyphs
            let rendered = render(screen, cursor: cursor, options: options)
            var worst: CGFloat = 0
            var report = ""
            for y in 0..<rendered.pixelsHigh {
                for x in 0..<rendered.pixelsWide {
                    let pixel = Pixel(x: x, y: y)
                    let under = Self.components(guideOnly, pixel)
                    let expected = covered.contains(pixel) ? Self.mix(under, Self.green, alpha ?? 1) : under
                    let actual = Self.components(rendered, pixel)
                    let difference = max(abs(actual.r - expected.r), abs(actual.g - expected.g), abs(actual.b - expected.b))
                    if difference > worst {
                        worst = difference
                        report = "\(pixel) is \(actual), not \(expected)"
                    }
                }
            }
            XCTAssertLessThan(worst, 0.04, "\(label) alpha \(String(describing: alpha)): \(report)")
        }
    }

    private func changedPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> [Pixel] {
        var result = [Pixel]()
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                let pixel = Pixel(x: x, y: y)
                if !Self.close(Self.components(a, pixel), Self.components(b, pixel), 0.01) {
                    result.append(pixel)
                }
            }
        }
        return result
    }

    func testBlockCursorIsDrawnOverTheGuideAboveTheText() {
        assertCursorOverGuide(.block, base: Options(), alphas: [nil, 0.5, 0.2], "block")
    }

    func testBlockCursorWithLineSpacing() {
        var base = Options()
        base.cellSize = NSSize(width: 10, height: 24)
        base.cellSizeWithoutSpacing = NSSize(width: 10, height: 20)
        assertCursorOverGuide(.block, base: base, alphas: [nil, 0.5], "taller")
    }

    func testHollowBoxIsDrawnOverTheGuide() {
        assertCursorOverGuide(.hollow, base: Options(), alphas: [nil], "hollow")
    }

    func testGuideBelowTheTextIsUnderTheBlockCursor() {
        assertCursorOverGuide(.block, nativePowerlineGlyphs: false, base: Options(), alphas: [nil, 0.5], "below the text")
    }
}
