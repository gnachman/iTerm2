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

    private var draws = [Key: iTermKittyImageDraw]()

    @objc(initWithDraws:)
    init(draws: [iTermKittyImageDraw]) {
        // First match wins. Placement ID zero is the fallback for an image and requires a size.
        for draw in draws.reversed() where draw.virtual {
            if draw.placementID != 0 {
                self.draws[Key(imageID: draw.imageID, placementID: draw.placementID)] = draw
            }
            if draw.placementSize.width > 0 && draw.placementSize.height > 0 {
                self.draws[Key(imageID: draw.imageID, placementID: 0)] = draw
            }
        }
    }

    @objc(drawForImageID:placementID:)
    func draw(imageID: UInt32, placementID: UInt32) -> iTermKittyImageDraw? {
        if placementID != 0, let exact = draws[Key(imageID: imageID, placementID: placementID)] {
            return exact
        }
        return draws[Key(imageID: imageID, placementID: 0)]
    }
}

// A sequence of draws to perform based on adjacent unicode placeholders.
@objc(iTermKittyImageRun)
class KittyImageRun: NSObject {
    let draw: iTermKittyImageDraw
    let sourceCoord: VT100GridCoord
    let destCoord: VT100GridCoord
    private(set) var length: Int32 = 1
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

    fileprivate func enumerateOperations(layer: KittyImageLayer, closure: (Operation) -> ()) {
        DLog("enumerateOperations: layer=\(layer) draws.count=\(draws.count) runs.count=\(runs.count)")
        let overflowHeight = cellConfiguration.cellSize.height * CGFloat(totalScrollbackOverflow)
        for (i, draw) in KittyImageLayers.draws(in: layer, from: draws).enumerated() {
            var shiftedDestinationFrame = draw.destinationFrame
            shiftedDestinationFrame.shiftY(by: -overflowHeight)
            guard shiftedDestinationFrame.intersects(scaledVisibleRect) else {
                DLog("enumerateOperations: draw[\(i)] imageID=\(draw.imageID) - not visible, skipping")
                continue
            }
            guard let texture = texture(for: draw) else {
                DLog("enumerateOperations: draw[\(i)] imageID=\(draw.imageID) - no texture, skipping")
                continue
            }
            DLog("enumerateOperations: draw[\(i)] imageID=\(draw.imageID) (0x\(String(draw.imageID, radix: 16))) - rendering")
            let destinationFrame = Self.quadFrame(destinationFrame: draw.destinationFrame,
                                                  scaledVisibleRect: scaledVisibleRect,
                                                  extraTopMargin: configuration.extraMargins.top,
                                                  leftMargin: margins.left,
                                                  scrollbackOverflowHeight: overflowHeight,
                                                  viewportHeight: CGFloat(configuration.viewportSize.y))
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
            return
        }
        DLog("enumerateOperations: processing \(runs.count) unicode placeholder runs")
        let cellSizePoints = cellConfiguration.cellSize / configuration.scale
        for (i, run) in runs.enumerated() {
            let draw = run.draw
            let texture = texture(for: draw)
            guard let texture else {
                DLog("enumerateOperations: run[\(i)] imageID=\(draw.imageID) - no texture, skipping")
                continue
            }
            DLog("enumerateOperations: run[\(i)] imageID=\(draw.imageID) (0x\(String(draw.imageID, radix: 16))) sourceCoord=\(VT100GridCoordDescription(run.sourceCoord)) destCoord=\(VT100GridCoordDescription(run.destCoord)) - rendering")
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
            let quadTextureFrame = instructions.sourceRect.flipped(in: draw.image.scaledSize.height) / draw.image.scaledSize
            // destRect is relative to the bottom of the span; dest's y grows down from the top.
            var dest = NSRect(x: instructions.translation.x + instructions.destRect.minX,
                              y: instructions.translation.y - instructions.destRect.maxY,
                              width: instructions.destRect.width,
                              height: instructions.destRect.height)
            dest *= configuration.scale
            dest.shiftY(by: margins.bottom)
            let quad = cellRenderer.newQuad(
                withFrame: dest.flipped(in: CGFloat(configuration.viewportSize.y)),
                textureFrame: quadTextureFrame.inverted,
                poolContext: poolContext)
            closure(Operation(texture: texture,
                              source: instructions.sourceRect,
                              destination: instructions.destRect,
                              quad: quad))
        }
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
        if let texture = textures.value[draw.imageUniqueID] {
            return texture
        }
        guard let texture = createTexture(draw) else {
            return nil
        }
        textures.value[draw.imageUniqueID] = texture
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
        // fresh uniqueId, so a program that retransmits under one image id would otherwise add one
        // permanent MTLTexture per transmission. Drop cached textures whose image is not drawn this
        // frame; live ones are kept and reused, so a stable scene never re-creates textures. Do this
        // once per frame (not per layer pass), and only rebuild the dictionary when something is
        // actually dead so the steady state is free.
        if !tState.didPruneTextures {
            tState.didPruneTextures = true
            let liveUUIDs = Set(tState.draws.map { $0.imageUniqueID })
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
