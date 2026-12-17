package com.googlecode.iterm2.companion.media

import kotlin.math.floor

// Maps a touch in the live video view to an absolute terminal point. Mirrors
// CompanionTouchMapper.swift. The view shows the encoded image aspect-fit
// (letterboxed and centered, never distorted), so the transform undoes the
// letterbox and scale to get an encoded-image pixel, subtracts the margin and
// divides by the cell size to get (column, row), then adds liveTop to get the
// absolute line. A row whose columns are not one cell each maps through its
// column edges instead.
//
// All geometry is in Double, as CGFloat is on iOS, so results match Swift exactly.

/** A point in view or image coordinates. */
data class PointD(val x: Double, val y: Double)

/** A size in view or image coordinates. */
data class SizeD(val width: Double, val height: Double)

/** A rectangle in view coordinates. */
data class RectD(val x: Double, val y: Double, val width: Double, val height: Double)

/**
 * Cell and margin geometry in encoded pixels. Mirrors CompanionCellGeometry in
 * CompanionMessages.swift (streamConfig.cellGeometry).
 */
data class CompanionCellGeometry(
    val cellWidth: Double,
    val cellHeight: Double,
    val leftMargin: Double,
    val topMargin: Double,
)

/** A point in absolute terminal coordinates. Mirrors CompanionSelectionPoint in CompanionMessages.swift. */
data class CompanionSelectionPoint(val absLine: Long, val column: Int)

// Swift's min and max, which differ from Kotlin's for NaN and signed zero.
private fun swiftMin(x: Double, y: Double) = if (y < x) y else x

private fun swiftMax(x: Double, y: Double) = if (y >= x) y else x

/**
 * Converts between columns and horizontal positions on one row. Positions are in
 * cells from the grid's left edge. A row without a layout puts column c at c. A
 * row with one (a CompanionRowLayout's edges) puts its columns at its edges, and
 * columns past either end continue one cell each. Mirrors CompanionRowColumns.
 */
class CompanionRowColumns(edges: List<Double>?) {
    /** Edges that are not a usable layout (fewer than two, not finite, or decreasing) are ignored. */
    private val edges: List<Double>? =
        if (edges != null && edges.size >= 2 && edges.all { it.isFinite() } &&
            edges.zipWithNext().all { (a, b) -> a <= b }
        ) {
            edges
        } else {
            null
        }

    /** The left edge of [column]. */
    fun x(ofColumn: Int): Double {
        val edges = edges ?: return ofColumn.toDouble()
        val last = edges.size - 1
        if (ofColumn < 0) return edges[0] + ofColumn.toDouble()
        if (ofColumn > last) return edges[last] + (ofColumn - last).toDouble()
        return edges[ofColumn]
    }

    /** The column whose span holds [x]. Inside the layout a zero-width column is never returned. */
    fun column(at: Double): Int {
        val x = at
        val edges = edges ?: return floorColumn(x)
        val last = edges.size - 1
        if (x < edges[0]) return floorColumn(x - edges[0])
        if (x >= edges[last]) return last + floorColumn(x - edges[last])
        // The last column whose left edge is at or before x.
        var lo = 0
        var hi = last - 1
        while (lo < hi) {
            val mid = (lo + hi + 1) / 2
            if (edges[mid] <= x) {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo
    }

    /** The boundary between columns nearest [x], as the column it is the left edge of. */
    fun nearestBoundary(to: Double): Int {
        val column = column(to)
        return if (to - x(column) <= x(column + 1) - to) column else column + 1
    }

    private companion object {
        // Clamped so a wild position stays in range.
        fun floorColumn(x: Double): Int = swiftMin(swiftMax(floor(x), -1_000_000.0), 1_000_000.0).toInt()
    }
}

/** Mirrors CompanionTouchMapper. */
class CompanionTouchMapper(
    /** Encoded frame dimensions (the units of [cellGeometry]). */
    val imageSize: SizeD,
    val cellGeometry: CompanionCellGeometry,
    val columns: Int,
    val rows: Int,
    /** Absolute line of the top visible row for the frame being touched. */
    val liveTop: Long,
    /** The column edges of a line from its CompanionRowLayout, or null if its columns are one cell each. */
    val rowEdges: (Long) -> List<Double>? = { null },
) {
    private fun rowColumns(absLine: Long) = CompanionRowColumns(rowEdges(absLine))

    /**
     * Maps a touch at [viewPoint] in a view of [viewSize] to an absolute terminal
     * point, clamped to the grid. Degenerate geometry returns the top-left cell.
     */
    fun selectionPoint(viewPoint: PointD, viewSize: SizeD): CompanionSelectionPoint {
        if (!(imageSize.width > 0 && imageSize.height > 0 &&
                cellGeometry.cellWidth > 0 && cellGeometry.cellHeight > 0 &&
                viewSize.width > 0 && viewSize.height > 0 &&
                columns > 0 && rows > 0)
        ) {
            return CompanionSelectionPoint(absLine = liveTop, column = 0)
        }
        val scale = swiftMin(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        val offsetX = (viewSize.width - imageSize.width * scale) / 2
        val offsetY = (viewSize.height - imageSize.height * scale) / 2
        val px = (viewPoint.x - offsetX) / scale
        val py = (viewPoint.y - offsetY) / scale
        val row = floor((py - cellGeometry.topMargin) / cellGeometry.cellHeight).toLong()
        val clampedRow = row.coerceIn(0L, (rows - 1).toLong())
        val absLine = liveTop + clampedRow
        val col = rowColumns(absLine).column((px - cellGeometry.leftMargin) / cellGeometry.cellWidth)
        return CompanionSelectionPoint(absLine = absLine, column = col.coerceIn(0, columns - 1))
    }

    /**
     * The view-space rectangle the video occupies (aspect-fit, centered) inside
     * [viewSize], excluding the letterbox bars.
     */
    fun contentRect(viewSize: SizeD): RectD {
        if (!(imageSize.width > 0 && imageSize.height > 0 && viewSize.width > 0 && viewSize.height > 0)) {
            return RectD(0.0, 0.0, viewSize.width, viewSize.height)
        }
        val scale = swiftMin(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        val w = imageSize.width * scale
        val h = imageSize.height * scale
        return RectD((viewSize.width - w) / 2, (viewSize.height - h) / 2, w, h)
    }

    /** The center of a cell in encoded-image pixels, where the magnifier centers. */
    fun cellCenterImagePoint(column: Int, absLine: Long): PointD {
        val columns = rowColumns(absLine)
        val center = (columns.x(column) + columns.x(column + 1)) / 2
        val x = cellGeometry.leftMargin + center * cellGeometry.cellWidth
        val y = cellGeometry.topMargin + ((absLine - liveTop).toDouble() + 0.5) * cellGeometry.cellHeight
        return PointD(x, y)
    }

    /** The continuous (unquantized, unclamped) encoded-image pixel under a touch. */
    fun imagePoint(viewPoint: PointD, viewSize: SizeD): PointD? = imagePoint(viewPoint, viewSize, imageSize)

    /**
     * The view-space point of a grid corner, for placing selection handles.
     * [rightEdge] and [bottomEdge] move the point to the cell's right and bottom.
     * Returns null for degenerate geometry.
     */
    fun viewPoint(column: Int, absLine: Long, rightEdge: Boolean, bottomEdge: Boolean, viewSize: SizeD): PointD? {
        if (!(imageSize.width > 0 && imageSize.height > 0 && viewSize.width > 0 && viewSize.height > 0)) {
            return null
        }
        val scale = swiftMin(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        val offsetX = (viewSize.width - imageSize.width * scale) / 2
        val offsetY = (viewSize.height - imageSize.height * scale) / 2
        val row = (absLine - liveTop).toDouble()
        val imageX = cellGeometry.leftMargin +
            rowColumns(absLine).x(column + (if (rightEdge) 1 else 0)) * cellGeometry.cellWidth
        val imageY = cellGeometry.topMargin + (row + (if (bottomEdge) 1.0 else 0.0)) * cellGeometry.cellHeight
        return PointD(imageX * scale + offsetX, imageY * scale + offsetY)
    }

    companion object {
        /**
         * The encoded-image pixel under [viewPoint] in a view of [viewSize] showing
         * an image of [imageSize] aspect-fit. Needs no cell geometry, so it also
         * maps touches on a web page. Null for degenerate sizes.
         */
        fun imagePoint(viewPoint: PointD, viewSize: SizeD, imageSize: SizeD): PointD? {
            val pixelsPerPoint = imagePixelsPerViewPoint(viewSize, imageSize) ?: return null
            val scale = 1 / pixelsPerPoint
            val offsetX = (viewSize.width - imageSize.width * scale) / 2
            val offsetY = (viewSize.height - imageSize.height * scale) / 2
            return PointD((viewPoint.x - offsetX) / scale, (viewPoint.y - offsetY) / scale)
        }

        /**
         * How many encoded-image pixels one view point spans when the image is shown
         * aspect-fit, for converting a drag distance. Null for degenerate sizes.
         */
        fun imagePixelsPerViewPoint(viewSize: SizeD, imageSize: SizeD): Double? {
            if (!(imageSize.width > 0 && imageSize.height > 0 && viewSize.width > 0 && viewSize.height > 0)) {
                return null
            }
            return 1 / swiftMin(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        }
    }
}
