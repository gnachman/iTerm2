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
    // The x position of each column's left edge, relative to the row's first column, as 32-bit
    // floats. There are width + 1 edges; the last is the right edge of the last column. Float is
    // ample: it resolves well under a thousandth of a point across any row. The GPU renderer reads
    // this buffer directly, scaling it to pixels, so it's stored once in the form it wants.
    @objc let edgeData: NSData
    private let edges: UnsafePointer<Float>
    private let edgeCount: Int
    // The width of an ordinary column, in the same units as the edges.
    @objc let cellWidth: CGFloat

    @objc var width: Int32 { Int32(edgeCount - 1) }

    // The edges in cells rather than points, rounded to a thousandth of a cell, for sending a
    // row's layout to iTerm2 Buddy.
    var edgesInCells: [Double] {
        return (0..<edgeCount).map { (Double(edges[$0]) / Double(cellWidth) * 1000).rounded() / 1000 }
    }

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
        var floats = edges.map { Float($0) }
        // Exactly the grid's right edge, so columns past the table continue on the grid.
        floats[floats.count - 1] = Float(expectedEnd)
        for i in 1..<floats.count where floats[i] < floats[i - 1] {
            DLog("Reject geometry: edge \(i) at \(edges[i]) is left of edge \(i - 1) at \(edges[i - 1])")
            return nil
        }
        let data = floats.withUnsafeBufferPointer { NSData(bytes: $0.baseAddress!, length: $0.count * MemoryLayout<Float>.stride) }
        // An immutable NSData's bytes don't move for its lifetime, which is this object's.
        self.edgeData = data
        self.edges = data.bytes.assumingMemoryBound(to: Float.self)
        self.edgeCount = floats.count
        self.cellWidth = cellWidth
    }

    private func edge(_ i: Int) -> CGFloat {
        return CGFloat(edges[i])
    }

    override var description: String {
        let values = (0..<edgeCount).map { edges[$0] }
        return "<iTermColumnGeometry: \(it_addressString) width=\(width) edges=\(values)>"
    }

    // The x position of a column's left edge. Columns past either end continue at one cell each,
    // so a cursor just past the last column has a position.
    @objc(xForColumn:)
    func x(forColumn column: Int32) -> CGFloat {
        let c = Int(column)
        if c < 0 {
            return CGFloat(c) * cellWidth
        }
        let last = edgeCount - 1
        if c > last {
            return edge(last) + CGFloat(c - last) * cellWidth
        }
        return edge(c)
    }

    // The column drawn at x. A position in the right `nextNeighborFraction` of a column's width
    // belongs to the next column, matching how a click near a character's right edge selects
    // from after it.
    @objc(columnForX:nextNeighborFraction:)
    func column(forX x: CGFloat, nextNeighborFraction fraction: CGFloat) -> Int32 {
        let last = edgeCount - 1
        if x < 0 || x >= edge(last) {
            // Outside the table every column is one cell wide.
            let base = x < 0 ? 0 : edge(last)
            let offset = x < 0 ? 0 : last
            return Self.truncatedColumn(CGFloat(offset) + (x - base + cellWidth * fraction) / cellWidth)
        }
        // The last column whose left edge is at or before x. Zero-width columns are skipped,
        // because the binary search finds the last of several equal edges.
        var lo = 0
        var hi = last - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if edge(mid) <= x {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        let columnWidth = edge(lo + 1) - edge(lo)
        if x >= edge(lo + 1) - columnWidth * fraction {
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
            return truncatedColumn((x + cellWidth * fraction) / cellWidth)
        }
        return geometry.column(forX: x, nextNeighborFraction: fraction)
    }

    // Truncates toward zero, as converting to an int in C does, but gives 0 for a value that isn't
    // finite (as when the cell width is still 0) and clamps one too big for an Int32 rather than
    // trapping.
    private static func truncatedColumn(_ value: CGFloat) -> Int32 {
        guard value.isFinite else {
            return 0
        }
        return Int32(max(CGFloat(Int32.min), min(CGFloat(Int32.max), value.rounded(.towardZero))))
    }
}
