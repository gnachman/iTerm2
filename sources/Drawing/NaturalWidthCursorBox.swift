//
//  NaturalWidthCursorBox.swift
//  iTerm2
//
//  Where a cursor is drawn on a row with a natural-width column geometry. Normally a cursor covers
//  its cell or cells. On such a row it covers what's drawn in its columns instead, so it sits on
//  its letter. Both renderers use this, so they put the cursor in the same place.
//

import Foundation

@objc(iTermNaturalWidthCursorBox)
final class NaturalWidthCursorBox: NSObject {
    private let geometry: ColumnGeometry
    private let column: Int32
    // The box's edges in points, relative to the row's first column. A box too narrow to see
    // reaches left of its column (see NaturalWidthLayout.cursorEdges), so these are for box and
    // underline cursors.
    @objc let left: CGFloat
    @objc let right: CGFloat
    // Where the column itself starts, in points. A cursor of fixed size, like a vertical bar,
    // goes here.
    @objc let columnLeft: CGFloat

    // A cursor on `count` columns (2 for a double-width character) starting at `column`. `line`
    // is the row's cells, `width` of them.
    @objc init(geometry: ColumnGeometry,
               column: Int32,
               count: Int32,
               line: UnsafePointer<screen_char_t>,
               width: Int32) {
        self.geometry = geometry
        self.column = column
        columnLeft = geometry.x(forColumn: column)
        (left, right) = NaturalWidthLayout.cursorEdges(column: column,
                                                       count: count,
                                                       line: line,
                                                       width: width,
                                                       geometry: geometry,
                                                       cellWidth: geometry.cellWidth)
    }

    // How far the box is from where an ordinary cursor would be, in points.
    @objc var columnShift: CGFloat {
        return left - CGFloat(column) * geometry.cellWidth
    }

    // How far the column is from where an ordinary cursor would be, in points.
    @objc var columnLeftShift: CGFloat {
        return columnLeft - CGFloat(column) * geometry.cellWidth
    }

    // Whether the box reaches left of its column, over what's drawn before it.
    @objc var extendsLeftOfColumn: Bool {
        return left < columnLeft
    }

    // The box's width in cells, which may be fractional.
    @objc var widthInCells: CGFloat {
        return (right - left) / geometry.cellWidth
    }

    // Calls `block` for each column in [0, width) that the box overlaps after moving it
    // `columnOffset` cells (as a smooth slide does), with the fraction of the column it covers,
    // in (0, 1]. Columns are visited left to right and contiguously, at most `maxColumns` of them.
    @objc(enumerateCoverageWithColumnOffset:width:maxColumns:block:)
    func enumerateCoverage(columnOffset: CGFloat,
                           width: Int32,
                           maxColumns: Int32,
                           block: (Int32, CGFloat) -> Void) {
        let boxLeft = left + columnOffset * geometry.cellWidth
        let boxRight = boxLeft + (right - left)
        var x = max(0, geometry.column(forX: boxLeft, nextNeighborFraction: 0))
        var visited: Int32 = 0
        while x < width && visited < maxColumns {
            let columnLeft = geometry.x(forColumn: x)
            if columnLeft >= boxRight {
                break
            }
            let columnWidth = geometry.x(forColumn: x + 1) - columnLeft
            // A column with no width inside the box is entirely covered.
            let coverage = columnWidth > 0 ?
                min(1, max(0, min(boxRight, columnLeft + columnWidth) - max(boxLeft, columnLeft)) / columnWidth) : 1
            if coverage > 0.001 {
                block(x, coverage)
                visited += 1
            } else if visited > 0 {
                break
            }
            x += 1
        }
    }
}
