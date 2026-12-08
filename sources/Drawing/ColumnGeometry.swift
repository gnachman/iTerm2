//
//  ColumnGeometry.swift
//  iTerm2
//
//  Where each column of one row is drawn, for rows whose columns are not all one cell wide.
//
//  Normally column c is drawn at x = c * cellWidth. A row that lays complex-script words out at
//  their natural width draws some columns narrower or wider than a cell, so it carries a table of
//  column edges instead. Code that converts between a column and an x position goes through the
//  static methods here, which take an optional geometry: nil means the ordinary arithmetic, so a
//  row without a geometry behaves exactly as before.
//
//  This is applied after bidi reordering: it maps a visual column to an x position. It does not
//  reorder anything.
//

import Foundation

@objc(iTermColumnGeometry)
final class ColumnGeometry: NSObject {
    // edges[c] is the x position of column c's left edge, relative to the row's first column.
    // There are width + 1 edges; the last is the right edge of the last column.
    private let edges: [CGFloat]
    private let cellWidth: CGFloat

    @objc var width: Int32 { Int32(edges.count - 1) }

    // Returns nil if the edges are not a valid geometry for a row of edges.count - 1 columns
    // of the given cell width: they must start at 0, end at width * cellWidth, and never
    // decrease. A row that would get an invalid geometry is drawn the ordinary way instead.
    @objc init?(edges: [CGFloat], cellWidth: CGFloat) {
        guard edges.count >= 2, cellWidth > 0 else {
            DLog("Reject geometry: \(edges.count) edges, cell width \(cellWidth)")
            return nil
        }
        let expectedEnd = CGFloat(edges.count - 1) * cellWidth
        guard edges[0] == 0, abs(edges[edges.count - 1] - expectedEnd) < 0.001 else {
            DLog("Reject geometry: edges run from \(edges[0]) to \(edges[edges.count - 1]), expected 0 to \(expectedEnd)")
            return nil
        }
        for i in 1..<edges.count where edges[i] < edges[i - 1] {
            DLog("Reject geometry: edge \(i) at \(edges[i]) is left of edge \(i - 1) at \(edges[i - 1])")
            return nil
        }
        self.edges = edges
        self.cellWidth = cellWidth
    }

    override var description: String {
        "<iTermColumnGeometry: \(it_addressString) width=\(width) edges=\(edges)>"
    }

    // The x position of a column's left edge. Columns past either end continue at one cell each,
    // so a cursor just past the last column has a position.
    func x(forColumn column: Int32) -> CGFloat {
        let c = Int(column)
        if c < 0 {
            return CGFloat(c) * cellWidth
        }
        let last = edges.count - 1
        if c > last {
            return edges[last] + CGFloat(c - last) * cellWidth
        }
        return edges[c]
    }

    // The column drawn at x. A position in the right `nextNeighborFraction` of a column's width
    // belongs to the next column, matching how a click near a character's right edge selects
    // from after it.
    func column(forX x: CGFloat, nextNeighborFraction fraction: CGFloat) -> Int32 {
        let last = edges.count - 1
        if x < 0 || x >= edges[last] {
            // Outside the table every column is one cell wide.
            let base = x < 0 ? 0 : edges[last]
            let offset = x < 0 ? 0 : last
            return Int32(offset) + Int32((x - base + cellWidth * fraction) / cellWidth)
        }
        // The last column whose left edge is at or before x. Zero-width columns are skipped,
        // because the binary search finds the last of several equal edges.
        var lo = 0
        var hi = last - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if edges[mid] <= x {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        let columnWidth = edges[lo + 1] - edges[lo]
        if x >= edges[lo + 1] - columnWidth * fraction {
            return Int32(lo + 1)
        }
        return Int32(lo)
    }
}

// Nil-safe conversions. With a nil geometry these are exactly the ordinary grid arithmetic.
extension ColumnGeometry {
    @objc(xForColumn:geometry:cellWidth:)
    static func x(forColumn column: Int32, geometry: ColumnGeometry?, cellWidth: CGFloat) -> CGFloat {
        guard let geometry else {
            return CGFloat(column) * cellWidth
        }
        return geometry.x(forColumn: column)
    }

    // The width of `count` columns starting at `column`.
    @objc(widthOfColumns:count:geometry:cellWidth:)
    static func width(ofColumns column: Int32, count: Int32, geometry: ColumnGeometry?, cellWidth: CGFloat) -> CGFloat {
        guard let geometry else {
            return CGFloat(count) * cellWidth
        }
        return geometry.x(forColumn: column + count) - geometry.x(forColumn: column)
    }

    // The column drawn at x, truncated toward zero like the ordinary (x + cellWidth * fraction) /
    // cellWidth. Callers clamp the result to the grid as before.
    @objc(columnForX:geometry:cellWidth:nextNeighborFraction:)
    static func column(forX x: CGFloat, geometry: ColumnGeometry?, cellWidth: CGFloat, nextNeighborFraction fraction: CGFloat) -> Int32 {
        guard let geometry else {
            return Int32((x + cellWidth * fraction) / cellWidth)
        }
        return geometry.column(forX: x, nextNeighborFraction: fraction)
    }
}
