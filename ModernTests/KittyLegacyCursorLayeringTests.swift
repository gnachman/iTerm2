//
//  KittyLegacyCursorLayeringTests.swift
//  ModernTests
//
//  Where the legacy renderer (iTermTextDrawingHelper, used when the GPU renderer is off) draws
//  the cursor relative to kitty graphics images, as kitty 0.51.1 does it. kitty draws the cursor
//  as part of its cells (shaders.c draw_cells_with_layers, cell.slang and background.slang): a
//  focused block cursor replaces the cell's background color, so images with z below
//  -1073741824 are under it while images with any larger z, including a Unicode placeholder
//  image (always z -1), cover it. The other shapes (underline, bar and the hollow box of an
//  unfocused window) are drawn with the text, so they are over images with negative z and
//  over placeholder images, and under images with z of 0 or more. On a real Mac, kitty 0.51.1
//  showed only image color in the cursor's cell with a block cursor and a direct image at z 0
//  and at z -1.
//
//  Each test renders a 6x4 screen of 10x20 point cells through the legacy renderer's real
//  drawing method into a bitmap, once with no images to find the pixels the cursor paints and
//  once with an image covering every cell, and compares those pixels. The image is red, the
//  cursor green and the default background black.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC
class KittyLegacyCursorLayeringTests: LegacyCursorDrawingTestCase {
    // The image fills the screen exactly: 6x4 cells of 10x20 pixels.
    private static let imageWidth = 60
    private static let imageHeight = 80

    // MARK: - Screen

    private func kitty(_ keys: String, payload: String = "") -> String {
        return "\u{1b}_G\(keys);\(payload)\u{1b}\\"
    }

    // A red RGBA image the size of the screen with the given alpha, base64 encoded. Its color
    // is premultiplied for the check: half-transparent red looks like (0.5, 0, 0) over black.
    private static func redImage(alpha: UInt8) -> String {
        var data = Data(capacity: imageWidth * imageHeight * 4)
        for _ in 0..<(imageWidth * imageHeight) {
            data.append(contentsOf: [0xff, 0x00, 0x00, alpha])
        }
        return data.base64EncodedString()
    }

    private func transmitImage(_ screen: VT100Screen, id: Int, alpha: UInt8 = 0xff) {
        feed(screen, kitty("a=t,i=\(id),f=32,s=\(Self.imageWidth),v=\(Self.imageHeight),q=2",
                           payload: Self.redImage(alpha: alpha)))
    }

    // A screen with `text` at the cursor's cell, a direct placement covering cells starting at
    // 1-based (row, column) with the given size and z, and the cursor at cursorCoord.
    fileprivate func screenWithDirectImage(z: Int32,
                                       row: Int = 1,
                                       column: Int = 1,
                                       columns: Int = Int(columns),
                                       rows: Int? = nil,
                                       text: String = "",
                                       extraKeys: String = "",
                                       imageAlpha: UInt8 = 0xff) -> VT100Screen {
        let screen = makeScreen()
        transmitImage(screen, id: 11, alpha: imageAlpha)
        // By default the image covers the whole screen, whose height a subclass may change.
        let rows = rows ?? Int(Self.rows)
        feed(screen, goto(row, column) + kitty("a=p,i=11,c=\(columns),r=\(rows),C=1,z=\(z),q=2" + extraKeys))
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, Int(Self.cursorCoord.x) + 1) + text)
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, Int(Self.cursorCoord.x) + 1))
        return screen
    }

    // The first diacritics of kitty's table, by index.
    private static let diacritics: [String] = [
        "\u{0305}", "\u{030D}", "\u{030E}", "\u{0310}", "\u{0312}", "\u{033D}", "\u{033E}"
    ]

    // A screen whose every cell is a Unicode placeholder showing a virtual placement of the red
    // image, with the cursor at cursorCoord.
    private func screenWithPlaceholderImage(imageAlpha: UInt8 = 0xff) -> VT100Screen {
        let screen = makeScreen()
        transmitImage(screen, id: 7, alpha: imageAlpha)
        feed(screen, kitty("a=p,i=7,U=1,c=\(Self.columns),r=\(Self.rows),q=2"))
        for row in 0..<Int(Self.rows) {
            var line = goto(row + 1, 1) + "\u{1b}[38;2;0;0;7m"
            for column in 0..<Int(Self.columns) {
                line += "\u{10EEEE}" + Self.diacritics[row] + Self.diacritics[column]
            }
            feed(screen, line + "\u{1b}[m")
        }
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, Int(Self.cursorCoord.x) + 1))
        return screen
    }

    // MARK: - Checks

    // A block cursor in HDR white `white`, fading at `alpha` over black, under a half-transparent
    // red image drawn once: half the image plus half the mixed fill.
    static func expectedHDRUnderHalfImage(alpha: CGFloat, white: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let fill = alpha * white
        return (0.5 + 0.5 * fill, 0.5 * fill, 0.5 * fill)
    }

    // The pixels the cursor paints in its own color when the screen is drawn without images.
    private func cursorPixels(_ screen: VT100Screen, cursor: Cursor, options: Options = Options()) -> [Pixel] {
        let bitmap = render(screen, cursor: cursor, images: false, options: options)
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

    private enum Expected {
        // The image covers the cursor.
        case image
        // The cursor is drawn over the image.
        case cursor
    }

    // Checks that every pixel the cursor paints without images shows the expected color when
    // the screen's images are drawn too.
    // With `onlyWhereTheImageIs`, the image is expected only at the pixels where it shows with
    // the cursor hidden, and the cursor everywhere else.
    private func assertCursorPixels(_ screen: VT100Screen,
                                    cursor: Cursor,
                                    show expected: Expected,
                                    options: Options = Options(),
                                    onlyWhereTheImageIs: Bool = false,
                                    file: StaticString = #filePath,
                                    line: UInt = #line) {
        let pixels = cursorPixels(screen, cursor: cursor, options: options)
        XCTAssertFalse(pixels.isEmpty, "\(cursor): the cursor paints nothing without images", file: file, line: line)
        let bitmap = render(screen, cursor: cursor, images: true, options: options)
        var hidden = options
        hidden.cursorVisible = false
        let imageOnly = onlyWhereTheImageIs ? render(screen, cursor: cursor, images: true, options: hidden) : nil
        var wrong = [Pixel]()
        for pixel in pixels {
            let c = Self.components(bitmap, pixel)
            var wantImage = (expected == .image)
            if let imageOnly, !Self.isImageColor(Self.components(imageOnly, pixel)) {
                wantImage = false
            }
            let ok = wantImage ? Self.isImageColor(c) : Self.isCursorColor(c)
            if !ok {
                wrong.append(pixel)
            }
        }
        XCTAssertEqual(wrong.count, 0,
                       "\(cursor): \(wrong.count) of \(pixels.count) cursor pixels do not show the \(expected) color, for example \(wrong.prefix(3)) is \(wrong.first.map { Self.components(bitmap, $0) } ?? (0, 0, 0))",
                       file: file, line: line)
    }

    // MARK: - Direct placements

    // kitty draws images with z of 0 or more after all of the cells, so they cover the cursor
    // whatever its shape.
    func testImageOverTheTextCoversEveryCursorShape() {
        let screen = screenWithDirectImage(z: 0)
        for cursor in [Cursor.block, .underline, .bar, .hollow] {
            assertCursorPixels(screen, cursor: cursor, show: .image)
        }
    }

    // kitty draws a focused block cursor as the cell's background color, under images with
    // negative z, and the other shapes with the text, over those images.
    func testImageUnderTheTextCoversOnlyABlockCursor() {
        let screen = screenWithDirectImage(z: -1)
        assertCursorPixels(screen, cursor: .block, show: .image)
        for cursor in [Cursor.underline, .bar, .hollow] {
            assertCursorPixels(screen, cursor: cursor, show: .cursor)
        }
    }

    // The same at the bottom of the range of images drawn between the backgrounds and the text.
    func testImageAtTheBottomOfTheUnderTextRangeCoversOnlyABlockCursor() {
        let screen = screenWithDirectImage(z: -1073741824)
        assertCursorPixels(screen, cursor: .block, show: .image)
        assertCursorPixels(screen, cursor: .bar, show: .cursor)
    }

    // Images with z below -1073741824 are under the cells' non-default backgrounds, which
    // include a block cursor, so every cursor shape is drawn over them.
    func testImageUnderTheCellBackgroundsCoversNoCursor() {
        let screen = screenWithDirectImage(z: -1073741825)
        for cursor in [Cursor.block, .underline, .bar, .hollow] {
            assertCursorPixels(screen, cursor: cursor, show: .cursor)
        }
    }

    // The character in a block cursor's cell is drawn with the text, over an image with
    // negative z, in the cursor's text color.
    func testCharacterOnABlockCursorIsDrawnOverAnImageUnderTheText() {
        let screen = screenWithDirectImage(z: -1, text: "W")
        let bitmap = render(screen, cursor: .block, images: true)
        var textPixels = 0
        var cursorPixels = 0
        for pixel in cursorCell() {
            let c = Self.components(bitmap, pixel)
            if Self.isCursorTextColor(c) {
                textPixels += 1
            }
            if Self.isCursorColor(c) {
                cursorPixels += 1
            }
        }
        // A W of this size covers at least ten pixels of its 10x20 cell.
        XCTAssertGreaterThan(textPixels, 10, "the character is not drawn over the image")
        XCTAssertEqual(cursorPixels, 0, "the block cursor shows over the image")
    }

    // An image that does not cover the cursor's cell changes nothing the cursor draws.
    func testImageElsewhereLeavesTheCursorAlone() {
        let screen = screenWithDirectImage(z: 0, row: 4, column: 6, columns: 1, rows: 1)
        for cursor in [Cursor.block, .underline, .bar, .hollow] {
            assertCursorPixels(screen, cursor: cursor, show: .cursor)
        }
    }

    // MARK: - Unicode placeholders

    // kitty gives the image a placeholder shows z -1, so a block cursor is under it and the
    // other shapes are over it.
    func testPlaceholderImageCoversOnlyABlockCursor() {
        let screen = screenWithPlaceholderImage()
        assertCursorPixels(screen, cursor: .block, show: .image)
        for cursor in [Cursor.underline, .bar, .hollow] {
            assertCursorPixels(screen, cursor: cursor, show: .cursor)
        }
    }

    // MARK: - Smooth blink

    // The pixels of the cursor's cell.
    // MARK: - Smooth blink

    // kitty draws the character on a fading block cursor opaque, in a color between its own and
    // the cursor's text color, over an image with negative z. The character's own color is white
    // here, so the solid part of a black square must show (1 - a) white plus a blue.
    func testCharacterOnAFadingBlockCursorKeepsItsOpacityOverAnImageUnderTheText() {
        let screen = screenWithDirectImage(z: -1, text: "\u{25A0}")
        for alpha: CGFloat in [0.5, 0.1] {
            let bitmap = render(screen, cursor: .block, images: true, options: Options(fadeAlpha: alpha))
            let expected = (r: 1 - alpha, g: 1 - alpha, b: CGFloat(1))
            let cell = cursorCell()
            let matching = cell.filter { pixel in
                let c = Self.components(bitmap, pixel)
                return abs(c.r - expected.r) < 0.12 && abs(c.g - expected.g) < 0.12 && abs(c.b - expected.b) < 0.12
            }
            XCTAssertGreaterThan(matching.count, 3,
                                 "alpha \(alpha): the character's color is \(Self.components(bitmap, cell[cell.count / 2])), not \(expected)")
        }
    }

    // Over an image with z -1, the character on a fading block cursor starts from the color it
    // is displayed in: a selected character's selected text color, yellow here, mixed toward the
    // cursor's text color, blue.
    func testCharacterOnAFadingBlockCursorOverAnImageStartsFromItsSelectedColor() {
        let screen = screenWithDirectImage(z: -1, text: "\u{25A0}")
        for alpha: CGFloat in [0.75, 0.25] {
            let bitmap = render(screen, cursor: .block, images: true, options: Options(fadeAlpha: alpha, selected: true))
            let expected: RGB = (1 - alpha, 1 - alpha, alpha)
            let glyph = cursorCell().filter { Self.close(Self.components(bitmap, $0), expected, 0.06) }
            XCTAssertGreaterThan(glyph.count, 3, "alpha \(alpha): no part of the character is \(expected)")
        }
    }

    // A fading block cursor stays under a placeholder image, which is not faded with it.
    func testFadingBlockCursorStaysUnderAPlaceholderImage() {
        let screen = screenWithPlaceholderImage()
        for alpha: CGFloat in [0.5, 0.1] {
            assertCursorPixels(screen, cursor: .block, show: .image, options: Options(fadeAlpha: alpha))
        }
    }

    // A fading block cursor stays under an image over the text.
    func testFadingBlockCursorStaysUnderAnImageOverTheText() {
        let screen = screenWithDirectImage(z: 0)
        assertCursorPixels(screen, cursor: .block, show: .image, options: Options(fadeAlpha: 0.5))
    }

    // MARK: - Shadow and outline

    // Checks that every pixel of the cursor's cell and the cells around it shows the image.
    private func assertCellsAroundTheCursorShowTheImage(_ bitmap: NSBitmapImageRep,
                                                        _ what: String,
                                                        file: StaticString = #filePath,
                                                        line: UInt = #line) {
        let left = Int(iTermPreferences.sideMargins()) + Int(Self.cellSize.width) * Int(Self.cursorCoord.x - 1)
        let top = Int(Self.cellSize.height) * Int(Self.cursorCoord.y - 1)
        var wrong = [Pixel]()
        for y in top..<(top + Int(Self.cellSize.height) * 3) {
            for x in left..<(left + Int(Self.cellSize.width) * 3) {
                let pixel = Pixel(x: x, y: y)
                if !Self.isImageColor(Self.components(bitmap, pixel)) {
                    wrong.append(pixel)
                }
            }
        }
        XCTAssertEqual(wrong.count, 0,
                       "\(what): \(wrong.count) pixels do not show the image, for example \(wrong.prefix(3)) is \(wrong.first.map { Self.components(bitmap, $0) } ?? (0, 0, 0))",
                       file: file, line: line)
    }

    // The shadow of an underline or bar cursor goes with the cursor, under an image over the
    // text.
    func testCursorShadowIsUnderAnImageOverTheText() {
        let screen = screenWithDirectImage(z: 0)
        for cursor in [Cursor.underline, .bar] {
            let bitmap = render(screen, cursor: cursor, images: true, options: Options(shadow: true))
            assertCellsAroundTheCursorShowTheImage(bitmap, "\(cursor) with a shadow")
        }
    }

    // So does the outline that an advanced setting draws around underline and bar cursors.
    func testCursorOutlineIsUnderAnImageOverTheText() {
        let defaults = iTermUserDefaults.userDefaults()
        let key = "DrawOutlineAroundCursor"
        let saved = defaults.object(forKey: key)
        defaults.set(true, forKey: key)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            if let saved {
                defaults.set(saved, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        XCTAssertTrue(iTermAdvancedSettingsModel.drawOutlineAroundCursor())
        let screen = screenWithDirectImage(z: 0)
        for cursor in [Cursor.underline, .bar] {
            let bitmap = render(screen, cursor: cursor, images: true)
            assertCellsAroundTheCursorShowTheImage(bitmap, "\(cursor) with an outline")
        }
    }

    // MARK: - Geometry

    // The same results when the view's coordinates do not start at the top of the drawing.
    func testNonzeroVirtualOffset() {
        let options = Options(virtualOffset: 10)
        let over = screenWithDirectImage(z: 0)
        for cursor in [Cursor.block, .hollow, .underline] {
            assertCursorPixels(over, cursor: cursor, show: .image, options: options)
        }
        let under = screenWithDirectImage(z: -1)
        assertCursorPixels(under, cursor: .block, show: .image, options: options)
        assertCursorPixels(under, cursor: .hollow, show: .cursor, options: options)
    }

    // An image that covers only part of the cursor's cell, moved by a pixel offset within its
    // cell, covers the cursor only where it is.
    func testImageCoveringPartOfTheCursorCell() {
        let row = Int(Self.cursorCoord.y) + 1
        let column = Int(Self.cursorCoord.x) + 1
        let over = screenWithDirectImage(z: 0, row: row, column: column, columns: 1, rows: 1, extraKeys: ",X=4,Y=6")
        for cursor in [Cursor.block, .hollow] {
            assertCursorPixels(over, cursor: cursor, show: .image, onlyWhereTheImageIs: true)
        }
        let under = screenWithDirectImage(z: -1, row: row, column: column, columns: 1, rows: 1, extraKeys: ",X=4,Y=6")
        assertCursorPixels(under, cursor: .block, show: .image, onlyWhereTheImageIs: true)
    }

    // A block cursor on a double-width character covers both of its cells, and so do the images
    // redrawn over it: an image over the text covers all of it, and an image under the text
    // covers all but the character.
    func testDoubleWidthCharacterUnderTheCursor() {
        let over = screenWithDirectImage(z: 0, text: "\u{4E2D}")
        let pixels = cursorPixels(over, cursor: .block)
        let firstCellMaxX = cursorCell().map(\.x).max() ?? 0
        XCTAssertGreaterThan(pixels.filter { $0.x > firstCellMaxX }.count, 0, "the cursor does not reach the second cell")
        assertCursorPixels(over, cursor: .block, show: .image)

        let under = screenWithDirectImage(z: -1, text: "\u{4E2D}")
        let bitmap = render(under, cursor: .block, images: true)
        let showing = cursorCell(width: 2).filter { Self.isCursorColor(Self.components(bitmap, $0)) }
        XCTAssertEqual(showing.count, 0, "the block cursor shows at \(showing.prefix(3))")
    }

    // MARK: - Half-transparent images

    // A fading block cursor over a half-transparent placeholder image shows the image once over
    // the cursor-mixed background: (0.5, 0.5 a, 0) over black.
    func testFadingBlockCursorUnderAHalfTransparentPlaceholderImage() {
        let screen = screenWithPlaceholderImage(imageAlpha: 0x80)
        let cell = cursorCell()
        for alpha: CGFloat in [0.5, 0.05] {
            let bitmap = render(screen, cursor: .block, images: true, options: Options(fadeAlpha: alpha))
            let expected: RGB = (0.5, 0.5 * alpha, 0)
            let corner = Self.components(bitmap, Pixel(x: cell[0].x + 1, y: cell[0].y + 1))
            XCTAssertTrue(Self.close(corner, expected, 0.04), "alpha \(alpha): \(corner), not \(expected)")
        }
    }

    // An HDR cursor fading over a half-transparent image with z -1: the cursor's HDR white mixed
    // over the black background by the fade alpha (its boost scaled by the fade, as the GPU
    // renderer scales its HDR white), under the image drawn once.
    func testFadingHDRBlockCursorUnderAHalfTransparentImage() {
        let screen = screenWithDirectImage(z: -1, imageAlpha: 0x80)
        let cell = cursorCell()
        XCTAssertGreaterThan(Self.hdrWhite, 1.5)
        for alpha: CGFloat in [1, 0.5, 0.1] {
            let color = renderExtended(screen, cursor: .block, images: true,
                                       options: Options(fadeAlpha: alpha, hdrHeadroom: Self.hdrHeadroom))
            let expected = Self.expectedHDRUnderHalfImage(alpha: alpha, white: Self.hdrWhite)
            let corner = color(Pixel(x: cell[0].x + 1, y: cell[0].y + 1))
            XCTAssertTrue(Self.close(corner, expected, 0.04), "alpha \(alpha): \(corner), not \(expected)")
        }
    }

    // A fading block cursor over a half-transparent image with z -1: kitty draws the image once
    // over the cursor-mixed background, so the cell shows half the image and half of that
    // background: (0.5, 0.5 a, 0) over black.
    func testFadingBlockCursorUnderAHalfTransparentImage() {
        let screen = screenWithDirectImage(z: -1, imageAlpha: 0x80)
        let cell = cursorCell()
        for alpha: CGFloat in [1, 0.5, 0.05] {
            let bitmap = render(screen, cursor: .block, images: true, options: Options(fadeAlpha: alpha))
            let expected: RGB = (0.5, 0.5 * alpha, 0)
            let corner = Self.components(bitmap, Pixel(x: cell[0].x + 1, y: cell[0].y + 1))
            XCTAssertTrue(Self.close(corner, expected, 0.04), "alpha \(alpha): \(corner), not \(expected)")
        }
    }

    // The hollow box under a half-transparent image with z 0 shows the image once over it on
    // every pixel of its lines, corners included. (An unfocused cursor does not blink, so the
    // hollow box never fades.)
    func testHollowBoxUnderAHalfTransparentImage() {
        let screen = screenWithDirectImage(z: 0, imageAlpha: 0x80)
        let pixels = cursorPixels(screen, cursor: .hollow)
        XCTAssertEqual(pixels.count, 56)
        let bitmap = render(screen, cursor: .hollow, images: true)
        let expected: RGB = (0.5, 0.5, 0)
        let wrong = pixels.filter { !Self.close(Self.components(bitmap, $0), expected, 0.04) }
        XCTAssertEqual(wrong.count, 0, "\(wrong.prefix(3)) is \(wrong.first.map { Self.components(bitmap, $0) } ?? (0, 0, 0)), not \(expected)")
    }

    // The shadow, half-transparent white over a dark cursor, under a half-transparent image with
    // z 0: the image once over the shadow, (0.75, 0.25, 0.25).
    func testShadowUnderAHalfTransparentImage() {
        let screen = screenWithDirectImage(z: 0, imageAlpha: 0x80)
        for cursor in [Cursor.underline, .bar] {
            let options = Options(shadow: true, darkCursor: true)
            let before = render(screen, cursor: cursor, images: false, options: options)
            let shadow = cursorCell().filter { Self.close(Self.components(before, $0), (0.5, 0.5, 0.5), 0.04) }
            XCTAssertGreaterThan(shadow.count, 0, "\(cursor): no shadow")
            let after = render(screen, cursor: cursor, images: true, options: options)
            let wrong = shadow.filter { !Self.close(Self.components(after, $0), (0.75, 0.25, 0.25), 0.04) }
            XCTAssertEqual(wrong.count, 0, "\(cursor): \(wrong.prefix(3)) is \(wrong.first.map { Self.components(after, $0) } ?? (0, 0, 0))")
        }
    }
}

// The same on a six-row screen with scrollback above it and the cursor on the fourth row, with
// each frame redrawing only the rows around the cursor, as the view redraws a blinking cursor.
// The redraw then starts below the screen's second row, and the image is stretched over the
// whole screen.
final class KittyLegacyCursorLayeringPartialRedrawTests: KittyLegacyCursorLayeringTests {
    override class var rows: Int32 { 6 }
    override class var cursorCoord: VT100GridCoord { VT100GridCoord(x: 2, y: 3) }
    override class var scrollbackLines: Int32 { 5 }

    override func setUp() {
        super.setUp()
        redrawsOnlyAroundTheCursor = true
    }

    // A block cursor fading over a half-transparent image under the text is filled again in the
    // cursor's color mixed over the cell's background. On a partial redraw that background must
    // be the cell's own, here red, as on a full redraw.
    func testRefillOverAColoredCellIsTheSameOnAPartialRedraw() {
        let screen = screenWithDirectImage(z: -1, text: "\u{1b}[41m \u{1b}[m", imageAlpha: 0x80)
        redrawsOnlyAroundTheCursor = false
        let full = render(screen, cursor: .block, images: true, options: Options(fadeAlpha: 0.5))
        redrawsOnlyAroundTheCursor = true
        let partial = render(screen, cursor: .block, images: true, options: Options(fadeAlpha: 0.5))
        var worst: CGFloat = 0
        var report = ""
        for pixel in cursorCell() {
            let a = Self.components(full, pixel)
            let b = Self.components(partial, pixel)
            let difference = max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
            if difference > worst {
                worst = difference
                report = "\(pixel) is \(b) on the partial redraw and \(a) on the full one"
            }
        }
        XCTAssertLessThan(worst, 0.02, report)
    }
}
