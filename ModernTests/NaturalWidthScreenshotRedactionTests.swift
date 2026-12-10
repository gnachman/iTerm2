//
//  NaturalWidthScreenshotRedactionTests.swift
//  ModernTests
//
//  A screenshot is drawn like the view, so with natural-width layout on, a complex-script word's
//  columns aren't all one cell wide in it either. Redaction boxes must cover the columns where
//  they're drawn, or part of the redacted text stays readable.
//

import XCTest
@testable import iTerm2SharedARC

final class NaturalWidthScreenshotRedactionTests: XCTestCase {
    private let settingKey = "NaturalWidthComplexScripts"
    // The first row's letters are laid out narrower than one cell each at natural width. The
    // second row is ordinary.
    private let text = "पूरब पूरब\r\nabcdefghijklmnopqrs"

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

    private struct Fixture {
        let session: PTYSession
        let textView: PTYTextView
        let dataSource: PTYTextViewDataSource
        // Data source line numbers of the two rows.
        let firstLine: Int32
        let secondLine: Int32
        var margin: CGFloat { CGFloat(iTermPreferences.sideMargins()) }
    }

    private func makeFixture() throws -> Fixture {
        return try makeFixture(text: text)
    }

    private func makeFixture(text: String) throws -> Fixture {
        guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
              let guid = profile[KEY_GUID] as? String else {
            throw XCTSkip("No default profile")
        }
        let (session, _) = try TerminalRenderer.makeSession(rows: 2,
                                                            columns: 20,
                                                            profileGUID: guid,
                                                            data: text.data(using: .utf8)!)
        guard let textView = session.textview, let dataSource = textView.dataSource else {
            throw XCTSkip("No text view")
        }
        // Configures the drawing helper, as drawing would.
        _ = textView.drawingHelper
        let firstLine = dataSource.numberOfLines() - 2
        return Fixture(session: session,
                       textView: textView,
                       dataSource: dataSource,
                       firstLine: firstLine,
                       secondLine: firstLine + 1)
    }

    // Selects from start to end, inclusive of the start cell, in the given mode.
    private func select(_ fixture: Fixture,
                        from start: VT100GridCoord,
                        to end: VT100GridCoord,
                        mode: iTermSelectionMode) throws -> iTermSelection {
        guard let selection = fixture.textView.selection else {
            throw XCTSkip("No selection")
        }
        let overflow = fixture.dataSource.totalScrollbackOverflow()
        selection.begin(at: VT100GridAbsCoordMake(start.x, Int64(start.y) + overflow),
                        mode: mode,
                        resume: false,
                        append: false)
        _ = selection.moveEndpoint(to: VT100GridAbsCoordMake(end.x, Int64(end.y) + overflow))
        selection.endLive()
        XCTAssertTrue(selection.hasSelection)
        return selection
    }

    private func imageRects(_ fixture: Fixture, selection: iTermSelection) -> [NSRect] {
        let manager = iTermScreenshotRedactionManager()
        XCTAssertNotNil(manager.addAnnotation(from: selection, annotationType: .redaction, label: "test"))
        return manager.imageRects(for: fixture.textView,
                                  lineRange: NSRange(location: Int(fixture.firstLine), length: 2),
                                  annotationType: .redaction)
            .map { $0.rectValue }
            .sorted { $0.minY > $1.minY }
    }

    // Covering part of the word covers those letters where they're drawn.
    func testCharacterRedactionCoversTheColumnsAsDrawn() throws {
        try withNaturalWidth(true) {
            let fixture = try makeFixture()
            defer { withExtendedLifetime(fixture.session) {} }
            guard let geometry = fixture.textView.columnGeometry(forLine: fixture.firstLine) else {
                XCTFail("No layout for the row")
                return
            }
            let selection = try select(fixture,
                                       from: VT100GridCoordMake(2, fixture.firstLine),
                                       to: VT100GridCoordMake(3, fixture.firstLine),
                                       mode: .kiTermSelectionModeCharacter)
            guard let range = selection.allSubSelections.first?.absRange.coordRange else {
                XCTFail("No sub-selection")
                return
            }
            let rects = imageRects(fixture, selection: selection)
            XCTAssertEqual(rects.count, 1)
            guard let rect = rects.first else {
                return
            }
            let left = geometry.x(forColumn: range.start.x)
            let right = geometry.x(forColumn: range.end.x)
            // The layout moved these columns, or this test shows nothing.
            XCTAssertGreaterThan(abs(left - CGFloat(range.start.x) * fixture.textView.charWidth), 1)
            XCTAssertEqual(rect.minX, fixture.margin + left, accuracy: 0.001)
            XCTAssertEqual(rect.width, right - left, accuracy: 0.001)
            // The first of two lines is the top half of the image.
            XCTAssertEqual(rect.minY, fixture.textView.lineHeight, accuracy: 0.001)
            XCTAssertEqual(rect.height, fixture.textView.lineHeight, accuracy: 0.001)
        }
    }

    // A box over a laid-out row and an ordinary one covers each row's columns where it draws them.
    func testBoxRedactionCoversEachRowsColumns() throws {
        try withNaturalWidth(true) {
            let fixture = try makeFixture()
            defer { withExtendedLifetime(fixture.session) {} }
            guard let geometry = fixture.textView.columnGeometry(forLine: fixture.firstLine) else {
                XCTFail("No layout for the row")
                return
            }
            XCTAssertNil(fixture.textView.columnGeometry(forLine: fixture.secondLine))
            let selection = try select(fixture,
                                       from: VT100GridCoordMake(2, fixture.firstLine),
                                       to: VT100GridCoordMake(4, fixture.secondLine),
                                       mode: .kiTermSelectionModeBox)
            let rects = imageRects(fixture, selection: selection)
            XCTAssertEqual(rects.count, 2, "\(rects)")
            guard rects.count == 2 else {
                return
            }
            let cw = fixture.textView.charWidth
            let lineHeight = fixture.textView.lineHeight
            // The box covers columns [2, 4).
            let leftColumn = Int32(2)
            let rightColumn = Int32(4)
            // The layout moved these columns, or this test shows nothing.
            XCTAssertGreaterThan(abs(geometry.x(forColumn: leftColumn) - CGFloat(leftColumn) * cw), 1)

            let top = rects[0]
            XCTAssertEqual(top.minX, fixture.margin + geometry.x(forColumn: leftColumn), accuracy: 0.001)
            XCTAssertEqual(top.width,
                           geometry.x(forColumn: rightColumn) - geometry.x(forColumn: leftColumn),
                           accuracy: 0.001)
            XCTAssertEqual(top.minY, lineHeight, accuracy: 0.001)
            XCTAssertEqual(top.height, lineHeight, accuracy: 0.001)

            let bottom = rects[1]
            XCTAssertEqual(bottom.minX, fixture.margin + CGFloat(leftColumn) * cw, accuracy: 0.001)
            XCTAssertEqual(bottom.width, CGFloat(rightColumn - leftColumn) * cw, accuracy: 0.001)
            XCTAssertEqual(bottom.minY, 0, accuracy: 0.001)
            XCTAssertEqual(bottom.height, lineHeight, accuracy: 0.001)
        }
    }

    // With the setting off, a box is one rect, as before.
    func testBoxRedactionIsOneRectWithTheSettingOff() throws {
        try withNaturalWidth(false) {
            let fixture = try makeFixture()
            defer { withExtendedLifetime(fixture.session) {} }
            let selection = try select(fixture,
                                       from: VT100GridCoordMake(1, fixture.firstLine),
                                       to: VT100GridCoordMake(3, fixture.secondLine),
                                       mode: .kiTermSelectionModeBox)
            let rects = imageRects(fixture, selection: selection)
            XCTAssertEqual(rects.count, 1, "\(rects)")
            guard let rect = rects.first else {
                return
            }
            // The box covers columns [1, 3).
            let cw = fixture.textView.charWidth
            XCTAssertEqual(rect.minX, fixture.margin + cw, accuracy: 0.001)
            XCTAssertEqual(rect.width, 2 * cw, accuracy: 0.001)
            XCTAssertEqual(rect.minY, 0, accuracy: 0.001)
            XCTAssertEqual(rect.height, 2 * fixture.textView.lineHeight, accuracy: 0.001)
        }
    }

    // Consecutive rows that draw the columns in the same place share a rect.
    func testRectsCoveringMergesRowsLaidOutAlike() throws {
        try withNaturalWidth(true) {
            let fixture = try makeFixture()
            defer { withExtendedLifetime(fixture.session) {} }
            let cw = fixture.textView.charWidth
            let lineHeight = fixture.textView.lineHeight
            let both = fixture.textView.rectsCovering(columnsFrom: 1,
                                                      to: 3,
                                                      fromLine: Int64(fixture.firstLine),
                                                      throughLine: Int64(fixture.secondLine)).map { $0.rectValue }
            XCTAssertEqual(both.count, 2)
            // Columns past the word are where they'd ordinarily be on both rows.
            let past = fixture.textView.rectsCovering(columnsFrom: 12,
                                                      to: 15,
                                                      fromLine: Int64(fixture.firstLine),
                                                      throughLine: Int64(fixture.secondLine)).map { $0.rectValue }
            XCTAssertEqual(past.count, 1)
            guard let rect = past.first else {
                return
            }
            XCTAssertEqual(rect.minX, fixture.margin + 12 * cw, accuracy: 0.001)
            XCTAssertEqual(rect.width, 3 * cw, accuracy: 0.001)
            XCTAssertEqual(rect.minY, CGFloat(fixture.firstLine) * lineHeight, accuracy: 0.001)
            XCTAssertEqual(rect.height, 2 * lineHeight, accuracy: 0.001)
        }
    }

    // A screenshot is drawn offscreen, without the sticky command line the view draws over its
    // top row, so its redaction boxes follow that row as it is.
    func testScreenshotLayoutIgnoresTheStickyCommandLine() throws {
        try withNaturalWidth(true) {
            let fixture = try makeFixture()
            defer { withExtendedLifetime(fixture.session) {} }
            guard let plain = fixture.textView.columnGeometry(forLine: fixture.firstLine),
                  let helper = fixture.textView.drawingHelper else {
                XCTFail("No layout for the row")
                return
            }
            // The view shows the ordinary second row as a sticky command line over its top row.
            // Set after getting the helper, which configures it again.
            let commandLine = fixture.dataSource.screenCharArray(forLine: fixture.secondLine)
            helper.offscreenCommandLine = iTermOffscreenCommandLine(characters: commandLine,
                                                                    absoluteLineNumber: 0,
                                                                    date: nil,
                                                                    mark: VT100ScreenMark())
            defer {
                helper.offscreenCommandLine = nil
            }
            XCTAssertEqual(Int32(helper.rangeOfVisibleRows().location), fixture.firstLine)
            XCTAssertNil(fixture.textView.columnGeometry(forLine: fixture.firstLine),
                         "The view lays out the command line, which has no complex-script words")
            guard let offscreen = fixture.textView.offscreenColumnGeometry(forLine: fixture.firstLine) else {
                XCTFail("No offscreen layout for the row")
                return
            }
            for c in Int32(0)...plain.width {
                XCTAssertEqual(offscreen.x(forColumn: c), plain.x(forColumn: c), accuracy: 0.001)
            }

            let selection = try select(fixture,
                                       from: VT100GridCoordMake(2, fixture.firstLine),
                                       to: VT100GridCoordMake(3, fixture.firstLine),
                                       mode: .kiTermSelectionModeCharacter)
            guard let range = selection.allSubSelections.first?.absRange.coordRange else {
                XCTFail("No sub-selection")
                return
            }
            let rects = imageRects(fixture, selection: selection)
            XCTAssertEqual(rects.count, 1)
            guard let rect = rects.first else {
                return
            }
            XCTAssertEqual(rect.minX, fixture.margin + plain.x(forColumn: range.start.x), accuracy: 0.001)
            XCTAssertEqual(rect.maxX, fixture.margin + plain.x(forColumn: range.end.x), accuracy: 0.001)
        }
    }
}
