//
//  NaturalWidthHitTestingTests.swift
//  ModernTests
//
//  With natural-width layout on, a complex-script word's columns aren't all one cell wide.
//  Converting between columns and positions in the view must use the row's layout, so clicking a
//  letter finds its column and a column's rect covers the letter as drawn.
//

import XCTest
@testable import iTerm2SharedARC

final class NaturalWidthHitTestingTests: XCTestCase {
    private let settingKey = "NaturalWidthComplexScripts"
    // Its letters are laid out narrower than one cell each at natural width.
    private let word = "पूरब पूरब"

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

    private func makeTextView() throws -> (PTYSession, PTYTextView) {
        return try makeTextView(text: word)
    }

    private func makeTextView(text: String) throws -> (PTYSession, PTYTextView) {
        guard let profile = ProfileModel.sharedInstance()?.defaultProfile(),
              let guid = profile[KEY_GUID] as? String else {
            throw XCTSkip("No default profile")
        }
        let (session, _) = try TerminalRenderer.makeSession(rows: 2,
                                                            columns: 20,
                                                            profileGUID: guid,
                                                            data: text.data(using: .utf8)!)
        guard let textView = session.textview else {
            throw XCTSkip("No text view")
        }
        // Configures the drawing helper, as drawing would.
        _ = textView.drawingHelper
        return (session, textView)
    }

    private var margin: CGFloat {
        return CGFloat(iTermPreferences.sideMargins())
    }

    func testConversionsFollowTheLayout() throws {
        try withNaturalWidth(true) {
            let (session, textView) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            guard let geometry = textView.columnGeometry(forLine: 0) else {
                XCTFail("No layout for the row")
                return
            }
            let cw = textView.charWidth

            // A column whose left edge isn't where it would be if every column were a cell wide.
            guard let c = (Int32(0)..<geometry.width).first(where: {
                abs(geometry.x(forColumn: $0) - CGFloat($0) * cw) > 1
            }) else {
                XCTFail("No column moved: \(geometry)")
                return
            }
            let left = geometry.x(forColumn: c)
            let width = geometry.x(forColumn: c + 1) - left
            XCTAssertEqual(textView.point(for: VT100GridCoordMake(c, 0)).x, margin + left, accuracy: 0.001)
            let rect = textView.rect(for: VT100GridCoordMake(c, 0))
            XCTAssertEqual(rect.minX, margin + left, accuracy: 0.001)
            XCTAssertEqual(rect.width, width, accuracy: 0.001)

            // A point where the layout and the ordinary arithmetic disagree about the column.
            let fraction = CGFloat(iTermAdvancedSettingsModel.fractionOfCharacterSelectingNextNeighbor())
            let rowWidth = CGFloat(geometry.width) * cw
            guard let offset = stride(from: CGFloat(0.25), to: rowWidth, by: 0.5).first(where: {
                geometry.column(forX: $0, nextNeighborFraction: fraction) != Int32(($0 + cw * fraction) / cw)
            }) else {
                XCTFail("The layout never picks a different column: \(geometry)")
                return
            }
            let expected = geometry.column(forX: offset, nextNeighborFraction: fraction)
            let y = textView.lineHeight * 0.5
            let clicked = textView.coord(for: NSPoint(x: margin + offset, y: y), allowRightMarginOverflow: false)
            XCTAssertEqual(clicked.x, expected)
            XCTAssertEqual(clicked.y, 0)

            // The mouse handler's conversion has no next-neighbor fraction. Its point is relative
            // to the top of the live grid.
            guard let dataSource = textView.dataSource else {
                XCTFail("No data source")
                return
            }
            guard let mouseOffset = stride(from: CGFloat(0.25), to: rowWidth, by: 0.5).first(where: {
                geometry.column(forX: $0, nextNeighborFraction: 0) != Int32($0 / cw)
            }) else {
                XCTFail("The layout never picks a different column: \(geometry)")
                return
            }
            let liveTop = CGFloat(dataSource.numberOfLines() - dataSource.height()) * textView.lineHeight
            // PTYMouseHandlerDelegate isn't visible to Swift, so call its method directly.
            let selector = NSSelectorFromString("mouseHandlerCoordForPointInView:")
            XCTAssertTrue(textView.responds(to: selector))
            typealias CoordForPoint = @convention(c) (AnyObject, Selector, NSPoint) -> VT100GridCoord
            let coordForPoint = unsafeBitCast(textView.method(for: selector), to: CoordForPoint.self)
            let moused = coordForPoint(textView, selector, NSPoint(x: margin + mouseOffset, y: liveTop + y))
            XCTAssertEqual(moused.x, geometry.column(forX: mouseOffset, nextNeighborFraction: 0))
            XCTAssertEqual(moused.y, 0)
        }
    }

    // With the setting off nothing changes.
    func testConversionsAreOrdinaryWithTheSettingOff() throws {
        try withNaturalWidth(false) {
            let (session, textView) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            XCTAssertNil(textView.columnGeometry(forLine: 0))
            let cw = textView.charWidth
            XCTAssertEqual(textView.point(for: VT100GridCoordMake(3, 0)).x, margin + 3 * cw, accuracy: 0.001)
            XCTAssertEqual(textView.rect(for: VT100GridCoordMake(3, 0)).width, cw, accuracy: 0.001)
            let clicked = textView.coord(for: NSPoint(x: margin + 3.1 * cw, y: textView.lineHeight * 0.5),
                                         allowRightMarginOverflow: false)
            XCTAssertEqual(clicked.x, 3)
        }
    }

    // Rows without complex-script words have no layout.
    func testOrdinaryRowHasNoLayout() throws {
        try withNaturalWidth(true) {
            let (session, textView) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            XCTAssertNil(textView.columnGeometry(forLine: 1))
        }
    }

    // A point where the layout puts a different column under the pointer than one cell per column
    // would, as an offset from the left margin.
    private func disagreeingOffset(_ geometry: ColumnGeometry, charWidth cw: CGFloat) -> CGFloat? {
        let rowWidth = CGFloat(geometry.width) * cw
        return stride(from: CGFloat(0.25), to: rowWidth, by: 0.5).first {
            geometry.column(forX: $0, nextNeighborFraction: 0) != Int32($0 / cw)
        }
    }

    // Hover finds the cell under the pointer, with no rounding into the next one.
    func testQuickLookUsesTheColumnUnderThePointer() throws {
        try withNaturalWidth(true) {
            let (session, textView) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            guard let geometry = textView.columnGeometry(forLine: 0),
                  let offset = disagreeingOffset(geometry, charWidth: textView.charWidth) else {
                XCTFail("No layout to test with")
                return
            }
            guard let host = (textView as AnyObject) as? iTermWebQuickLookHost else {
                XCTFail("The text view isn't a Quick Look host")
                return
            }
            let coord = host.webQuickLookCoord(for: NSPoint(x: margin + offset, y: textView.lineHeight * 0.5),
                                               allowRightMarginOverflow: false)
            XCTAssertEqual(coord.x, geometry.column(forX: offset, nextNeighborFraction: 0))
            XCTAssertNotNil(host.webQuickLookColumnGeometry(forLine: 0))
        }
    }

    // A drop reports the same cell a click at the same point would.
    func testKittyDropUsesTheSameCellAsAClick() throws {
        try withNaturalWidth(true) {
            let (session, textView) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            guard let geometry = textView.columnGeometry(forLine: 0),
                  let offset = disagreeingOffset(geometry, charWidth: textView.charWidth),
                  let dataSource = textView.dataSource else {
                XCTFail("No layout to test with")
                return
            }
            let liveTop = CGFloat(dataSource.numberOfLines() - dataSource.height()) * textView.lineHeight
            let point = NSPoint(x: margin + offset, y: liveTop + textView.lineHeight * 0.5)
            // Neither method is visible to Swift, so call them directly.
            let dropSelector = NSSelectorFromString("kittyDnDCoord:pixel:forLocationInView:")
            XCTAssertTrue(textView.responds(to: dropSelector))
            typealias DropCoord = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<VT100GridCoord>, UnsafeMutablePointer<NSPoint>, NSPoint) -> Void
            let dropCoord = unsafeBitCast(textView.method(for: dropSelector), to: DropCoord.self)
            var coord = VT100GridCoord()
            var pixel = NSPoint.zero
            dropCoord(textView, dropSelector, &coord, &pixel, point)
            XCTAssertEqual(coord.x, geometry.column(forX: offset, nextNeighborFraction: 0))
            XCTAssertEqual(coord.y, 0)
            // The pixel position is still the pointer's, relative to the grid.
            XCTAssertEqual(pixel.x, offset, accuracy: 0.001)
        }
    }

    func testFrameForCoordFollowsTheLayout() throws {
        try withNaturalWidth(true) {
            let (session, textView) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            guard let geometry = textView.columnGeometry(forLine: 0) else {
                XCTFail("No layout for the row")
                return
            }
            for c in Int32(0)..<geometry.width {
                let frame = textView.frame(for: VT100GridCoordMake(c, 0))
                XCTAssertEqual(frame.minX, floor(margin + geometry.x(forColumn: c)), accuracy: 0.001)
                XCTAssertEqual(frame.width, geometry.x(forColumn: c + 1) - geometry.x(forColumn: c), accuracy: 0.001)
            }
        }
    }

    // After the screen narrows and before the next draw, the row is shorter than the width the
    // layout was made for, so there's none.
    func testNoLayoutAfterTheScreenNarrowsUntilItIsDrawnAgain() throws {
        try withNaturalWidth(true) {
            let (session, textView) = try makeTextView()
            defer { withExtendedLifetime(session) {} }
            XCTAssertNotNil(textView.columnGeometry(forLine: 0))
            session.setSize(VT100GridSizeMake(12, 2))
            XCTAssertEqual(textView.dataSource?.width(), 12)
            XCTAssertNil(textView.columnGeometry(forLine: 0))
            // Configuring the helper again, as drawing does, brings it back.
            _ = textView.drawingHelper
            XCTAssertNotNil(textView.columnGeometry(forLine: 0))
        }
    }

    // A drop below the grid lands on the last row, and takes its column from that row, not from
    // the top row's layout.
    func testDropBelowTheGridUsesTheLastRow() throws {
        try withNaturalWidth(true) {
            let (session, textView) = try makeTextView(text: word + "\r\nabcdefghijklmnopqrs")
            defer { withExtendedLifetime(session) {} }
            guard let dataSource = textView.dataSource,
                  let geometry = textView.columnGeometry(forLine: dataSource.numberOfLines() - 2),
                  let offset = disagreeingOffset(geometry, charWidth: textView.charWidth) else {
                XCTFail("No layout to test with")
                return
            }
            XCTAssertNil(textView.columnGeometry(forLine: dataSource.numberOfLines() - 1))
            // Past the last line there's no row, so no layout.
            XCTAssertNil(textView.columnGeometry(forLine: dataSource.numberOfLines()))
            let liveTop = CGFloat(dataSource.numberOfLines() - dataSource.height()) * textView.lineHeight
            let point = NSPoint(x: margin + offset,
                                y: liveTop + (CGFloat(dataSource.height()) + 0.5) * textView.lineHeight)
            let dropSelector = NSSelectorFromString("kittyDnDCoord:pixel:forLocationInView:")
            XCTAssertTrue(textView.responds(to: dropSelector))
            typealias DropCoord = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<VT100GridCoord>, UnsafeMutablePointer<NSPoint>, NSPoint) -> Void
            let dropCoord = unsafeBitCast(textView.method(for: dropSelector), to: DropCoord.self)
            var coord = VT100GridCoord()
            var pixel = NSPoint.zero
            dropCoord(textView, dropSelector, &coord, &pixel, point)
            XCTAssertEqual(coord.y, dataSource.height() - 1)
            XCTAssertEqual(coord.x, Int32(offset / textView.charWidth))
        }
    }
}
