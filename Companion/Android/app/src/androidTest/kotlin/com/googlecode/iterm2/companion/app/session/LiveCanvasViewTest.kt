package com.googlecode.iterm2.companion.app.session

import android.graphics.Bitmap
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.googlecode.iterm2.companion.app.model.HistoryTileStore
import com.googlecode.iterm2.companion.wire.CompanionCellGeometry
import com.googlecode.iterm2.companion.wire.CompanionSelectionPhase
import com.googlecode.iterm2.companion.wire.CompanionSelectionPoint
import com.googlecode.iterm2.companion.wire.CompanionSelectionRange
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Drives the live canvas with synthetic touches against a fake model, on the main thread
 * and without a window, so nothing depends on timing.
 */
@RunWith(AndroidJUnit4::class)
class LiveCanvasViewTest {
    private class FakeHost : LiveCanvasHost {
        override var layout: LiveCanvasLayout? = LiveCanvasLayout(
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
        override var liveTop: Long = 1_200
        override var isBrowser = false
        override var browserEditing = false
        override var selection: CompanionSelectionRange? = null
        override var selectionSupported = true
        override var wheelMode = false
        override var clipboardHasText = false

        val tileRequests = mutableListOf<Long>()
        val tileRequestSizes = mutableListOf<Pair<Long, Int>>()
        val tileCompletions = mutableMapOf<Long, (HistoryTileStore.Outcome<Bitmap>) -> Unit>()
        val selectionSends = mutableListOf<Pair<CompanionSelectionPhase, CompanionSelectionPoint>>()
        val wheels = mutableListOf<Pair<Boolean, Int>>()
        val browserTaps = mutableListOf<Pair<Double, Double>>()
        var taps = 0
        var clears = 0

        override fun rowEdges(absLine: Long): List<Double>? = null
        override fun cachedTile(firstAbsLine: Long): HistoryTileStore.Tile<Bitmap>? = null
        override fun invalidateTile(firstAbsLine: Long) = Unit
        override fun requestTile(firstAbsLine: Long, lineCount: Int, completion: (HistoryTileStore.Outcome<Bitmap>) -> Unit) {
            tileRequests += firstAbsLine
            tileRequestSizes += firstAbsLine to lineCount
            tileCompletions[firstAbsLine] = completion
        }
        override fun cancelPendingTiles(firstAbsLines: Set<Long>) = Unit
        override fun sendSelection(phase: CompanionSelectionPhase, point: CompanionSelectionPoint) {
            selectionSends += phase to point
        }
        override fun clearSelection() {
            clears += 1
        }
        override fun copySelection() = Unit
        override fun selectAll() = Unit
        override fun paste() = Unit
        override fun wheel(up: Boolean, lines: Int) {
            wheels += up to lines
        }
        override fun browserTap(x: Double, y: Double) {
            browserTaps += x to y
        }
        override fun browserScroll(x: Double, y: Double, deltaX: Double, deltaY: Double) = Unit
        override fun tapToType() {
            taps += 1
        }
    }

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val density = context.resources.displayMetrics.density
    private val host = FakeHost()
    private lateinit var view: LiveCanvasView

    // The document is as wide as the view, 810 pixels, so a line is 20 pixels and the 224-line
    // document is 4480 tall. Pinned to the bottom, its last line sits a margin above the bottom.
    private val width = 810
    private val height = 600
    private val pinnedScrollY get() = 4_480f - height + 8 * density

    private fun onMain(block: () -> Unit) = instrumentation.runOnMainSync(block)

    private fun setUp() = onMain {
        view = LiveCanvasView(context, host)
        view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
        view.layout(0, 0, width, height)
        view.applyLayout()
    }

    private fun touch(action: Int, x: Float, y: Float, downTime: Long) {
        val event = MotionEvent.obtain(downTime, downTime, action, x, y, 0)
        view.dispatchTouchEvent(event)
        event.recycle()
    }

    private fun tap(x: Float, y: Float) = onMain {
        val t = SystemClock.uptimeMillis()
        touch(MotionEvent.ACTION_DOWN, x, y, t)
        touch(MotionEvent.ACTION_UP, x, y, t)
    }

    private fun drag(x: Float, fromY: Float, toY: Float, steps: Int = 10) = onMain {
        val t = SystemClock.uptimeMillis()
        touch(MotionEvent.ACTION_DOWN, x, fromY, t)
        for (i in 1..steps) touch(MotionEvent.ACTION_MOVE, x, fromY + (toY - fromY) * i / steps, t)
        touch(MotionEvent.ACTION_UP, x, toY, t)
    }

    @Test
    fun itStartsPinnedToTheBottomAndFetchesTheTilesNearIt() {
        setUp()
        // The 200 history lines are tiles 0 to 3, each 1000 pixels tall. Only tile 3 is within a
        // viewport of the visible part, which starts at about 3900.
        assertEquals(listOf(1_150L), host.tileRequests)
    }

    @Test
    fun draggingDownScrollsBackThroughTheHistory() {
        setUp()
        // Far enough to clamp at the top, whatever the density.
        repeat(10) { drag(400f, 100f, 580f) }
        assertEquals(listOf(1_150L, 1_100L, 1_050L, 1_000L), host.tileRequests.distinct())
        assertTrue(host.tileRequests.toString(), 1_000L in host.tileRequests)
        assertEquals(emptyList<Pair<Boolean, Int>>(), host.wheels)
    }

    @Test
    fun onTheAlternateScreenDraggingTurnsTheWheel() {
        host.layout = host.layout!!.copy(altScreen = true, scrollWheelReporting = true)
        host.wheelMode = true
        setUp()
        // Finger down reveals older content: wheel up, one notch per 20-pixel line.
        drag(400f, 100f, 300f)
        assertTrue(host.wheels.toString(), host.wheels.isNotEmpty() && host.wheels.all { it.first })
        assertEquals(10, host.wheels.sumOf { it.second })
        // No history on the alternate screen.
        assertEquals(emptyList<Long>(), host.tileRequests)
    }

    @Test
    fun aTapTypesOrClearsTheSelection() {
        setUp()
        tap(400f, 300f)
        assertEquals(1, host.taps)
        host.selection = CompanionSelectionRange(CompanionSelectionPoint(1_210, 2), CompanionSelectionPoint(1_212, 5))
        tap(400f, 300f)
        assertEquals(1, host.taps)
        assertEquals(1, host.clears)
    }

    @Test
    fun draggingTheEndHandleReanchorsAtTheStartAndExtends() {
        host.selection = CompanionSelectionRange(CompanionSelectionPoint(1_210, 2), CompanionSelectionPoint(1_212, 5))
        setUp()
        // The end handle is at the bottom right of (1212, 5): x = margin 5 + 6 cells of 10, y = line 213.
        val endX = 5f + 60f
        val endY = 213 * 20f - pinnedScrollY
        onMain {
            val t = SystemClock.uptimeMillis()
            touch(MotionEvent.ACTION_DOWN, endX, endY, t)
            // Two lines down and three columns right.
            touch(MotionEvent.ACTION_MOVE, endX + 30f, endY + 40f, t)
            touch(MotionEvent.ACTION_UP, endX + 30f, endY + 40f, t)
        }
        assertEquals(
            listOf(
                CompanionSelectionPhase.BEGIN to CompanionSelectionPoint(1_210, 2),
                CompanionSelectionPhase.MOVE to CompanionSelectionPoint(1_212, 5),
                CompanionSelectionPhase.MOVE to CompanionSelectionPoint(1_214, 8),
                CompanionSelectionPhase.END to CompanionSelectionPoint(1_214, 8),
            ),
            host.selectionSends,
        )
        // A handle drag doesn't also type.
        assertEquals(0, host.taps)
    }

    private fun loadEveryTile() {
        repeat(10) { drag(400f, 100f, 580f) }
        onMain {
            for ((first, lines) in host.tileRequestSizes.toList()) {
                val bitmap = Bitmap.createBitmap(810, lines * 20, Bitmap.Config.ARGB_8888)
                host.tileCompletions.getValue(first)(HistoryTileStore.Outcome.Loaded(HistoryTileStore.Tile(bitmap, first, lines)))
            }
        }
        host.tileRequestSizes.clear()
    }

    @Test
    fun aTrimArrivingAfterTheOutputItTrimmedForKeepsTheTiles() {
        setUp()
        loadEveryTile()
        // Ten new lines show in the video first, and the canvas lays them out...
        host.liveTop = 1_210
        onMain { view.applyLayout() }
        // ...then the extent update says ten scrolled off the top.
        host.layout = host.layout!!.copy(firstAbsLine = 1_010)
        onMain { view.applyLayout() }
        drag(400f, 300f, 310f)
        assertEquals(listOf(1_010L to 40), host.tileRequestSizes)
    }

    @Test
    fun trimmingRefetchesOnlyTheCutTile() {
        setUp()
        // Scroll to the top, and answer every request.
        repeat(10) { drag(400f, 100f, 580f) }
        onMain {
            for ((first, lines) in host.tileRequestSizes.toList()) {
                val bitmap = Bitmap.createBitmap(810, lines * 20, Bitmap.Config.ARGB_8888)
                host.tileCompletions.getValue(first)(HistoryTileStore.Outcome.Loaded(HistoryTileStore.Tile(bitmap, first, lines)))
            }
        }
        host.tileRequestSizes.clear()
        // Ten lines scroll off the top as ten more arrive at the bottom.
        host.layout = host.layout!!.copy(firstAbsLine = 1_010)
        host.liveTop = 1_210
        onMain { view.applyLayout() }
        // Scroll a little to make the canvas look at its tiles again.
        drag(400f, 300f, 310f)
        // The first tile now starts at 1,010; tiles 1,050 and on still hold the same lines.
        assertEquals(listOf(1_010L to 40), host.tileRequestSizes)
    }

    @Test
    fun aTapOnAWebPageClicksItWhereTapped() {
        host.isBrowser = true
        host.layout = host.layout!!.copy(imageWidth = 1_620, imageHeight = 1_200)
        setUp()
        // The 1620x1200 page fits the 810x600 view at half size.
        tap(405f, 300f)
        assertEquals(listOf(810.0 to 600.0), host.browserTaps)
        assertEquals(0, host.taps)
    }
}
