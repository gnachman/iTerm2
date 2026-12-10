//
//  NaturalWidthInlineSitesTests.swift
//  ModernTests
//
//  With natural-width layout on, a complex-script word's columns aren't all one cell wide. Things
//  drawn or placed at a column, such as a note's underline and anchor and the cursor's center,
//  must use the row's layout to line up with the text.
//

import XCTest
@testable import iTerm2SharedARC

// Methods that aren't in a header, called by selector.
@objc private protocol NaturalWidthInlineSitesPrivateMethods {
    @objc(cursorCenter)
    func naturalWidthTestCursorCenter() -> NSPoint

    @objc(addViewForNote:focus:visible:)
    func naturalWidthTestAddView(forNote annotation: PTYAnnotationReading, focus: Bool, visible: Bool)

    @objc(updateNoteViewFrames)
    func naturalWidthTestUpdateNoteViewFrames()

    @objc(drawNoteRangesOnLine:columnGeometry:virtualOffset:)
    func naturalWidthTestDrawNoteRanges(onLine line: Int32, columnGeometry: ColumnGeometry?, virtualOffset: CGFloat)
}

final class NaturalWidthInlineSitesTests: XCTestCase {
    private let settingKey = "NaturalWidthComplexScripts"
    // Its letters are laid out narrower than one cell each at natural width. The escape sequence
    // puts the cursor on column 2 of the first row, whose left edge the layout moves.
    private let text = "पूरब पूरब\u{1b}[1;3H"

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

    private func makeTextView() throws -> (PTYSession, PTYTextView, VT100Screen) {
        guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
              let guid = profile[KEY_GUID] as? String else {
            throw XCTSkip("No default profile")
        }
        let (session, _) = try TerminalRenderer.makeSession(rows: 2,
                                                            columns: 20,
                                                            profileGUID: guid,
                                                            data: text.data(using: .utf8)!)
        guard let textView = session.textview, let screen = textView.dataSource as? VT100Screen else {
            throw XCTSkip("No text view")
        }
        // Configures the drawing helper, as drawing would.
        _ = textView.drawingHelper
        return (session, textView, screen)
    }

    private func cursorCenter(_ textView: PTYTextView) -> NSPoint {
        guard let point = (textView as AnyObject).naturalWidthTestCursorCenter?() else {
            XCTFail("PTYTextView doesn't implement cursorCenter")
            return .zero
        }
        return point
    }

    private var margin: CGFloat {
        return CGFloat(iTermPreferences.sideMargins())
    }

    // Data source line number of the first row.
    private func firstLine(_ textView: PTYTextView) -> Int32 {
        return textView.dataSource!.numberOfLines() - textView.dataSource!.height()
    }

    // Adds a note on columns [start, end) of a row.
    private func addNote(_ screen: VT100Screen, line: Int32, start: Int32, end: Int32) -> PTYAnnotationReading? {
        var annotation: PTYAnnotationReading?
        let absLine = Int64(line) + screen.totalScrollbackOverflow()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            annotation = mutableState.addNote(withText: "note",
                                               inAbsoluteRange: VT100GridAbsCoordRangeMake(start, absLine, end, absLine))
        })
        return annotation
    }

    private func geometry(_ textView: PTYTextView) throws -> ColumnGeometry {
        guard let geometry = textView.columnGeometry(forLine: firstLine(textView)) else {
            throw XCTSkip("No layout for the row")
        }
        // The layout moved column 2, or these tests show nothing.
        XCTAssertGreaterThan(abs(geometry.x(forColumn: 2) - 2 * textView.charWidth), 1)
        return geometry
    }

    func testCursorCenterFollowsTheLayout() throws {
        try withNaturalWidth(true) {
            let (session, textView, _) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            let geometry = try geometry(textView)
            XCTAssertEqual(textView.dataSource?.cursorX(), 3)
            let left = geometry.x(forColumn: 2)
            let right = geometry.x(forColumn: 3)
            XCTAssertEqual(cursorCenter(textView).x, margin + (left + right) / 2, accuracy: 0.001)
        }
    }

    func testCursorCenterIsOrdinaryWithTheSettingOff() throws {
        try withNaturalWidth(false) {
            let (session, textView, _) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            XCTAssertEqual(cursorCenter(textView).x, margin + 2.5 * textView.charWidth, accuracy: 0.001)
        }
    }

    // A note's bubble points at the left edge of the column after the noted text.
    func testNoteAnchorFollowsTheLayout() throws {
        try withNaturalWidth(true) {
            let (session, textView, screen) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            let geometry = try geometry(textView)
            let line = firstLine(textView)
            // Column 6's left edge is one the layout moves.
            XCTAssertGreaterThan(abs(geometry.x(forColumn: 6) - 6 * textView.charWidth), 1)
            guard let annotation = addNote(screen, line: line, start: 4, end: 6) else {
                XCTFail("The note wasn't added")
                return
            }
            XCTAssertNotNil((textView as AnyObject).naturalWidthTestAddView?(forNote: annotation, focus: false, visible: true))
            XCTAssertNotNil((textView as AnyObject).naturalWidthTestUpdateNoteViewFrames?())
            let noteViews = textView.subviews.compactMap { $0 as? PTYNoteView }
            XCTAssertEqual(noteViews.count, 1)
            guard let controller = noteViews.first?.delegate as? PTYNoteViewController else {
                XCTFail("No note view controller")
                return
            }
            XCTAssertEqual(controller.anchor.x, margin + geometry.x(forColumn: 6), accuracy: 0.001)
            XCTAssertEqual(controller.anchor.y, CGFloat(line + 1) * textView.lineHeight, accuracy: 0.001)
        }
    }

    // The legacy renderer underlines noted text where it's drawn.
    func testNoteUnderlineFollowsTheLayout() throws {
        try withNaturalWidth(true) {
            let (session, textView, screen) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            let geometry = try geometry(textView)
            let line = firstLine(textView)
            XCTAssertNotNil(addNote(screen, line: line, start: 2, end: 4))
            guard let helper = textView.drawingHelper else {
                XCTFail("No drawing helper")
                return
            }
            let lineHeight = textView.lineHeight
            let pixelWidth = Int(ceil(textView.frame.width))
            let pixelHeight = Int(ceil(lineHeight))
            guard pixelWidth > 0, pixelHeight > 0,
                  let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                             pixelsWide: pixelWidth,
                                             pixelsHigh: pixelHeight,
                                             bitsPerSample: 8,
                                             samplesPerPixel: 4,
                                             hasAlpha: true,
                                             isPlanar: false,
                                             colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0,
                                             bitsPerPixel: 0) else {
                XCTFail("No bitmap")
                return
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            // The bitmap isn't flipped like the view; the underline's row doesn't matter here.
            let responded: Void? = (helper as AnyObject).naturalWidthTestDrawNoteRanges?(onLine: line,
                                                                                         columnGeometry: geometry,
                                                                                         virtualOffset: CGFloat(line) * lineHeight)
            NSGraphicsContext.restoreGraphicsState()
            XCTAssertNotNil(responded, "The helper doesn't implement drawNoteRangesOnLine:columnGeometry:virtualOffset:")

            var drawn: [Int] = []
            for py in 0..<pixelHeight {
                for px in 0..<pixelWidth {
                    if let color = rep.colorAt(x: px, y: py), color.alphaComponent > 0.5 {
                        drawn.append(px)
                    }
                }
            }
            guard let minX = drawn.min(), let maxX = drawn.max() else {
                XCTFail("No underline was drawn")
                return
            }
            // Pixel columns are whole points here, so allow for rounding at each end.
            XCTAssertEqual(CGFloat(minX), margin + geometry.x(forColumn: 2), accuracy: 1)
            XCTAssertEqual(CGFloat(maxX + 1), margin + geometry.x(forColumn: 4), accuracy: 1)
        }
    }

    // The find indicator shows a match by drawing just its text, with the rest of its lines
    // blanked, and crops to where that drew the match's columns. A match that starts partway into
    // a word is laid out on its own there, so that's where its columns are, not where the view
    // draws them.
    func testFindIndicatorClipReportsWhereItDrewTheMatch() throws {
        try withNaturalWidth(true) {
            let (session, textView, screen) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            let viewGeometry = try geometry(textView)
            // The same letters alone, after a blank, at the same columns.
            guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
                  let guid = profile[KEY_GUID] as? String else {
                throw XCTSkip("No default profile")
            }
            let (aloneSession, _) = try TerminalRenderer.makeSession(rows: 2,
                                                                     columns: 20,
                                                                     profileGUID: guid,
                                                                     data: "  ब".data(using: .utf8)!)
            defer { withExtendedLifetime(aloneSession) {} }
            guard let aloneTextView = aloneSession.textview else {
                throw XCTSkip("No text view")
            }
            _ = aloneTextView.drawingHelper
            // Nil when each of them takes one cell.
            let aloneGeometry = aloneTextView.columnGeometry(forLine: firstLine(aloneTextView))
            guard let helper = textView.drawingHelper else {
                XCTFail("No drawing helper")
                return
            }
            let line = firstLine(textView)
            let range = VT100GridCoordRangeMake(2, line, 3, line)
            let image = NSImage(size: textView.frame.size)
            image.lockFocusFlipped(true)
            let extent = TextClipDrawing.drawClip(drawingHelper: helper,
                                                       numHistoryLines: screen.numberOfScrollbackLines(),
                                                       range: range,
                                                       leftColumn: 2,
                                                       rightColumn: 3)
            image.unlockFocus()

            let cw = textView.charWidth
            let expectedLeft = margin + ColumnGeometry.x(forColumn: 2, geometry: aloneGeometry, cellWidth: cw)
            let expectedRight = margin + ColumnGeometry.x(forColumn: 3, geometry: aloneGeometry, cellWidth: cw)
            // The letter alone is laid out differently, or this test shows nothing.
            XCTAssertGreaterThan(abs(expectedLeft - (margin + viewGeometry.x(forColumn: 2))), 1)
            XCTAssertEqual(extent.minX, expectedLeft, accuracy: 0.001)
            XCTAssertEqual(extent.maxX, expectedRight, accuracy: 0.001)
            // The view's layout is untouched.
            XCTAssertEqual(textView.columnGeometry(forLine: line)?.x(forColumn: 3) ?? 0,
                           viewGeometry.x(forColumn: 3),
                           accuracy: 0.001)
        }
    }
}
