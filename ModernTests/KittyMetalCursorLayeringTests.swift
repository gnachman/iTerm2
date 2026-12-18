//
//  KittyMetalCursorLayeringTests.swift
//  ModernTests
//
//  The GPU renderer's part in layering the cursor with kitty graphics images as kitty 0.51.1
//  does, held to the same expectations as KittyLegacyCursorLayeringTests (which describes kitty's
//  rules) wherever the GPU renderer has the feature.
//
//  These tests draw the real cursor renderers and the real kitty image renderer into an
//  offscreen texture, nothing on screen, and read the pixels back. They draw in the order
//  iTermMetalDriver draws: the images under the cells' backgrounds and under the text, then a
//  block cursor through -[iTermKittyImageRenderer drawBlockCursorWithFrameData:...], then the
//  images over the text; the hollow box and the shadows go before or after those last images.
//  Every input the driver hands these paths comes from the functions the driver calls, given the
//  per-frame values the driver has: the fade background from
//  +[iTermKittyCursorLayering fadeBackgroundForCellBackground:...], the part drawn after the text
//  from +partDrawnAfterTextForCursorType:..., and whether it goes early from
//  -shouldDrawCursorPart:.... What stays inline in the driver is the fixed order of the passes.
//  The text is not drawn: the character's color under a fading block cursor comes from
//  iTermMetalPerFrameState, which needs a text view.
//

import XCTest
import Metal
import AppKit
@testable import iTerm2SharedARC

final class KittyMetalCursorLayeringTests: MetalCursorDrawingTestCase {
    // MARK: - Kitty draws

    private func makeKittyScreen(scale: CGFloat) -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "KittyMetalCursorLayeringTests"
        config.cellSize = Self.cellPoints
        config.backingScaleFactor = scale
        config.maxScrollbackLines = 1000
        config.unicodeVersion = 9
        config.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setConfig(config)
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(Self.gridSize.width, height: Self.gridSize.height, mutableState: mutableState)
        })
        return screen
    }

    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
        screen.performBlock(joinedThreads: { _, _, _ in })
        screen.waitForQueuedTokensForTesting()
    }

    // A red RGBA image of 20x10 cells at the given scale, with the given alpha.
    private static func redImage(scale: CGFloat, alpha: UInt8) -> (String, Int, Int) {
        let width = Int(200 * scale)
        let height = Int(200 * scale)
        var data = Data(capacity: width * height * 4)
        for _ in 0..<(width * height) {
            data.append(contentsOf: [0xff, 0x00, 0x00, alpha])
        }
        return (data.base64EncodedString(), width, height)
    }

    private func transmit(_ screen: VT100Screen, id: Int, scale: CGFloat, alpha: UInt8) {
        let (payload, width, height) = Self.redImage(scale: scale, alpha: alpha)
        feed(screen, "\u{1b}_Ga=t,i=\(id),f=32,s=\(width),v=\(height),q=2;\(payload)\u{1b}\\")
    }

    // The draws of an image placed at 1-based (row, column) with the given size in cells and z.
    // The default covers the whole viewport.
    private func directDraws(z: Int32,
                             row: Int = 1,
                             column: Int = 1,
                             columns: Int = 20,
                             rows: Int = 10,
                             extraKeys: String = "",
                             scale: CGFloat = 1,
                             alpha: UInt8 = 0xff) -> [iTermKittyImageDraw] {
        let screen = makeKittyScreen(scale: scale)
        transmit(screen, id: 11, scale: scale, alpha: alpha)
        feed(screen, "\u{1b}[\(row);\(column)H\u{1b}_Ga=p,i=11,c=\(columns),r=\(rows),C=1,z=\(z),q=2\(extraKeys);\u{1b}\\")
        return screen.kittyImageDraws() ?? []
    }

    // A virtual placement of the red image and one placeholder run covering every cell.
    private func placeholderImages(alpha: UInt8 = 0xff) throws -> Images {
        let screen = makeKittyScreen(scale: 1)
        transmit(screen, id: 7, scale: 1, alpha: alpha)
        feed(screen, "\u{1b}_Ga=p,i=7,U=1,c=6,r=4,q=2;\u{1b}\\")
        let draws = screen.kittyImageDraws() ?? []
        let virtual = try XCTUnwrap(draws.first { $0.virtual })
        let run = KittyImageRun.forTesting(draw: virtual,
                                           sourceCoord: VT100GridCoord(x: 0, y: 0),
                                           destCoord: VT100GridCoord(x: 0, y: 0),
                                           rowCount: 4)
        for column: Int32 in 1..<6 {
            XCTAssertTrue(run.extend(draw: virtual,
                                     sourceCoord: VT100GridCoord(x: column, y: 0),
                                     destCoord: VT100GridCoord(x: column, y: 0)))
        }
        return Images(draws: draws, runs: [run])
    }

    // MARK: - Rendering

    private struct Images {
        var draws: [iTermKittyImageDraw]
        var runs: [KittyImageRun] = []
    }

    // The driver's inputs for the cursor drawn as `cursor`.
    private func partDrawnAfterText(_ cursor: Cursor) -> CursorPartDrawnAfterText {
        // CURSOR_UNDERLINE, CURSOR_VERTICAL and CURSOR_BOX in iTermCursor.h.
        let type: ITermCursorType
        switch cursor {
        case .block, .hollow: type = ITermCursorType(rawValue: 2)!
        case .underlineShadow, .underline: type = ITermCursorType(rawValue: 0)!
        case .barShadow, .bar: type = ITermCursorType(rawValue: 1)!
        }
        return KittyCursorLayering.partDrawnAfterText(cursorType: type,
                                                      frameOnly: cursor == .hollow,
                                                      shadow: true,
                                                      visible: true,
                                                      password: false,
                                                      copyMode: false)
    }

    // Draws the frame as the driver orders it. With `images` nil nothing of kitty's is drawn.
    private func render(_ cursor: Cursor, images: Images?, options: Options = Options()) throws -> Rendered {
        let frame = try beginFrame(cursor, options: options)
        let configuration = frame.configuration
        let cursorState = frame.cursorState
        let renderer = frame.renderer
        // The cell's background and the default background as the per-frame state gives them to
        // the driver: a default cell has alpha 0.
        let background = options.background
        var cellBackground: [CGFloat] = [background.r, background.g, background.b, options.defaultBackgroundCell ? 0 : 1]
        var defaultBackground: [CGFloat] = options.defaultBackgroundCell ? [background.r, background.g, background.b, 1] : [0, 0, 0, 1]
        cursorState.fadeBackground = KittyCursorLayering.fadeBackground(cellBackground: &cellBackground,
                                                                        defaultBackground: &defaultBackground,
                                                                        colorSpace: configuration.colorSpace)

        let imageRenderer = try XCTUnwrap(KittyImageRenderer(device: device))
        let imageState = try XCTUnwrap(imageRenderer.createTransientState(forCellConfiguration: configuration,
                                                                          commandBuffer: frame.commandBuffer) as? KittyImageRendererTransientState)
        // Puts the top of the grid, which is the margin below it plus its rows from the bottom
        // of the viewport, where the images' frames start, as the driver's visible rect does.
        let margins = cursorState.margins
        let gridTop = margins.top + CGFloat(Self.gridSize.height) * configuration.cellSize.height
        let viewportHeight = CGFloat(configuration.viewportSize.y)
        imageState.visibleRect = NSRect(x: 0,
                                        y: (gridTop - viewportHeight) / options.scale,
                                        width: Self.viewportPoints.width,
                                        height: Self.viewportPoints.height)
        for draw in images?.draws ?? [] {
            imageState.add(draw: draw)
        }
        imageState.add(runs: images?.runs ?? [])

        let frameData = frame.frameData
        func drawLayer(_ layer: KittyImageLayer) {
            guard images != nil else {
                return
            }
            imageRenderer.layer = layer
            imageRenderer.draw(with: frameData, transientState: imageState)
        }
        let drawCursor = {
            if options.cursorVisible {
                renderer.draw(with: frameData, transientState: cursorState)
            }
        }
        drawLayer(.belowCellBackgrounds)
        drawLayer(.underText)
        if cursor == .block {
            imageRenderer.drawBlockCursor(with: frameData,
                                          cursorRenderer: renderer,
                                          cursorState: cursorState,
                                          imageState: images == nil ? nil : imageState,
                                          drawCursor: drawCursor)
            drawLayer(.overText)
        } else {
            // The driver's decision, -drawCursorPartsUnderKittyImagesOverTextWithFrameData:.
            let part = partDrawnAfterText(cursor)
            XCTAssertNotEqual(part, CursorPartDrawnAfterText.none)
            let early = imageRenderer.shouldDrawCursorPart(KittyCursorLayering.kittyCursorPart(for: part),
                                                          with: renderer,
                                                          cursorState: cursorState,
                                                          beforeImagesIn: images == nil ? nil : imageState)
            if early {
                drawCursor()
            }
            drawLayer(.overText)
            if !early {
                drawCursor()
            }
        }
        return endFrame(frame)
    }

    private enum Expected {
        case image
        case cursor
    }

    // The pixels the cursor draws over the background, found by drawing it without images.
    private func cursorPixels(_ cursor: Cursor, options: Options) throws -> [(Int, Int)] {
        let without = try render(cursor, images: nil, options: options)
        var hidden = options
        hidden.cursorVisible = false
        let background = try render(cursor, images: nil, options: hidden)
        var result = [(Int, Int)]()
        for y in 0..<without.height {
            for x in 0..<without.width where !Self.close(without.color(x, y), background.color(x, y), 0.01) {
                result.append((x, y))
            }
        }
        return result
    }

    // Checks every pixel the cursor draws: it shows the image or the cursor, as without images.
    // With `onlyWhereTheImageIs` the image is expected only where it shows with the cursor
    // hidden.
    private func assertCursorPixels(_ cursor: Cursor,
                                    images: Images,
                                    show expected: Expected,
                                    options: Options = Options(),
                                    onlyWhereTheImageIs: Bool = false,
                                    file: StaticString = #filePath,
                                    line: UInt = #line) throws {
        let pixels = try cursorPixels(cursor, options: options)
        XCTAssertFalse(pixels.isEmpty, "\(cursor) drew nothing", file: file, line: line)
        let without = try render(cursor, images: nil, options: options)
        let with = try render(cursor, images: images, options: options)
        var hidden = options
        hidden.cursorVisible = false
        let imageOnly = onlyWhereTheImageIs ? try render(cursor, images: images, options: hidden) : nil
        var wrong = [String]()
        for (x, y) in pixels {
            var wantImage = expected == .image
            if let imageOnly, !Self.isRed(imageOnly.color(x, y)) {
                wantImage = false
            }
            let c = with.color(x, y)
            let ok = wantImage ? Self.isRed(c) : Self.close(c, without.color(x, y), 0.02)
            if !ok {
                wrong.append("(\(x),\(y)) is \(c)")
            }
        }
        XCTAssertEqual(wrong.count, 0, "\(cursor): \(wrong.count) of \(pixels.count) wrong, for example \(wrong.prefix(3))", file: file, line: line)
    }

    // MARK: - Direct placements

    func testImageOverTheTextCoversEveryCursorShape() throws {
        let images = Images(draws: directDraws(z: 0))
        for cursor in [Cursor.block, .hollow] {
            try assertCursorPixels(cursor, images: images, show: .image)
        }
        try assertCursorPixels(.underlineShadow, images: images, show: .image, options: Options(darkCursor: true))
        try assertCursorPixels(.barShadow, images: images, show: .image, options: Options(darkCursor: true))
    }

    func testImageUnderTheTextCoversOnlyABlockCursor() throws {
        let images = Images(draws: directDraws(z: -1))
        try assertCursorPixels(.block, images: images, show: .image)
        try assertCursorPixels(.hollow, images: images, show: .cursor)
        let bottom = Images(draws: directDraws(z: -1073741824))
        try assertCursorPixels(.block, images: bottom, show: .image)
    }

    func testImageUnderTheCellBackgroundsCoversNoCursor() throws {
        let images = Images(draws: directDraws(z: -1073741825))
        try assertCursorPixels(.block, images: images, show: .cursor)
        try assertCursorPixels(.hollow, images: images, show: .cursor)
    }

    func testPlaceholderImageCoversOnlyABlockCursor() throws {
        let images = try placeholderImages()
        try assertCursorPixels(.block, images: images, show: .image)
        try assertCursorPixels(.hollow, images: images, show: .cursor)
    }

    func testImageElsewhereLeavesTheCursorAlone() throws {
        let images = Images(draws: directDraws(z: 0, row: 4, column: 6, columns: 1, rows: 1))
        try assertCursorPixels(.block, images: images, show: .cursor)
        try assertCursorPixels(.hollow, images: images, show: .cursor)
    }

    func testImageCoveringPartOfTheCursorCell() throws {
        let row = Int(Self.cursorCoord.y) + 1
        let column = Int(Self.cursorCoord.x) + 1
        let over = Images(draws: directDraws(z: 0, row: row, column: column, columns: 1, rows: 1, extraKeys: ",X=4,Y=6"))
        for cursor in [Cursor.block, .hollow] {
            try assertCursorPixels(cursor, images: over, show: .image, onlyWhereTheImageIs: true)
        }
        let under = Images(draws: directDraws(z: -1, row: row, column: column, columns: 1, rows: 1, extraKeys: ",X=4,Y=6"))
        try assertCursorPixels(.block, images: under, show: .image, onlyWhereTheImageIs: true)
    }

    func testDoubleWidth() throws {
        let options = Options(doubleWidth: true)
        try assertCursorPixels(.block, images: Images(draws: directDraws(z: 0)), show: .image, options: options)
        try assertCursorPixels(.block, images: Images(draws: directDraws(z: -1)), show: .image, options: options)
        try assertCursorPixels(.hollow, images: Images(draws: directDraws(z: 0)), show: .image, options: options)
    }

    func testScale2() throws {
        let options = Options(scale: 2)
        try assertCursorPixels(.block, images: Images(draws: directDraws(z: -1, scale: 2)), show: .image, options: options)
        try assertCursorPixels(.hollow, images: Images(draws: directDraws(z: 0, scale: 2)), show: .image, options: options)
        try assertCursorPixels(.hollow, images: Images(draws: directDraws(z: -1, scale: 2)), show: .cursor, options: options)
    }

    // MARK: - Smooth blink

    // A fading block cursor over a half-transparent image with z -1 shows the image once over the
    // cursor-mixed background: (0.5, 0.5 a, 0) over black.
    func testFadingBlockCursorUnderAHalfTransparentImage() throws {
        // A cell with the default background, whose color the per-frame state gives with alpha
        // 0, and a cell with a background color of its own.
        let images = Images(draws: directDraws(z: -1, alpha: 0x80))
        let pixels = try cursorPixels(.block, options: Options())
        for defaultBackgroundCell in [true, false] {
            for alpha: CGFloat in [1, 0.5, 0.05] {
                var options = Options(fadeAlpha: alpha)
                options.defaultBackgroundCell = defaultBackgroundCell
                let rendered = try render(.block, images: images, options: options)
                let expected: RGB = (0.5, 0.5 * alpha, 0)
                let wrong = pixels.filter { !Self.close(rendered.color($0.0, $0.1), expected, 0.03) }
                XCTAssertEqual(wrong.count, 0, "default cell \(defaultBackgroundCell) alpha \(alpha): \(wrong.first.map { rendered.color($0.0, $0.1) } ?? (0, 0, 0)), not \(expected)")
            }
        }
    }

    // The hollow box under a half-transparent image with z 0 shows the image once over it on
    // every pixel of its lines, corners included. (An unfocused cursor does not blink, so the
    // hollow box never fades.)
    func testHollowBoxUnderAHalfTransparentImage() throws {
        let images = Images(draws: directDraws(z: 0, alpha: 0x80))
        let pixels = try cursorPixels(.hollow, options: Options())
        let rendered = try render(.hollow, images: images)
        let expected: RGB = (0.5, 0.5, 0)
        let wrong = pixels.filter { !Self.close(rendered.color($0.0, $0.1), expected, 0.03) }
        XCTAssertEqual(wrong.count, 0, "\(wrong.count) wrong, for example \(wrong.first.map { rendered.color($0.0, $0.1) } ?? (0, 0, 0))")
    }

    // The shadow under a half-transparent image with z 0: the image once over the half-gray
    // shadow, (0.75, 0.25, 0.25), as in the legacy renderer.
    func testShadowUnderAHalfTransparentImage() throws {
        let images = Images(draws: directDraws(z: 0, alpha: 0x80))
        for cursor in [Cursor.underlineShadow, .barShadow] {
            let options = Options(darkCursor: true)
            let pixels = try cursorPixels(cursor, options: options)
            let without = try render(cursor, images: nil, options: options)
            XCTAssertTrue(pixels.allSatisfy { Self.close(without.color($0.0, $0.1), (0.5, 0.5, 0.5), 0.03) })
            let rendered = try render(cursor, images: images, options: options)
            let wrong = pixels.filter { !Self.close(rendered.color($0.0, $0.1), (0.75, 0.25, 0.25), 0.03) }
            XCTAssertEqual(wrong.count, 0, "\(cursor): \(wrong.first.map { rendered.color($0.0, $0.1) } ?? (0, 0, 0))")
        }
    }

    // A fading block cursor over a half-transparent placeholder image shows the image once over
    // the cursor-mixed background, as for a direct image: (0.5, 0.5 a, 0).
    func testFadingBlockCursorUnderAHalfTransparentPlaceholderImage() throws {
        let images = try placeholderImages(alpha: 0x80)
        let pixels = try cursorPixels(.block, options: Options())
        for alpha: CGFloat in [0.5, 0.05] {
            let rendered = try render(.block, images: images, options: Options(fadeAlpha: alpha))
            let expected: RGB = (0.5, 0.5 * alpha, 0)
            let wrong = pixels.filter { !Self.close(rendered.color($0.0, $0.1), expected, 0.03) }
            XCTAssertEqual(wrong.count, 0, "alpha \(alpha): \(wrong.first.map { rendered.color($0.0, $0.1) } ?? (0, 0, 0)), not \(expected)")
        }
    }

    // An HDR cursor fading over a half-transparent image with z -1: the cursor's HDR white mixed
    // over the black background by the fade alpha, under the image drawn once. The same values
    // as the legacy renderer's test.
    func testFadingHDRBlockCursorUnderAHalfTransparentImage() throws {
        let images = Images(draws: directDraws(z: -1, alpha: 0x80))
        let pixels = try cursorPixels(.block, options: Options())
        let white = LegacyCursorDrawingTestCase.hdrWhite
        for alpha: CGFloat in [1, 0.5, 0.1] {
            let rendered = try render(.block, images: images, options: Options(fadeAlpha: alpha, hdrHeadroom: LegacyCursorDrawingTestCase.hdrHeadroom))
            let expected = KittyLegacyCursorLayeringTests.expectedHDRUnderHalfImage(alpha: alpha, white: white)
            let wrong = pixels.filter { !Self.close(rendered.color($0.0, $0.1), expected, 0.03) }
            XCTAssertEqual(wrong.count, 0, "alpha \(alpha): \(wrong.first.map { rendered.color($0.0, $0.1) } ?? (0, 0, 0)), not \(expected)")
        }
    }

    // MARK: - Geometry

    func testScissorRect() {
        let size = vector_uint2(100, 50)
        let inside = KittyImageRenderer.scissorRect(for: NSRect(x: 10.5, y: 5, width: 9, height: 20), viewportSize: size)
        XCTAssertEqual([inside.x, inside.y, inside.width, inside.height], [10, 25, 10, 20])
        let clamped = KittyImageRenderer.scissorRect(for: NSRect(x: -5, y: -5, width: 200, height: 200), viewportSize: size)
        XCTAssertEqual([clamped.x, clamped.y, clamped.width, clamped.height], [0, 0, 100, 50])
    }

    // MARK: - Which images go over which part of the cursor

    // The table both renderers decide from: a block cursor is under the images from the layer
    // under the text up, every other part only under the images over the text.
    // The part drawn after the text, and so possibly before the images over the text, for each
    // cursor the driver can have. Copy mode and the password key leave every part where it was.
    func testPartDrawnAfterText() {
        func part(_ type: Int, frameOnly: Bool = false, shadow: Bool = false, visible: Bool = true,
                  password: Bool = false, copyMode: Bool = false) -> CursorPartDrawnAfterText {
            return KittyCursorLayering.partDrawnAfterText(cursorType: ITermCursorType(rawValue: type)!,
                                                          frameOnly: frameOnly,
                                                          shadow: shadow,
                                                          visible: visible,
                                                          password: password,
                                                          copyMode: copyMode)
        }
        // CURSOR_UNDERLINE 0, CURSOR_VERTICAL 1, CURSOR_BOX 2, CURSOR_DEFAULT -1.
        XCTAssertEqual(part(2, frameOnly: true), .hollowBox)
        XCTAssertEqual(part(2), CursorPartDrawnAfterText.none)
        XCTAssertEqual(part(0, shadow: true), .horizontalShadow)
        XCTAssertEqual(part(0), CursorPartDrawnAfterText.none)
        XCTAssertEqual(part(1, shadow: true), .verticalShadow)
        XCTAssertEqual(part(-1, frameOnly: true, shadow: true), CursorPartDrawnAfterText.none)
        XCTAssertEqual(part(2, frameOnly: true, visible: false), CursorPartDrawnAfterText.none)
        XCTAssertEqual(part(2, frameOnly: true, password: true), CursorPartDrawnAfterText.none)
        XCTAssertEqual(part(0, shadow: true, copyMode: true), CursorPartDrawnAfterText.none)
        XCTAssertEqual(KittyCursorLayering.kittyCursorPart(for: .hollowBox), .hollowBox)
        XCTAssertEqual(KittyCursorLayering.kittyCursorPart(for: .horizontalShadow), .shadow)
        XCTAssertEqual(KittyCursorLayering.kittyCursorPart(for: .verticalShadow), .shadow)
    }

    // The color painted in a default cell is the default background; in another cell, the cell's
    // own color.
    func testFadeBackground() {
        var defaultCell: [CGFloat] = [0.2, 0.2, 0.2, 0]
        var otherCell: [CGFloat] = [0.4, 0.5, 0.6, 1]
        var defaultBackground: [CGFloat] = [0.1, 0.2, 0.3, 1]
        let painted = KittyCursorLayering.fadeBackground(cellBackground: &defaultCell, defaultBackground: &defaultBackground, colorSpace: .sRGB)
        XCTAssertEqual([painted.redComponent, painted.greenComponent, painted.blueComponent, painted.alphaComponent], [0.1, 0.2, 0.3, 1])
        let own = KittyCursorLayering.fadeBackground(cellBackground: &otherCell, defaultBackground: &defaultBackground, colorSpace: .sRGB)
        XCTAssertEqual([own.redComponent, own.greenComponent, own.blueComponent, own.alphaComponent], [0.4, 0.5, 0.6, 1])
    }

    // A cursor color that is not RGB (a gray, a named color) is still mixed by the fade alpha.
    func testMixingAColorThatIsNotRGB() throws {
        let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let gray = KittyCursorLayering.color(drawing: NSColor(white: 1, alpha: 1), alpha: 0.5, over: black)
        let grayRGB = try XCTUnwrap(gray.usingColorSpace(.sRGB))
        XCTAssertEqual(grayRGB.redComponent, 0.5, accuracy: 0.01)
        XCTAssertEqual(grayRGB.blueComponent, 0.5, accuracy: 0.01)
        let named = try XCTUnwrap(NSColor.systemRed.usingColorSpace(.sRGB))
        let mixed = try XCTUnwrap(KittyCursorLayering.color(drawing: .systemRed, alpha: 0.5, over: black).usingColorSpace(.sRGB))
        XCTAssertEqual(mixed.redComponent, named.redComponent * 0.5, accuracy: 0.01)
        XCTAssertEqual(mixed.greenComponent, named.greenComponent * 0.5, accuracy: 0.01)
        // A pattern cannot be mixed; it is drawn as it is rather than stopping the app.
        let pattern = NSColor(patternImage: NSImage(size: NSSize(width: 1, height: 1)))
        XCTAssertTrue(KittyCursorLayering.color(drawing: pattern, alpha: 0.5, over: black) === pattern)
    }

    func testLayering() {
        XCTAssertEqual(KittyCursorLayering.lowestLayer(over: .filledBox), .underText)
        XCTAssertEqual(KittyCursorLayering.lowestLayer(over: .hollowBox), .overText)
        XCTAssertEqual(KittyCursorLayering.lowestLayer(over: .shadow), .overText)
        XCTAssertEqual(KittyCursorLayering.lowestLayer(over: .outline), .overText)
    }
}
