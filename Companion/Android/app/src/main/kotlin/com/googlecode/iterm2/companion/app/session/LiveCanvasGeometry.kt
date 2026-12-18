package com.googlecode.iterm2.companion.app.session

import com.googlecode.iterm2.companion.media.CompanionRowColumns
import com.googlecode.iterm2.companion.wire.CompanionCellGeometry
import com.googlecode.iterm2.companion.wire.CompanionSelectionPoint
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** What the canvas needs to know about the stream to lay out its document. */
data class LiveCanvasLayout(
    val imageWidth: Int,
    val imageHeight: Int,
    val columns: Int,
    val rows: Int,
    val firstAbsLine: Long,
    val totalLines: Int,
    val generation: UInt,
    val cellGeometry: CompanionCellGeometry?,
    val altScreen: Boolean,
    val scrollWheelReporting: Boolean,
)

/** Insets that keep the content clear of what is drawn over the canvas, in pixels. */
data class CanvasInsets(val left: Float = 0f, val top: Float = 0f, val right: Float = 0f, val bottom: Float = 0f)

/**
 * The live canvas's document, port of LiveCanvas.Coordinator's layout: scrollback above
 * and the live video as a band at the bottom, the last [LiveCanvasLayout.rows] lines. The
 * document is as wide as the viewport at zoom 1. Units are the canvas's pixels.
 */
class CanvasDocument(
    val layout: LiveCanvasLayout,
    val viewportWidth: Float,
    /** The live view's top line, from the latest frame. */
    liveTop: Long,
) {
    /** Lines in the document. On the alternate screen it is only the live band: scrollback is hidden. */
    val totalLines: Int = if (layout.altScreen) {
        layout.rows
    } else {
        // Grows with the live top as output scrolls into history; the extent is the floor, so a clear shrinks it.
        val derived = if (liveTop > layout.firstAbsLine) (liveTop - layout.firstAbsLine).toInt() + layout.rows else layout.totalLines
        max(layout.totalLines, derived)
    }
    val videoHeight: Float = viewportWidth * layout.imageHeight / layout.imageWidth
    val pixelsPerLine: Float = videoHeight / layout.rows
    val historyLines: Int = max(0, totalLines - layout.rows)
    val height: Float = totalLines * pixelsPerLine
    val videoTop: Float = height - videoHeight

    /** Document pixels per encoded image pixel. */
    private val pixelsPerImagePixel: Float = viewportWidth / layout.imageWidth

    /**
     * The width of one cell. The frame includes the side margins, so this comes from the
     * reported cell width, not the image width over the columns, which would spread the
     * margins across every cell. An old Mac reports none.
     */
    val cellWidth: Float = layout.cellGeometry?.takeIf { it.cellWidth > 0 }?.let { (it.cellWidth * pixelsPerImagePixel).toFloat() }
        ?: (viewportWidth / max(1, layout.columns))

    val leftMargin: Float = layout.cellGeometry?.takeIf { it.cellWidth > 0 }?.let { (it.leftMargin * pixelsPerImagePixel).toFloat() } ?: 0f

    val isUsable: Boolean = pixelsPerLine > 0 && cellWidth > 0 && layout.columns > 0

    fun absLine(documentLine: Int): Long = layout.firstAbsLine + documentLine

    /** The point in the document under [y]'s line and [x]'s column, clamped to the grid. */
    fun selectionPoint(x: Float, y: Float, rowEdges: (Long) -> List<Double>?): CompanionSelectionPoint? {
        if (!isUsable) return null
        val line = floor(y / pixelsPerLine).toInt().coerceIn(0, lastLine)
        val absLine = absLine(line)
        val column = CompanionRowColumns(rowEdges(absLine)).column(cellsFromLeft(x))
        return CompanionSelectionPoint(absLine, column.coerceIn(0, layout.columns - 1))
    }

    /**
     * Maps a selection handle's touch to a cell. A handle sits on a boundary, the start
     * handle at its cell's top left and the end handle at its bottom right, so the touch
     * snaps to the nearest boundary and takes the cell on the selection's side of it.
     */
    fun handlePoint(x: Float, y: Float, isStart: Boolean, rowEdges: (Long) -> List<Double>?): CompanionSelectionPoint? {
        if (!isUsable) return null
        val boundary = (y / pixelsPerLine).roundToInt()
        val line = (if (isStart) boundary else boundary - 1).coerceIn(0, lastLine)
        val absLine = absLine(line)
        val columnBoundary = CompanionRowColumns(rowEdges(absLine)).nearestBoundary(cellsFromLeft(x))
        val column = if (isStart) columnBoundary else columnBoundary - 1
        return CompanionSelectionPoint(absLine, column.coerceIn(0, layout.columns - 1))
    }

    /** The document point of a cell's corner, for placing handles. */
    fun cornerPoint(point: CompanionSelectionPoint, rightEdge: Boolean, bottomEdge: Boolean, rowEdges: (Long) -> List<Double>?): Pair<Float, Float> {
        val line = (point.absLine - layout.firstAbsLine).toFloat()
        val x = CompanionRowColumns(rowEdges(point.absLine)).x(point.column + if (rightEdge) 1 else 0)
        return Pair(leftMargin + x.toFloat() * cellWidth, (line + if (bottomEdge) 1 else 0) * pixelsPerLine)
    }

    private val lastLine: Int get() = max(0, historyLines + layout.rows - 1)

    private fun cellsFromLeft(x: Float): Double = ((x - leftMargin) / cellWidth).toDouble()

    /*
     * History tiles are numbered by absolute line, tile k holding lines 50k through 50k+49, so
     * a tile keeps its identity, and its cached image, when trimming moves the history's
     * origin. Only the first tile, cut by the origin, and the last, cut by the live band, can
     * be shorter.
     */

    private val historyEnd: Long get() = layout.firstAbsLine + historyLines

    /** The tile holding [absLine], or null if it isn't in the history. */
    fun tileIndex(absLine: Long): Int? =
        if (absLine < layout.firstAbsLine || absLine >= historyEnd) null else (absLine / LINES_PER_TILE).toInt()

    /** The tiles a selection from [start] to [end] touches. */
    fun tileIndices(start: Long, end: Long): Set<Int> {
        if (historyLines <= 0) return emptySet()
        val lo = max(layout.firstAbsLine, min(start, end))
        val hi = min(historyEnd - 1, max(start, end))
        if (lo > hi) return emptySet()
        return ((lo / LINES_PER_TILE).toInt()..(hi / LINES_PER_TILE).toInt()).toSet()
    }

    /** The first line tile [index] holds. */
    fun tileFirstAbsLine(index: Int): Long = max(layout.firstAbsLine, index.toLong() * LINES_PER_TILE)

    /** Lines in tile [index]. */
    fun tileLines(index: Int): Int =
        max(0L, min(historyEnd, (index + 1L) * LINES_PER_TILE) - tileFirstAbsLine(index)).toInt()

    fun tileTop(index: Int): Float = (tileFirstAbsLine(index) - layout.firstAbsLine) * pixelsPerLine

    fun tileBottom(index: Int): Float = tileTop(index) + tileLines(index) * pixelsPerLine

    /** The tiles from one viewport above the visible part of the document to one below. */
    fun tilesToShow(visibleTop: Float, visibleHeight: Float): IntRange {
        if (historyLines <= 0 || pixelsPerLine <= 0) return IntRange.EMPTY
        val firstLine = max(0, floor((visibleTop - visibleHeight) / pixelsPerLine).toInt())
        val lastLine = min(historyLines - 1, floor((visibleTop + 2 * visibleHeight) / pixelsPerLine).toInt())
        if (firstLine > lastLine) return IntRange.EMPTY
        val first = ((layout.firstAbsLine + firstLine) / LINES_PER_TILE).toInt()
        val last = ((layout.firstAbsLine + lastLine) / LINES_PER_TILE).toInt()
        return first..last
    }

    companion object {
        /** Lines per history tile: enough to amortize a round trip, few enough to keep each image small. */
        const val LINES_PER_TILE = 50
    }
}

/**
 * Where the canvas is scrolled and zoomed, the part of UIScrollView the iOS canvas uses.
 * [scrollX] and [scrollY] are where the viewport's top left falls in the zoomed document,
 * so a document point p shows at p * zoom - scroll. Insets let the content scroll clear
 * of what covers the canvas's edges.
 */
class CanvasScroll {
    var zoom = 1f
        private set
    var scrollX = 0f
        private set
    var scrollY = 0f
        private set
    var maxZoom = 1f
        private set

    var viewportWidth = 0f
        private set
    var viewportHeight = 0f
        private set
    var contentWidth = 0f
        private set
    var contentHeight = 0f
        private set
    var insets = CanvasInsets()
        private set

    val minScrollX get() = -insets.left
    val maxScrollX get() = max(minScrollX, contentWidth * zoom - viewportWidth + insets.right)
    val minScrollY get() = -insets.top
    val maxScrollY get() = max(minScrollY, contentHeight * zoom - viewportHeight + insets.bottom)

    val isPinnedToBottom: Boolean get() = scrollY >= maxScrollY - 1
    val isAtTop: Boolean get() = scrollY <= minScrollY + 0.5f
    val isAtBottom: Boolean get() = scrollY >= maxScrollY - 0.5f

    /**
     * Sets the document and viewport. A view pinned to the bottom stays there (following the
     * output); otherwise the offset is kept, since the content above it is unchanged.
     * [wasPinned] is measured before any inset change, so a rotation re-pins correctly.
     */
    fun setContent(viewportWidth: Float, viewportHeight: Float, contentWidth: Float, contentHeight: Float, insets: CanvasInsets, maxZoom: Float, pinToBottom: Boolean) {
        this.viewportWidth = viewportWidth
        this.viewportHeight = viewportHeight
        this.contentWidth = contentWidth
        this.contentHeight = contentHeight
        this.insets = insets
        this.maxZoom = max(1f, maxZoom)
        zoom = zoom.coerceIn(1f, this.maxZoom)
        if (pinToBottom) scrollY = maxScrollY
        clamp()
    }

    /** Pins to the bottom; with [resetHorizontal], also moves the left edge just clear of the left inset. */
    fun scrollToBottom(resetHorizontal: Boolean) {
        scrollY = maxScrollY
        if (resetHorizontal) scrollX = minScrollX
        clamp()
    }

    /** Scrolls by a finger movement: moving the finger down shows what is above. Returns whether anything moved. */
    fun scrollBy(dx: Float, dy: Float): Boolean {
        val oldX = scrollX
        val oldY = scrollY
        scrollX -= dx
        scrollY -= dy
        clamp()
        return oldX != scrollX || oldY != scrollY
    }

    fun scrollTo(x: Float, y: Float) {
        scrollX = x
        scrollY = y
        clamp()
    }

    /** Zooms by [factor] keeping the document point under the screen point ([focusX], [focusY]) in place. */
    fun zoomBy(factor: Float, focusX: Float, focusY: Float) {
        val newZoom = (zoom * factor).coerceIn(1f, maxZoom)
        if (newZoom == zoom) return
        val docX = (focusX + scrollX) / zoom
        val docY = (focusY + scrollY) / zoom
        zoom = newZoom
        scrollX = docX * zoom - focusX
        scrollY = docY * zoom - focusY
        clamp()
    }

    private fun clamp() {
        scrollX = scrollX.coerceIn(minScrollX, maxScrollX)
        scrollY = scrollY.coerceIn(minScrollY, maxScrollY)
    }

    fun toDocumentX(screenX: Float) = (screenX + scrollX) / zoom
    fun toDocumentY(screenY: Float) = (screenY + scrollY) / zoom
    fun toScreenX(documentX: Float) = documentX * zoom - scrollX
    fun toScreenY(documentY: Float) = documentY * zoom - scrollY

    /** The visible part of the document: top and height. */
    val visibleDocumentTop: Float get() = scrollY / zoom
    val visibleDocumentHeight: Float get() = viewportHeight / zoom
}

/**
 * Turns finger movement past the top or bottom edge into mouse-wheel notches, for a
 * full-screen app that reports the wheel. Movement within the document (when zoomed in)
 * scrolls the canvas and adds nothing. Port of LiveCanvas.Coordinator.accrueWheel.
 */
class WheelAccumulator {
    /** Movement not yet turned into whole notches; positive is toward older content. */
    private var accumulated = 0f

    fun reset() {
        accumulated = 0f
    }

    /**
     * Adds a finger movement of [dy] (positive is down) and returns notches to send:
     * positive reveals older content (wheel up), negative newer.
     */
    fun accrue(dy: Float, atTop: Boolean, atBottom: Boolean, lineHeight: Float): Int {
        if (dy == 0f) return 0
        if (!((dy > 0 && atTop) || (dy < 0 && atBottom))) return 0
        accumulated += dy
        val step = if (lineHeight > 0.5f) lineHeight else FALLBACK_STEP
        val notches = (accumulated / step).toInt()
        accumulated -= notches * step
        return notches
    }

    private companion object {
        const val FALLBACK_STEP = 24f
    }
}
