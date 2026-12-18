//
//  CompanionTouchMapper.swift
//  iTerm2
//
//  Maps a touch in the live video view to an absolute terminal point, so the
//  phone can express a selection the host understands. The view shows the encoded
//  image aspect-fit (letterboxed and centered, never distorted -- see
//  CompanionVideoView's .resizeAspect), so the transform is: undo the letterbox
//  and scale to get an encoded-image pixel, subtract the margin and divide by the
//  cell size to get (column, row), then add liveTop to get the absolute line. A row
//  whose columns are not one cell each (see CompanionRowLayout) maps through its
//  column edges instead.
//
//  Pure and UI-free (operates on CGPoint/CGSize) so it is unit-tested directly;
//  the phone supplies the current view size and touch location.
//

import CoreGraphics
import Foundation

/// Converts between columns and horizontal positions on one row. Positions are in cells from the
/// grid's left edge; multiply by the cell width for pixels or points. A row without a layout puts
/// column c at c. A row with one (see CompanionRowLayout) puts its columns at its edges, and
/// columns past either end of them continue one cell each.
struct CompanionRowColumns {
    private let edges: [Double]?

    /// `edges` is a CompanionRowLayout's, or nil. Edges that are not a usable layout (fewer than
    /// two, not finite, or decreasing) are ignored, so the row is treated as one cell per column.
    init(edges: [Double]?) {
        guard let edges, edges.count >= 2,
              edges.allSatisfy({ $0.isFinite }),
              zip(edges, edges.dropFirst()).allSatisfy({ $0 <= $1 }) else {
            self.edges = nil
            return
        }
        self.edges = edges
    }

    /// The left edge of `column`.
    func x(ofColumn column: Int) -> Double {
        guard let edges else {
            return Double(column)
        }
        let last = edges.count - 1
        if column < 0 {
            return edges[0] + Double(column)
        }
        if column > last {
            return edges[last] + Double(column - last)
        }
        return edges[column]
    }

    /// The column whose span holds `x`. Inside the layout a column of zero width is never
    /// returned, since it holds no position.
    func column(at x: Double) -> Int {
        guard let edges else {
            return Self.floorColumn(x)
        }
        let last = edges.count - 1
        if x < edges[0] {
            return Self.floorColumn(x - edges[0])
        }
        if x >= edges[last] {
            return last + Self.floorColumn(x - edges[last])
        }
        // The last column whose left edge is at or before x.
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
        return lo
    }

    /// The boundary between columns nearest `x`, as the column it is the left edge of.
    func nearestBoundary(to x: Double) -> Int {
        let column = column(at: x)
        return x - self.x(ofColumn: column) <= self.x(ofColumn: column + 1) - x ? column : column + 1
    }

    private static func floorColumn(_ x: Double) -> Int {
        // Clamped so a wild position can't trap converting to Int.
        return Int(min(max(x.rounded(.down), -1_000_000), 1_000_000))
    }
}

struct CompanionTouchMapper {
    /// Encoded frame dimensions (the units of cellGeometry).
    let imageSize: CGSize
    let cellGeometry: CompanionCellGeometry
    let columns: Int
    let rows: Int
    /// Absolute line of the top visible row for the frame being touched.
    let liveTop: Int64
    /// The column edges of a line, from its CompanionRowLayout, or nil if its columns are one cell
    /// each.
    var rowEdges: (Int64) -> [Double]? = { _ in nil }

    private func rowColumns(_ absLine: Int64) -> CompanionRowColumns {
        return CompanionRowColumns(edges: rowEdges(absLine))
    }

    /// Map a touch at `viewPoint` in a view of `viewSize` to an absolute terminal
    /// point, clamped to the grid. Degenerate geometry returns the top-left cell.
    func selectionPoint(viewPoint: CGPoint, viewSize: CGSize) -> CompanionSelectionPoint {
        guard imageSize.width > 0, imageSize.height > 0,
              cellGeometry.cellWidth > 0, cellGeometry.cellHeight > 0,
              viewSize.width > 0, viewSize.height > 0,
              columns > 0, rows > 0 else {
            return CompanionSelectionPoint(absLine: liveTop, column: 0)
        }
        // Aspect-fit: scale by the smaller ratio, center the result.
        let scale = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let offsetX = (viewSize.width - imageSize.width * scale) / 2
        let offsetY = (viewSize.height - imageSize.height * scale) / 2
        // View point -> encoded image pixel.
        let px = (viewPoint.x - offsetX) / scale
        let py = (viewPoint.y - offsetY) / scale
        let row = Int(((py - cellGeometry.topMargin) / cellGeometry.cellHeight).rounded(.down))
        let clampedRow = min(max(row, 0), rows - 1)
        let absLine = liveTop + Int64(clampedRow)
        let col = rowColumns(absLine).column(at: (px - cellGeometry.leftMargin) / cellGeometry.cellWidth)
        let clampedCol = min(max(col, 0), columns - 1)
        return CompanionSelectionPoint(absLine: absLine, column: clampedCol)
    }

    /// The view-space rectangle the video actually occupies (aspect-fit, centered)
    /// inside `viewSize` -- i.e. excluding the letterbox bars. Used to keep UI like
    /// the selection menu within the content rather than in the black margins.
    func contentRect(viewSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return CGRect(origin: .zero, size: viewSize)
        }
        let scale = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (viewSize.width - w) / 2, y: (viewSize.height - h) / 2, width: w, height: h)
    }

    /// The center of a cell in encoded-image pixels. The magnifier centers here
    /// (the cell the selection is at) rather than the raw finger, so the magnified
    /// caret lines up with the selection instead of sitting at a sub-cell offset.
    func cellCenterImagePoint(column: Int, absLine: Int64) -> CGPoint {
        let columns = rowColumns(absLine)
        let center = (columns.x(ofColumn: column) + columns.x(ofColumn: column + 1)) / 2
        let x = cellGeometry.leftMargin + center * cellGeometry.cellWidth
        let y = cellGeometry.topMargin + (Double(absLine - liveTop) + 0.5) * cellGeometry.cellHeight
        return CGPoint(x: x, y: y)
    }

    /// The continuous (unquantized, unclamped) encoded-image pixel under a touch.
    func imagePoint(viewPoint: CGPoint, viewSize: CGSize) -> CGPoint? {
        return Self.imagePoint(viewPoint: viewPoint, viewSize: viewSize, imageSize: imageSize)
    }

    /// The encoded-image pixel under `viewPoint` in a view of `viewSize` that shows
    /// an image of `imageSize` aspect-fit. Needs no cell geometry, so it also maps
    /// touches on a web page. Nil for degenerate sizes.
    static func imagePoint(viewPoint: CGPoint, viewSize: CGSize, imageSize: CGSize) -> CGPoint? {
        guard let pixelsPerPoint = imagePixelsPerViewPoint(viewSize: viewSize, imageSize: imageSize) else {
            return nil
        }
        let scale = 1 / pixelsPerPoint
        let offsetX = (viewSize.width - imageSize.width * scale) / 2
        let offsetY = (viewSize.height - imageSize.height * scale) / 2
        return CGPoint(x: (viewPoint.x - offsetX) / scale, y: (viewPoint.y - offsetY) / scale)
    }

    /// How many encoded-image pixels one view point spans when the image is shown
    /// aspect-fit, for converting a drag distance. Nil for degenerate sizes.
    static func imagePixelsPerViewPoint(viewSize: CGSize, imageSize: CGSize) -> CGFloat? {
        guard imageSize.width > 0, imageSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return nil
        }
        return 1 / min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }

    /// The inverse: the view-space point of a grid corner, for placing selection
    /// handles. `rightEdge`/`bottomEdge` move the point to the cell's right/bottom
    /// (the end handle sits at the bottom-right of the last selected cell, the
    /// start handle at the top-left of the first). Returns nil for degenerate
    /// geometry.
    func viewPoint(column: Int, absLine: Int64, rightEdge: Bool, bottomEdge: Bool,
                   viewSize: CGSize) -> CGPoint? {
        guard imageSize.width > 0, imageSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return nil
        }
        let scale = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let offsetX = (viewSize.width - imageSize.width * scale) / 2
        let offsetY = (viewSize.height - imageSize.height * scale) / 2
        let row = Double(absLine - liveTop)
        let imageX = cellGeometry.leftMargin + rowColumns(absLine).x(ofColumn: column + (rightEdge ? 1 : 0)) * cellGeometry.cellWidth
        let imageY = cellGeometry.topMargin + (row + (bottomEdge ? 1 : 0)) * cellGeometry.cellHeight
        return CGPoint(x: imageX * scale + offsetX, y: imageY * scale + offsetY)
    }
}
