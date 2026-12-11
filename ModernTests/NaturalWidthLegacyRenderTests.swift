//
//  NaturalWidthLegacyRenderTests.swift
//  ModernTests
//
//  End to end through the legacy renderer: with natural-width layout on, a complex-script word is
//  drawn as the font lays it out, starting at its own cell, so it ends sooner than when each
//  cluster starts at its own cell. Backgrounds and the cursor follow the letters.
//

import XCTest
@testable import iTerm2SharedARC

final class NaturalWidthLegacyRenderTests: XCTestCase {
    private let settingKey = "NaturalWidthComplexScripts"

    private func defaultProfileGUID() throws -> String {
        guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
              let guid = profile[KEY_GUID] as? String else {
            throw XCTSkip("No default profile")
        }
        return guid
    }

    // Runs `body` with the natural-width setting set as given, restoring it afterward.
    private func withNaturalWidth<T>(_ naturalWidth: Bool, _ body: () throws -> T) rethrows -> T {
        let defaults = iTermUserDefaults.userDefaults()
        let previous = defaults.object(forKey: settingKey)
        defaults.set(naturalWidth, forKey: settingKey)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        defer {
            defaults.set(previous, forKey: settingKey)
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        return try body()
    }

    private func render(_ text: String, naturalWidth: Bool) throws -> NSBitmapImageRep {
        let guid = try defaultProfileGUID()
        return try withNaturalWidth(naturalWidth) {
            try renderBitmap(text, naturalWidth: naturalWidth, guid: guid)
        }
    }

    private func renderBitmap(_ text: String, naturalWidth: Bool, guid: String) throws -> NSBitmapImageRep {
        let path = NSTemporaryDirectory() + "natural-width-\(naturalWidth).png"
        try TerminalRenderer.render(rows: 2,
                                    columns: 20,
                                    profileGUID: guid,
                                    data: text.data(using: .utf8)!,
                                    path: path,
                                    gpu: false)
        guard let image = NSImage(contentsOfFile: path),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else {
            throw XCTSkip("Couldn't read \(path)")
        }
        return bitmap
    }

    // The leftmost and rightmost pixel columns in the top half of the image that differ from the
    // background, taken from the top-left pixel.
    private func inkExtent(_ bitmap: NSBitmapImageRep) -> ClosedRange<Int>? {
        guard let background = bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) else {
            return nil
        }
        var minX = Int.max
        var maxX = Int.min
        for y in 0..<(bitmap.pixelsHigh / 2) {
            for x in 0..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    continue
                }
                let difference = abs(c.redComponent - background.redComponent) +
                    abs(c.greenComponent - background.greenComponent) +
                    abs(c.blueComponent - background.blueComponent)
                if difference > 0.3 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        return minX <= maxX ? minX...maxX : nil
    }

    // The leftmost and rightmost pixel columns in the top half of the image that are red.
    private func redExtent(_ bitmap: NSBitmapImageRep) -> ClosedRange<Int>? {
        var minX = Int.max
        var maxX = Int.min
        for y in 0..<(bitmap.pixelsHigh / 2) {
            for x in 0..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    continue
                }
                if c.redComponent > 0.5 && c.greenComponent < 0.3 && c.blueComponent < 0.3 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        return minX <= maxX ? minX...maxX : nil
    }

    // A background on ब alone follows ब, which at natural width starts before its own cell. The
    // word's spare room is ब's, so the background still ends at the cell's right edge.
    func testBackgroundFollowsItsColumn() throws {
        let text = "पूर\u{1b}[41mब\u{1b}[0m"
        guard let off = redExtent(try render(text, naturalWidth: false)),
              let on = redExtent(try render(text, naturalWidth: true)) else {
            return XCTFail("no red background")
        }
        XCTAssertLessThan(on.lowerBound, off.lowerBound - 2, "the background starts where ब is drawn")
        XCTAssertEqual(on.upperBound, off.upperBound, accuracy: 1, "and ends at its cell's right edge")
    }

    // The frame of a cursor (a box unless `type` says otherwise) at `column` of the first row,
    // from a drawing helper configured the way the text view configures one.
    private func cursorFrame(_ text: String,
                             column: Int32,
                             naturalWidth: Bool,
                             type: ITermCursorType = .CURSOR_BOX) throws -> NSRect {
        let guid = try defaultProfileGUID()
        return try withNaturalWidth(naturalWidth) {
            let (session, frameSize) = try TerminalRenderer.makeSession(rows: 2,
                                                                         columns: 20,
                                                                         profileGUID: guid,
                                                                         data: text.data(using: .utf8)!)
            guard let textView = session.textview else {
                throw XCTSkip("No text view")
            }
            guard let helper = textView.newDrawingHelperForOffscreenRendering() else {
                throw XCTSkip("No drawing helper")
            }
            let frame = NSRect(origin: .zero, size: frameSize)
            helper.configureForOffscreenRendering(withFrame: frame, visibleRect: frame)
            helper.cursorType = type
            helper.cursorCoord = VT100GridCoordMake(column, 0)
            return helper.cursorFrameForSolidRectangle
        }
    }

    // पू is one cell, so पूरब fills columns 0 through 2. A cursor on ब covers ब where it's
    // drawn: it starts before ब's own cell and, since the word's spare room is ब's, ends at the
    // cell's right edge.
    func testCursorFollowsItsColumn() throws {
        let off = try cursorFrame("पूरब", column: 2, naturalWidth: false)
        let on = try cursorFrame("पूरब", column: 2, naturalWidth: true)
        XCTAssertLessThan(on.minX, off.minX - 1, "the cursor starts where ब is drawn")
        XCTAssertEqual(on.maxX, off.maxX, accuracy: 1, "and ends at its cell's right edge")
        XCTAssertEqual(on.minY, off.minY)
        XCTAssertEqual(on.height, off.height)
    }

    // A vertical bar goes at the left edge of ब as drawn, rounded to a point so it's sharp.
    func testBarCursorFollowsItsColumn() throws {
        let box = try cursorFrame("पूरब", column: 2, naturalWidth: true)
        let bar = try cursorFrame("पूरब", column: 2, naturalWidth: true, type: .CURSOR_VERTICAL)
        XCTAssertEqual(bar.minX, floor(box.minX))
    }

    // र is narrower than a cell, and so is a cursor on it.
    func testCursorOnNarrowLetterIsNarrow() throws {
        let off = try cursorFrame("पूरब", column: 1, naturalWidth: false)
        let on = try cursorFrame("पूरब", column: 1, naturalWidth: true)
        XCTAssertLessThan(on.width, off.width - 1)
    }

    // Past the word, columns are on the grid either way.
    func testCursorAfterWordIsUnchanged() throws {
        let off = try cursorFrame("पूरब x", column: 4, naturalWidth: false)
        let on = try cursorFrame("पूरब x", column: 4, naturalWidth: true)
        XCTAssertEqual(on, off)
    }

    func testWordIsDrawnNarrowerAtNaturalWidth() throws {
        // पूरब: र is narrower than a cell, so laid out naturally ब starts before its own cell.
        let text = "पूरब"
        guard let off = inkExtent(try render(text, naturalWidth: false)),
              let on = inkExtent(try render(text, naturalWidth: true)) else {
            return XCTFail("no ink")
        }
        XCTAssertEqual(on.lowerBound, off.lowerBound, accuracy: 1, "the word starts at its own cell either way")
        XCTAssertLessThan(on.upperBound, off.upperBound - 2, "the word ends sooner at its natural width")
    }

    // साकिनो's characters are one UTF-16 unit each, so zippy drawing gives it a cheap string, which
    // takes a different path to Core Text. It's still drawn at its natural width.
    func testWordInCheapStringIsDrawnNarrowerAtNaturalWidth() throws {
        let text = "साकिनो"
        guard let off = inkExtent(try render(text, naturalWidth: false)),
              let on = inkExtent(try render(text, naturalWidth: true)) else {
            return XCTFail("no ink")
        }
        XCTAssertEqual(on.lowerBound, off.lowerBound, accuracy: 1, "the word starts at its own cell either way")
        XCTAssertLessThan(on.upperBound, off.upperBound - 2, "the word ends sooner at its natural width")
    }

    // Which pixels in the top half of the image differ from the background, in row-major order. The
    // background is the same pixel in `reference`, if given, or else the top-left pixel.
    private func inkMask(_ bitmap: NSBitmapImageRep, reference: NSBitmapImageRep? = nil) -> [Bool] {
        guard let topLeft = bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) else {
            return []
        }
        var mask = [Bool]()
        for y in 0..<(bitmap.pixelsHigh / 2) {
            for x in 0..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    mask.append(false)
                    continue
                }
                let background = reference?.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? topLeft
                let difference = abs(c.redComponent - background.redComponent) +
                    abs(c.greenComponent - background.greenComponent) +
                    abs(c.blueComponent - background.blueComponent)
                mask.append(difference > 0.3)
            }
        }
        return mask
    }

    // क्षमा with faint text starting at ष, the second half of the conjunct क्ष. The legacy renderer
    // used to split background runs where faintness changes, so it shaped क् and षमा separately,
    // drawing a half क with its virama instead of the conjunct. Shaped whole, the word covers the
    // same pixels as when none of it is faint; only their colors differ.
    func testFaintnessChangeInsideConjunctDrawsTheWordWhole() throws {
        let plain = inkMask(try render("क्षमा", naturalWidth: true))
        let partlyFaint = inkMask(try render("क्\u{1b}[2mषमा", naturalWidth: true))
        XCTAssertEqual(plain.count, partlyFaint.count)
        let ink = plain.filter { $0 }.count
        XCTAssertGreaterThan(ink, 0, "no ink")
        let differing = zip(plain, partlyFaint).filter { $0 != $1 }.count
        // Allow for antialiasing at the edges of the lighter faint glyphs.
        XCTAssertLessThan(differing, ink / 20, "the word is shaped whole")
    }

    // Like the test above, in a dimmed pane. Dimming makes text colors depend on the background, so
    // the legacy renderer draws each background run's text with its own colors. It used to draw only
    // that run's cells, so it shaped क् and षमा separately.
    func testFaintnessChangeInsideConjunctDrawsTheWordWholeWhenDimmed() throws {
        let plain = inkMask(try drawWithMarkedText(committed: "क्षमा", marked: nil, dimmingAmount: 0.4, naturalWidth: true).0)
        let partlyFaint = inkMask(try drawWithMarkedText(committed: "क्\u{1b}[2mषमा", marked: nil, dimmingAmount: 0.4, naturalWidth: true).0)
        XCTAssertEqual(plain.count, partlyFaint.count)
        let ink = plain.filter { $0 }.count
        XCTAssertGreaterThan(ink, 0, "no ink")
        let differing = zip(plain, partlyFaint).filter { $0 != $1 }.count
        // Allow for antialiasing at the edges of the lighter faint glyphs.
        XCTAssertLessThan(differing, ink / 20, "the word is shaped whole")
    }

    // A background color that starts at ष, in a dimmed pane, keeps the conjunct क्ष too. Each pixel
    // is compared with the same pixel of a row of spaces with the same backgrounds, so only the
    // glyphs count as ink. The word takes four cells: क्, ष, म, and ा.
    func testBackgroundChangeInsideConjunctDrawsTheWordWholeWhenDimmed() throws {
        func ink(_ text: String, background: String) throws -> [Bool] {
            let drawn = try drawWithMarkedText(committed: text, marked: nil, dimmingAmount: 0.4, naturalWidth: false).0
            let blank = try drawWithMarkedText(committed: background, marked: nil, dimmingAmount: 0.4, naturalWidth: false).0
            return inkMask(drawn, reference: blank)
        }
        let plain = try ink("क्षमा", background: "    ")
        let split = try ink("क्\u{1b}[41mषमा", background: " \u{1b}[41m   ")
        XCTAssertEqual(plain.count, split.count)
        let inkCount = plain.filter { $0 }.count
        XCTAssertGreaterThan(inkCount, 0, "no ink")
        let differing = zip(plain, split).filter { $0 != $1 }.count
        // Antialiased edges cross the threshold differently over red than over the default
        // background, so allow more than above. A split word differs by most of its ink.
        XCTAssertLessThan(differing, inkCount / 4, "the word is shaped whole")
    }

    // MARK: - Marked text

    // Draws the first row after `committed` has been received, through a drawing helper set up
    // the way the text view sets one up, with `marked` as the input method's marked text at
    // (`column`, `row`) and its insertion point at `selected` (UTF-16). `extraRows` rows below the
    // last one are drawn too, as when marked text runs past the bottom. Returns the bitmap and
    // where the input method's cursor was drawn.
    private func drawWithMarkedText(committed: String,
                                    marked: String?,
                                    selected: Int? = nil,
                                    column: Int32 = 0,
                                    row: Int32 = 0,
                                    extraRows: Int = 0,
                                    dimmingAmount: Double = 0,
                                    minimumContrast: Double = 0,
                                    naturalWidth: Bool) throws -> (NSBitmapImageRep, NSPoint) {
        let guid = try defaultProfileGUID()
        return try withNaturalWidth(naturalWidth) {
            let (session, gridFrameSize) = try TerminalRenderer.makeSession(rows: 2,
                                                                             columns: 20,
                                                                             profileGUID: guid,
                                                                             data: committed.data(using: .utf8)!)
            guard let textView = session.textview,
                  let helper = textView.newDrawingHelperForOffscreenRendering() else {
                throw XCTSkip("No drawing helper")
            }
            let frameSize = NSSize(width: gridFrameSize.width,
                                   height: gridFrameSize.height + CGFloat(extraRows) * textView.lineHeight)
            let scale = 2
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                                pixelsWide: Int(frameSize.width) * scale,
                                                pixelsHigh: Int(frameSize.height) * scale,
                                                bitsPerSample: 8,
                                                samplesPerPixel: 4,
                                                hasAlpha: true,
                                                isPlanar: false,
                                                colorSpaceName: .calibratedRGB,
                                                bytesPerRow: 0,
                                                bitsPerPixel: 0) else {
                throw XCTSkip("No bitmap")
            }
            // Set before making the context, so it draws in points at 2x.
            bitmap.size = frameSize
            guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                throw XCTSkip("No graphics context")
            }
            var frame = NSRect(origin: .zero, size: frameSize)
            helper.isRetina = true
            // The attributed string builder takes these when the helper is configured.
            if dimmingAmount > 0 || minimumContrast > 0 {
                // Dimming (as in an inactive split pane) and minimum contrast make text colors
                // depend on the background. The color map applies them.
                guard let colorMap = (textView.colorMap as? NSObject)?.copy() as? iTermColorMap else {
                    throw XCTSkip("No color map")
                }
                colorMap.dimmingAmount = dimmingAmount
                colorMap.minimumContrast = minimumContrast
                helper.colorMap = colorMap
            }
            helper.minimumContrast = minimumContrast
            helper.configureForOffscreenRendering(withFrame: frame, visibleRect: frame)
            if let marked {
                let length = (marked as NSString).length
                helper.markedText = NSAttributedString(string: marked)
                helper.inputMethodMarkedRange = NSRange(location: 0, length: length)
                helper.inputMethodSelectedRange = NSRange(location: selected ?? length, length: 0)
                helper.cursorCoord = VT100GridCoordMake(column, row)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            let transform = NSAffineTransform()
            transform.translateX(by: 0, yBy: frameSize.height)
            transform.scaleX(by: 1, yBy: -1)
            transform.concat()
            helper.drawTextViewContent(in: frame, rectsPtr: &frame, rectCount: 1, virtualOffset: 0)
            NSGraphicsContext.restoreGraphicsState()
            return (bitmap, helper.imeCursorLastPos)
        }
    }

    // Marked text is drawn exactly as the same text would be once committed (with the marked
    // text's underline), apart from the input method's cursor after it.
    func testMarkedTextIsDrawnLikeCommittedText() throws {
        for naturalWidth in [false, true] {
            let (committed, _) = try drawWithMarkedText(committed: "\u{1b}[4mपूरब", marked: nil, naturalWidth: naturalWidth)
            let (marked, cursor) = try drawWithMarkedText(committed: "", marked: "पूरब", naturalWidth: naturalWidth)
            let scale = committed.pixelsWide / Int(committed.size.width)
            let limit = Int(cursor.x) * scale - 1
            XCTAssertGreaterThan(limit, 0)
            var differences = 0
            for y in 0..<committed.pixelsHigh {
                for x in 0..<limit {
                    if committed.colorAt(x: x, y: y) != marked.colorAt(x: x, y: y) {
                        differences += 1
                    }
                }
            }
            XCTAssertEqual(differences, 0, "naturalWidth=\(naturalWidth)")
        }
    }

    // The input method's cursor before ब goes where ब is drawn, which at natural width is before
    // its own cell.
    func testIMECursorFollowsItsColumn() throws {
        let (_, off) = try drawWithMarkedText(committed: "", marked: "पूरब", selected: 3, naturalWidth: false)
        let (_, on) = try drawWithMarkedText(committed: "", marked: "पूरब", selected: 3, naturalWidth: true)
        XCTAssertLessThan(on.x, off.x - 1)
        XCTAssertEqual(on.y, off.y)
    }

    // Marked text that runs past the last row is drawn on the row below it.
    func testMarkedTextWrapsOntoTheNextRow() throws {
        let (bitmap, cursor) = try drawWithMarkedText(committed: "", marked: "abcd", column: 18, naturalWidth: false)
        let (blank, _) = try drawWithMarkedText(committed: "", marked: nil, naturalWidth: false)
        XCTAssertGreaterThan(cursor.y, 0, "the cursor is on the second row")
        let scale = bitmap.pixelsWide / Int(bitmap.size.width)
        let rowHeight = bitmap.pixelsHigh / 2
        var inked = false
        for y in rowHeight..<bitmap.pixelsHigh {
            for x in 0..<(Int(cursor.x) * scale - 1) where bitmap.colorAt(x: x, y: y) != blank.colorAt(x: x, y: y) {
                inked = true
            }
        }
        XCTAssertTrue(inked, "cd is drawn at the start of the second row")
    }

    // Marked text that runs past the last row is drawn on a row below the grid.
    func testMarkedTextRunsPastTheLastRow() throws {
        let (bitmap, cursor) = try drawWithMarkedText(committed: "", marked: "abcd", column: 18, row: 1, extraRows: 1, naturalWidth: false)
        let (blank, _) = try drawWithMarkedText(committed: "", marked: nil, extraRows: 1, naturalWidth: false)
        let scale = bitmap.pixelsWide / Int(bitmap.size.width)
        let lineHeight = Int(cursor.y) * scale / 2
        XCTAssertGreaterThan(lineHeight, 0, "the cursor is on the third row")
        var inked = false
        for y in (lineHeight * 2)..<bitmap.pixelsHigh {
            for x in 0..<(Int(cursor.x) * scale - 1) where bitmap.colorAt(x: x, y: y) != blank.colorAt(x: x, y: y) {
                inked = true
            }
        }
        XCTAssertTrue(inked, "cd is drawn at the start of the row below the grid")
    }

    // Counts pixels that differ, apart from a strip around the input method's cursor, which only
    // the marked text has.
    private func differences(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, cursor: NSPoint) -> Int {
        let scale = a.pixelsWide / Int(a.size.width)
        let cursorStart = (Int(cursor.x) - 1) * scale
        let cursorEnd = (Int(cursor.x) + 3) * scale
        var count = 0
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide where (x < cursorStart || x >= cursorEnd) && a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) {
                count += 1
            }
        }
        return count
    }

    private func withBidi<T>(_ block: () throws -> T) rethrows -> T {
        let saved = iTermPreferences.bool(forKey: kPreferenceKeyBidi)
        func set(_ enabled: Bool) {
            iTermPreferences.setBool(enabled, forKey: kPreferenceKeyBidi)
            // The preference is cached by KVO dispatched to the main queue.
            let deadline = Date().addingTimeInterval(5)
            while iTermPreferences.bidiEnabled() != enabled && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            }
        }
        set(true)
        defer {
            set(saved)
        }
        XCTAssertTrue(iTermPreferences.bidiEnabled())
        return try block()
    }

    // Left-to-right marked text in a row with right-to-left text is drawn in order, as it will be
    // once committed, and its cursor is drawn after it.
    func testMarkedTextOnRightToLeftRow() throws {
        try withBidi {
            let (committed, _) = try drawWithMarkedText(committed: "ab \u{1b}[4mxyz\u{1b}[24mםשל", marked: nil, naturalWidth: false)
            let (marked, cursor) = try drawWithMarkedText(committed: "ab שלוםשל", marked: "xyz", column: 3, naturalWidth: false)
            let (_, plainCursor) = try drawWithMarkedText(committed: "", marked: "ab xyz", naturalWidth: false)
            XCTAssertEqual(differences(committed, marked, cursor: cursor), 0)
            XCTAssertEqual(cursor.x, plainCursor.x, "the cursor is right of z")
        }
    }

    // Minimum contrast makes text colors depend on the background. On a bidi row a background
    // run's visual span is only the hull of its cells, so spans can overlap; each run's text must
    // be drawn only over its own cells. Here white letters on a light gray background, in the
    // middle of right-to-left text followed by left-to-right text, must be darkened to stay
    // visible. They used to be repainted white by the last run, whose span covers the whole row and
    // whose colors were chosen for the default background.
    func testBidiRunsAreDrawnWithTheirOwnColors() throws {
        try withBidi {
            let text = "\u{1b}[37mسلا\u{1b}[47mمدن\u{1b}[49mیار abc"
            let (bitmap, _) = try drawWithMarkedText(committed: text, marked: nil, minimumContrast: 0.9, naturalWidth: false)
            func color(_ x: Int, _ y: Int) -> NSColor {
                return bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .clear
            }
            func luminance(_ c: NSColor) -> CGFloat {
                return (c.redComponent + c.greenComponent + c.blueComponent) / 3
            }
            // The gray background fills the cells' top pixel row, which no glyph reaches.
            let grayColumns = (0..<bitmap.pixelsWide).filter {
                let c = color($0, 1)
                return c.alphaComponent > 0.9 && luminance(c) > 0.5
            }
            guard let first = grayColumns.first, let last = grayColumns.last else {
                return XCTFail("no gray background")
            }
            var dark = 0
            for y in 0..<(bitmap.pixelsHigh / 2) {
                for x in first...last {
                    let c = color(x, y)
                    if c.alphaComponent > 0.9 && luminance(c) < 0.35 {
                        dark += 1
                    }
                }
            }
            XCTAssertGreaterThan(dark, 50, "the letters on the gray background are darkened")
        }
    }

    // On a double-width (DECDWL) row, marked text is spaced as committed text is.
    func testMarkedTextOnDoubleWidthRow() throws {
        let (committed, _) = try drawWithMarkedText(committed: "\u{1b}#6\u{1b}[4mabcd", marked: nil, naturalWidth: false)
        let (marked, cursor) = try drawWithMarkedText(committed: "\u{1b}#6", marked: "abcd", naturalWidth: false)
        let (_, singleWidthCursor) = try drawWithMarkedText(committed: "", marked: "abcd", naturalWidth: false)
        XCTAssertEqual(differences(committed, marked, cursor: cursor), 0)
        XCTAssertGreaterThan(cursor.x, singleWidthCursor.x * 1.5, "the cursor is after eight cells")
    }

    // Marked text over text with a colored underline is underlined in its own color.
    func testMarkedTextDoesNotTakeTheUnderlineColorUnderIt() throws {
        let (plain, _) = try drawWithMarkedText(committed: "", marked: "abcd", naturalWidth: false)
        let (overColored, cursor) = try drawWithMarkedText(committed: "\u{1b}[4:3m\u{1b}[58:2::255:0:0mabcd", marked: "abcd", naturalWidth: false)
        XCTAssertEqual(differences(plain, overColored, cursor: cursor), 0)
    }

    // Marked text on a DECDWL row takes two cells per character, so on the bottom row it can need
    // a row below the grid that a single-width count wouldn't make room for.
    func testDoubleWidthBottomRowMakesRoomForWrappedMarkedText() throws {
        let guid = try defaultProfileGUID()
        // Seven letters fill 14 of the 20 cells of the bottom row. Four more need eight cells.
        let (session, _) = try TerminalRenderer.makeSession(rows: 2,
                                                            columns: 20,
                                                            profileGUID: guid,
                                                            data: "\r\n\u{1b}#6abcdefg".data(using: .utf8)!)
        guard let textView = session.textview else {
            throw XCTSkip("No text view")
        }
        textView.setMarkedText("hijk",
                               selectedRange: NSRange(location: 4, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        defer {
            textView.unmarkText()
        }
        guard let layout = textView.currentMarkedTextLayout() else {
            XCTFail("No layout")
            return
        }
        XCTAssertEqual(layout.lastRow - layout.firstRow, 1, "the marked text wraps")
        XCTAssertEqual(textView.drawingHelper.numberOfIMELines, 1)
    }
}
