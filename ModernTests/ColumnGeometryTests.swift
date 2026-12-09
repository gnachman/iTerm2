//
//  ColumnGeometryTests.swift
//  ModernTests
//
//  A row's column geometry maps columns to x positions and back. With no geometry the
//  conversions must be exactly the ordinary grid arithmetic, so rows that don't use one
//  are unaffected.
//

import XCTest
@testable import iTerm2SharedARC

final class ColumnGeometryTests: XCTestCase {
    private let cellWidth: CGFloat = 7.5

    private func uniform(_ width: Int) -> ColumnGeometry {
        return ColumnGeometry(edges: (0...width).map { CGFloat($0) * cellWidth }, cellWidth: cellWidth)!
    }

    // पूरब: three columns drawn 0.93, 0.67 and 0.94 cells wide, with the word's spare room
    // given to its last column, followed by two ordinary columns.
    private func packed() -> ColumnGeometry {
        let w = cellWidth
        return ColumnGeometry(edges: [0, 0.93 * w, 1.60 * w, 3 * w, 4 * w, 5 * w], cellWidth: w)!
    }

    // MARK: - Without a geometry

    func testNilGeometryIsOrdinaryArithmetic() {
        for c: Int32 in [-2, 0, 1, 5, 80, 81] {
            XCTAssertEqual(ColumnGeometry.x(forColumn: c, geometry: nil, cellWidth: cellWidth),
                           CGFloat(c) * cellWidth)
            XCTAssertEqual(ColumnGeometry.width(ofColumns: c, count: 3, geometry: nil, cellWidth: cellWidth),
                           3 * cellWidth)
        }
        for x in stride(from: CGFloat(-10), through: 100, by: 0.37) {
            for fraction: CGFloat in [0, 0.25, 0.5] {
                XCTAssertEqual(ColumnGeometry.column(forX: x, geometry: nil, cellWidth: cellWidth, nextNeighborFraction: fraction),
                               Int32((x + cellWidth * fraction) / cellWidth))
            }
        }
    }

    // A geometry whose columns are all one cell wide gives the same answers as no geometry.
    func testUniformGeometryMatchesNil() {
        let geometry = uniform(10)
        for c: Int32 in -2...13 {
            XCTAssertEqual(ColumnGeometry.x(forColumn: c, geometry: geometry, cellWidth: cellWidth),
                           ColumnGeometry.x(forColumn: c, geometry: nil, cellWidth: cellWidth), "column \(c)")
        }
        for x in stride(from: CGFloat(-10), through: 100, by: 0.37) {
            for fraction: CGFloat in [0, 0.25, 0.5] {
                XCTAssertEqual(ColumnGeometry.column(forX: x, geometry: geometry, cellWidth: cellWidth, nextNeighborFraction: fraction),
                               ColumnGeometry.column(forX: x, geometry: nil, cellWidth: cellWidth, nextNeighborFraction: fraction),
                               "x \(x) fraction \(fraction)")
            }
        }
    }

    // MARK: - With a geometry

    func testColumnEdges() {
        let geometry = packed()
        XCTAssertEqual(geometry.width, 5)
        XCTAssertEqual(geometry.x(forColumn: 0), 0)
        XCTAssertEqual(geometry.x(forColumn: 1), 0.93 * cellWidth, accuracy: 1e-4)
        XCTAssertEqual(geometry.x(forColumn: 2), 1.60 * cellWidth, accuracy: 1e-4)
        XCTAssertEqual(geometry.x(forColumn: 3), 3 * cellWidth, "the next word starts at its own cell")
        XCTAssertEqual(ColumnGeometry.width(ofColumns: 2, count: 1, geometry: geometry, cellWidth: cellWidth),
                       1.40 * cellWidth, accuracy: 1e-4, "the last column of the word gets its spare room")
    }

    func testColumnsPastTheEndsAreOneCellWide() {
        let geometry = packed()
        XCTAssertEqual(geometry.x(forColumn: 6), 6 * cellWidth)
        XCTAssertEqual(geometry.x(forColumn: -1), -cellWidth)
        XCTAssertEqual(geometry.column(forX: 5.5 * cellWidth, nextNeighborFraction: 0), 5)
        XCTAssertEqual(geometry.column(forX: -0.5 * cellWidth, nextNeighborFraction: 0), 0,
                       "truncated toward zero, like the ordinary arithmetic")
    }

    // The mouse over a glyph finds that glyph's column, not the column at x / cellWidth.
    func testColumnForX() {
        let geometry = packed()
        let w = cellWidth
        XCTAssertEqual(geometry.column(forX: 0.5 * w, nextNeighborFraction: 0), 0)
        XCTAssertEqual(geometry.column(forX: 1.2 * w, nextNeighborFraction: 0), 1,
                       "x / cellWidth would say column 1 too")
        XCTAssertEqual(geometry.column(forX: 1.8 * w, nextNeighborFraction: 0), 2,
                       "ब is drawn here; x / cellWidth would say column 1")
        XCTAssertEqual(geometry.column(forX: 2.9 * w, nextNeighborFraction: 0), 2, "the spare room belongs to ब")
        XCTAssertEqual(geometry.column(forX: 3.0 * w, nextNeighborFraction: 0), 3)
    }

    // The next-neighbor fraction is a share of the column's own width.
    func testNextNeighborFractionIsRelativeToTheColumn() {
        let geometry = packed()
        let w = cellWidth
        // र spans 0.93w to 1.60w, so its right quarter starts at 1.4325w.
        XCTAssertEqual(geometry.column(forX: 1.42 * w, nextNeighborFraction: 0.25), 1)
        XCTAssertEqual(geometry.column(forX: 1.45 * w, nextNeighborFraction: 0.25), 2)
        // The last column of the table hands off to the first ordinary column.
        XCTAssertEqual(geometry.column(forX: 2.9 * w, nextNeighborFraction: 0.25), 3)
    }

    func testZeroWidthColumnIsNeverHit() {
        let w = cellWidth
        let geometry = ColumnGeometry(edges: [0, 1.5 * w, 1.5 * w, 3 * w], cellWidth: w)!
        XCTAssertEqual(geometry.column(forX: 1.4 * w, nextNeighborFraction: 0), 0)
        XCTAssertEqual(geometry.column(forX: 1.5 * w, nextNeighborFraction: 0), 2)
    }

    // The edges are stored once as 32-bit floats, which the GPU renderer reads directly.
    func testEdgeDataHoldsTheEdgesAsFloats() {
        let data = packed().edgeData as Data
        let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        XCTAssertEqual(floats.count, 6)
        XCTAssertEqual(floats[0], 0)
        XCTAssertEqual(floats[1], Float(0.93 * cellWidth), accuracy: 0.0001)
        XCTAssertEqual(floats[5], Float(5 * cellWidth))
    }

    // MARK: - Validation

    func testInvalidEdgesAreRejected() {
        let w = cellWidth
        XCTAssertNil(ColumnGeometry(edges: [0], cellWidth: w), "no columns")
        XCTAssertNil(ColumnGeometry(edges: [0, w], cellWidth: 0), "no cell width")
        XCTAssertNil(ColumnGeometry(edges: [1, w], cellWidth: w), "doesn't start at 0")
        XCTAssertNil(ColumnGeometry(edges: [0, 1.2 * w, 2.5 * w], cellWidth: w), "doesn't end at the row's width")
        XCTAssertNil(ColumnGeometry(edges: [0, 1.5 * w, 1.2 * w, 3 * w], cellWidth: w), "an edge moves left")
        XCTAssertNotNil(ColumnGeometry(edges: [0, 1.5 * w, 1.5 * w, 3 * w], cellWidth: w), "a zero-width column is allowed")
    }
}
