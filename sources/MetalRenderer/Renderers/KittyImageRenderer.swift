//
//  KittyImageRenderer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/26/24.
//

import Foundation

@objc(iTermKittyPlaceholderDrawIndex)
class KittyPlaceholderDrawIndex: NSObject {
    private struct Key: Hashable {
        let imageID: UInt32
        let placementID: UInt32
    }

    // The virtual placements of the screen in use.
    private var draws = [Key: iTermKittyImageDraw]()
    // The virtual placements of the screen not in use (see iTermKittyImageDraw.fromHiddenScreen).
    private var hiddenScreenDraws = [Key: iTermKittyImageDraw]()
    // The lines of the scrollback that the screen not in use wrote, whose placeholder cells name
    // that screen's images.
    private let hiddenScreenLines: KittyLineSet?

    // Finds the virtual placement that Unicode placeholder cells show, as kitty's
    // grman_put_cell_image does. Placeholders that name a placement id show the image's virtual
    // placement with that id, or nothing when it has none. Placeholders with placement id 0 show
    // one of the image's virtual placements: kitty takes the first in its own unordered table,
    // and this takes the first in the order of `draws`.
    @objc(initWithDraws:)
    convenience init(draws: [iTermKittyImageDraw]) {
        self.init(draws: draws, hiddenScreenLines: nil)
    }

    // `hiddenScreenLines` are the lines whose placeholders name the images of the screen not in
    // use, whose virtual placements are the draws marked fromHiddenScreen.
    @objc(initWithDraws:hiddenScreenLines:)
    init(draws: [iTermKittyImageDraw], hiddenScreenLines: KittyLineSet?) {
        self.hiddenScreenLines = hiddenScreenLines
        super.init()
        for draw in draws.reversed() where draw.virtual {
            if draw.fromHiddenScreen {
                Self.add(draw, to: &hiddenScreenDraws)
            } else {
                Self.add(draw, to: &self.draws)
            }
        }
    }

    private static func add(_ draw: iTermKittyImageDraw, to dictionary: inout [Key: iTermKittyImageDraw]) {
        if draw.placementID != 0 {
            dictionary[Key(imageID: draw.imageID, placementID: draw.placementID)] = draw
        }
        dictionary[Key(imageID: draw.imageID, placementID: 0)] = draw
    }

    // The virtual placement that placeholders on the screen in use show.
    @objc(drawForImageID:placementID:)
    func draw(imageID: UInt32, placementID: UInt32) -> iTermKittyImageDraw? {
        return draws[Key(imageID: imageID, placementID: placementID)]
    }

    // The virtual placement that placeholders on absolute line `absLine` show: one of the
    // screen not in use when that screen wrote the line into the scrollback, and otherwise one of
    // the screen in use.
    @objc(drawForImageID:placementID:absLine:)
    func draw(imageID: UInt32, placementID: UInt32, absLine: Int64) -> iTermKittyImageDraw? {
        let key = Key(imageID: imageID, placementID: placementID)
        if hiddenScreenLines?.contains(absLine) == true {
            return hiddenScreenDraws[key]
        }
        return draws[key]
    }
}

// Positions, for one frame, the placements that are relative to a virtual placement. As in
// kitty (resolve_cell_ref in graphics.c), such a placement is relative to the topmost row and,
// independently, the leftmost column of the cells where the virtual placement's image is shown by
// Unicode placeholders, and it is not drawn when no such cell is shown.
//
// Only the lines of the frame are scanned. kitty also remembers placeholder cells that have
// scrolled out of view into the scrollback, so when the top of a block of placeholders scrolls
// above the visible area kitty keeps the placement where it was, while here it moves down to the
// topmost placeholder row still visible.
@objc(iTermKittyPlaceholderAnchors)
final class KittyPlaceholderAnchors: NSObject {
    // Used by addRuns(inLine:width:externalAttributes:absLine:) to find the virtual placement
    // that a run shows.
    private let index: KittyPlaceholderDrawIndex?
    // In pixels.
    private let cellSize: NSSize
    // Virtual placement refId -> the topmost absolute line and leftmost column where its image
    // is shown.
    private var anchors = [Int: (line: Int64, column: Int64)]()

    // Whether any of `draws` needs placeholder positions. Renderers scan for placeholders only
    // when this is true.
    @objc(drawsNeedAnchors:)
    static func drawsNeedAnchors(_ draws: [iTermKittyImageDraw]) -> Bool {
        return draws.contains { $0.anchorRefId != 0 }
    }

    // Whether a view that redraws only its changed lines must redraw everything when some line
    // changed. A draw placed by placeholders moves when they do, and its old and new rows need
    // not be among the changed lines, so while any draw is placed that way every change redraws
    // everything. Telling whether the placeholders really moved would mean scanning every
    // visible line on each refresh, which costs about as much as the redraw.
    @objc(refreshNeedsFullRedrawWithDraws:)
    static func refreshNeedsFullRedraw(draws: [iTermKittyImageDraw]) -> Bool {
        return drawsNeedAnchors(draws)
    }

    // `cellSize` is in pixels, the unit of the draws' frames.
    @objc(initWithIndex:cellSize:)
    init(index: KittyPlaceholderDrawIndex?, cellSize: NSSize) {
        self.index = index
        self.cellSize = cellSize
    }

    // Records a run of placeholder cells on absolute line `line`, starting at `column`, that shows
    // `length` columns of row `imageRow` of `draw`'s image box from column `imageColumn`.
    @objc(addRunWithDraw:line:column:imageColumn:imageRow:length:)
    func addRun(draw: iTermKittyImageDraw,
                line: Int64,
                column: Int32,
                imageColumn: Int32,
                imageRow: Int32,
                length: Int32) {
        guard let start = Self.firstCellShowingImage(draw: draw,
                                                     cellSize: cellSize,
                                                     column: Int64(column),
                                                     imageColumn: Int64(imageColumn),
                                                     imageRow: Int64(imageRow),
                                                     length: Int64(length)) else {
            return
        }
        let cell = (line: line + start.rows, column: start.column)
        if let existing = anchors[draw.refId] {
            anchors[draw.refId] = (line: min(existing.line, cell.line), column: min(existing.column, cell.column))
        } else {
            anchors[draw.refId] = cell
        }
    }

    // Calls `body` with each run of placeholder cells in the first `width` cells of `line`, from
    // left to right, as iTermKittyPlaceholderScannerAddCell finds them.
    static func enumerateRuns(inLine line: UnsafePointer<screen_char_t>,
                              width: Int32,
                              externalAttributes: iTermExternalAttributeIndexReading?,
                              _ body: (iTermKittyPlaceholderRun) -> Void) {
        var scanner = iTermKittyPlaceholderScanner()
        iTermKittyPlaceholderScannerInit(&scanner)
        var current: iTermKittyPlaceholderRun?
        for i in 0..<Int(max(0, width)) {
            guard line[i].image != 0 && line[i].virtualPlaceholder != 0 else {
                continue
            }
            var cell = iTermKittyPlaceholderCell()
            guard iTermKittyPlaceholderScannerAddCell(&scanner, line + i, externalAttributes?[i], Int32(i), &cell) else {
                continue
            }
            if !cell.startsRun.boolValue, var run = current {
                run.length += 1
                current = run
                continue
            }
            if let current {
                body(current)
            }
            current = iTermKittyPlaceholderRun(screenColumn: Int32(i),
                                               length: 1,
                                               imageColumn: cell.imageColumn,
                                               imageRow: cell.imageRow,
                                               imageID: cell.imageID,
                                               placementID: cell.placementID)
        }
        if let current {
            body(current)
        }
    }

    // Finds the placeholder runs in a line of `width` cells on absolute line `absLine` and records
    // those that show a virtual placement.
    @objc(addRunsInLine:width:externalAttributes:absLine:)
    func addRuns(inLine line: UnsafePointer<screen_char_t>,
                 width: Int32,
                 externalAttributes: iTermExternalAttributeIndexReading?,
                 absLine: Int64) {
        Self.enumerateRuns(inLine: line, width: width, externalAttributes: externalAttributes) { run in
            // A virtual placement of the screen not shown never anchors a relative placement:
            // refIds are unique only within one screen's store.
            guard let draw = index?.draw(imageID: run.imageID, placementID: run.placementID, absLine: absLine),
                  !draw.fromHiddenScreen else {
                return
            }
            addRun(draw: draw,
                   line: absLine,
                   column: run.screenColumn,
                   imageColumn: run.imageColumn,
                   imageRow: run.imageRow,
                   length: run.length)
        }
    }

    // `draws` with each draw relative to a virtual placement replaced by a copy at its place on
    // the screen, or left out when no placeholder cell of that virtual placement was recorded.
    @objc(positionedDraws:)
    func positionedDraws(_ draws: [iTermKittyImageDraw]) -> [iTermKittyImageDraw] {
        return draws.compactMap { draw in
            guard draw.anchorRefId != 0 else {
                return draw
            }
            guard let anchor = anchors[draw.anchorRefId] else {
                return nil
            }
            return draw.positioned(by: NSPoint(x: CGFloat(anchor.column) * cellSize.width,
                                               y: CGFloat(anchor.line) * cellSize.height))
        }
    }

    // The Metal renderer's positioning: `runs` are the frame's placeholder runs, whose rows count
    // from the frame's first row, absolute line `firstVisibleAbsLine`. A run may cover several
    // rows (see KittyImageRun.rowCount); each row is recorded on its own line.
    static func positionedDraws(_ draws: [iTermKittyImageDraw],
                                runs: [KittyImageRun],
                                firstVisibleAbsLine: Int64,
                                cellSize: NSSize) -> [iTermKittyImageDraw] {
        guard drawsNeedAnchors(draws) else {
            return draws
        }
        let anchors = KittyPlaceholderAnchors(index: nil, cellSize: cellSize)
        for run in runs where !run.draw.fromHiddenScreen {
            for row in 0..<run.rowCount {
                anchors.addRun(draw: run.draw,
                               line: firstVisibleAbsLine + Int64(run.destCoord.y) + Int64(row),
                               column: run.destCoord.x,
                               imageColumn: run.sourceCoord.x,
                               imageRow: run.sourceCoord.y + row,
                               length: run.length)
            }
        }
        return anchors.positionedDraws(draws)
    }

    // The legacy renderer's positioning: scans the lines in `lines`, which count from the first
    // line still in the scrollback, so line n is absolute line n + `totalScrollbackOverflow`.
    // `line` gives a line's cells (or nil) and `externalAttributes` its external attributes.
    @objc(positionedDraws:index:cellSize:lines:totalScrollbackOverflow:width:line:externalAttributes:)
    static func positionedDraws(_ draws: [iTermKittyImageDraw],
                                index: KittyPlaceholderDrawIndex?,
                                cellSize: NSSize,
                                lines: NSRange,
                                totalScrollbackOverflow: Int64,
                                width: Int32,
                                line: (Int32) -> UnsafePointer<screen_char_t>?,
                                externalAttributes: (Int32) -> iTermExternalAttributeIndexReading?) -> [iTermKittyImageDraw] {
        guard drawsNeedAnchors(draws), lines.location != NSNotFound else {
            return draws
        }
        let anchors = KittyPlaceholderAnchors(index: index, cellSize: cellSize)
        for i in lines.location..<NSMaxRange(lines) {
            let lineNumber = Int32(clamping: i)
            guard let cells = line(lineNumber) else {
                continue
            }
            anchors.addRuns(inLine: cells,
                            width: width,
                            externalAttributes: externalAttributes(lineNumber),
                            absLine: Int64(i) + totalScrollbackOverflow)
        }
        return anchors.positionedDraws(draws)
    }

    // The first cell of a run of placeholder cells that shows part of the image, as an offset in
    // columns from the run's first cell and in rows (0 or 1) from its line, or nil when the whole
    // run is in the empty space around the image. This is kitty's grman_put_cell_image: the image
    // is fit, keeping its aspect ratio, in a box of the placement's columns and rows and centered
    // there, and kitty makes no cell image for a run wholly outside the image and starts one that
    // begins in the space left of or above the image at its first cell that reaches the image.
    private static func firstCellShowingImage(draw: iTermKittyImageDraw,
                                              cellSize: NSSize,
                                              column: Int64,
                                              imageColumn: Int64,
                                              imageRow: Int64,
                                              length: Int64) -> (column: Int64, rows: Int64)? {
        let imageWidth = Double(draw.image.size.width)
        let imageHeight = Double(draw.image.size.height)
        let cellWidth = Double(cellSize.width)
        let cellHeight = Double(cellSize.height)
        let boxColumns = Double(draw.placementSize.width)
        let boxRows = Double(draw.placementSize.height)
        guard imageWidth > 0, imageHeight > 0, cellWidth > 0, cellHeight > 0, length > 0 else {
            return nil
        }
        let scale: Double
        var xOffset = 0.0
        var yOffset = 0.0
        if imageWidth * boxRows * cellHeight > imageHeight * boxColumns * cellWidth {
            scale = boxColumns * cellWidth / imageWidth
            yOffset = (boxRows * cellHeight - imageHeight * scale) / 2
        } else {
            scale = boxRows * cellHeight / imageHeight
            xOffset = (boxColumns * cellWidth - imageWidth * scale) / 2
        }
        guard scale > 0 else {
            return nil
        }
        // kitty computes these values in 32-bit floats and this code computes them in 64-bit
        // doubles, so where an edge falls exactly on a cell boundary the two can pick different
        // cells.
        var sourceX = (Double(imageColumn) * cellWidth - xOffset) / scale
        var sourceY = (Double(imageRow) * cellHeight - yOffset) / scale
        var sourceWidth = Double(length) * cellWidth / scale
        var sourceHeight = cellHeight / scale
        var columns = length
        var rows = Int64(1)
        var startColumn = column
        var startRow = Int64(0)
        if sourceX < 0 {
            sourceWidth += sourceX
            let skipped = Int64(floor(-sourceX * scale / cellWidth))
            if columns <= skipped {
                return nil
            }
            startColumn += skipped
            columns -= skipped
            sourceX = 0
        }
        if sourceY < 0 {
            sourceHeight += sourceY
            let skipped = Int64(floor(-sourceY * scale / cellHeight))
            if rows <= skipped {
                return nil
            }
            startRow += skipped
            rows -= skipped
            sourceY = 0
        }
        if sourceX + sourceWidth > imageWidth {
            let redundant = Int64(floor((sourceX + sourceWidth - imageWidth) * scale / cellWidth))
            if columns <= redundant {
                return nil
            }
        }
        if sourceY + sourceHeight > imageHeight {
            let redundant = Int64(floor((sourceY + sourceHeight - imageHeight) * scale / cellHeight))
            if rows <= redundant {
                return nil
            }
        }
        return (startColumn, startRow)
    }
}

// A sequence of draws to perform based on adjacent unicode placeholders.
@objc(iTermKittyImageRun)
class KittyImageRun: NSObject {
    let draw: iTermKittyImageDraw
    let sourceCoord: VT100GridCoord
    let destCoord: VT100GridCoord
    private(set) var length: Int32 = 1
    // The number of rows, one below another, that this run covers with the same columns.
    fileprivate var rowCount: Int32 = 1

    override var description: String {
        return "<KittyImageRun: \(it_addressString) source=\(VT100GridCoordDescription(sourceCoord)) dest=\(VT100GridCoordDescription(destCoord)) draw=\(draw.description)>"
    }
    @objc(initWithDraw:sourceCoord:destCoord:)
    init(draw: iTermKittyImageDraw,
         sourceCoord: VT100GridCoord,
         destCoord: VT100GridCoord) {
        self.draw = draw
        self.sourceCoord = sourceCoord
        self.destCoord = destCoord
    }

    // Builds a run covering `rowCount` rows at once, for tests.
    static func forTesting(draw: iTermKittyImageDraw,
                           sourceCoord: VT100GridCoord,
                           destCoord: VT100GridCoord,
                           rowCount: Int32) -> KittyImageRun {
        let run = KittyImageRun(draw: draw, sourceCoord: sourceCoord, destCoord: destCoord)
        run.rowCount = rowCount
        return run
    }

    @objc(extendWithDraw:sourceCoord:destCoord:)
    func extend(draw: iTermKittyImageDraw, sourceCoord: VT100GridCoord, destCoord: VT100GridCoord) -> Bool {
        guard self.draw === draw,
              self.sourceCoord.y == sourceCoord.y, self.sourceCoord.x + length == sourceCoord.x,
              self.destCoord.y == destCoord.y, self.destCoord.x + length == destCoord.x else {
            return false
        }
        length += 1
        return true
    }
}

@objc(iTermKittyImageRendererTransientState)
class KittyImageRendererTransientState: iTermMetalCellRendererTransientState {
    fileprivate var draws = [iTermKittyImageDraw]()
    // The draws with those relative to a virtual placement put in their place for this frame,
    // from the placeholder runs. Set on the first pass of the frame.
    fileprivate var positionedDraws: [iTermKittyImageDraw]?
    // The absolute line number of the frame's first row, which runs count rows from.
    @objc var firstVisibleAbsLine = Int64(0)
    fileprivate var textures = ReferenceContainer<[UUID: MTLTexture]>([:])
    // The renderer draws this transient state once per layer (three times per frame), all sharing
    // the same draws. Prune the shared texture cache only on the first pass of the frame.
    fileprivate var didPruneTextures = false
    fileprivate var cellRenderer: iTermMetalCellRenderer!
    @objc var visibleRect = NSRect.zero
    @objc var totalScrollbackOverflow = Int64(0)
    fileprivate var runs = [KittyImageRun]()

    private var scaledVisibleRect: NSRect {
        visibleRect * configuration.scale
    }

    @objc(addDraw:)
    func add(draw: iTermKittyImageDraw) {
        DLog("KittyImageRendererTransientState.add(draw:): imageID=\(draw.imageID) (0x\(String(draw.imageID, radix: 16))) placementID=\(draw.placementID) virtual=\(draw.virtual)")
        draws.append(draw)
    }

    @objc(addRuns:)
    func add(runs: [KittyImageRun]) {
        DLog("KittyImageRendererTransientState.add(runs:): adding \(runs.count) runs")
        for run in runs {
            if let last = self.runs.last, last.draw === run.draw, last.length == run.length,
               last.sourceCoord.x == run.sourceCoord.x, last.sourceCoord.y + last.rowCount == run.sourceCoord.y,
               last.destCoord.x == run.destCoord.x, last.destCoord.y + last.rowCount == run.destCoord.y {
                last.rowCount += 1
            } else {
                self.runs.append(run)
            }
        }
    }

    struct Operation {
        var texture: MTLTexture
        var source: NSRect
        var destination: NSRect
        var quad: MTLBuffer
    }

    // The quad, in the viewport's pixels with the y axis pointing up, where a draw goes.
    // `destinationFrame` is the draw's frame in pixels from the top left of the grid, including
    // the scrollback. `scaledVisibleRect` is the visible part of the document in pixels,
    // `extraTopMargin` the extra space above the first row, `leftMargin` the width in pixels of
    // the margin left of the first column, and `scrollbackOverflowHeight` the height in pixels of
    // the lines that have left the scrollback.
    static func quadFrame(destinationFrame: NSRect,
                          scaledVisibleRect: NSRect,
                          extraTopMargin: CGFloat,
                          leftMargin: CGFloat,
                          scrollbackOverflowHeight: CGFloat,
                          viewportHeight: CGFloat) -> NSRect {
        var frame = destinationFrame
        frame.shiftY(by: -scrollbackOverflowHeight)
        // The other cell renderers put column n at the left margin plus n cell widths (they add
        // the margin in their vertex shaders; this renderer's shader adds nothing), so the frame,
        // which is measured from the first column, moves right by the margin.
        frame.origin.x += leftMargin
        let screenOrigin = scaledVisibleRect.origin.addingY(-extraTopMargin)
        return frame.translatedToOrigin(screenOrigin).flipped(in: viewportHeight)
    }

    // The draws with those relative to a virtual placement given their place from this frame's
    // placeholder runs. The runs are read only when some draw needs them.
    private func drawsPositionedByRuns() -> [iTermKittyImageDraw] {
        if let positionedDraws {
            return positionedDraws
        }
        let result = KittyPlaceholderAnchors.positionedDraws(draws,
                                                             runs: runs,
                                                             firstVisibleAbsLine: firstVisibleAbsLine,
                                                             cellSize: cellConfiguration.cellSize)
        positionedDraws = result
        return result
    }

    // Whether there is anything at all to draw, in any layer.
    var isEmpty: Bool {
        return draws.isEmpty && runs.isEmpty
    }

    // Whether an image of `layer` reaches into `rect`, which is in the viewport's pixels with
    // the y axis pointing up. Nothing is allocated when there are no kitty images.
    @objc(hasImageInLayer:intersectingRect:)
    func hasImage(in layer: KittyImageLayer, intersecting rect: CGRect) -> Bool {
        guard !isEmpty else {
            return false
        }
        return enumerateOperations(layer: layer, within: rect, findOnly: true) { _ in }
    }

    // Calls `closure` with what `layer` draws. When `within` is given, in the viewport's pixels
    // with the y axis pointing up, only what reaches into it is drawn. With `findOnly`, nothing
    // is drawn: this returns true at the first piece that would be. It returns whether any piece
    // was found.
    @discardableResult
    fileprivate func enumerateOperations(layer: KittyImageLayer,
                                         within: NSRect? = nil,
                                         findOnly: Bool = false,
                                         closure: (Operation) -> ()) -> Bool {
        var found = false
        DLog("enumerateOperations: layer=\(layer) draws.count=\(draws.count) runs.count=\(runs.count)")
        let overflowHeight = cellConfiguration.cellSize.height * CGFloat(totalScrollbackOverflow)
        for (i, draw) in KittyImageLayers.draws(in: layer, from: drawsPositionedByRuns()).enumerated() {
            var shiftedDestinationFrame = draw.destinationFrame
            shiftedDestinationFrame.shiftY(by: -overflowHeight)
            guard shiftedDestinationFrame.intersects(scaledVisibleRect) else {
                DLog("enumerateOperations: draw[\(i)] imageID=\(draw.imageID) - not visible, skipping")
                continue
            }
            let destinationFrame = Self.quadFrame(destinationFrame: draw.destinationFrame,
                                                  scaledVisibleRect: scaledVisibleRect,
                                                  extraTopMargin: configuration.extraMargins.top,
                                                  leftMargin: margins.left,
                                                  scrollbackOverflowHeight: overflowHeight,
                                                  viewportHeight: CGFloat(configuration.viewportSize.y))
            if let within, !destinationFrame.intersects(within) {
                continue
            }
            if findOnly {
                return true
            }
            found = true
            guard let texture = texture(for: draw) else {
                DLog("enumerateOperations: draw[\(i)] imageID=\(draw.imageID) - no texture, skipping")
                continue
            }
            DLog("enumerateOperations: draw[\(i)] imageID=\(draw.imageID) (0x\(String(draw.imageID, radix: 16))) - rendering")
            let quad = cellRenderer.newQuad(
                withFrame: destinationFrame,
                textureFrame: textureFrame(draw),
                poolContext: poolContext)
            closure(Operation(texture: texture,
                              source: draw.sourceFrame,
                              destination: draw.destinationFrame,
                              quad: quad))
        }

        // Like kitty, draw the placeholder itself above backgrounds and below the cursor,
        // regardless of the z-index on the virtual placement it uses as its source.
        guard layer == .underText else {
            return found
        }
        DLog("enumerateOperations: processing \(runs.count) unicode placeholder runs")
        let cellSizePoints = cellConfiguration.cellSize / configuration.scale
        for (i, run) in runs.enumerated() {
            let draw = run.draw
            let instructions = iTermKittyPlaceholderDrawInstructionsForSpan(
                draw.sourceFrame,
                draw.placementSize,
                cellSizePoints,
                run.sourceCoord,
                VT100GridSize(width: run.length, height: run.rowCount),
                NSPoint(x: cellSizePoints.width * CGFloat(run.destCoord.x) + self.margins.left / configuration.scale,
                        y: cellSizePoints.height * CGFloat(run.destCoord.y)),
                0)
            guard instructions.valid.boolValue else {
                continue
            }
            // destRect is relative to the bottom of the span; dest's y grows down from the top.
            var dest = NSRect(x: instructions.translation.x + instructions.destRect.minX,
                              y: instructions.translation.y - instructions.destRect.maxY,
                              width: instructions.destRect.width,
                              height: instructions.destRect.height)
            dest *= configuration.scale
            dest.shiftY(by: margins.bottom)
            let quadFrame = dest.flipped(in: CGFloat(configuration.viewportSize.y))
            if let within, !quadFrame.intersects(within) {
                continue
            }
            if findOnly {
                return true
            }
            found = true
            guard let texture = texture(for: draw) else {
                DLog("enumerateOperations: run[\(i)] imageID=\(draw.imageID) - no texture, skipping")
                continue
            }
            DLog("enumerateOperations: run[\(i)] imageID=\(draw.imageID) (0x\(String(draw.imageID, radix: 16))) sourceCoord=\(VT100GridCoordDescription(run.sourceCoord)) destCoord=\(VT100GridCoordDescription(run.destCoord)) - rendering")
            let quadTextureFrame = instructions.sourceRect.flipped(in: draw.image.scaledSize.height) / draw.image.scaledSize
            let quad = cellRenderer.newQuad(
                withFrame: quadFrame,
                textureFrame: quadTextureFrame.inverted,
                poolContext: poolContext)
            closure(Operation(texture: texture,
                              source: instructions.sourceRect,
                              destination: instructions.destRect,
                              quad: quad))
        }
        return found
    }

    private func textureFrame(_ draw: iTermKittyImageDraw) -> NSRect {
        return Self.textureFrame(sourceFrame: draw.sourceFrame, imageSize: draw.image.scaledSize)
    }

    // sourceFrame is in the image's bottom-left-origin coordinate space, as in iTermKittyImageDraw.
    // Texture coordinates have a top-left origin, so flip it first (as the placeholder path does).
    static func textureFrame(sourceFrame: NSRect, imageSize: NSSize) -> NSRect {
        return (sourceFrame.flipped(in: imageSize.height) / imageSize).inverted
    }

    private func texture(for draw: iTermKittyImageDraw) -> MTLTexture? {
        if let texture = textures.value[draw.textureIdentifier] {
            return texture
        }
        guard let texture = createTexture(draw) else {
            return nil
        }
        textures.value[draw.textureIdentifier] = texture
        return texture
    }

    private func createTexture(_ draw: iTermKittyImageDraw) -> MTLTexture? {
        guard let image = draw.image.images.firstObject as? NSImage else {
            return nil
        }
        return cellRenderer.texture(fromImage: iTermImageWrapper(image: image),
                                    context: poolContext,
                                    colorSpace: configuration.colorSpace)
    }
}

@objc(iTermKittyImageRenderer)
class KittyImageRenderer: NSObject, iTermMetalCellRendererProtocol {
    @objc var rendererDisabled = false
    private let cellRenderer: iTermMetalCellRenderer
    private var textures = ReferenceContainer([UUID: MTLTexture]())
    // The layer that the next draw(with:transientState:) draws.
    @objc var layer = KittyImageLayer.underText
    @objc(initWithDevice:)
    init?(device: MTLDevice) {
        let maybeCellRenderer = iTermMetalCellRenderer(device: device,
                                                       vertexFunctionName: "KittyImageVertexShader",
                                                       fragmentFunctionName: "KittyImageFragmentShader",
                                                       blending: iTermMetalBlending.compositeSourceOver(),
                                                       piuElementSize: 0,
                                                       transientStateClass: KittyImageRendererTransientState.self)
        guard let cellRenderer = maybeCellRenderer else {
            return nil
        }
        self.cellRenderer = cellRenderer
    }

    func createTransientStateStat() -> iTermMetalFrameDataStat {
        return .pqCreateImageTS
    }
    
    func draw(with frameData: iTermMetalFrameData, transientState: iTermMetalCellRendererTransientState) {
        guard let tState = transientState as? KittyImageRendererTransientState else {
            return
        }
        // Bound the texture cache to the working set. Every transmission mints a fresh Image with a
        // fresh texture identifier, as does every recoloring of an indexed image, so a program
        // that retransmits under one image id would otherwise add one permanent MTLTexture per
        // transmission. Drop cached textures whose image is not drawn this frame; live ones are
        // kept and reused, so a stable scene never re-creates textures. Do this once per frame
        // (not per layer pass), and only rebuild the dictionary when something is actually dead so
        // the steady state is free.
        if !tState.didPruneTextures {
            tState.didPruneTextures = true
            let liveUUIDs = Set(tState.draws.map { $0.textureIdentifier })
            if textures.value.contains(where: { !liveUUIDs.contains($0.key) }) {
                textures.value = textures.value.filter { liveUUIDs.contains($0.key) }
            }
        }
        tState.enumerateOperations(layer: layer) { op in
            guard let renderEncoder = frameData.renderEncoder else {
                return
            }
            cellRenderer.draw(with: transientState,
                              renderEncoder: renderEncoder,
                              numberOfVertices: 6,
                              numberOfPIUs: 0,
                              vertexBuffers: [ NSNumber(value: iTermVertexInputIndexVertices.rawValue): op.quad ],
                              fragmentBuffers: [:],
                              textures: [ NSNumber(value: iTermTextureIndexPrimary.rawValue): op.texture ])
        }
    }

    // Draws `layer` again, only inside `rect`, which is in the viewport's pixels with the y axis
    // pointing up. A block cursor uses this for the images kitty stacks over it. Nothing is
    // drawn, and nothing is allocated, when no image of the layer reaches into `rect`; the
    // scissor rectangle is then left as it was.
    @objc(drawWithFrameData:transientState:layer:clippedToRect:)
    func draw(with frameData: iTermMetalFrameData,
              transientState: iTermMetalCellRendererTransientState,
              layer: KittyImageLayer,
              clippedTo rect: CGRect) {
        guard let renderEncoder = frameData.renderEncoder else {
            return
        }
        draw(renderEncoder: renderEncoder, transientState: transientState, layer: layer, clippedTo: rect)
    }

    func draw(renderEncoder: MTLRenderCommandEncoder,
              transientState: iTermMetalCellRendererTransientState,
              layer: KittyImageLayer,
              clippedTo rect: CGRect) {
        guard let tState = transientState as? KittyImageRendererTransientState, !tState.isEmpty else {
            return
        }
        let viewportSize = tState.configuration.viewportSize
        let scissor = Self.scissorRect(for: rect, viewportSize: viewportSize)
        guard scissor.width > 0 && scissor.height > 0 else {
            return
        }
        var scissorIsSet = false
        tState.enumerateOperations(layer: layer, within: rect) { op in
            if !scissorIsSet {
                scissorIsSet = true
                renderEncoder.setScissorRect(scissor)
            }
            cellRenderer.draw(with: transientState,
                              renderEncoder: renderEncoder,
                              numberOfVertices: 6,
                              numberOfPIUs: 0,
                              vertexBuffers: [ NSNumber(value: iTermVertexInputIndexVertices.rawValue): op.quad ],
                              fragmentBuffers: [:],
                              textures: [ NSNumber(value: iTermTextureIndexPrimary.rawValue): op.texture ])
        }
        if scissorIsSet {
            renderEncoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: Int(viewportSize.x), height: Int(viewportSize.y)))
        }
    }

    // Whether the cursor part `cursorRenderer` draws (the hollow box or a shadow) goes before the
    // images kitty stacks over it instead of in its usual place after them: whether an image of
    // that layer overlaps the exact quad the part is drawn in. A quad that only shares an edge
    // with an image does not count; the legacy renderer uses the same rule. Nothing is
    // allocated when there are no kitty images.
    @objc(shouldDrawCursorPart:withRenderer:cursorState:beforeImagesInState:)
    func shouldDrawCursorPart(_ part: KittyCursorPart,
                              with cursorRenderer: iTermCursorRenderer,
                              cursorState: iTermCursorRendererTransientState,
                              beforeImagesIn imageState: iTermMetalCellRendererTransientState?) -> Bool {
        guard let imageState = imageState as? KittyImageRendererTransientState, !imageState.isEmpty else {
            return false
        }
        return imageState.hasImage(in: KittyCursorLayering.lowestLayer(over: part),
                                   intersecting: cursorRenderer.viewportFrame(with: cursorState))
    }

    // kitty draws a block cursor as its cell's background color, under the images with z from
    // INT32_MIN / 2 to -1 and the images of Unicode placeholders. Those images were drawn before
    // the cursor, so after `drawCursor` draws it they are drawn again over it, clipped to it; the
    // text drawn later still goes over them. A fading cursor over such an image is drawn opaque,
    // in its color (HDR white included) mixed over the cell's background by the fade alpha, which
    // the cursor state's fadeBackground holds, so that the image is drawn once over the mixed
    // color. Nothing more than `drawCursor` is done, and nothing is allocated, when no kitty
    // image reaches the cursor.
    @objc(drawBlockCursorWithFrameData:cursorRenderer:cursorState:imageState:drawCursor:)
    func drawBlockCursor(with frameData: iTermMetalFrameData,
                         cursorRenderer: iTermCursorRenderer,
                         cursorState: iTermCursorRendererTransientState,
                         imageState: iTermMetalCellRendererTransientState?,
                         drawCursor: () -> Void) {
        let layer = KittyCursorLayering.lowestLayer(over: .filledBox)
        let frame = cursorRenderer.viewportFrame(with: cursorState)
        guard let imageState = imageState as? KittyImageRendererTransientState,
              imageState.hasImage(in: layer, intersecting: frame) else {
            drawCursor()
            return
        }
        cursorState.fadeOverBackground = true
        drawCursor()
        cursorState.fadeOverBackground = false
        draw(with: frameData, transientState: imageState, layer: layer, clippedTo: frame)
    }

    // The scissor rectangle, whose origin is the viewport's top left, that covers every pixel
    // `rect` touches. `rect` is in the viewport's pixels with the y axis pointing up. The result
    // is kept inside the viewport, as Metal requires.
    static func scissorRect(for rect: NSRect, viewportSize: vector_uint2) -> MTLScissorRect {
        let width = Int(viewportSize.x)
        let height = Int(viewportSize.y)
        let left = max(0, min(width, Int(floor(rect.minX))))
        let right = max(left, min(width, Int(ceil(rect.maxX))))
        let top = max(0, min(height, Int(floor(CGFloat(height) - rect.maxY))))
        let bottom = max(top, min(height, Int(ceil(CGFloat(height) - rect.minY))))
        return MTLScissorRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    func createTransientState(forCellConfiguration configuration: iTermCellRenderConfiguration, commandBuffer: any MTLCommandBuffer) -> iTermMetalRendererTransientState? {
        let transientState = cellRenderer.createTransientState(forCellConfiguration: configuration,
                                                               commandBuffer: commandBuffer) as! KittyImageRendererTransientState
        initializeTransientState(transientState)
        return transientState
    }

    private func initializeTransientState(_ tState: KittyImageRendererTransientState) {
        tState.cellRenderer = cellRenderer;
        tState.textures = textures;
    }
}
