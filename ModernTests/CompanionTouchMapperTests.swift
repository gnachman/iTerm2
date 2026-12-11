//
//  CompanionTouchMapperTests.swift
//  iTerm2 ModernTests
//
//  The touch->cell transform must invert the live view's aspect-fit letterboxing
//  exactly, so a tap lands on the cell the user sees.
//

import XCTest
import CoreGraphics
@testable import iTerm2SharedARC

final class CompanionTouchMapperTests: XCTestCase {
    // 80x25 grid, 10x20 px cells, no margins => 800x500 image.
    private func mapper(liveTop: Int64 = 0) -> CompanionTouchMapper {
        CompanionTouchMapper(imageSize: CGSize(width: 800, height: 500),
                             cellGeometry: CompanionCellGeometry(cellWidth: 10, cellHeight: 20,
                                                                 leftMargin: 0, topMargin: 0),
                             columns: 80, rows: 25, liveTop: liveTop)
    }

    func testExactFitMapsDirectly() {
        // View == image size: pixel 25,40 -> column 2, row 2.
        let p = mapper().selectionPoint(viewPoint: CGPoint(x: 25, y: 40),
                                        viewSize: CGSize(width: 800, height: 500))
        XCTAssertEqual(p.column, 2)
        XCTAssertEqual(p.absLine, 2)
    }

    func testLiveTopOffsetsAbsoluteLine() {
        let p = mapper(liveTop: 1000).selectionPoint(viewPoint: CGPoint(x: 5, y: 60),
                                                     viewSize: CGSize(width: 800, height: 500))
        XCTAssertEqual(p.column, 0)
        XCTAssertEqual(p.absLine, 1003)  // row 3 + liveTop 1000
    }

    func testHorizontalLetterboxIsUndone() {
        // Image 800x500 (1.6) shown in a 1600x500 view: scale=1, centered with
        // 400px bars on each side. A tap 400px from the left edge is image x=0.
        let p = mapper().selectionPoint(viewPoint: CGPoint(x: 400, y: 0),
                                        viewSize: CGSize(width: 1600, height: 500))
        XCTAssertEqual(p.column, 0)
        XCTAssertEqual(p.absLine, 0)
        // 400 + 255 px from the left -> image x=255 -> column 25.
        let q = mapper().selectionPoint(viewPoint: CGPoint(x: 655, y: 0),
                                        viewSize: CGSize(width: 1600, height: 500))
        XCTAssertEqual(q.column, 25)
    }

    func testScaledViewMapsByRatio() {
        // View is half size (400x250): scale 0.5, no letterbox. Tap at 50,100 ->
        // image 100,200 -> column 10, row 10.
        let p = mapper().selectionPoint(viewPoint: CGPoint(x: 50, y: 100),
                                        viewSize: CGSize(width: 400, height: 250))
        XCTAssertEqual(p.column, 10)
        XCTAssertEqual(p.absLine, 10)
    }

    func testClampsOutOfBounds() {
        let m = mapper()
        let past = m.selectionPoint(viewPoint: CGPoint(x: 100_000, y: 100_000),
                                    viewSize: CGSize(width: 800, height: 500))
        XCTAssertEqual(past.column, 79)
        XCTAssertEqual(past.absLine, 24)
        let before = m.selectionPoint(viewPoint: CGPoint(x: -50, y: -50),
                                      viewSize: CGSize(width: 800, height: 500))
        XCTAssertEqual(before.column, 0)
        XCTAssertEqual(before.absLine, 0)
    }

    func testViewPointInvertsSelectionPoint() {
        // The top-left corner of the cell a touch maps to should map back near the
        // touch (within the cell). Use the scaled-view case.
        let m = mapper(liveTop: 1000)
        let viewSize = CGSize(width: 400, height: 250)  // scale 0.5
        let touch = CGPoint(x: 50, y: 100)
        let p = m.selectionPoint(viewPoint: touch, viewSize: viewSize)
        // top-left corner of that cell:
        let corner = m.viewPoint(column: p.column, absLine: p.absLine,
                                 rightEdge: false, bottomEdge: false, viewSize: viewSize)
        let unwrapped = try? XCTUnwrap(corner)
        XCTAssertNotNil(unwrapped)
        if let c = unwrapped {
            // cell is 10x20 px * 0.5 scale = 5x10 view px; corner within one cell.
            XCTAssertLessThanOrEqual(abs(c.x - touch.x), 5)
            XCTAssertLessThanOrEqual(abs(c.y - touch.y), 10)
            XCTAssertLessThanOrEqual(c.x, touch.x)  // top-left is up-and-left of the touch
            XCTAssertLessThanOrEqual(c.y, touch.y)
        }
    }

    func testImagePointIsContinuousAndUnclamped() {
        let m = mapper()
        // Half-size view (scale 0.5): view 33,44 -> image 66,88 (no quantization).
        let p = m.imagePoint(viewPoint: CGPoint(x: 33, y: 44),
                             viewSize: CGSize(width: 400, height: 250))
        XCTAssertEqual(p?.x ?? -1, 66, accuracy: 0.001)
        XCTAssertEqual(p?.y ?? -1, 88, accuracy: 0.001)
        // Past the right edge: not clamped (the magnifier handles edges itself).
        let past = m.imagePoint(viewPoint: CGPoint(x: 1600, y: 0),
                                viewSize: CGSize(width: 1600, height: 500))
        XCTAssertGreaterThan(past?.x ?? 0, 800)
    }

    func testContentRectExcludesLetterbox() {
        // 800x500 image in a 1600x500 view: scale 1, centered -> 400px side bars.
        let rect = mapper().contentRect(viewSize: CGSize(width: 1600, height: 500))
        XCTAssertEqual(rect, CGRect(x: 400, y: 0, width: 800, height: 500))
        // Same image in a 800x900 view: top/bottom bars of 200.
        let tall = mapper().contentRect(viewSize: CGSize(width: 800, height: 900))
        XCTAssertEqual(tall, CGRect(x: 0, y: 200, width: 800, height: 500))
    }

    func testCellCenterImagePoint() {
        // 10x20 cells, no margin: cell (2, row 2 with liveTop 0) center = (25, 50).
        let center = mapper().cellCenterImagePoint(column: 2, absLine: 2)
        XCTAssertEqual(center.x, 25, accuracy: 0.001)
        XCTAssertEqual(center.y, 50, accuracy: 0.001)
        // liveTop offsets the row.
        let scrolled = mapper(liveTop: 1000).cellCenterImagePoint(column: 0, absLine: 1003)
        XCTAssertEqual(scrolled.y, 70, accuracy: 0.001)  // row 3 -> (3+0.5)*20
    }

    func testEndHandleSitsRightAndBelow() {
        let m = mapper()
        let viewSize = CGSize(width: 800, height: 500)  // exact fit
        let topLeft = m.viewPoint(column: 3, absLine: 2, rightEdge: false, bottomEdge: false, viewSize: viewSize)
        let bottomRight = m.viewPoint(column: 3, absLine: 2, rightEdge: true, bottomEdge: true, viewSize: viewSize)
        XCTAssertEqual(topLeft, CGPoint(x: 30, y: 40))            // 3*10, 2*20
        XCTAssertEqual(bottomRight, CGPoint(x: 40, y: 60))        // +cellW, +cellH
    }

    func testDegenerateGeometryReturnsOrigin() {
        let m = CompanionTouchMapper(imageSize: .zero,
                                     cellGeometry: CompanionCellGeometry(cellWidth: 0, cellHeight: 0,
                                                                         leftMargin: 0, topMargin: 0),
                                     columns: 0, rows: 0, liveTop: 77)
        let p = m.selectionPoint(viewPoint: CGPoint(x: 10, y: 10),
                                 viewSize: CGSize(width: 100, height: 100))
        XCTAssertEqual(p.column, 0)
        XCTAssertEqual(p.absLine, 77)
    }

    // A browser stream has no cell geometry; taps map straight to image pixels.
    func testStaticImagePointUndoesLetterboxWithoutGeometry() {
        // A 1000x500 image in a 400x400 view is scaled by 0.4 to 400x200 and
        // centered vertically (100 points of bar above and below).
        let imageSize = CGSize(width: 1000, height: 500)
        let viewSize = CGSize(width: 400, height: 400)
        let point = CompanionTouchMapper.imagePoint(viewPoint: CGPoint(x: 200, y: 150),
                                                    viewSize: viewSize,
                                                    imageSize: imageSize)
        XCTAssertEqual(point, CGPoint(x: 500, y: 125))
        XCTAssertEqual(CompanionTouchMapper.imagePixelsPerViewPoint(viewSize: viewSize, imageSize: imageSize), 2.5)
        XCTAssertNil(CompanionTouchMapper.imagePoint(viewPoint: .zero, viewSize: viewSize, imageSize: .zero))
    }

    // MARK: - Rows whose columns are not one cell each

    // Four columns: 0.6, 0.6, 1.8 and 1 cell wide.
    private let edges: [Double] = [0, 0.6, 1.2, 3, 4]

    func testRowWithoutLayoutIsOneCellPerColumn() {
        let columns = CompanionRowColumns(edges: nil)
        XCTAssertEqual(columns.x(ofColumn: 3), 3)
        XCTAssertEqual(columns.column(at: 2.9), 2)
        XCTAssertEqual(columns.column(at: -0.5), -1)
        XCTAssertEqual(columns.nearestBoundary(to: 2.4), 2)
        XCTAssertEqual(columns.nearestBoundary(to: 2.6), 3)
    }

    func testRowLayoutPlacesColumnsAtItsEdges() {
        let columns = CompanionRowColumns(edges: edges)
        XCTAssertEqual(columns.x(ofColumn: 2), 1.2)
        XCTAssertEqual(columns.x(ofColumn: 4), 4)
        XCTAssertEqual(columns.x(ofColumn: 6), 6, "columns past the layout continue one cell each")
        XCTAssertEqual(columns.x(ofColumn: -1), -1)
        XCTAssertEqual(columns.column(at: 0.7), 1)
        XCTAssertEqual(columns.column(at: 2.9), 2, "the wide column holds positions to its right edge")
        XCTAssertEqual(columns.column(at: 3.5), 3)
        XCTAssertEqual(columns.column(at: 5.2), 5)
        XCTAssertEqual(columns.column(at: -0.5), -1)
        XCTAssertEqual(columns.nearestBoundary(to: 1.0), 2, "1.0 is nearer column 2's left edge, 1.2")
        XCTAssertEqual(columns.nearestBoundary(to: 0.8), 1)
        XCTAssertEqual(columns.nearestBoundary(to: 2.4), 3)
    }

    func testZeroWidthColumnHoldsNoPosition() {
        let columns = CompanionRowColumns(edges: [0, 1, 1, 2])
        XCTAssertEqual(columns.column(at: 1.0), 2)
        XCTAssertEqual(columns.column(at: 0.99), 0)
    }

    func testUnusableLayoutIsIgnored() {
        XCTAssertEqual(CompanionRowColumns(edges: [0, 2, 1, 3]).x(ofColumn: 2), 2, "decreasing edges")
        XCTAssertEqual(CompanionRowColumns(edges: [0]).x(ofColumn: 2), 2, "too few edges")
        XCTAssertEqual(CompanionRowColumns(edges: [0, .nan, 2]).x(ofColumn: 1), 1, "not finite")
    }

    // The mapper follows a line's layout for taps, handles and the magnifier, and leaves other
    // lines one cell per column.
    func testTouchMapperFollowsRowLayout() {
        var m = mapper(liveTop: 100)
        m.rowEdges = { [edges] absLine in absLine == 101 ? edges : nil }
        let size = CGSize(width: 800, height: 500)
        // Row 1 (absLine 101), x = 2.9 cells: the wide column 2.
        XCTAssertEqual(m.selectionPoint(viewPoint: CGPoint(x: 29, y: 25), viewSize: size).column, 2)
        // x = 1.3 cells is column 2 on row 1, whose column 1 ends at 1.2, but column 1 on row 0,
        // which has no layout.
        XCTAssertEqual(m.selectionPoint(viewPoint: CGPoint(x: 13, y: 25), viewSize: size).column, 2)
        XCTAssertEqual(m.selectionPoint(viewPoint: CGPoint(x: 13, y: 5), viewSize: size).column, 1)
        XCTAssertEqual(m.viewPoint(column: 2, absLine: 101, rightEdge: true, bottomEdge: false,
                                   viewSize: size)?.x, 30)
        XCTAssertEqual(m.viewPoint(column: 2, absLine: 100, rightEdge: true, bottomEdge: false,
                                   viewSize: size)?.x, 30)
        XCTAssertEqual(m.viewPoint(column: 1, absLine: 101, rightEdge: true, bottomEdge: false,
                                   viewSize: size)?.x, 12)
        XCTAssertEqual(m.cellCenterImagePoint(column: 2, absLine: 101).x, 21, accuracy: 0.001)
    }
}
