//
//  KittyLegacyPlaceholderLayeringTests.swift
//  ModernTests
//
//  Where the legacy renderer (iTermTextDrawingHelper, used when the GPU renderer is off) draws
//  the images that kitty Unicode placeholder cells (U+10EEEE) show, relative to everything else
//  it draws. The GPU renderer draws them with the images under the text, after the cells'
//  backgrounds and before the badge, the broadcast stripes, a cursor guide drawn below the text,
//  underline and bar cursors and the text (iTermMetalDriver drawContentBehindTextWithFrameData:
//  and KittyImageRenderer). The legacy renderer must stack them the same way.
//
//  Each test renders a 6x4 screen of 10x20 point cells through the legacy renderer's real drawing
//  method into a bitmap. The image is red unless a test says otherwise, and the default
//  background is black.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

// Builds kitty images and screens of Unicode placeholder cells.
private enum KittyPlaceholderScreens {
    // The image fills a 6x4 screen of 10x20 cells exactly.
    static let imageWidth = 60
    static let imageHeight = 80

    // The first diacritics of kitty's table, by index.
    static let diacritics: [String] = [
        "\u{0305}", "\u{030D}", "\u{030E}", "\u{0310}", "\u{0312}", "\u{033D}", "\u{033E}"
    ]

    static func kitty(_ keys: String, payload: String = "") -> String {
        return "\u{1b}_G\(keys);\(payload)\u{1b}\\"
    }

    // An opaque RGBA image `height` pixels high whose pixel at (x, y) has the color
    // `color(x, y)`, base64 encoded.
    static func image(height: Int = imageHeight, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> String {
        var data = Data(capacity: imageWidth * height * 4)
        for y in 0..<height {
            for x in 0..<imageWidth {
                let (r, g, b) = color(x, y)
                data.append(contentsOf: [r, g, b, 0xff])
            }
        }
        return data.base64EncodedString()
    }

    static let red = image { _, _ in (0xff, 0, 0) }
    static let blue = image { _, _ in (0, 0, 0xff) }

    // Transmits image `id`, `height` pixels high, and makes a virtual placement of it `columns` by
    // `rows` cells.
    static func virtualPlacement(id: Int, payload: String, columns: Int, rows: Int, height: Int = imageHeight) -> String {
        return kitty("a=t,i=\(id),f=32,s=\(imageWidth),v=\(height),q=2", payload: payload) +
            kitty("a=p,i=\(id),U=1,c=\(columns),r=\(rows),q=2")
    }

    // `columns` placeholder cells of image `id` (below 256) showing row `row` of its image from
    // column 0, each cell naming its row and column.
    static func placeholderRow(id: Int, row: Int, columns: Int) -> String {
        var line = "\u{1b}[38;5;\(id)m"
        for column in 0..<columns {
            line += "\u{10EEEE}" + diacritics[row] + diacritics[column]
        }
        return line + "\u{1b}[m"
    }
}

class KittyLegacyPlaceholderLayeringTests: LegacyCursorDrawingTestCase {
    // Changes the drawing helper of the next render before the screen is drawn.
    var configureHelper: ((iTermTextDrawingHelper) -> Void)?
    // The drawing helper of the last render.
    var lastHelper: iTermTextDrawingHelper?

    override func makeHelper() -> iTermTextDrawingHelper {
        let helper = super.makeHelper()
        configureHelper?(helper)
        lastHelper = helper
        return helper
    }

    override func tearDown() {
        configureHelper = nil
        lastHelper = nil
        super.tearDown()
    }

    private func feed(_ screen: VT100Screen, _ strings: String...) {
        feed(screen, strings.joined())
    }

    // A screen whose every cell is a placeholder showing a virtual placement of an image (red
    // unless `payload` names another) that covers the screen, with the cursor at cursorCoord.
    private func screenWithPlaceholderImage(payload: String = KittyPlaceholderScreens.red) -> VT100Screen {
        let screen = makeScreen()
        feed(screen, KittyPlaceholderScreens.virtualPlacement(id: 7,
                                                              payload: payload,
                                                              columns: Int(Self.columns),
                                                              rows: Int(Self.rows)))
        for row in 0..<Int(Self.rows) {
            feed(screen, goto(row + 1, 1), KittyPlaceholderScreens.placeholderRow(id: 7, row: row, columns: Int(Self.columns)))
        }
        feed(screen, gotoCursor)
        return screen
    }

    private var noCursor: Options {
        var options = Options()
        options.cursorVisible = false
        return options
    }

    // The pixels of every cell of the screen.
    private func gridPixels() -> [Pixel] {
        let left = Int(iTermPreferences.sideMargins())
        var result = [Pixel]()
        for y in 0..<(Int(Self.cellSize.height) * Int(Self.rows)) {
            for x in left..<(left + Int(Self.cellSize.width) * Int(Self.columns)) {
                result.append(Pixel(x: x, y: y))
            }
        }
        return result
    }

    // MARK: - What is drawn over placeholder images

    // The GPU renderer draws the badge after the images under the text, so the badge is over
    // a placeholder image. An opaque blue badge covering the screen must show over it.
    func testBadgeIsDrawnOverAPlaceholderImage() {
        let screen = screenWithPlaceholderImage()
        let badge = NSImage(size: NSSize(width: 400, height: 400), flipped: false) { rect in
            NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).set()
            rect.fill()
            return true
        }
        configureHelper = { $0.badgeImage = badge }
        func isBadge(_ c: RGB) -> Bool { c.b > 0.95 && c.r < 0.05 && c.g < 0.05 }
        let withoutImages = render(screen, cursor: .block, images: false, options: noCursor)
        let badgePixels = gridPixels().filter { isBadge(Self.components(withoutImages, $0)) }
        XCTAssertGreaterThan(badgePixels.count, 1000, "the badge does not cover the cells")
        let bitmap = render(screen, cursor: .block, images: true, options: noCursor)
        let covered = badgePixels.filter { !isBadge(Self.components(bitmap, $0)) }
        XCTAssertEqual(covered.count, 0,
                       "\(covered.count) of \(badgePixels.count) badge pixels are covered, for example \(covered.prefix(3)) is \(covered.first.map { Self.components(bitmap, $0) } ?? (0, 0, 0))")
    }

    // The GPU renderer draws the broadcast stripes after the images under the text, so they
    // show over a placeholder image. The stripes are translucent red, which does not change a
    // red pixel, so the image is blue here.
    func testBroadcastStripesAreDrawnOverAPlaceholderImage() {
        let screen = screenWithPlaceholderImage(payload: KittyPlaceholderScreens.blue)
        let plain = render(screen, cursor: .block, images: true, options: noCursor)
        configureHelper = { $0.showStripes = true }
        let striped = render(screen, cursor: .block, images: true, options: noCursor)
        let changed = gridPixels().filter { !Self.close(Self.components(plain, $0), Self.components(striped, $0), 0.02) }
        XCTAssertGreaterThan(changed.count, 100, "the stripes do not show over the placeholder image")
    }

    // The GPU renderer draws a cursor guide below the text after the images under the text, so
    // the guide, white at a quarter opacity, tints the placeholder image on the cursor's row. The
    // guide is drawn only while the cursor is visible, and its top and bottom pixel rows are
    // drawn twice, so a cell away from the cursor is checked between them.
    func testCursorGuideBelowTheTextIsDrawnOverAPlaceholderImage() {
        let screen = screenWithPlaceholderImage()
        var options = Options()
        options.cursorGuide = true
        let bitmap = render(screen, cursor: .block, images: true, options: options)
        let expected: RGB = (1, 0.25, 0.25)
        let top = Int(Self.cellSize.height) * Int(Self.cursorCoord.y)
        let row = cellPixels(column: 4).filter { $0.y > top && $0.y < top + Int(Self.cellSize.height) - 1 }
        let wrong = row.filter { !Self.close(Self.components(bitmap, $0), expected, 0.05) }
        XCTAssertEqual(wrong.count, 0,
                       "\(wrong.count) of \(row.count) pixels are not \(expected), for example \(wrong.prefix(3)) is \(wrong.first.map { Self.components(bitmap, $0) } ?? (0, 0, 0))")
    }

    // A glyph wider than its cell reaches into the next cell. The text is drawn over the images
    // under the text, so the part of a W that reaches into a placeholder cell stays visible.
    func testGlyphReachingIntoAPlaceholderCellStaysVisible() {
        let screen = screenWithPlaceholderImage()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 2) + "W")
        var options = noCursor
        options.font = NSFont.userFixedPitchFont(ofSize: 30)
        let bitmap = render(screen, cursor: .block, images: true, options: options)
        let glyph = cellPixels(column: 2).filter { Self.components(bitmap, $0).g > 0.5 }
        XCTAssertGreaterThan(glyph.count, 3, "no part of the W shows in the placeholder cell after it")
    }

    // MARK: - The cells themselves

    // A placeholder cell has no glyph. With “prefer speed to full ligature support” off, cells
    // are drawn through the attributed string path instead of the fast path; the placeholder
    // cells must still show only their image there.
    func testPlaceholderCellsShowOnlyTheirImageWithoutTheFastPath() {
        let defaults = iTermUserDefaults.userDefaults()
        let key = "PreferSpeedToFullLigatureSupport"
        let saved = defaults.object(forKey: key)
        defaults.set(false, forKey: key)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            if let saved {
                defaults.set(saved, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        XCTAssertFalse(iTermAdvancedSettingsModel.preferSpeedToFullLigatureSupport())
        let screen = screenWithPlaceholderImage()
        let bitmap = render(screen, cursor: .block, images: true, options: noCursor)
        let wrong = gridPixels().filter { !Self.isImageColor(Self.components(bitmap, $0)) }
        XCTAssertEqual(wrong.count, 0,
                       "\(wrong.count) pixels do not show the image, for example \(wrong.prefix(3)) is \(wrong.first.map { Self.components(bitmap, $0) } ?? (0, 0, 0))")
    }

    // Only the fourth row has placeholder cells and the cursor is hidden, so the lines without
    // placeholders are drawn in the same frame as the one with them, and only the frame's own
    // drawing of that line can show the image there.
    func testPlaceholderLineAmongLinesWithoutPlaceholdersShowsItsImage() {
        let screen = makeScreen()
        feed(screen, KittyPlaceholderScreens.virtualPlacement(id: 7,
                                                              payload: KittyPlaceholderScreens.red,
                                                              columns: Int(Self.columns),
                                                              rows: Int(Self.rows)))
        let row = Int(Self.rows) - 1
        XCTAssertNotEqual(row, Int(Self.cursorCoord.y))
        feed(screen, goto(row + 1, 1), KittyPlaceholderScreens.placeholderRow(id: 7, row: row, columns: Int(Self.columns)))
        feed(screen, gotoCursor)
        let bitmap = render(screen, cursor: .block, images: true, options: noCursor)
        let top = Int(Self.cellSize.height) * row
        let wrong = gridPixels().filter { $0.y >= top && !Self.isImageColor(Self.components(bitmap, $0)) }
        XCTAssertEqual(wrong.count, 0,
                       "\(wrong.count) pixels of the placeholder line do not show the image, for example \(wrong.prefix(3))")
    }

    // The background run builder notes whether a cell in the range it walks is a placeholder,
    // so the drawing of placeholder images can skip the other lines. A placeholder after the
    // walked range is not noted: on a line without bidi info its cell lies to the right of every
    // rect being drawn. A line with bidi info is always noted, because there the walked range
    // does not bound the columns being drawn.
    func testBackgroundRunsNoteWhetherTheLineMayHaveAPlaceholder() {
        let width = 8
        let placeholderColumn = 5
        var plain = [screen_char_t](repeating: screen_char_t(), count: width + 1)
        for i in 0..<width {
            plain[i].code = unichar(UInt8(ascii: "a"))
        }
        var withPlaceholder = plain
        withPlaceholder[placeholderColumn].image = 1
        withPlaceholder[placeholderColumn].virtualPlaceholder = 1
        // An image cell that is not a placeholder does not count.
        var withPlainImage = plain
        withPlainImage[placeholderColumn].image = 1

        func noted(_ line: [screen_char_t], _ range: NSRange, bidi: BidiDisplayInfoObjc? = nil) -> Bool {
            var anyBlink: ObjCBool = false
            return line.withUnsafeBufferPointer { buffer in
                let runs = iTermBackgroundColorRunsInLine.backgroundRuns(
                    inLine: buffer.baseAddress!,
                    lineLength: Int32(width),
                    sourceLineNumber: 0,
                    displayLineNumber: 0,
                    selectedIndexes: IndexSet(),
                    within: range,
                    matches: nil,
                    anyBlink: &anyBlink,
                    y: 0,
                    bidi: bidi,
                    eaIndex: nil,
                    darkMode: false)
                return runs?.mayHaveKittyPlaceholder ?? false
            }
        }
        let whole = NSRange(location: 0, length: width)
        XCTAssertTrue(noted(withPlaceholder, whole))
        XCTAssertTrue(noted(withPlaceholder, NSRange(location: 0, length: placeholderColumn + 1)))
        XCTAssertFalse(noted(withPlaceholder, NSRange(location: 0, length: placeholderColumn)))
        XCTAssertFalse(noted(plain, whole))
        XCTAssertFalse(noted(withPlainImage, whole))

        let rtl = screenCharArrayWithDefaultStyle("ابجد", eol: EOL_HARD)
        guard let bidi = BidiDisplayInfoObjc(rtl) else { return XCTFail("no bidi info") }
        XCTAssertTrue(noted(plain, NSRange(location: 0, length: 2), bidi: bidi))
    }

    // With line spacing of 150%, a cell is 30 points high and its glyphs 20. A placeholder
    // image fills its whole cell from the cell's top, as the GPU renderer and direct kitty
    // images place it, not shifted up by half the spacing as glyphs are. Only the second row
    // has placeholders, and the image is as tall as the placement, so it fills rows 30 to 59.
    func testPlaceholderImageFillsItsCellWithLineSpacing() {
        var options = noCursor
        options.cellSize = NSSize(width: 10, height: 30)
        options.cellSizeWithoutSpacing = NSSize(width: 10, height: 20)
        let screen = makeScreen()
        feed(screen, KittyPlaceholderScreens.virtualPlacement(id: 7,
                                                              payload: KittyPlaceholderScreens.image(height: 120) { _, _ in (0xff, 0, 0) },
                                                              columns: Int(Self.columns),
                                                              rows: Int(Self.rows),
                                                              height: 120))
        feed(screen, goto(2, 1), KittyPlaceholderScreens.placeholderRow(id: 7, row: 1, columns: Int(Self.columns)))
        let bitmap = render(screen, cursor: .block, images: true, options: options)
        let x = Int(iTermPreferences.sideMargins()) + 35
        let column = (0..<90).map { Self.isImageColor(Self.components(bitmap, Pixel(x: x, y: $0))) }
        let first = column.firstIndex(of: true)
        let last = column.lastIndex(of: true)
        XCTAssertEqual(first, 30, "the image starts at row \(String(describing: first))")
        XCTAssertEqual(last, 59, "the image ends at row \(String(describing: last))")
    }

    // MARK: - The offscreen command line

    // When the offscreen command line is shown in place of the first row, the GPU renderer
    // draws that line's placeholder images in the first row with the other images under the
    // text, and then draws the command line's box over them. The legacy renderer must do the
    // same, so no pixel of the first row inside the box shows the bare image, as it would if
    // the image were drawn with the command line's text over the box.
    func testOffscreenCommandLinePlaceholderImageIsUnderItsBox() {
        let screen = screenWithPlaceholderImage()
        let commandLine = iTermOffscreenCommandLine(characters: screen.screenCharArray(forLine: 2),
                                                    absoluteLineNumber: 2,
                                                    date: nil,
                                                    mark: VT100ScreenMark())
        configureHelper = { $0.offscreenCommandLine = commandLine }
        let bitmap = render(screen, cursor: .block, images: true, options: noCursor) { [unowned self] in
            self.lastHelper?.drawOffscreenCommandLine(withVirtualOffset: 0)
        }
        let left = Int(iTermPreferences.sideMargins())
        var bare = [Pixel]()
        for y in 6..<18 {
            for x in left..<(left + Int(Self.cellSize.width) * Int(Self.columns)) {
                let pixel = Pixel(x: x, y: y)
                let c = Self.components(bitmap, pixel)
                if Self.isImageColor(c) {
                    bare.append(pixel)
                }
            }
        }
        XCTAssertEqual(bare.count, 0, "the image is drawn over the command line's box at \(bare.prefix(3))")
    }

    // MARK: - Cursors on placeholder cells

    // Underline and bar cursors are drawn over a placeholder image while they fade, at the fade
    // alpha: green over red at alpha a is (1 - a, a, 0).
    func testFadingUnderlineAndBarCursorsAreDrawnOverAPlaceholderImage() {
        let screen = screenWithPlaceholderImage()
        for cursor in [Cursor.underline, .bar] {
            let steady = render(screen, cursor: cursor, images: false)
            let pixels = cursorCell().filter { Self.isCursorColor(Self.components(steady, $0)) }
            XCTAssertGreaterThan(pixels.count, 0, "\(cursor): the cursor paints nothing")
            for alpha: CGFloat in [1, 0.5] {
                let bitmap = render(screen, cursor: cursor, images: true, options: Options(fadeAlpha: alpha))
                let expected: RGB = (1 - alpha, alpha, 0)
                let wrong = pixels.filter { !Self.close(Self.components(bitmap, $0), expected, 0.08) }
                XCTAssertEqual(wrong.count, 0,
                               "\(cursor) at alpha \(alpha): \(wrong.prefix(3)) is \(wrong.first.map { Self.components(bitmap, $0) } ?? (0, 0, 0)), not \(expected)")
            }
        }
    }

    // A placeholder cell that names neither its row nor its column continues the run before it,
    // showing the next column of the image. A block cursor on the third cell of such a run, which
    // the cursor redraws on its own, shows the image's third column. Each column of this image
    // has its own blue: 40 times the column, out of 255.
    func testBlockCursorOnACellInsideARunShowsThatCellsPartOfTheImage() {
        let screen = makeScreen()
        let columnCoded = KittyPlaceholderScreens.image { x, _ in (0xff, 0, UInt8(40 * (x / 10))) }
        feed(screen, KittyPlaceholderScreens.virtualPlacement(id: 7, payload: columnCoded,
                                                              columns: Int(Self.columns), rows: Int(Self.rows)))
        let row = Int(Self.cursorCoord.y)
        feed(screen, goto(row + 1, 1), "\u{1b}[38;5;7m",
             "\u{10EEEE}" + KittyPlaceholderScreens.diacritics[row] + KittyPlaceholderScreens.diacritics[0],
             String(repeating: "\u{10EEEE}", count: Int(Self.columns) - 1), "\u{1b}[m", gotoCursor)
        for alpha: CGFloat? in [nil, 0.5] {
            let bitmap = render(screen, cursor: .block, images: true, options: Options(fadeAlpha: alpha))
            let cell = cursorCell()
            let expected: RGB = (1, 0, CGFloat(40 * Self.cursorCoord.x) / 255)
            let center = Self.components(bitmap, cell[cell.count / 2 + Int(Self.cellSize.width) / 2])
            XCTAssertTrue(Self.close(center, expected, 0.03), "fade \(String(describing: alpha)): \(center), not \(expected)")
        }
    }
}

// Placeholders in lines of the scrollback that the alternate screen saved show the alternate
// screen's image after the main screen is shown again. The renderer finds which screen wrote a
// line from its absolute line number, which counts the lines dropped from the scrollback, so
// this scrollback keeps only four lines and has dropped some. The view is scrolled to the top
// of the scrollback.
final class KittyLegacyPlaceholderScrollbackTests: LegacyCursorDrawingTestCase {
    override class var scrollbackLines: Int32 { 4 }
    override class var maxScrollbackLines: Int32 { 4 }
    override class var saveToScrollbackInAlternateScreen: Bool { true }

    private var overflow = Int64(0)

    // The drawing of `screen` scrolled to the top of the scrollback, with its lines numbered from
    // the first line still in the scrollback.
    override func prepare(_ screen: VT100Screen, cursor: Cursor, images: Bool, options: Options) -> Prepared {
        var prepared = super.prepare(screen, cursor: cursor, images: images, options: options)
        prepared.visibleRect.origin.y -= prepared.scrollOffset
        prepared.scrollOffset = 0
        let delegate = Delegate(screen: screen, frame: prepared.visibleRect)
        delegate.documentFrame = prepared.frame
        delegate.foreground = options.foreground
        delegate.cursorText = options.cursorTextColor
        prepared.delegate = delegate
        prepared.helper.delegate = delegate
        prepared.helper.totalScrollbackOverflow = overflow
        return prepared
    }

    func testAlternateScreenPlaceholdersInTheScrollbackShowItsImage() {
        let screen = makeScreen()
        let columns = Int(Self.columns)
        let bottom = goto(Int(Self.rows), 1)
        feed(screen, KittyPlaceholderScreens.virtualPlacement(id: 7, payload: KittyPlaceholderScreens.red, columns: columns, rows: 1))
        feed(screen, "\u{1b}[?1049h")
        feed(screen, KittyPlaceholderScreens.virtualPlacement(id: 7, payload: KittyPlaceholderScreens.blue, columns: columns, rows: 1))
        feed(screen, goto(1, 1) + KittyPlaceholderScreens.placeholderRow(id: 7, row: 0, columns: columns))
        // The placeholder line becomes the oldest line of the scrollback.
        feed(screen, bottom + String(repeating: "\n", count: Int(Self.maxScrollbackLines)))
        feed(screen, "\u{1b}[?1049l")
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            self.overflow = mutableState.cumulativeScrollbackOverflow
        })
        XCTAssertGreaterThan(overflow, 0)
        XCTAssertEqual(screen.numberOfScrollbackLines(), Self.maxScrollbackLines)

        var options = Options()
        options.cursorVisible = false
        let bitmap = render(screen, cursor: .block, images: true, options: options)
        let left = Int(iTermPreferences.sideMargins())
        let center = Self.components(bitmap, Pixel(x: left + 25, y: 10))
        XCTAssertTrue(Self.close(center, (0, 0, 1), 0.03), "the scrollback's placeholder line shows \(center), not the alternate screen's blue image")
    }
}
