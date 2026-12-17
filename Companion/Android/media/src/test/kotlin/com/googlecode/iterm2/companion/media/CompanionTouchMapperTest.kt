package com.googlecode.iterm2.companion.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** Ported from ModernTests/CompanionTouchMapperTests.swift and CompanionHistoryWindowTests.swift. */
class CompanionTouchMapperTest {
    // 80x25 grid, 10x20 px cells, no margins: an 800x500 image.
    private fun mapper(liveTop: Long = 0, rowEdges: (Long) -> List<Double>? = { null }) =
        CompanionTouchMapper(
            imageSize = SizeD(800.0, 500.0),
            cellGeometry = CompanionCellGeometry(cellWidth = 10.0, cellHeight = 20.0, leftMargin = 0.0, topMargin = 0.0),
            columns = 80,
            rows = 25,
            liveTop = liveTop,
            rowEdges = rowEdges,
        )

    private val exact = SizeD(800.0, 500.0)

    @Test
    fun exactFitMapsDirectly() {
        assertEquals(CompanionSelectionPoint(2, 2), mapper().selectionPoint(PointD(25.0, 40.0), exact))
    }

    @Test
    fun liveTopOffsetsAbsoluteLine() {
        assertEquals(CompanionSelectionPoint(1003, 0), mapper(1000).selectionPoint(PointD(5.0, 60.0), exact))
    }

    @Test
    fun horizontalLetterboxIsUndone() {
        val wide = SizeD(1600.0, 500.0)
        assertEquals(CompanionSelectionPoint(0, 0), mapper().selectionPoint(PointD(400.0, 0.0), wide))
        assertEquals(25, mapper().selectionPoint(PointD(655.0, 0.0), wide).column)
    }

    @Test
    fun scaledViewMapsByRatio() {
        assertEquals(CompanionSelectionPoint(10, 10), mapper().selectionPoint(PointD(50.0, 100.0), SizeD(400.0, 250.0)))
    }

    @Test
    fun clampsOutOfBounds() {
        assertEquals(CompanionSelectionPoint(24, 79), mapper().selectionPoint(PointD(100_000.0, 100_000.0), exact))
        assertEquals(CompanionSelectionPoint(0, 0), mapper().selectionPoint(PointD(-50.0, -50.0), exact))
    }

    @Test
    fun viewPointInvertsSelectionPoint() {
        val m = mapper(1000)
        val viewSize = SizeD(400.0, 250.0)
        val touch = PointD(50.0, 100.0)
        val p = m.selectionPoint(touch, viewSize)
        val corner = m.viewPoint(p.column, p.absLine, rightEdge = false, bottomEdge = false, viewSize = viewSize)!!
        assertTrue(abs(corner.x - touch.x) <= 5)
        assertTrue(abs(corner.y - touch.y) <= 10)
        assertTrue(corner.x <= touch.x)
        assertTrue(corner.y <= touch.y)
    }

    @Test
    fun imagePointIsContinuousAndUnclamped() {
        val p = mapper().imagePoint(PointD(33.0, 44.0), SizeD(400.0, 250.0))!!
        assertEquals(66.0, p.x, 0.001)
        assertEquals(88.0, p.y, 0.001)
        assertTrue(mapper().imagePoint(PointD(1600.0, 0.0), SizeD(1600.0, 500.0))!!.x > 800)
    }

    @Test
    fun contentRectExcludesLetterbox() {
        assertEquals(RectD(400.0, 0.0, 800.0, 500.0), mapper().contentRect(SizeD(1600.0, 500.0)))
        assertEquals(RectD(0.0, 200.0, 800.0, 500.0), mapper().contentRect(SizeD(800.0, 900.0)))
    }

    @Test
    fun cellCenterImagePoint() {
        assertEquals(PointD(25.0, 50.0), mapper().cellCenterImagePoint(2, 2))
        assertEquals(70.0, mapper(1000).cellCenterImagePoint(0, 1003).y, 0.001)
    }

    @Test
    fun endHandleSitsRightAndBelow() {
        val m = mapper()
        assertEquals(PointD(30.0, 40.0), m.viewPoint(3, 2, rightEdge = false, bottomEdge = false, viewSize = exact))
        assertEquals(PointD(40.0, 60.0), m.viewPoint(3, 2, rightEdge = true, bottomEdge = true, viewSize = exact))
    }

    @Test
    fun degenerateGeometryReturnsOrigin() {
        val m = CompanionTouchMapper(SizeD(0.0, 0.0), CompanionCellGeometry(0.0, 0.0, 0.0, 0.0), 0, 0, 77)
        assertEquals(CompanionSelectionPoint(77, 0), m.selectionPoint(PointD(10.0, 10.0), SizeD(100.0, 100.0)))
    }

    @Test
    fun staticImagePointUndoesLetterboxWithoutGeometry() {
        val imageSize = SizeD(1000.0, 500.0)
        val viewSize = SizeD(400.0, 400.0)
        assertEquals(PointD(500.0, 125.0), CompanionTouchMapper.imagePoint(PointD(200.0, 150.0), viewSize, imageSize))
        assertEquals(2.5, CompanionTouchMapper.imagePixelsPerViewPoint(viewSize, imageSize)!!, 0.0)
        assertNull(CompanionTouchMapper.imagePoint(PointD(0.0, 0.0), viewSize, SizeD(0.0, 0.0)))
    }

    // Four columns: 0.6, 0.6, 1.8 and 1 cell wide.
    private val edges = listOf(0.0, 0.6, 1.2, 3.0, 4.0)

    @Test
    fun rowWithoutLayoutIsOneCellPerColumn() {
        val columns = CompanionRowColumns(null)
        assertEquals(3.0, columns.x(3), 0.0)
        assertEquals(2, columns.column(2.9))
        assertEquals(-1, columns.column(-0.5))
        assertEquals(2, columns.nearestBoundary(2.4))
        assertEquals(3, columns.nearestBoundary(2.6))
    }

    @Test
    fun rowLayoutPlacesColumnsAtItsEdges() {
        val columns = CompanionRowColumns(edges)
        assertEquals(1.2, columns.x(2), 0.0)
        assertEquals(4.0, columns.x(4), 0.0)
        assertEquals("columns past the layout continue one cell each", 6.0, columns.x(6), 0.0)
        assertEquals(-1.0, columns.x(-1), 0.0)
        assertEquals(1, columns.column(0.7))
        assertEquals("the wide column holds positions to its right edge", 2, columns.column(2.9))
        assertEquals(3, columns.column(3.5))
        assertEquals(5, columns.column(5.2))
        assertEquals(-1, columns.column(-0.5))
        assertEquals(2, columns.nearestBoundary(1.0))
        assertEquals(1, columns.nearestBoundary(0.8))
        assertEquals(3, columns.nearestBoundary(2.4))
    }

    @Test
    fun zeroWidthColumnHoldsNoPosition() {
        val columns = CompanionRowColumns(listOf(0.0, 1.0, 1.0, 2.0))
        assertEquals(2, columns.column(1.0))
        assertEquals(0, columns.column(0.99))
    }

    @Test
    fun unusableLayoutIsIgnored() {
        assertEquals("decreasing edges", 2.0, CompanionRowColumns(listOf(0.0, 2.0, 1.0, 3.0)).x(2), 0.0)
        assertEquals("too few edges", 2.0, CompanionRowColumns(listOf(0.0)).x(2), 0.0)
        assertEquals("not finite", 1.0, CompanionRowColumns(listOf(0.0, Double.NaN, 2.0)).x(1), 0.0)
    }

    @Test
    fun touchMapperFollowsRowLayout() {
        val m = mapper(100) { if (it == 101L) edges else null }
        assertEquals(2, m.selectionPoint(PointD(29.0, 25.0), exact).column)
        assertEquals(2, m.selectionPoint(PointD(13.0, 25.0), exact).column)
        assertEquals(1, m.selectionPoint(PointD(13.0, 5.0), exact).column)
        assertEquals(30.0, m.viewPoint(2, 101, rightEdge = true, bottomEdge = false, viewSize = exact)!!.x, 0.0)
        assertEquals(30.0, m.viewPoint(2, 100, rightEdge = true, bottomEdge = false, viewSize = exact)!!.x, 0.0)
        assertEquals(12.0, m.viewPoint(1, 101, rightEdge = true, bottomEdge = false, viewSize = exact)!!.x, 0.0)
        assertEquals(21.0, m.cellCenterImagePoint(2, 101).x, 0.001)
    }

    // MARK: History window

    @Test
    fun historyRelativeAndAbsoluteTranslation() {
        val window = CompanionHistoryWindow(firstAbsLine = 100, lineCount = 50)
        assertEquals(150L, window.endAbsLine)
        assertEquals(0, window.relativeLine(100))
        assertEquals(49, window.relativeLine(149))
        assertEquals(110L, window.absLine(10))
    }

    @Test
    fun historyContainsAndEvicted() {
        val window = CompanionHistoryWindow(100, 50)
        assertTrue(!window.contains(99))
        assertTrue(window.contains(100))
        assertTrue(window.contains(149))
        assertTrue(!window.contains(150))
        assertNull(window.relativeLine(99))
        assertNull(window.relativeLine(150))
    }

    @Test
    fun historyClamps() {
        val window = CompanionHistoryWindow(100, 50)
        assertEquals(CompanionHistoryWindow.Range(110, 20), window.clamped(110, 20))
        assertEquals(CompanionHistoryWindow.Range(100, 20), window.clamped(80, 40))
        assertEquals(CompanionHistoryWindow.Range(140, 10), window.clamped(140, 30))
        assertNull(window.clamped(0, 50))
        assertNull(window.clamped(200, 50))
        assertNull(window.clamped(110, 0))
    }

    @Test
    fun historyEmptyWindow() {
        val window = CompanionHistoryWindow(0, 0)
        assertEquals(0L, window.endAbsLine)
        assertTrue(!window.contains(0))
        assertNull(window.clamped(0, 10))
        assertEquals(0, CompanionHistoryWindow(5, -3).lineCount)
    }
}
