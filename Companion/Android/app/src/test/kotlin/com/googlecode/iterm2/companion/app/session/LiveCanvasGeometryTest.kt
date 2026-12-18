package com.googlecode.iterm2.companion.app.session

import com.googlecode.iterm2.companion.wire.CompanionCellGeometry
import com.googlecode.iterm2.companion.wire.CompanionSelectionPoint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveCanvasGeometryTest {
    // An 80x24 grid of 10x20-pixel cells with 5-pixel side margins: 810x480 pixels.
    private val layout = LiveCanvasLayout(
        imageWidth = 810,
        imageHeight = 480,
        columns = 80,
        rows = 24,
        firstAbsLine = 1_000,
        totalLines = 224,
        generation = 1u,
        cellGeometry = CompanionCellGeometry(cellWidth = 10.0, cellHeight = 20.0, leftMargin = 5.0, topMargin = 0.0),
        altScreen = false,
        scrollWheelReporting = false,
    )

    private fun document(layout: LiveCanvasLayout = this.layout, liveTop: Long = 1_200) = CanvasDocument(layout, viewportWidth = 405f, liveTop = liveTop)

    private val noEdges: (Long) -> List<Double>? = { null }

    @Test
    fun theLiveBandSitsUnderTheHistory() {
        val doc = document()
        assertEquals(240f, doc.videoHeight, 0.001f)
        assertEquals(10f, doc.pixelsPerLine, 0.001f)
        assertEquals(200, doc.historyLines)
        assertEquals(2_240f, doc.height, 0.001f)
        assertEquals(2_000f, doc.videoTop, 0.001f)
        assertEquals(5f, doc.cellWidth, 0.001f)
        assertEquals(2.5f, doc.leftMargin, 0.001f)
    }

    @Test
    fun theDocumentGrowsWithTheLiveTopAndTheAlternateScreenHidesHistory() {
        assertEquals(234, document(liveTop = 1_210).totalLines)
        // A clear can move the live top back; the extent is the floor.
        assertEquals(224, document(liveTop = 900).totalLines)
        val alt = document(layout.copy(altScreen = true))
        assertEquals(24, alt.totalLines)
        assertEquals(0, alt.historyLines)
    }

    @Test
    fun aTouchMapsToTheCellUnderIt() {
        val doc = document()
        assertEquals(CompanionSelectionPoint(1_000, 0), doc.selectionPoint(0f, 0f, noEdges))
        // Line 150 of the document; x = margin + 3.4 cells.
        assertEquals(CompanionSelectionPoint(1_150, 3), doc.selectionPoint(2.5f + 17f, 1_505f, noEdges))
        // Clamped to the grid.
        assertEquals(CompanionSelectionPoint(1_223, 79), doc.selectionPoint(10_000f, 99_999f, noEdges))
    }

    @Test
    fun aTouchFollowsARowsLayout() {
        val doc = document()
        // Line 1150's first column is two cells wide.
        val edges: (Long) -> List<Double>? = { if (it == 1_150L) listOf(0.0, 2.0, 3.0) else null }
        assertEquals(CompanionSelectionPoint(1_150, 0), doc.selectionPoint(2.5f + 7.5f, 1_505f, edges))
        assertEquals(CompanionSelectionPoint(1_150, 1), doc.selectionPoint(2.5f + 12.5f, 1_505f, edges))
    }

    @Test
    fun handlesSnapToTheNearestBoundary() {
        val doc = document()
        // Just below the boundary between lines 150 and 151 and near the column 4 boundary.
        val x = 2.5f + 4 * 5f + 1f
        val y = 1_510f + 2f
        assertEquals(CompanionSelectionPoint(1_151, 4), doc.handlePoint(x, y, isStart = true, rowEdges = noEdges))
        assertEquals(CompanionSelectionPoint(1_150, 3), doc.handlePoint(x, y, isStart = false, rowEdges = noEdges))
    }

    @Test
    fun cornersAreWhereHandlesGo() {
        val doc = document()
        val point = CompanionSelectionPoint(1_150, 3)
        assertEquals(Pair(17.5f, 1_500f), doc.cornerPoint(point, rightEdge = false, bottomEdge = false, rowEdges = noEdges))
        assertEquals(Pair(22.5f, 1_510f), doc.cornerPoint(point, rightEdge = true, bottomEdge = true, rowEdges = noEdges))
    }

    @Test
    fun tilesCoverTheHistoryInFiftyLineSlices() {
        val doc = document()
        assertEquals(50, doc.tileLines(23))
        assertEquals(1_150L, doc.tileFirstAbsLine(23))
        assertEquals(21, doc.tileIndex(1_050))
        assertNull(doc.tileIndex(1_200))
        assertNull(doc.tileIndex(999))
        assertEquals(setOf(20, 21), doc.tileIndices(1_051, 1_010))
        assertEquals(setOf(23), doc.tileIndices(1_190, 1_210))
        assertEquals(emptySet<Int>(), doc.tileIndices(1_200, 1_210))
        // A 300-pixel viewport at document y 1000: lines 70 to 159, so tiles 21 to 23.
        assertEquals(21..23, doc.tilesToShow(1_000f, 300f))
    }

    @Test
    fun tilesAreAlignedToAbsoluteLinesSoTrimmingKeepsThem() {
        // The history starts mid-tile: tile 20 holds only 1,030 to 1,049.
        val doc = document(layout.copy(firstAbsLine = 1_030))
        assertEquals(1_030L, doc.tileFirstAbsLine(20))
        assertEquals(20, doc.tileLines(20))
        assertEquals(0f, doc.tileTop(20))
        assertEquals(200f, doc.tileBottom(20))
        assertEquals(1_050L, doc.tileFirstAbsLine(21))
        assertEquals(200f, doc.tileTop(21))
        assertEquals(50, doc.tileLines(21))
    }

    @Test
    fun aPartialLastTileIsShorter() {
        val doc = document(layout.copy(totalLines = 94), liveTop = 1_070)
        assertEquals(70, doc.historyLines)
        assertEquals(20, doc.tileLines(21))
        assertEquals(0, doc.tileLines(22))
    }

    @Test
    fun scrollingClampsToTheInsetDocument() {
        val scroll = CanvasScroll()
        scroll.setContent(400f, 800f, 400f, 2_000f, CanvasInsets(top = 50f, bottom = 30f), maxZoom = 4f, pinToBottom = true)
        assertEquals(1_230f, scroll.scrollY, 0.001f)
        assertTrue(scroll.isPinnedToBottom)
        assertFalse(scroll.scrollBy(0f, -100f))
        assertTrue(scroll.scrollBy(0f, 10_000f))
        assertEquals(-50f, scroll.scrollY, 0.001f)
        assertTrue(scroll.isAtTop)
    }

    @Test
    fun aPinnedViewFollowsGrowthAndABrowsingOneStaysPut() {
        val scroll = CanvasScroll()
        scroll.setContent(400f, 800f, 400f, 2_000f, CanvasInsets(), maxZoom = 4f, pinToBottom = true)
        scroll.setContent(400f, 800f, 400f, 2_100f, CanvasInsets(), maxZoom = 4f, pinToBottom = scroll.isPinnedToBottom)
        assertEquals(1_300f, scroll.scrollY, 0.001f)
        scroll.scrollBy(0f, 500f)
        scroll.setContent(400f, 800f, 400f, 2_200f, CanvasInsets(), maxZoom = 4f, pinToBottom = scroll.isPinnedToBottom)
        assertEquals(800f, scroll.scrollY, 0.001f)
    }

    @Test
    fun aShortDocumentRestsAtTheTop() {
        val scroll = CanvasScroll()
        scroll.setContent(400f, 800f, 400f, 300f, CanvasInsets(top = 20f), maxZoom = 4f, pinToBottom = true)
        assertEquals(-20f, scroll.scrollY, 0.001f)
        assertTrue(scroll.isAtTop && scroll.isAtBottom)
    }

    @Test
    fun zoomKeepsTheFocusInPlace() {
        val scroll = CanvasScroll()
        scroll.setContent(400f, 800f, 400f, 2_000f, CanvasInsets(), maxZoom = 4f, pinToBottom = false)
        scroll.scrollTo(0f, 500f)
        val docX = scroll.toDocumentX(100f)
        val docY = scroll.toDocumentY(200f)
        scroll.zoomBy(2f, 100f, 200f)
        assertEquals(2f, scroll.zoom, 0.001f)
        assertEquals(100f, scroll.toScreenX(docX), 0.01f)
        assertEquals(200f, scroll.toScreenY(docY), 0.01f)
        scroll.zoomBy(100f, 0f, 0f)
        assertEquals(4f, scroll.zoom, 0.001f)
        scroll.zoomBy(0.01f, 0f, 0f)
        assertEquals(1f, scroll.zoom, 0.001f)
        assertEquals(0f, scroll.scrollX, 0.001f)
    }

    @Test
    fun onlyMovementPastAnEdgeTurnsTheWheel() {
        val wheel = WheelAccumulator()
        assertEquals(0, wheel.accrue(15f, atTop = false, atBottom = true, lineHeight = 10f))
        assertEquals(1, wheel.accrue(15f, atTop = true, atBottom = true, lineHeight = 10f))
        // The remainder carries over.
        assertEquals(1, wheel.accrue(5f, atTop = true, atBottom = true, lineHeight = 10f))
        wheel.reset()
        assertEquals(-2, wheel.accrue(-25f, atTop = false, atBottom = true, lineHeight = 10f))
        wheel.reset()
        assertEquals(0, wheel.accrue(-25f, atTop = true, atBottom = false, lineHeight = 10f))
    }
}
