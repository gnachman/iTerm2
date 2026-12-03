//
//  CursorDrawingTestSupport.swift
//  ModernTests
//
//  Draws the cursor offscreen through each renderer for tests, nothing on screen.
//
//  LegacyCursorDrawingTestCase renders a small screen through the legacy renderer's real drawing
//  method (iTermTextDrawingHelper) into a bitmap. MetalCursorDrawingTestCase draws the GPU
//  renderer's real cursor renderers into an offscreen texture and reads the pixels back. Both use
//  cells of 10x20 points unless a test says otherwise, a green cursor, blue text on a filled
//  cursor, white text and a black default background, and put the cursor at column 2, row 1.
//

import XCTest
import Metal
import AppKit
@testable import iTerm2SharedARC

// MARK: - Legacy renderer

class LegacyCursorDrawingTestCase: XCTestCase {
    // The screen needs a delegate; this one records nothing.
    var session = FakeSession()

    static let columns: Int32 = 6
    class var rows: Int32 { 4 }
    static let cellSize = NSSize(width: 10, height: 20)
    // 0-based screen coordinate of the cursor.
    class var cursorCoord: VT100GridCoord { VT100GridCoord(x: 2, y: 1) }
    // Lines of scrollback above the screen, and whether each frame redraws only the rows around
    // the cursor, as the view does for each frame of a blinking cursor. Subclasses change these
    // to draw as the app does far down a long session.
    class var scrollbackLines: Int32 { 0 }
    var redrawsOnlyAroundTheCursor = false

    static let cursorColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    static let cursorTextColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    override func setUp() {
        super.setUp()
        session = FakeSession()
    }

    // MARK: Screen

    func makeScreen() -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "LegacyCursorDrawingTestCase"
        config.cellSize = Self.cellSize
        config.backingScaleFactor = 1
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
            screen.destructivelySetScreenWidth(Self.columns, height: Self.rows, mutableState: mutableState)
        })
        if Self.scrollbackLines > 0 {
            // Line feeds from the top row push this many empty lines into the scrollback.
            feed(screen, String(repeating: "\r\n", count: Int(Self.rows - 1 + Self.scrollbackLines)))
            XCTAssertEqual(screen.numberOfScrollbackLines(), Self.scrollbackLines)
        }
        return screen
    }

    func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
        screen.performBlock(joinedThreads: { _, _, _ in })
        screen.waitForQueuedTokensForTesting()
    }

    func goto(_ row: Int, _ column: Int) -> String {
        return "\u{1b}[\(row);\(column)H"
    }

    // Moves to the cursor's cell.
    var gotoCursor: String {
        return goto(Int(Self.cursorCoord.y) + 1, Int(Self.cursorCoord.x) + 1)
    }

    // A screen with `text` written at the cursor's cell and the cursor left there.
    func screen(withTextAtCursor text: String) -> VT100Screen {
        let screen = makeScreen()
        feed(screen, gotoCursor + text)
        feed(screen, gotoCursor)
        return screen
    }

    // MARK: Rendering

    // Gives the legacy renderer the screen's lines and simple colors: black backgrounds, white
    // text and blue text on a filled cursor.
    final class Delegate: NSObject, iTermTextDrawingHelperDelegate {
        let screen: VT100Screen
        let font = PTYFontInfo(font: NSFont.userFixedPitchFont(ofSize: 12)!)
        let viewFrame: NSRect
        // The whole document, scrollback included; viewFrame is the part that is visible.
        var documentFrame: NSRect
        // Keeps the arrays whose lines the renderer reads alive until drawing is done.
        private var lines = [ScreenCharArray]()

        init(screen: VT100Screen, frame: NSRect) {
            self.screen = screen
            self.viewFrame = frame
            self.documentFrame = frame
        }

        func drawingHelperDrawBackgroundImage(in rect: NSRect, blendDefaultBackground: Bool, virtualOffset: CGFloat) {}
        func drawingHelperMark(onLine line: Int32) -> (any VT100ScreenMarkReading)? { nil }
        func drawingHelperLine(at line: Int32) -> UnsafePointer<screen_char_t> {
            let sca = screen.screenCharArray(forLine: line)
            lines.append(sca)
            return sca.line
        }
        func drawingHelperLine(atScreenIndex line: Int32) -> UnsafePointer<screen_char_t> {
            let sca = screen.screenCharArray(atScreenIndex: line)
            lines.append(sca)
            return sca.line
        }
        func drawingHelperCharactersWithNotes(onLine line: Int32) -> [Any]? { nil }
        func drawingHelperUpdateFindCursorView() {}
        func drawingHelperTimestamp(forLine line: Int32) -> Date? { nil }
        func drawingHelperColor(forCode theIndex: Int32,
                                green: Int32,
                                blue: Int32,
                                colorMode theMode: ColorMode,
                                bold isBold: Bool,
                                faint isFaint: Bool,
                                isBackground: Bool) -> NSColor? {
            if theMode == ColorModeAlternate && theIndex == Int32(ALTSEM_CURSOR) && !isBackground {
                return LegacyCursorDrawingTestCase.cursorTextColor
            }
            return isBackground ? .black : .white
        }
        func drawingHelperFont(forChar ch: UniChar,
                               isComplex: Bool,
                               renderBold: UnsafeMutablePointer<ObjCBool>,
                               renderItalic: UnsafeMutablePointer<ObjCBool>,
                               remapped: UnsafeMutablePointer<UTF32Char>) -> PTYFontInfo {
            renderBold.pointee = false
            renderItalic.pointee = false
            return font
        }
        func drawingHelperMatches(onLine line: Int32) -> Data? { nil }
        func drawingHelperDidFindRunOfAnimatedCellsStarting(at coord: VT100GridCoord, ofLength length: Int32) {}
        func drawingHelperLabelForDropTarget(onLine line: Int32) -> String? { nil }
        func textDrawingHelperVisibleRectExcludingTopMargin() -> NSRect { viewFrame }
        func textDrawingHelperVisibleRectIncludingTopMargin() -> NSRect { viewFrame }
        func drawingHelperExternalAttributes(onLine lineNumber: Int32) -> (any iTermExternalAttributeIndexReading)? {
            return screen.externalAttributeIndex(forLine: lineNumber)
        }
        func drawingHelperMetadata(onLine lineNumber: Int32) -> iTermImmutableMetadata {
            return screen.metadata(onLine: lineNumber)
        }
        func frame() -> NSRect { documentFrame }
        func enclosingScrollView() -> NSScrollView? { nil }
        func drawingHelperShouldPadBackgrounds(_ padding: UnsafeMutablePointer<NSSize>) -> Bool { false }
        func drawingHelperTerminalButtons() -> [TerminalButton] { [] }
        func absCoord(for button: TerminalButton) -> VT100GridAbsCoord { VT100GridAbsCoord(x: 0, y: 0) }
        func drawingHelperBidiInfo(forLine line: Int32) -> BidiDisplayInfoObjc? { nil }
        func drawingHelperIsFirstLine(ofBlock line: Int32) -> Bool { false }
        func drawingHelperSlideAnimationInProgress() -> Bool { false }
    }

    enum Cursor {
        case block
        case underline
        case bar
        case hollow

        var type: ITermCursorType {
            switch self {
            // CURSOR_BOX, CURSOR_UNDERLINE and CURSOR_VERTICAL in iTermCursor.h, which Swift
            // does not import under those names.
            case .block, .hollow: return ITermCursorType(rawValue: 2)!
            case .underline: return ITermCursorType(rawValue: 0)!
            case .bar: return ITermCursorType(rawValue: 1)!
            }
        }

        var focused: Bool {
            return self != .hollow
        }
    }

    // How the screen and the cursor are drawn.
    struct Options {
        var cursorVisible = true
        var cellSize = LegacyCursorDrawingTestCase.cellSize
        // Pixels per point in the bitmap: 2 for a Retina display.
        var scale = 1
        // The size of the glyphs without the spacing, or nil for spacing of 100%.
        var cellSizeWithoutSpacing: NSSize?
        // A password prompt, at which a key image replaces the cursor.
        var passwordInput = false
    }

    struct Prepared {
        var helper: iTermTextDrawingHelper
        var delegate: Delegate
        var frame: NSRect
        var visibleRect: NSRect
        var width: Int
        var height: Int
        // How far below the document's top the screen starts: the scrollback's height.
        var scrollOffset: CGFloat = 0
    }

    // The helper a test draws with. Subclasses override this to add seams.
    func makeHelper() -> iTermTextDrawingHelper {
        return iTermTextDrawingHelper()
    }

    func prepare(_ screen: VT100Screen,
                 cursor: Cursor,
                 options: Options) -> Prepared {
        let cellSize = options.cellSize
        let width = Int(iTermPreferences.sideMargins()) * 2 + Int(cellSize.width) * Int(Self.columns)
        let height = Int(iTermPreferences.topBottomMargins()) * 2 + Int(cellSize.height) * Int(Self.rows)
        // The scrollback is above the screen in the document, and the screen is what is visible.
        let scrollOffset = cellSize.height * CGFloat(Self.scrollbackLines)
        let frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height) + scrollOffset)
        let visibleRect = NSRect(x: 0, y: scrollOffset, width: CGFloat(width), height: CGFloat(height))
        let delegate = Delegate(screen: screen, frame: visibleRect)
        delegate.documentFrame = frame

        let colorMap = iTermColorMap()
        colorMap.setColor(.black, forKey: kColorMapBackground)
        colorMap.setColor(.white, forKey: kColorMapForeground)
        colorMap.setColor(Self.cursorColor, forKey: kColorMapCursor)
        colorMap.setColor(Self.cursorTextColor, forKey: kColorMapCursorText)

        let fontTable = FontTable(ascii: delegate.font, nonAscii: nil, browserZoom: 1.0)
        let helper = makeHelper()
        helper.delegate = delegate
        helper.cellSize = cellSize
        helper.cellSizeWithoutSpacing = options.cellSizeWithoutSpacing ?? cellSize
        helper.gridSize = VT100GridSize(width: Self.columns, height: Self.rows)
        helper.numberOfLines = Self.rows + Self.scrollbackLines
        helper.numberOfScrollbackLines = Self.scrollbackLines
        helper.totalScrollbackOverflow = 0
        helper.transparencyAlpha = 1
        helper.blend = 0.5
        helper.colorMap = colorMap
        helper.fontTable = fontTable
        helper.fontProvider = fontTable.fontProvider
        helper.isRetina = options.scale > 1
        helper.antiAliasedShift = 0
        helper.asciiAntiAlias = true
        helper.nonAsciiAntiAlias = true
        helper.blinkingItemsVisible = true
        helper.linesToSuppress = VT100GridRange(location: -1, length: 0)
        helper.selectedCommandRegion = NSRange(location: NSNotFound, length: 0)
        helper.highlightedBlockLineRange = NSRange(location: NSNotFound, length: 0)
        helper.copyModeCursorCoord = VT100GridCoord(x: -1, y: -1)
        helper.dropLine = -1
        helper.isCursorVisible = options.cursorVisible
        helper.cursorType = cursor.type
        helper.cursorCoord = Self.cursorCoord
        helper.shouldDrawFilledInCursor = cursor.focused
        helper.passwordInput = options.passwordInput
        return Prepared(helper: helper, delegate: delegate, frame: frame, visibleRect: visibleRect, width: width, height: height,
                        scrollOffset: scrollOffset)
    }

    // Draws the screen into `context`, which has the bitmap's size, as the view draws it.
    func draw(_ prepared: Prepared, in context: NSGraphicsContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        // The renderer draws in a flipped view's coordinates, with y = 0 at the top.
        let transform = NSAffineTransform()
        transform.translateX(by: 0, yBy: CGFloat(prepared.height))
        transform.scaleX(by: 1, yBy: -1)
        // The visible part of the document starts at the bitmap's top, as a scroll view shows it.
        transform.translateX(by: 0, yBy: -prepared.scrollOffset)
        transform.concat()
        prepared.helper.configureForOffscreenRendering(withFrame: prepared.frame, visibleRect: prepared.visibleRect)
        var rect = redrawRect(prepared)
        prepared.helper.drawTextViewContent(in: rect,
                                            rectsPtr: &rect,
                                            rectCount: 1,
                                            virtualOffset: 0)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        withExtendedLifetime(prepared.delegate) {}
    }

    // The rect a frame redraws: the visible rect, or the cursor's row and the rows above and below
    // it, across the whole width, as the view invalidates for a blinking cursor.
    func redrawRect(_ prepared: Prepared) -> NSRect {
        guard redrawsOnlyAroundTheCursor else {
            return prepared.visibleRect
        }
        let cellHeight = prepared.helper.cellSize.height
        return NSRect(x: prepared.visibleRect.minX,
                      y: prepared.visibleRect.minY + cellHeight * CGFloat(Self.cursorCoord.y - 1),
                      width: prepared.visibleRect.width,
                      height: cellHeight * 3)
    }

    // Renders the whole screen into a bitmap with options.scale pixels per point.
    func render(_ screen: VT100Screen,
                cursor: Cursor,
                options: Options = Options()) -> NSBitmapImageRep {
        let prepared = prepare(screen, cursor: cursor, options: options)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                      pixelsWide: prepared.width * options.scale,
                                      pixelsHigh: prepared.height * options.scale,
                                      bitsPerSample: 8,
                                      samplesPerPixel: 4,
                                      hasAlpha: true,
                                      isPlanar: false,
                                      colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0,
                                      bitsPerPixel: 0)!
        bitmap.size = prepared.visibleRect.size
        draw(prepared, in: NSGraphicsContext(bitmapImageRep: bitmap)!)
        return bitmap
    }

    struct Pixel: Hashable, CustomStringConvertible {
        var x: Int
        var y: Int
        var description: String { "(\(x),\(y))" }
    }

    typealias RGB = (r: CGFloat, g: CGFloat, b: CGFloat)

    static func close(_ a: RGB, _ b: RGB, _ tolerance: CGFloat) -> Bool {
        return abs(a.r - b.r) < tolerance && abs(a.g - b.g) < tolerance && abs(a.b - b.b) < tolerance
    }

    // The color of a pixel. A pixel that is not opaque is reported with its components scaled by
    // its alpha, as it would look over black.
    static func components(_ bitmap: NSBitmapImageRep, _ pixel: Pixel) -> RGB {
        guard let color = bitmap.colorAt(x: pixel.x, y: pixel.y)?.usingColorSpace(.deviceRGB) else {
            return (0, 0, 0)
        }
        let a = color.alphaComponent
        return (color.redComponent * a, color.greenComponent * a, color.blueComponent * a)
    }

    // The cursor's color is recognized by its hue, so that a cursor drawn at a lower alpha
    // counts too.
    static func isCursorColor(_ c: RGB) -> Bool {
        return c.g > 0.05 && c.r < c.g * 0.3 && c.b < c.g * 0.3
    }

    // The widths of a hollow box's four lines (left, right, top, bottom) through the middle of
    // the box, and the box's width and height, from the pixels in `isLine`.
    static func hollowBoxMeasurements(in pixels: [Pixel], isLine: (Int, Int) -> Bool) -> (lines: [Int], width: Int, height: Int)? {
        guard let left = pixels.map(\.x).min(), let right = pixels.map(\.x).max(),
              let top = pixels.map(\.y).min(), let bottom = pixels.map(\.y).max() else {
            return nil
        }
        let middleX = (left + right) / 2, middleY = (top + bottom) / 2
        let lines = [(left...right).prefix { isLine($0, middleY) }.count,
                     (left...right).reversed().prefix { isLine($0, middleY) }.count,
                     (top...bottom).prefix { isLine(middleX, $0) }.count,
                     (top...bottom).reversed().prefix { isLine(middleX, $0) }.count]
        return (lines, right - left + 1, bottom - top + 1)
    }

    // The pixels in the cursor's color.
    func cursorColoredPixels(_ bitmap: NSBitmapImageRep) -> [Pixel] {
        var result = [Pixel]()
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let pixel = Pixel(x: x, y: y)
                if Self.isCursorColor(Self.components(bitmap, pixel)) {
                    result.append(pixel)
                }
            }
        }
        return result
    }
}

// MARK: - GPU renderer

class MetalCursorDrawingTestCase: XCTestCase {
    var session = FakeSession()
    var device: MTLDevice!
    var queue: MTLCommandQueue!

    // In points; the viewport and cells are this times the scale in pixels.
    static let viewportPoints = CGSize(width: 200, height: 120)
    static let cellPoints = CGSize(width: 10, height: 20)
    static let gridSize = VT100GridSize(width: 6, height: 4)
    static let cursorCoord = VT100GridCoord(x: 2, y: 1)

    override func setUpWithError() throws {
        try super.setUpWithError()
        session = FakeSession()
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device")
        }
        self.device = device
        queue = device.makeCommandQueue()
    }

    // `cellPointsWithoutSpacing` is the glyphs' size, smaller than the cell for spacing above
    // 100%, or nil for 100%.
    func configuration(scale: CGFloat,
                       cellPoints: CGSize = cellPoints,
                       cellPointsWithoutSpacing: CGSize? = nil) -> iTermCellRenderConfiguration {
        let cellSize = CGSize(width: cellPoints.width * scale, height: cellPoints.height * scale)
        let withoutSpacing = cellPointsWithoutSpacing ?? cellPoints
        let cellSizeWithoutSpacing = CGSize(width: withoutSpacing.width * scale, height: withoutSpacing.height * scale)
        let configuration = iTermCellRenderConfiguration(viewportSize: vector_uint2(UInt32(Self.viewportPoints.width * scale),
                                                                                    UInt32(Self.viewportPoints.height * scale)),
                                                         legacyScrollbarWidth: 0,
                                                         scale: scale,
                                                         hasBackgroundImage: false,
                                                         extraMargins: NSEdgeInsetsZero,
                                                         maximumExtendedDynamicRangeColorComponentValue: 1,
                                                         colorSpace: NSColorSpace.sRGB,
                                                         rightExtraPixels: 0,
                                                         panelReservationPixels: 0,
                                                         cellSize: cellSize,
                                                         glyphSize: cellSize,
                                                         cellSizeWithoutSpacing: cellSizeWithoutSpacing,
                                                         gridSize: Self.gridSize,
                                                         usingIntermediatePass: false)
        // Half floats, as the driver uses with the HDR cursor on.
        configuration.framebufferPixelFormat = .rgba16Float
        return configuration
    }

    // Premultiplied red, green and blue of each pixel, as they look over black. HDR values can
    // be above 1.
    struct Rendered {
        var pixels: [Float]
        var width: Int
        var height: Int
        func color(_ x: Int, _ y: Int) -> RGB {
            let i = (y * width + x) * 4
            return (CGFloat(pixels[i]), CGFloat(pixels[i + 1]), CGFloat(pixels[i + 2]))
        }
    }

    typealias RGB = (r: CGFloat, g: CGFloat, b: CGFloat)

    // An IEEE half-precision float's value.
    static func float(fromHalf bits: UInt16) -> Float {
        let sign: Float = (bits & 0x8000) != 0 ? -1 : 1
        let exponent = Int((bits >> 10) & 0x1f)
        let fraction = Float(bits & 0x3ff)
        if exponent == 0 {
            return sign * fraction * powf(2, -24)
        }
        if exponent == 31 {
            return fraction == 0 ? sign * .infinity : .nan
        }
        return sign * (1 + fraction / 1024) * powf(2, Float(exponent - 15))
    }

    static func close(_ a: RGB, _ b: RGB, _ tolerance: CGFloat) -> Bool {
        return abs(a.r - b.r) < tolerance && abs(a.g - b.g) < tolerance && abs(a.b - b.b) < tolerance
    }

    enum Cursor {
        case block
        case hollow
    }

    struct Options {
        var doubleWidth = false
        var scale: CGFloat = 1
        var cursorVisible = true
        var cellPoints = MetalCursorDrawingTestCase.cellPoints
        var cellPointsWithoutSpacing: CGSize?
    }

    func cursorRenderer(_ cursor: Cursor) -> iTermCursorRenderer {
        switch cursor {
        case .block: return iTermCursorRenderer.newBlockCursorRenderer(with: device)
        case .hollow: return iTermCursorRenderer.newFrameCursorRenderer(with: device)
        }
    }

    // What a test needs to draw a frame.
    struct Frame {
        var configuration: iTermCellRenderConfiguration
        var commandBuffer: MTLCommandBuffer
        var encoder: MTLRenderCommandEncoder
        var frameData: iTermMetalFrameData
        var target: MTLTexture
        var renderer: iTermCursorRenderer
        var cursorState: iTermCursorRendererTransientState
    }

    // Makes the texture, encoder and cursor state for one frame, cleared to the background.
    // `renderer`, when given, draws the cursor instead of a new one.
    func beginFrame(_ cursor: Cursor, options: Options, renderer givenRenderer: iTermCursorRenderer? = nil) throws -> Frame {
        let configuration = configuration(scale: options.scale,
                                          cellPoints: options.cellPoints,
                                          cellPointsWithoutSpacing: options.cellPointsWithoutSpacing)

        let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
        let renderer = givenRenderer ?? cursorRenderer(cursor)
        let cursorState = try XCTUnwrap(renderer.createTransientState(forCellConfiguration: configuration,
                                                                      commandBuffer: commandBuffer) as? iTermCursorRendererTransientState)
        cursorState.coord = Self.cursorCoord
        cursorState.doubleWidth = options.doubleWidth
        cursorState.color = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)

        let width = Int(configuration.viewportSize.x)
        let height = Int(configuration.viewportSize.y)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        let encoder = try XCTUnwrap(commandBuffer.makeRenderCommandEncoder(descriptor: pass))
        // The same viewport iTermMetalFrameData gives every encoder.
        encoder.setViewport(MTLViewport(originX: -Double(width),
                                        originY: 0,
                                        width: Double(width) * 2,
                                        height: Double(height) * 2,
                                        znear: 0,
                                        zfar: 1))
        let device = self.device!
        let view = MainActor.assumeIsolated {
            iTermMetalView(frame: NSRect(origin: .zero, size: Self.viewportPoints), device: device)
        }
        let frameData = iTermMetalFrameData(view: view, fullSizeTexturePool: iTermTexturePool())
        frameData.renderEncoder = encoder
        return Frame(configuration: configuration,
                     commandBuffer: commandBuffer,
                     encoder: encoder,
                     frameData: frameData,
                     target: target,
                     renderer: renderer,
                     cursorState: cursorState)
    }

    // Finishes the frame and reads its pixels back.
    func endFrame(_ frame: Frame) -> Rendered {
        frame.encoder.endEncoding()
        frame.commandBuffer.commit()
        frame.commandBuffer.waitUntilCompleted()
        let width = frame.target.width
        let height = frame.target.height
        var halves = [UInt16](repeating: 0, count: width * height * 4)
        frame.target.getBytes(&halves,
                              bytesPerRow: width * 4 * MemoryLayout<UInt16>.size,
                              from: MTLRegionMake2D(0, 0, width, height),
                              mipmapLevel: 0)
        return Rendered(pixels: halves.map(Self.float(fromHalf:)), width: width, height: height)
    }

    // Draws just the cursor over the background.
    func renderCursor(_ cursor: Cursor, options: Options = Options(), renderer: iTermCursorRenderer? = nil) throws -> Rendered {
        let frame = try beginFrame(cursor, options: options, renderer: renderer)
        if options.cursorVisible {
            frame.renderer.draw(with: frame.frameData, transientState: frame.cursorState)
        }
        return endFrame(frame)
    }

    // The pixels that differ from the background, found by drawing with the cursor and without.
    func changedPixels(_ with: Rendered, _ without: Rendered) -> [(Int, Int)] {
        var result = [(Int, Int)]()
        for y in 0..<with.height {
            for x in 0..<with.width where !Self.close(with.color(x, y), without.color(x, y), 0.01) {
                result.append((x, y))
            }
        }
        return result
    }

    // The widths of a hollow box's four lines (left, right, top, bottom) through the middle of
    // the box, and the box's width and height.
    func hollowBoxMeasurements(_ rendered: Rendered, pixels: [(Int, Int)], background: RGB = (0, 0, 0)) -> (lines: [Int], width: Int, height: Int)? {
        guard let left = pixels.map(\.0).min(), let right = pixels.map(\.0).max(),
              let top = pixels.map(\.1).min(), let bottom = pixels.map(\.1).max() else {
            return nil
        }
        func isLine(_ x: Int, _ y: Int) -> Bool { !Self.close(rendered.color(x, y), background, 0.01) }
        let middleX = (left + right) / 2, middleY = (top + bottom) / 2
        let lines = [(left...right).prefix { isLine($0, middleY) }.count,
                     (left...right).reversed().prefix { isLine($0, middleY) }.count,
                     (top...bottom).prefix { isLine(middleX, $0) }.count,
                     (top...bottom).reversed().prefix { isLine(middleX, $0) }.count]
        return (lines, right - left + 1, bottom - top + 1)
    }
}
