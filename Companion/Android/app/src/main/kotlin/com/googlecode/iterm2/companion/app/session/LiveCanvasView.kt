package com.googlecode.iterm2.companion.app.session

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.SurfaceTexture
import android.os.SystemClock
import android.view.ActionMode
import android.view.GestureDetector
import android.view.Menu
import android.view.MenuItem
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.widget.Magnifier
import android.widget.OverScroller
import androidx.core.graphics.withTranslation
import com.googlecode.iterm2.companion.app.model.HistoryTileStore
import com.googlecode.iterm2.companion.wire.CompanionSelectionPhase
import com.googlecode.iterm2.companion.wire.CompanionSelectionPoint
import com.googlecode.iterm2.companion.wire.CompanionSelectionRange
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** What the live canvas needs from the app. Main thread only. */
interface LiveCanvasHost {
    /** The terminal layout, or null before a configuration with geometry. */
    val layout: LiveCanvasLayout?
    val liveTop: Long
    val isBrowser: Boolean
    val browserEditing: Boolean
    val selection: CompanionSelectionRange?
    val selectionSupported: Boolean
    val wheelMode: Boolean
    val clipboardHasText: Boolean

    fun rowEdges(absLine: Long): List<Double>?
    fun cachedTile(firstAbsLine: Long): HistoryTileStore.Tile<Bitmap>?
    fun invalidateTile(firstAbsLine: Long)
    fun requestTile(firstAbsLine: Long, lineCount: Int, completion: (HistoryTileStore.Outcome<Bitmap>) -> Unit)
    fun cancelPendingTiles(firstAbsLines: Set<Long>)
    fun sendSelection(phase: CompanionSelectionPhase, point: CompanionSelectionPoint)
    fun clearSelection()
    fun copySelection()
    fun selectAll()
    fun paste()
    fun wheel(up: Boolean, lines: Int)
    fun browserTap(x: Double, y: Double)
    fun browserScroll(x: Double, y: Double, deltaX: Double, deltaY: Double)

    /** A tap that means “type here”. */
    fun tapToType()
}

/**
 * The live session as a scrollable, zoomable document, port of SessionView.swift's
 * LiveCanvas: scrollback tiles above, the live video as a band at the bottom. A pinch
 * zooms, a drag scrolls, and a long press starts a selection that the same drag extends,
 * with a magnifier, draggable handles and the floating Copy menu.
 *
 * On the alternate screen with wheel reporting, a drag past the top or bottom becomes
 * mouse-wheel input. On a web page, taps click it and drags scroll it.
 */
@SuppressLint("ViewConstructor")
class LiveCanvasView(context: Context, private val host: LiveCanvasHost) : ViewGroup(context) {
    private val density = resources.displayMetrics.density
    private val textureView = TextureView(context)
    private val scroll = CanvasScroll()
    private val scroller = OverScroller(context)
    private var document: CanvasDocument? = null

    /** Where the video is in the document at zoom 1. */
    private val videoRect = RectF()
    private var appliedKey = ""
    private var didScrollToBottom = false
    private var laidOutFirstAbsLine: Long? = null
    /** The absolute line just past the laid-out document; it only goes down when the Mac clears. */
    private var laidOutEnd = 0L
    private var laidOutGeneration: UInt? = null

    /** Called with the decoder's surface when it is ready, and with null when it goes away. */
    var onSurface: ((Surface?) -> Unit)? = null
    private var surface: Surface? = null

    // History tiles, keyed by tile number (see CanvasDocument.tileIndex).
    private class TileSlot {
        var bitmap: Bitmap? = null

        /** The lines [bitmap] shows, which can differ from the tile's lines now that it grew or was trimmed. */
        var shownFirst = 0L
        var shownLines = 0

        /** The image no longer matches, such as after a selection change, and is shown only until its replacement comes. */
        var stale = false
        var requested = false
        var failed = false

        /** The request [bitmap] answered. The Mac may clamp a reply; asking the same again gets the same. */
        var answeredFirst = -1L
        var answeredLines = -1

        /** The request that failed; a different one, after the tile's lines change, is worth trying. */
        var failedFirst = -1L
        var failedLines = -1

        fun show(tile: HistoryTileStore.Tile<Bitmap>) {
            bitmap = tile.image
            shownFirst = tile.firstAbsLine
            shownLines = tile.lineCount
            stale = false
            failed = false
        }

        fun isCurrent(first: Long, lines: Int) =
            bitmap != null && !stale && ((shownFirst == first && shownLines == lines) || (answeredFirst == first && answeredLines == lines))
    }

    private val tiles = HashMap<Int, TileSlot>()
    private val tileToken = HashMap<Int, Int>()
    private var tileTokenCounter = 0
    private var selectedTileIndices: Set<Int> = emptySet()
    private var lastSelection: CompanionSelectionRange? = null
    private var tileRefreshScheduled = false

    // Selection.
    private var selecting = false

    /** The handle being dragged: true for the start, false for the end, null for none. */
    private var draggingStart: Boolean? = null
    private var lastDragPoint: CompanionSelectionPoint? = null
    private var dragScreenX = 0f
    private var dragScreenY = 0f
    private var magnifier: Magnifier? = null
    private var actionMode: ActionMode? = null
    private val menuAnchor = Rect()

    // Wheel and browser scrolling.
    private val wheel = WheelAccumulator()
    private var browserPending = FloatArray(2)
    private var browserVelocity = FloatArray(2)
    private var browserPoint = DoubleArray(2)
    private var browserTicking = false
    private var browserLastTickMillis = 0L
    private var browserPanSawPinch = false

    private val tilePaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val tileRect = RectF()
    private val tileSource = Rect()
    private val placeholderPaint = Paint().apply { color = Color.rgb(24, 24, 24) }
    private val failedPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.GRAY
        textAlign = Paint.Align.CENTER
        textSize = 14 * density
    }
    private val handleFill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val handleStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2 * density
    }

    /** Extra room below the last line. */
    private val bottomMargin = 8 * density
    private val handleRadius = 9 * density
    private val handleTouchRadius = 24 * density
    private val loupeSize = 120 * density

    init {
        setWillNotDraw(false)
        setBackgroundColor(Color.BLACK)
        handleStroke.color = context.getColor(android.R.color.holo_blue_light)
        textureView.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
                surface = Surface(texture).also { onSurface?.invoke(it) }
            }

            override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit

            override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
                // The decoder must let go before the surface is released.
                onSurface?.invoke(null)
                surface?.release()
                surface = null
                return true
            }

            override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
        }
        addView(textureView)
    }

    var failedTileText: String = ""

    // region Layout

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
        textureView.measure(
            MeasureSpec.makeMeasureSpec(max(1, videoRect.width().toInt()), MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(max(1, videoRect.height().toInt()), MeasureSpec.EXACTLY),
        )
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        textureView.layout(0, 0, textureView.measuredWidth, textureView.measuredHeight)
        positionVideo()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        applyLayout()
    }

    private val growth = object : Runnable {
        override fun run() {
            growthTick()
            postDelayed(this, GROWTH_INTERVAL_MILLIS)
        }
    }

    // The growth tick runs only while the view can be seen: a backgrounded activity keeps its
    // views attached, and the tick would wake the main thread four times a second for nothing.
    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        removeCallbacks(growth)
        if (visibility == VISIBLE) {
            postDelayed(growth, GROWTH_INTERVAL_MILLIS)
        } else {
            // Let tile images go while out of sight: megabytes each, and a backgrounded app holding
            // them is a target for the low-memory killer. The next layout fetches them again.
            tiles.clear()
            tileToken.clear()
            appliedKey = ""
        }
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(growth)
        stopBrowserScrolling()
        magnifier?.dismiss()
        actionMode?.finish()
        super.onDetachedFromWindow()
    }

    private val isInteracting: Boolean
        get() = selecting || draggingStart != null || !scroller.isFinished || touching

    private var touching = false

    /** Grows the document as the live top advances, but never mid-gesture, which would jolt. */
    private fun growthTick() {
        // Without a stream (paused, or between streams) there is nothing to grow or fetch.
        if (isInteracting || host.layout == null) return
        refreshTiles()
        applyLayout()
    }

    /**
     * Lays out the document: history on top, the live band at the bottom. A view pinned to the
     * bottom stays there as the document grows (following the output); otherwise the offset is
     * kept, since the content above is unchanged.
     */
    fun applyLayout() {
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0 || h <= 0) return
        val layout = host.layout
        if (host.isBrowser) {
            applyBrowserLayout(w, h, layout)
            return
        }
        if (layout == null || layout.imageWidth <= 0 || layout.rows <= 0 || layout.totalLines <= 0) {
            // No geometry yet, or paused: the video fills the view, and tile images are let go.
            document = null
            tiles.clear()
            val key = "none|${w}x$h"
            if (key == appliedKey) return
            appliedKey = key
            scroll.setContent(w, h, w, h, CanvasInsets(), 1f, pinToBottom = false)
            setVideoRect(0f, 0f, w, h)
            return
        }
        val doc = CanvasDocument(layout, w, host.liveTop)
        val insets = CanvasInsets(bottom = bottomMargin)
        val key = "$w x $h|$layout|${doc.totalLines}"
        if (key == appliedKey) return
        val wasPinned = scroll.isPinnedToBottom
        appliedKey = key

        // Tiles no longer show valid content when the document shrank (a clear) or the
        // generation changed (a reflow renders every line anew). Trimming only retires the
        // tiles above the new origin: the rest hold the same lines, and the first, now
        // shorter, fetches again because its line count changed.
        // Measured at the end: the document's own line count follows the live top, which can run
        // ahead of a trim's extent update, and would seem to shrink when the update comes.
        val end = layout.firstAbsLine + doc.totalLines
        val shrank = end < laidOutEnd
        val generationChanged = laidOutGeneration != null && laidOutGeneration != layout.generation
        val previousFirst = laidOutFirstAbsLine
        if (previousFirst != null && (previousFirst > layout.firstAbsLine || shrank || generationChanged)) {
            tiles.clear()
            tileToken.clear()
            selectedTileIndices = emptySet()
            lastSelection = null
        } else if (previousFirst != null && previousFirst < layout.firstAbsLine) {
            // The cut first tile keeps its image, drawn from the new origin down, until it refetches.
            val firstTile = (layout.firstAbsLine / CanvasDocument.LINES_PER_TILE).toInt()
            tiles.keys.removeAll { it < firstTile }
        }
        laidOutFirstAbsLine = layout.firstAbsLine
        laidOutEnd = end
        laidOutGeneration = layout.generation

        document = doc
        val maxZoom = max(1f, 4f * layout.imageWidth / w)
        scroll.setContent(w, h, w, doc.height, insets, maxZoom, pinToBottom = didScrollToBottom && wasPinned)
        if (!didScrollToBottom) {
            didScrollToBottom = true
            scroll.scrollToBottom(resetHorizontal = true)
        }
        setVideoRect(0f, doc.videoTop, w, doc.videoTop + doc.videoHeight)
        selectionChanged()
        refreshTiles()
        invalidate()
    }

    /** A web page has no scrollback: the canvas is just the page, fit to the view. */
    private fun applyBrowserLayout(w: Float, h: Float, layout: LiveCanvasLayout?) {
        document = null
        val imageWidth = layout?.imageWidth ?: 0
        val imageHeight = layout?.imageHeight ?: 0
        val key = "browser|${w}x$h|${imageWidth}x$imageHeight"
        if (key == appliedKey) return
        appliedKey = key
        var maxZoom = 1f
        if (imageWidth > 0 && imageHeight > 0) {
            val fit = min(w / imageWidth, h / imageHeight)
            // Zoom until one Mac pixel covers four of the phone's, as for a terminal.
            maxZoom = max(1f, 4f / fit)
            val vw = imageWidth * fit
            val vh = imageHeight * fit
            setVideoRect((w - vw) / 2, (h - vh) / 2, (w + vw) / 2, (h + vh) / 2)
        } else {
            setVideoRect(0f, 0f, w, h)
        }
        scroll.setContent(w, h, w, h, CanvasInsets(), maxZoom, pinToBottom = false)
        scroll.scrollTo(0f, 0f)
        invalidate()
    }

    private fun setVideoRect(left: Float, top: Float, right: Float, bottom: Float) {
        val sizeChanged = videoRect.width() != right - left || videoRect.height() != bottom - top
        videoRect.set(left, top, right, bottom)
        if (sizeChanged) requestLayout()
        positionVideo()
    }

    /** Places the video where the scroll and zoom put its band. */
    private fun positionVideo() {
        textureView.pivotX = 0f
        textureView.pivotY = 0f
        textureView.scaleX = scroll.zoom
        textureView.scaleY = scroll.zoom
        textureView.translationX = scroll.toScreenX(videoRect.left)
        textureView.translationY = scroll.toScreenY(videoRect.top)
    }

    private fun scrolled() {
        positionVideo()
        refreshTiles()
        invalidate()
    }

    override fun computeScroll() {
        if (scroller.computeScrollOffset()) {
            scroll.scrollTo(scroller.currX.toFloat(), scroller.currY.toFloat())
            scrolled()
            postInvalidateOnAnimation()
        }
    }

    // endregion

    // region Tiles

    private fun expectedLines(index: Int): Int = document?.tileLines(index) ?: 0

    private fun nextTileToken(index: Int): Int {
        tileTokenCounter += 1
        tileToken[index] = tileTokenCounter
        return tileTokenCounter
    }

    /** Coalesces a refresh after the throttle had to turn tiles away. */
    fun scheduleTileRefresh() {
        if (tileRefreshScheduled) return
        tileRefreshScheduled = true
        post {
            tileRefreshScheduled = false
            refreshTiles()
        }
    }

    /**
     * Fetches the tiles around the visible history, refetches any whose line count grew,
     * and drops far-away ones. A tile whose fetch failed is left alone until it is tapped or
     * its lines change, so scrolling past it doesn't download it again and again.
     */
    private fun refreshTiles() {
        val doc = document ?: return
        if (doc.historyLines <= 0 || doc.pixelsPerLine <= 0) return
        val range = doc.tilesToShow(scroll.visibleDocumentTop, scroll.visibleDocumentHeight)
        for (index in range) {
            val expected = expectedLines(index)
            if (expected <= 0) continue
            val slot = tiles.getOrPut(index) { TileSlot() }
            val absLine = doc.tileFirstAbsLine(index)
            // Looked up even for a current slot, which keeps its entry, and row layouts, fresh in the store.
            val cached = host.cachedTile(absLine)
            // What is showing is still right even if the store has since let it go.
            if (slot.isCurrent(absLine, expected)) continue
            if (cached != null && !slot.stale && cached.firstAbsLine == absLine && cached.lineCount == expected) {
                slot.show(cached)
                continue
            }
            if (slot.failed && (slot.failedFirst != absLine || slot.failedLines != expected)) slot.failed = false
            if (slot.requested || slot.failed) continue
            // Missing, or grown since its fetch: render it for the current count, showing the old image meanwhile.
            slot.requested = true
            val token = nextTileToken(index)
            host.invalidateTile(absLine)
            host.requestTile(absLine, expected) { outcome -> tileArrived(index, token, absLine, expected, outcome) }
        }
        // Drop tiles two viewports away, and queued requests for them. Fetching reaches one viewport
        // out, so the margin keeps a tile from going and coming back with a small scroll.
        val visibleTop = scroll.visibleDocumentTop
        val visibleHeight = scroll.visibleDocumentHeight
        val keepTop = visibleTop - 2 * visibleHeight
        val keepBottom = visibleTop + 3 * visibleHeight
        val discarded = HashSet<Long>()
        val iterator = tiles.entries.iterator()
        while (iterator.hasNext()) {
            val (index, _) = iterator.next()
            val lines = doc.tileLines(index)
            if (lines <= 0 || doc.tileBottom(index) < keepTop || doc.tileTop(index) > keepBottom) {
                iterator.remove()
                discarded += doc.tileFirstAbsLine(index)
            }
        }
        host.cancelPendingTiles(discarded)
    }

    private fun tileArrived(index: Int, token: Int, first: Long, expected: Int, outcome: HistoryTileStore.Outcome<Bitmap>) {
        // A newer request for this tile supersedes this reply.
        if (tileToken[index] != token) return
        val slot = tiles[index] ?: return
        slot.requested = false
        when (outcome) {
            is HistoryTileStore.Outcome.Loaded -> {
                slot.show(outcome.tile)
                slot.answeredFirst = first
                slot.answeredLines = expected
                invalidate()
                // The tile grew or was trimmed while in flight: catch up. A reply the Mac clamped
                // waits for the extent update that explains it.
                if (expectedLines(index) != expected || document?.tileFirstAbsLine(index) != first) refreshTiles()
            }
            HistoryTileStore.Outcome.Throttled -> Unit
            HistoryTileStore.Outcome.Failed -> {
                if (expectedLines(index) != expected) {
                    refreshTiles()
                } else {
                    slot.failed = true
                    slot.failedFirst = first
                    slot.failedLines = expected
                    invalidate()
                }
            }
        }
    }

    /**
     * The Mac draws the selection into history tiles, so a selection change makes the tiles
     * whose highlight changed fetch again: those that entered or left it, and those holding
     * either end, old or new.
     */
    fun selectionChanged() {
        val selection = host.selection
        // The Mac can clear the selection on its own; its menu goes with it.
        if (selection == null) actionMode?.finish()
        if (selection != null && !selecting && draggingStart == null) pendingMenu?.let { (x, y) -> showEditMenu(x, y) }
        pendingMenu = null
        if (selection == lastSelection) {
            invalidate()
            return
        }
        val doc = document
        if (doc == null) {
            lastSelection = selection
            invalidate()
            return
        }
        val newTiles = selection?.let { doc.tileIndices(it.start.absLine, it.end.absLine) } ?: emptySet()
        val affected = (newTiles - selectedTileIndices) + (selectedTileIndices - newTiles) +
            listOfNotNull(selection?.start?.absLine, selection?.end?.absLine, lastSelection?.start?.absLine, lastSelection?.end?.absLine)
                .mapNotNull { doc.tileIndex(it) }
        selectedTileIndices = newTiles
        lastSelection = selection
        for (index in affected) {
            host.invalidateTile(doc.tileFirstAbsLine(index))
            tiles[index]?.let {
                it.stale = true
                it.requested = false
            }
            nextTileToken(index)
        }
        if (affected.isNotEmpty()) refreshTiles()
        invalidate()
    }

    // endregion

    // region Drawing

    override fun onDraw(canvas: Canvas) {
        val doc = document ?: return
        val width = scroll.contentWidth
        canvas.withTranslation(-scroll.scrollX, -scroll.scrollY) {
            scale(scroll.zoom, scroll.zoom)
            val origin = doc.layout.firstAbsLine
            for ((index, slot) in tiles) {
                val first = doc.tileFirstAbsLine(index)
                val lines = doc.tileLines(index)
                val bitmap = slot.bitmap
                // Draw the lines the image has that the tile still holds: an image fetched before a
                // trim starts above the tile, and one fetched before the tile grew ends short of it.
                val start = max(first, slot.shownFirst)
                val end = min(first + lines, slot.shownFirst + slot.shownLines)
                if (bitmap != null && !bitmap.isRecycled && slot.shownLines > 0 && start < end) {
                    val rowHeight = bitmap.height.toFloat() / slot.shownLines
                    tileSource.set(0, ((start - slot.shownFirst) * rowHeight).toInt(), bitmap.width, ((end - slot.shownFirst) * rowHeight).toInt())
                    tileRect.set(0f, (start - origin) * doc.pixelsPerLine, width, (end - origin) * doc.pixelsPerLine)
                    drawBitmap(bitmap, tileSource, tileRect, tilePaint)
                } else {
                    tileRect.set(0f, doc.tileTop(index), width, doc.tileBottom(index))
                    drawRect(tileRect, placeholderPaint)
                    if (slot.failed) drawText(failedTileText, tileRect.centerX(), tileRect.centerY(), failedPaint)
                }
            }
        }
    }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)
        drawHandles(canvas)
    }

    private fun handlePositions(): Pair<FloatArray, FloatArray>? {
        val doc = document ?: return null
        val selection = host.selection ?: return null
        if (!doc.isUsable) return null
        val (sx, sy) = doc.cornerPoint(selection.start, rightEdge = false, bottomEdge = false, rowEdges = host::rowEdges)
        val (ex, ey) = doc.cornerPoint(selection.end, rightEdge = true, bottomEdge = true, rowEdges = host::rowEdges)
        return Pair(
            floatArrayOf(scroll.toScreenX(sx), scroll.toScreenY(sy)),
            floatArrayOf(scroll.toScreenX(ex), scroll.toScreenY(ey)),
        )
    }

    private fun drawHandles(canvas: Canvas) {
        // Hidden while a long press draws out a fresh selection: the magnifier leads there.
        if (selecting) return
        val (start, end) = handlePositions() ?: return
        val startPoint = if (draggingStart == true) floatArrayOf(dragScreenX, dragScreenY) else start
        val endPoint = if (draggingStart == false) floatArrayOf(dragScreenX, dragScreenY) else end
        for (p in listOf(startPoint, endPoint)) {
            canvas.drawCircle(p[0], p[1], handleRadius, handleFill)
            canvas.drawCircle(p[0], p[1], handleRadius - handleStroke.strokeWidth / 2, handleStroke)
        }
    }

    // endregion

    // region Gestures

    private val scaleDetector = ScaleGestureDetector(
        context,
        object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
            override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
                browserPanSawPinch = true
                return !selecting && draggingStart == null
            }

            override fun onScale(detector: ScaleGestureDetector): Boolean {
                scroll.zoomBy(detector.scaleFactor, detector.focusX, detector.focusY)
                scrolled()
                return true
            }
        },
    )

    private val gestures = GestureDetector(
        context,
        object : GestureDetector.SimpleOnGestureListener() {
            override fun onDown(e: MotionEvent): Boolean {
                scroller.forceFinished(true)
                browserVelocity = FloatArray(2)
                return true
            }

            override fun onSingleTapUp(e: MotionEvent): Boolean {
                tapped(e.x, e.y)
                return true
            }

            override fun onScroll(e1: MotionEvent?, e2: MotionEvent, distanceX: Float, distanceY: Float): Boolean {
                if (scaleDetector.isInProgress || e2.pointerCount > 1) return true
                panned(-distanceX, -distanceY)
                return true
            }

            override fun onFling(e1: MotionEvent?, e2: MotionEvent, velocityX: Float, velocityY: Float): Boolean {
                if (browserPanSawPinch) return true
                if (host.isBrowser) {
                    // Coast only when the whole page fits; when zoomed in the fling pans the zoomed view.
                    if (scroll.zoom <= 1.001f) {
                        val scale = imagePixelsPerScreenPixel()
                        browserVelocity = floatArrayOf(-velocityX * scale, -velocityY * scale)
                        startBrowserScrolling()
                        return true
                    }
                }
                scroller.fling(
                    scroll.scrollX.toInt(), scroll.scrollY.toInt(), -velocityX.toInt(), -velocityY.toInt(),
                    scroll.minScrollX.toInt(), scroll.maxScrollX.toInt(), scroll.minScrollY.toInt(), scroll.maxScrollY.toInt(),
                )
                postInvalidateOnAnimation()
                return true
            }

            override fun onLongPress(e: MotionEvent) {
                if (host.isBrowser || !host.selectionSupported || scaleDetector.isInProgress) return
                beginSelection(e.x, e.y)
            }
        },
    )

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                touching = true
                browserPanSawPinch = false
                wheel.reset()
                draggingStart = handleAt(event.x, event.y)
                if (draggingStart != null) beginHandleDrag(event.x, event.y)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> touching = false
        }
        draggingStart?.let { isStart ->
            handleDrag(event, isStart)
            return true
        }
        if (selecting) {
            extendSelection(event)
            return true
        }
        scaleDetector.onTouchEvent(event)
        gestures.onTouchEvent(event)
        if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
            refreshTiles()
        }
        return true
    }

    private fun panned(dx: Float, dy: Float) {
        when {
            host.isBrowser -> browserPan(dx, dy)
            host.wheelMode -> {
                // Measure the edges before scrolling: only motion pushing past one turns the wheel.
                val atTop = scroll.isAtTop
                val atBottom = scroll.isAtBottom
                if (scroll.scrollBy(dx, dy)) scrolled()
                val lineHeight = document?.pixelsPerLine ?: 0f
                val notches = wheel.accrue(dy, atTop, atBottom, lineHeight)
                if (notches != 0) host.wheel(up = notches > 0, lines = abs(notches))
            }
            else -> if (scroll.scrollBy(dx, dy)) scrolled()
        }
    }

    private fun tapped(x: Float, y: Float) {
        actionMode?.finish()
        if (host.isBrowser) {
            browserVelocity = FloatArray(2)
            val point = imagePoint(x, y) ?: return
            host.browserTap(point[0], point[1])
            // Tapping the field that already has focus changes nothing, so bring the keyboard back here.
            if (host.browserEditing) host.tapToType()
            return
        }
        // A failed tile retries when tapped.
        val doc = document
        if (doc != null) {
            val docY = scroll.toDocumentY(y)
            val slot = doc.tileIndex(doc.layout.firstAbsLine + floor(docY / doc.pixelsPerLine).toLong())?.let { tiles[it] }
            if (slot != null && slot.failed && docY < doc.videoTop) {
                slot.failed = false
                refreshTiles()
                return
            }
        }
        // A tap with a selection only clears it, rather than also raising the keyboard.
        if (host.selection != null) {
            host.clearSelection()
            return
        }
        host.tapToType()
    }

    // endregion

    // region Browser input

    /** The encoded-image pixel under a screen point on the page, or null off it. */
    private fun imagePoint(x: Float, y: Float): DoubleArray? {
        val layout = host.layout ?: return null
        if (videoRect.width() <= 0 || videoRect.height() <= 0) return null
        val docX = scroll.toDocumentX(x)
        val docY = scroll.toDocumentY(y)
        val fx = (docX - videoRect.left) / videoRect.width()
        val fy = (docY - videoRect.top) / videoRect.height()
        return doubleArrayOf(fx.toDouble() * layout.imageWidth, fy.toDouble() * layout.imageHeight)
    }

    /** Encoded-image pixels per screen pixel of finger travel at the current zoom. */
    private fun imagePixelsPerScreenPixel(): Float {
        val layout = host.layout ?: return 0f
        if (videoRect.width() <= 0) return 0f
        return layout.imageWidth / videoRect.width() / scroll.zoom
    }

    /**
     * A drag scrolls the page. Zoomed in, it pans the zoomed view first, and only vertical
     * motion past the top or bottom scrolls the page.
     */
    private fun browserPan(dx: Float, dy: Float) {
        if (browserPanSawPinch) return
        var effectiveX = dx
        var effectiveY = dy
        if (scroll.zoom > 1.001f) {
            val atTop = scroll.isAtTop
            val atBottom = scroll.isAtBottom
            if (scroll.scrollBy(dx, dy)) scrolled()
            effectiveX = 0f
            if (!((dy > 0 && atTop) || (dy < 0 && atBottom))) effectiveY = 0f
        }
        if (effectiveX == 0f && effectiveY == 0f) return
        val scale = imagePixelsPerScreenPixel()
        // Finger down moves the content down, which is a scroll up: negative delta.
        browserPending[0] -= effectiveX * scale
        browserPending[1] -= effectiveY * scale
        startBrowserScrolling()
    }

    /** Sends accumulated scrolling (and momentum after a flick) about 30 times a second, so a fast drag doesn't flood the relay. */
    private val browserTick = object : Runnable {
        override fun run() {
            val now = SystemClock.uptimeMillis()
            val elapsed = ((now - browserLastTickMillis) / 1000f).coerceIn(0f, 0.1f)
            browserLastTickMillis = now
            if (browserVelocity[0] != 0f || browserVelocity[1] != 0f) {
                browserPending[0] += browserVelocity[0] * elapsed
                browserPending[1] += browserVelocity[1] * elapsed
                val decay = BROWSER_DECELERATION.pow(elapsed * 1000)
                browserVelocity[0] *= decay
                browserVelocity[1] *= decay
                if (hypot(browserVelocity[0], browserVelocity[1]) < BROWSER_MIN_VELOCITY) browserVelocity = FloatArray(2)
            }
            // Whole pixels; the remainder carries so slow drags still add up.
            val sendX = browserPending[0].toInt()
            val sendY = browserPending[1].toInt()
            if (sendX != 0 || sendY != 0) {
                browserPending[0] -= sendX
                browserPending[1] -= sendY
                host.browserScroll(browserPoint[0], browserPoint[1], sendX.toDouble(), sendY.toDouble())
            } else if (browserVelocity[0] == 0f && browserVelocity[1] == 0f) {
                browserTicking = false
                return
            }
            postDelayed(this, BROWSER_TICK_MILLIS)
        }
    }

    private fun startBrowserScrolling() {
        if (browserTicking) return
        browserTicking = true
        browserLastTickMillis = SystemClock.uptimeMillis()
        post(browserTick)
    }

    private fun stopBrowserScrolling() {
        removeCallbacks(browserTick)
        browserTicking = false
        browserPending = FloatArray(2)
        browserVelocity = FloatArray(2)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            // A new touch supersedes a menu still waiting for an earlier gesture's selection.
            pendingMenu = null
            dragScreenX = event.x
            dragScreenY = event.y
            if (host.isBrowser) imagePoint(event.x, event.y)?.let { browserPoint = it }
        }
        return super.dispatchTouchEvent(event)
    }

    // endregion

    // region Selection

    private fun beginSelection(x: Float, y: Float) {
        val doc = document ?: return
        val point = doc.selectionPoint(scroll.toDocumentX(x), scroll.toDocumentY(y), host::rowEdges) ?: return
        selecting = true
        actionMode?.finish()
        lastDragPoint = point
        host.sendSelection(CompanionSelectionPhase.BEGIN, point)
        showMagnifier(x, y)
        invalidate()
    }

    private fun extendSelection(event: MotionEvent) {
        val doc = document ?: return
        val point = doc.selectionPoint(scroll.toDocumentX(event.x), scroll.toDocumentY(event.y), host::rowEdges)
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                if (point != null) {
                    lastDragPoint = point
                    host.sendSelection(CompanionSelectionPhase.MOVE, point)
                }
                showMagnifier(event.x, event.y)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                selecting = false
                // Always finish with a point, so the Mac doesn't leave the selection live.
                (point ?: lastDragPoint)?.let { host.sendSelection(CompanionSelectionPhase.END, it) }
                lastDragPoint = null
                dismissMagnifier()
                offerEditMenu(event.x, event.y)
                invalidate()
            }
        }
    }

    /** Which handle is under a touch: true for the start, false for the end, null for neither. */
    private fun handleAt(x: Float, y: Float): Boolean? {
        if (host.isBrowser) return null
        val (start, end) = handlePositions() ?: return null
        val toStart = hypot(x - start[0], y - start[1])
        val toEnd = hypot(x - end[0], y - end[1])
        return when {
            toEnd <= handleTouchRadius && toEnd <= toStart -> false
            toStart <= handleTouchRadius -> true
            else -> null
        }
    }

    /**
     * Grabbing a handle restarts the selection from the exact current ends, anchored at the
     * other handle, so a grab never moves it.
     */
    private fun beginHandleDrag(x: Float, y: Float) {
        val selection = host.selection ?: run {
            draggingStart = null
            return
        }
        val isStart = draggingStart == true
        actionMode?.finish()
        scroller.forceFinished(true)
        val live = if (isStart) selection.start else selection.end
        host.sendSelection(CompanionSelectionPhase.BEGIN, if (isStart) selection.end else selection.start)
        host.sendSelection(CompanionSelectionPhase.MOVE, live)
        lastDragPoint = live
        dragScreenX = x
        dragScreenY = y
        showMagnifier(x, y)
    }

    private fun handleDrag(event: MotionEvent, isStart: Boolean) {
        val doc = document
        val point = doc?.handlePoint(scroll.toDocumentX(event.x), scroll.toDocumentY(event.y), isStart, host::rowEdges)
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                dragScreenX = event.x
                dragScreenY = event.y
                if (point != null) {
                    lastDragPoint = point
                    host.sendSelection(CompanionSelectionPhase.MOVE, point)
                }
                showMagnifier(event.x, event.y)
                invalidate()
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                draggingStart = null
                (point ?: lastDragPoint)?.let { host.sendSelection(CompanionSelectionPhase.END, it) }
                lastDragPoint = null
                dismissMagnifier()
                offerEditMenu(event.x, event.y)
                invalidate()
            }
        }
    }

    private fun showMagnifier(x: Float, y: Float) {
        val doc = document ?: return
        val cellHeight = doc.pixelsPerLine * scroll.zoom
        if (cellHeight <= 0) return
        val m = magnifier ?: Magnifier.Builder(this)
            .setSize(loupeSize.toInt(), loupeSize.toInt())
            .setCornerRadius(loupeSize / 2)
            .setDefaultSourceToMagnifierOffset(0, -(loupeSize / 2 + 24 * density).toInt())
            .build()
            .also { magnifier = it }
        // About four lines across the loupe, as on iOS.
        m.zoom = (loupeSize / (4 * cellHeight)).coerceIn(1f, 10f)
        m.show(x, y)
    }

    private fun dismissMagnifier() {
        magnifier?.dismiss()
    }

    /** Where the edit menu goes once the Mac reports the selection a gesture made, or null. */
    private var pendingMenu: Pair<Float, Float>? = null

    /** Shows the edit menu now if there is a selection, or when one arrives: a long press on nothing selects nothing. */
    private fun offerEditMenu(x: Float, y: Float) {
        if (host.selection != null) {
            pendingMenu = null
            showEditMenu(x, y)
        } else {
            pendingMenu = x to y
        }
    }

    private fun showEditMenu(x: Float, y: Float) {
        val inset = (8 * density).toInt()
        val cx = x.toInt().coerceIn(inset, max(inset, width - inset))
        val cy = y.toInt().coerceIn(inset, max(inset, height - inset))
        menuAnchor.set(cx - 1, cy - 1, cx + 1, cy + 1)
        actionMode?.finish()
        actionMode = startActionMode(
            object : ActionMode.Callback2() {
                override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
                    menu.add(Menu.NONE, MENU_COPY, 0, android.R.string.copy)
                    menu.add(Menu.NONE, MENU_SELECT_ALL, 1, android.R.string.selectAll)
                    if (host.clipboardHasText) menu.add(Menu.NONE, MENU_PASTE, 2, android.R.string.paste)
                    return true
                }

                override fun onPrepareActionMode(mode: ActionMode, menu: Menu) = false

                override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
                    when (item.itemId) {
                        MENU_COPY -> host.copySelection()
                        MENU_SELECT_ALL -> host.selectAll()
                        MENU_PASTE -> host.paste()
                        else -> return false
                    }
                    mode.finish()
                    return true
                }

                override fun onDestroyActionMode(mode: ActionMode) {
                    if (actionMode === mode) actionMode = null
                }

                override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
                    outRect.set(menuAnchor)
                }
            },
            ActionMode.TYPE_FLOATING,
        )
    }

    // endregion

    private companion object {
        const val GROWTH_INTERVAL_MILLIS = 250L
        const val BROWSER_TICK_MILLIS = 33L

        /** UIScrollView's normal deceleration: velocity keeps this fraction per millisecond. */
        const val BROWSER_DECELERATION = 0.998f

        /** Momentum below this many encoded-image pixels a second stops. */
        const val BROWSER_MIN_VELOCITY = 30f
        const val MENU_COPY = 1
        const val MENU_SELECT_ALL = 2
        const val MENU_PASTE = 3
    }
}
