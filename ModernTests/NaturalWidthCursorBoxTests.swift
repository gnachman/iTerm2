//
//  NaturalWidthCursorBoxTests.swift
//  ModernTests
//
//  On a row with a natural-width geometry, both renderers draw the cursor over what's drawn in its
//  columns, and the GPU renderer recolors text under a box cursor by how much of each column the
//  box covers.
//

import XCTest
@testable import iTerm2SharedARC

final class NaturalWidthCursorBoxTests: XCTestCase {
    private let cellWidth: CGFloat = 7.5

    // A cursor at `column` of a row of three letters followed by blanks, with the given edges in
    // cells.
    private func box(column: Int32, count: Int32 = 1, edges: [CGFloat]) -> NaturalWidthCursorBox {
        let width = edges.count - 1
        var line = [screen_char_t](repeating: screen_char_t(), count: width)
        for i in 0..<min(3, width) {
            line[i].code = unichar(UInt8(ascii: "a") + UInt8(i))
        }
        let geometry = ColumnGeometry(edges: edges.map { $0 * cellWidth }, cellWidth: cellWidth)!
        return line.withUnsafeBufferPointer { b in
            NaturalWidthCursorBox(geometry: geometry, column: column, count: count, line: b.baseAddress!, width: Int32(width))
        }
    }

    private func coverage(_ box: NaturalWidthCursorBox, columnOffset: CGFloat = 0, width: Int32 = 4) -> [(Int32, CGFloat)] {
        var result = [(Int32, CGFloat)]()
        box.enumerateCoverage(columnOffset: columnOffset, width: width, maxColumns: 3) { x, c in
            result.append((x, c))
        }
        return result
    }

    // The box is drawn where its column is, as wide as the column.
    func testBoxFollowsItsColumn() {
        let b = box(column: 1, edges: [0, 0.75, 1.5, 3, 4])
        XCTAssertEqual(b.left, 0.75 * cellWidth, accuracy: 0.001)
        XCTAssertEqual(b.columnShift, -0.25 * cellWidth, accuracy: 0.001)
        XCTAssertEqual(b.widthInCells, 0.75, accuracy: 0.001)
        let c = coverage(b)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c.first?.0, 1)
        XCTAssertEqual(c.first?.1 ?? 0, 1, accuracy: 0.001)
    }

    func testDoubleWidthBoxCoversBothColumns() {
        let b = box(column: 0, count: 2, edges: [0, 1, 2, 3])
        XCTAssertEqual(b.widthInCells, 2, accuracy: 0.001)
        XCTAssertEqual(coverage(b, width: 3).map(\.0), [0, 1])
    }

    // Mid-slide, the box covers parts of neighboring columns in proportion to their widths.
    func testSlidingBoxCoverageUsesColumnWidths() {
        let b = box(column: 1, edges: [0, 0.75, 1.5, 3, 4])
        // Half a cell left of column 1; the box is 0.75 cells wide, so it spans 0.25 to 1.0.
        let c = coverage(b, columnOffset: -0.5)
        XCTAssertEqual(c.map(\.0), [0, 1])
        XCTAssertEqual(c[0].1, 0.5 / 0.75, accuracy: 0.001)
        XCTAssertEqual(c[1].1, 0.25 / 0.75, accuracy: 0.001)
    }

    // The text renderer can recolor only so many columns. A cell-wide box on narrowed blank
    // columns covers four of them here.
    func testCoverageStopsAtMaximumColumns() {
        let b = box(column: 3, edges: [0, 1, 2, 3, 3.2, 3.4, 3.6, 7, 8])
        var visited = [Int32]()
        b.enumerateCoverage(columnOffset: 0, width: 8, maxColumns: 3) { x, _ in visited.append(x) }
        XCTAssertEqual(visited, [3, 4, 5])
    }

    // A blank column narrowed by the word before it still gets a cell-wide box.
    func testBoxOnNarrowedBlankIsACellWide() {
        let b = box(column: 3, edges: [0, 1, 2, 3.8, 4, 5, 6])
        XCTAssertEqual(b.columnShift, 0.8 * cellWidth, accuracy: 0.001)
        XCTAssertEqual(b.widthInCells, 1, accuracy: 0.001)
    }

    // A column with no width still gets a visible box, which reaches back over what's before it.
    // (NaturalWidthLayoutTests covers the blank cell after a wide word.)
    func testBoxOnColumnWithNoWidthIsVisible() {
        let b = box(column: 2, edges: [0, 1, 3, 3, 4, 5])
        XCTAssertEqual(b.right, 3 * cellWidth, accuracy: 0.001)
        XCTAssertEqual(b.widthInCells, NaturalWidthLayout.minimumCursorFraction, accuracy: 0.001)
    }

    // A cursor of fixed size, like a vertical bar, goes at the column itself, not where a box too
    // narrow to see was moved to.
    func testColumnLeftIgnoresMinimumWidth() {
        let b = box(column: 2, edges: [0, 1, 3, 3, 4, 5])
        XCTAssertEqual(b.columnLeft, 3 * cellWidth, accuracy: 0.001)
        XCTAssertEqual(b.columnLeftShift, cellWidth, accuracy: 0.001)
        XCTAssertLessThan(b.left, b.columnLeft)
        XCTAssertTrue(b.extendsLeftOfColumn)
    }

    func testOrdinaryBoxDoesNotExtendLeftOfColumn() {
        let b = box(column: 1, edges: [0, 0.75, 1.5, 3, 4])
        XCTAssertEqual(b.columnLeft, b.left, accuracy: 0.001)
        XCTAssertFalse(b.extendsLeftOfColumn)
    }
}
