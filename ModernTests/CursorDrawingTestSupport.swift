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
    // The most lines the scrollback keeps; older lines are dropped, adding to the scrollback
    // overflow.
    class var maxScrollbackLines: Int32 { 1000 }
    // Whether lines scrolled off the top of the alternate screen are saved in the scrollback.
    class var saveToScrollbackInAlternateScreen: Bool { false }
    var redrawsOnlyAroundTheCursor = false

    static let cursorColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    static let cursorTextColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    static let selectionColor = NSColor(srgbRed: 0.4, green: 0.4, blue: 0.4, alpha: 1)
    static let selectedTextColor = NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1)
    static let darkCursorColor = NSColor(srgbRed: 0, green: 0.3, blue: 0, alpha: 1)
    static let cursorGuideColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.25)

    override func setUp() {
        super.setUp()
        session = FakeSession()
    }

    // MARK: Screen

    func makeScreen(columns: Int32 = columns) -> VT100Screen {
        let config = VT100MutableScreenConfiguration()
        config.sessionGuid = "LegacyCursorDrawingTestCase"
        config.cellSize = Self.cellSize
        config.backingScaleFactor = 1
        config.maxScrollbackLines = Self.maxScrollbackLines
        config.saveToScrollbackInAlternateScreen = Self.saveToScrollbackInAlternateScreen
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
            screen.destructivelySetScreenWidth(columns, height: Self.rows, mutableState: mutableState)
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
    func screen(withTextAtCursor text: String, columns: Int32 = columns) -> VT100Screen {
        let screen = makeScreen(columns: columns)
        feed(screen, gotoCursor + text)
        feed(screen, gotoCursor)
        return screen
    }

    // MARK: Rendering

    // Gives the legacy renderer the screen's lines and simple colors: black backgrounds, white
    // text (or `foreground`) and blue text on a filled cursor, in `font`.
    final class Delegate: NSObject, iTermTextDrawingHelperDelegate {
        let screen: VT100Screen
        var font = PTYFontInfo(font: NSFont.userFixedPitchFont(ofSize: 12)!)
        let viewFrame: NSRect
        // The whole document, scrollback included; viewFrame is the part that is visible.
        var documentFrame: NSRect
        var foreground = NSColor.white
        // The color of bold default-colored text, as with a custom Bold color, or nil to draw it
        // in foreground.
        var boldForeground: NSColor?
        var cursorText = LegacyCursorDrawingTestCase.cursorTextColor
        // Whether text in a 24-bit color (SGR 38;2) is drawn in that color instead of foreground.
        var trueColorText = false
        // Lines with right-to-left text are reordered for display.
        var bidi = false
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
                return cursorText
            }
            if isBackground {
                // ANSI red (SGR 41) and bright white (SGR 107) backgrounds, for cells that are not
                // the default background.
                if theMode == ColorModeNormal && theIndex == 1 {
                    return NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
                }
                if theMode == ColorModeNormal && theIndex == 15 {
                    return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                }
                // RGB, like the colors in the app: processing for faint text reads red, green and
                // blue components.
                return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            }
            if theMode == ColorModeNormal && theIndex == 0 {
                // ANSI black (SGR 30).
                return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: isFaint ? 0.5 : 1)
            }
            if theMode == ColorModeNormal && theIndex == 1 {
                // ANSI red (SGR 31).
                return NSColor(srgbRed: 1, green: 0, blue: 0, alpha: isFaint ? 0.5 : 1)
            }
            if trueColorText && theMode == ColorMode24bit {
                return NSColor(srgbRed: CGFloat(theIndex) / 255,
                               green: CGFloat(green) / 255,
                               blue: CGFloat(blue) / 255,
                               alpha: isFaint ? 0.5 : 1)
            }
            let color = (isBold ? boldForeground : nil) ?? foreground
            // Faint text is drawn translucent, as the app draws it.
            return isFaint ? color.withAlphaComponent(0.5) : color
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
            var metadata = screen.metadata(onLine: lineNumber)
            if bidi && drawingHelperBidiInfo(forLine: lineNumber) != nil {
                metadata.rtlFound = true
            }
            return metadata
        }
        func frame() -> NSRect { documentFrame }
        func enclosingScrollView() -> NSScrollView? { nil }
        func drawingHelperShouldPadBackgrounds(_ padding: UnsafeMutablePointer<NSSize>) -> Bool { false }
        func drawingHelperTerminalButtons() -> [TerminalButton] { [] }
        func absCoord(for button: TerminalButton) -> VT100GridAbsCoord { VT100GridAbsCoord(x: 0, y: 0) }
        func drawingHelperBidiInfo(forLine line: Int32) -> BidiDisplayInfoObjc? {
            guard bidi else {
                return nil
            }
            return BidiDisplayInfoObjc(screen.screenCharArray(forLine: line))
        }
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

    // A drawing helper whose cursor is always at one point of a smooth blink's fade.
    class FadingHelper: iTermTextDrawingHelper {
        var fadeAlpha: CGFloat = 1
        var headroom: CGFloat = 1
        override func cursorBlinkFadeAlpha(forBlinking blinking: Bool) -> CGFloat {
            return fadeAlpha
        }
        override var potentialHDRHeadroom: CGFloat {
            return headroom
        }
    }

    // How the screen and the cursor are drawn.
    struct Options {
        // The smooth blink's alpha, or nil for no smooth blink.
        var fadeAlpha: CGFloat?
        var shadow = false
        var cursorVisible = true
        var virtualOffset: CGFloat = 0
        // Selects the cursor's cell, shown in selectionColor with selectedTextColor.
        var selected = false
        // Selects these columns of the cursor's row instead, when not nil.
        var selectedColumns: ClosedRange<Int32>?
        // A dark cursor color, over which the shadow is white instead of black.
        var darkCursor = false
        var cellSize = LegacyCursorDrawingTestCase.cellSize
        // Pixels per point in the bitmap: 2 for a Retina display.
        var scale = 1
        // The size of the glyphs without the spacing, or nil for spacing of 100%.
        var cellSizeWithoutSpacing: NSSize?
        // An HDR cursor on a display with this headroom, or nil for none.
        var hdrHeadroom: CGFloat?
        // The HDR cursor's requested brightness, or nil for the default, the maximum.
        var hdrCursorBrightness: CGFloat?
        // Highlight Cursor Line, with cursorGuideColor.
        var cursorGuide = false
        // Native Powerline glyphs on, with which a guide as translucent as cursorGuideColor is
        // drawn above the text instead of below it.
        var nativePowerlineGlyphs = false
        // Copy mode, with the copy-mode cursor at this logical column of the cursor's row.
        var copyModeColumn: Int32?
        var columns: Int32 = LegacyCursorDrawingTestCase.columns
        // The color of text that is not on the cursor. RGB, like the text colors in the app,
        // because thin strokes and the HDR text boost read its red, green and blue.
        var foreground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        // The color of bold text that is not on the cursor and has the default color, as with a
        // custom Bold color, or nil for foreground.
        var boldForeground: NSColor?
        var minimumContrast: Double = 0
        // The font, and whether ASCII ligatures are on.
        var font: NSFont?
        var asciiLigatures = false
        // The profile's thin strokes setting.
        var thinStrokes = iTermThinStrokesSetting(rawValue: 0)!
        // HDR Text on, in a key window, on a display whose potential headroom is hdrHeadroom.
        var hdrText = false
        // Used with hdrText as both the requested HDR text brightness and the display's potential
        // headroom. Nil means hdrHeadroom.
        var hdrTextBrightness: CGFloat?
        // A password prompt, at which a key image replaces the cursor.
        var passwordInput = false
        // The text color on a filled cursor.
        var cursorTextColor = LegacyCursorDrawingTestCase.cursorTextColor
        // Lines with right-to-left text are reordered for display.
        var bidi = false
        // The cursor blinks without Smooth Blink.
        var blinking = false
        // Blinking text allowed and in the phase where it is hidden.
        var blinkedOut = false
        // The cursor's column, or nil for cursorCoord's.
        var cursorColumn: Int32?
        // The cursor's color, or nil for cursorColor (darkCursorColor with darkCursor).
        var cursorColor: NSColor?
        // Smart Cursor Color, which picks the cursor's colors from the character under it.
        var smartCursorColor = false
        // Text in a 24-bit color (SGR 38;2) is drawn in that color. Otherwise it is drawn in
        // foreground.
        var trueColorText = false
        // Bold text drawn bold, as with the profile's “Draw bold text in bold font” on.
        var boldAllowed = false
    }

    // The headroom the HDR tests give the display, and the HDR white both renderers then draw.
    static let hdrHeadroom: CGFloat = 4
    static var hdrWhite: CGFloat {
        return iTermCursor.hdrCursorComponentValue(forRequestedBrightness: iTermHDRCursorMaximumBrightness,
                                                   headroom: hdrHeadroom)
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

    // The helper subclass a test draws with. Subclasses override this to add seams.
    func makeHelper() -> iTermTextDrawingHelper {
        return FadingHelper()
    }

    func prepare(_ screen: VT100Screen,
                 cursor: Cursor,
                 images: Bool,
                 options: Options) -> Prepared {
        let cellSize = options.cellSize
        let width = Int(iTermPreferences.sideMargins()) * 2 + Int(cellSize.width) * Int(options.columns)
        let height = Int(iTermPreferences.topBottomMargins()) * 2 + Int(cellSize.height) * Int(Self.rows)
        // The scrollback is above the screen in the document, and the screen is what is visible.
        let scrollOffset = cellSize.height * CGFloat(Self.scrollbackLines)
        let frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height) + scrollOffset)
        let visibleRect = NSRect(x: 0, y: scrollOffset, width: CGFloat(width), height: CGFloat(height)).offsetBy(dx: 0, dy: options.virtualOffset)
        let delegate = Delegate(screen: screen, frame: visibleRect)
        delegate.documentFrame = frame
        delegate.foreground = options.foreground
        delegate.boldForeground = options.boldForeground
        delegate.cursorText = options.cursorTextColor
        delegate.bidi = options.bidi
        delegate.trueColorText = options.trueColorText
        if let font = options.font {
            delegate.font = PTYFontInfo(font: font)
        }

        let colorMap = iTermColorMap()
        colorMap.setColor(.black, forKey: kColorMapBackground)
        colorMap.setColor(options.foreground, forKey: kColorMapForeground)
        colorMap.minimumContrast = options.minimumContrast
        colorMap.setColor(options.cursorColor ?? (options.darkCursor ? Self.darkCursorColor : Self.cursorColor), forKey: kColorMapCursor)
        colorMap.setColor(options.cursorTextColor, forKey: kColorMapCursorText)
        colorMap.setColor(Self.selectionColor, forKey: kColorMapSelection)
        colorMap.setColor(Self.selectedTextColor, forKey: kColorMapSelectedText)

        let fontTable = FontTable(ascii: delegate.font, nonAscii: nil, browserZoom: 1.0)
        let helper = makeHelper()
        if let fadeAlpha = options.fadeAlpha {
            helper.cursorSmoothBlink = true
            (helper as? FadingHelper)?.fadeAlpha = fadeAlpha
        }
        helper.cursorShadow = options.shadow
        helper.delegate = delegate
        helper.cellSize = cellSize
        helper.cellSizeWithoutSpacing = options.cellSizeWithoutSpacing ?? cellSize
        helper.gridSize = VT100GridSize(width: options.columns, height: Self.rows)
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
        helper.minimumContrast = options.minimumContrast
        helper.asciiLigatures = options.asciiLigatures
        helper.nonAsciiLigatures = options.asciiLigatures
        helper.linesToSuppress = VT100GridRange(location: -1, length: 0)
        helper.selectedCommandRegion = NSRange(location: NSNotFound, length: 0)
        helper.highlightedBlockLineRange = NSRange(location: NSNotFound, length: 0)
        helper.copyModeCursorCoord = VT100GridCoord(x: -1, y: -1)
        helper.dropLine = -1
        helper.setKittyImageDraws(images ? (screen.kittyImageDraws() ?? []) : [],
                                  placeholderLinesOfHiddenScreen: images ? screen.kittyPlaceholderLinesOfHiddenScreen() : nil)
        helper.isCursorVisible = options.cursorVisible
        helper.cursorType = cursor.type
        helper.cursorCoord = VT100GridCoord(x: options.cursorColumn ?? Self.cursorCoord.x, y: Self.cursorCoord.y)
        helper.shouldDrawFilledInCursor = cursor.focused
        helper.passwordInput = options.passwordInput
        if options.selected || options.selectedColumns != nil {
            let selection = iTermSelection()
            let columns = options.selectedColumns ?? Self.cursorCoord.x...Self.cursorCoord.x
            // Selections are in absolute lines, which count the scrollback.
            let line = Int64(Self.cursorCoord.y + Self.scrollbackLines)
            let range = VT100GridAbsCoordRangeMake(columns.lowerBound, line,
                                                   columns.upperBound + 1, line)
            // A box selection, because a character selection asks a delegate, which these tests
            // do not have, for the nulls at the ends of lines.
            selection.add(iTermSubSelection(absRange: VT100GridAbsWindowedRangeMake(range, 0, 0),
                                            mode: .kiTermSelectionModeBox,
                                            width: options.columns))
            helper.selection = selection
            helper.useSelectedTextColor = true
            helper.isFrontTextView = true
        }
        if options.cursorGuide {
            helper.highlightCursorLine = true
            helper.cursorGuideColor = Self.cursorGuideColor
        }
        helper.useNativePowerlineGlyphs = options.nativePowerlineGlyphs
        if let column = options.copyModeColumn {
            helper.copyMode = true
            // The copy-mode cursor's line is absolute: it counts the scrollback.
            helper.copyModeCursorCoord = VT100GridCoord(x: column, y: Self.cursorCoord.y + Self.scrollbackLines)
        }
        helper.thinStrokes = options.thinStrokes
        if options.hdrText {
            helper.hdrTextEnabled = true
            let brightness = options.hdrTextBrightness ?? Self.hdrHeadroom
            helper.hdrTextBrightness = brightness
            helper.isInKeyWindow = true
            helper.textViewIsActiveSession = true
            (helper as? FadingHelper)?.headroom = brightness
        }
        if options.blinkedOut {
            helper.blinkAllowed = true
            helper.blinkingItemsVisible = false
        }
        if options.blinking {
            helper.cursorBlinking = true
        }
        helper.useSmartCursorColor = options.smartCursorColor
        helper.boldAllowed = options.boldAllowed
        if let headroom = options.hdrHeadroom {
            helper.hdrCursorEnabled = true
            (helper as? FadingHelper)?.headroom = headroom
        }
        if let brightness = options.hdrCursorBrightness {
            helper.hdrCursorBrightness = brightness
        }
        return Prepared(helper: helper, delegate: delegate, frame: frame, visibleRect: visibleRect, width: width, height: height,
                        scrollOffset: scrollOffset)
    }

    // Draws the screen into `context`, which has the bitmap's size, as the view draws it.
    // `after` runs in the same context once the screen is drawn.
    func draw(_ prepared: Prepared,
              in context: NSGraphicsContext,
              virtualOffset: CGFloat,
              after: (() -> Void)? = nil) {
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
                                            virtualOffset: virtualOffset)
        after?()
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

    // Renders the whole screen into a bitmap with options.scale pixels per point. With `images`
    // false the screen's kitty images are left out. With a nonzero virtual offset the view's coordinates
    // start that far above the bitmap's top.
    func render(_ screen: VT100Screen,
                cursor: Cursor,
                images: Bool = false,
                options: Options = Options(),
                after: (() -> Void)? = nil) -> NSBitmapImageRep {
        let prepared = prepare(screen, cursor: cursor, images: images, options: options)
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
        draw(prepared, in: NSGraphicsContext(bitmapImageRep: bitmap)!, virtualOffset: options.virtualOffset, after: after)
        return bitmap
    }

    // The same into an extended-range floating-point bitmap, so HDR values above 1 are kept.
    // Returns each pixel's premultiplied red, green and blue, as it looks over black.
    // With `colorSpaceName` naming a space that is not extended-range, the bitmap still keeps
    // sums above 1 that plusLighter builds up, but a color set on the context has its components
    // clamped to 1, as a view's drawRect: context on an HDR display does.
    func renderExtended(_ screen: VT100Screen,
                        cursor: Cursor,
                        images: Bool = false,
                        options: Options = Options(),
                        colorSpaceName: CFString = CGColorSpace.extendedSRGB) -> (Pixel) -> RGB {
        let prepared = prepare(screen, cursor: cursor, images: images, options: options)
        let colorSpace = CGColorSpace(name: colorSpaceName)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let cgContext = CGContext(data: nil,
                                  width: prepared.width,
                                  height: prepared.height,
                                  bitsPerComponent: 32,
                                  bytesPerRow: prepared.width * 16,
                                  space: colorSpace,
                                  bitmapInfo: bitmapInfo)!
        draw(prepared, in: NSGraphicsContext(cgContext: cgContext, flipped: false), virtualOffset: options.virtualOffset)
        let data = cgContext.data!.assumingMemoryBound(to: Float.self)
        let width = prepared.width
        let pixels = Array(UnsafeBufferPointer(start: data, count: width * prepared.height * 4))
        return { pixel in
            // The context's first row in memory is the top of the drawing.
            let i = (pixel.y * width + pixel.x) * 4
            return (CGFloat(pixels[i]), CGFloat(pixels[i + 1]), CGFloat(pixels[i + 2]))
        }
    }

    struct Pixel: Hashable, CustomStringConvertible {
        var x: Int
        var y: Int
        var description: String { "(\(x),\(y))" }
    }

    typealias RGB = (r: CGFloat, g: CGFloat, b: CGFloat)

    static func mix(_ a: RGB, _ b: RGB, _ t: CGFloat) -> RGB {
        return (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }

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

    // A pixel's alpha.
    static func alpha(_ bitmap: NSBitmapImageRep, _ pixel: Pixel) -> CGFloat {
        return bitmap.colorAt(x: pixel.x, y: pixel.y)?.alphaComponent ?? 0
    }

    // A fading cursor is drawn at a lower alpha, so its color is recognized by its hue.
    static func isCursorColor(_ c: RGB) -> Bool {
        return c.g > 0.05 && c.r < c.g * 0.3 && c.b < c.g * 0.3
    }

    static func isImageColor(_ c: RGB) -> Bool {
        return c.r > 0.95 && c.g < 0.05 && c.b < 0.05
    }

    static func isCursorTextColor(_ c: RGB) -> Bool {
        return c.b > 0.5 && c.r < 0.3 && c.g < 0.3
    }

    // The pixels of the cursor's cell, `cells` cells wide. The renderer puts the text of column n
    // at the side margin plus n cell widths and row n at n cell heights, with no top margin in
    // this drawing.
    func cursorCell(width cells: Int = 1, cellSize: NSSize = cellSize) -> [Pixel] {
        let left = Int(iTermPreferences.sideMargins()) + Int(cellSize.width) * Int(Self.cursorCoord.x)
        let top = Int(cellSize.height) * Int(Self.cursorCoord.y)
        var result = [Pixel]()
        for y in top..<(top + Int(cellSize.height)) {
            for x in left..<(left + Int(cellSize.width) * cells) {
                result.append(Pixel(x: x, y: y))
            }
        }
        return result
    }

    // The pixels of the `cells` cells at `column` on the cursor's row.
    func cellPixels(column: Int32, cells: Int = 1, cellSize: NSSize = cellSize) -> [Pixel] {
        let left = Int(iTermPreferences.sideMargins()) + Int(cellSize.width) * Int(column)
        let top = Int(cellSize.height) * Int(Self.cursorCoord.y)
        var result = [Pixel]()
        for y in top..<(top + Int(cellSize.height)) {
            for x in left..<(left + Int(cellSize.width) * cells) {
                result.append(Pixel(x: x, y: y))
            }
        }
        return result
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
                       headroom: CGFloat = 1,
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
                                                         maximumExtendedDynamicRangeColorComponentValue: headroom,
                                                         colorSpace: NSColorSpace.sRGB,
                                                         rightExtraPixels: 0,
                                                         panelReservationPixels: 0,
                                                         cellSize: cellSize,
                                                         glyphSize: cellSize,
                                                         cellSizeWithoutSpacing: cellSizeWithoutSpacing,
                                                         gridSize: Self.gridSize,
                                                         usingIntermediatePass: false)
        // Half floats, as the driver uses with the HDR cursor on, so HDR values stay above 1.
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

    static func isRed(_ c: RGB) -> Bool {
        return c.r > 0.95 && c.g < 0.05 && c.b < 0.05
    }

    enum Cursor {
        case block
        case hollow
        case underlineShadow
        case barShadow
        case underline
        case bar
    }

    struct Options {
        var fadeAlpha: CGFloat = 1
        var doubleWidth = false
        var scale: CGFloat = 1
        // The color painted under everything: the cell's background.
        var background: RGB = (0, 0, 0)
        var darkCursor = false
        var cursorVisible = true
        var cellPoints = MetalCursorDrawingTestCase.cellPoints
        var cellPointsWithoutSpacing: CGSize?
        // An HDR cursor on a display with this headroom, or nil for none.
        var hdrHeadroom: CGFloat?
        // Whether the cell has the default background, which the GPU renderer gives alpha 0 in
        // the cell's background color and paints as the default background color.
        var defaultBackgroundCell = true
        // A cursor guide in this color on the cursor's row, drawn before the cursor, or nil.
        var cursorGuideColor: NSColor?
    }

    func cursorRenderer(_ cursor: Cursor) -> iTermCursorRenderer {
        switch cursor {
        case .block: return iTermCursorRenderer.newBlockCursorRenderer(with: device)
        case .hollow: return iTermCursorRenderer.newFrameCursorRenderer(with: device)
        case .underlineShadow: return iTermCursorRenderer.newHorizontalShadowCursorRenderer(with: device)
        case .barShadow: return iTermCursorRenderer.newVerticalShadowCursorRenderer(with: device)
        case .underline: return iTermCursorRenderer.newUnderlineCursorRenderer(with: device)
        case .bar: return iTermCursorRenderer.newBarCursorRenderer(with: device)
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
                                          headroom: options.hdrHeadroom ?? 1,
                                          cellPoints: options.cellPoints,
                                          cellPointsWithoutSpacing: options.cellPointsWithoutSpacing)

        let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
        let renderer = givenRenderer ?? cursorRenderer(cursor)
        let cursorState = try XCTUnwrap(renderer.createTransientState(forCellConfiguration: configuration,
                                                                      commandBuffer: commandBuffer) as? iTermCursorRendererTransientState)
        cursorState.coord = Self.cursorCoord
        cursorState.doubleWidth = options.doubleWidth
        // A shadow is gray over a dark cursor color and black over a light one.
        cursorState.color = options.darkCursor ? NSColor(srgbRed: 0, green: 0.3, blue: 0, alpha: 1) : NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        cursorState.fadeAlpha = options.fadeAlpha
        if options.hdrHeadroom != nil {
            cursorState.useHDRCursor = true
            cursorState.hdrBrightness = iTermHDRCursorMaximumBrightness
        }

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
        pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(options.background.r),
                                                            green: Double(options.background.g),
                                                            blue: Double(options.background.b),
                                                            alpha: 1)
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
        if let guideColor = options.cursorGuideColor {
            // The guide below the text, which the driver draws before a block cursor.
            let guide = try XCTUnwrap(iTermCursorGuideRenderer(device: device))
            guide.enabled = true
            guide.setColor(guideColor)
            let guideState = try XCTUnwrap(guide.createTransientState(forCellConfiguration: frame.configuration,
                                                                      commandBuffer: frame.commandBuffer) as? iTermCursorGuideRendererTransientState)
            guideState.setRow(Self.cursorCoord.y)
            guide.draw(with: frame.frameData, transientState: guideState)
        }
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
