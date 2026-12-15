//
//  UnderlineRenderer.swift
//  iTerm2SharedARC
//
//  Multi-pass underline renderer. Draws underline and strikethrough spans
//  as patterned quads, matching the visual output of the legacy text shader.
//

import Foundation
import simd

@objc(iTermUnderlineRendererTransientState)
class UnderlineRendererTransientState: iTermMetalCellRendererTransientState {
    struct Span {
        var row: Int32
        var startColumn: Int32
        var endColumn: Int32  // inclusive
        // Where the span is drawn, in pixels from the grid's left edge.
        var left: Float
        var right: Float
        var style: Int32
        var isStrikethrough: Bool
        var isOverline: Bool
        var isASCII: Bool
        var color: vector_float4
        var lineAttribute: iTermLineAttribute
    }

    var underlineSpans = [Span]()
    var strikethroughSpans = [Span]()
    @objc var asciiUnderlineDescriptor = iTermMetalUnderlineDescriptor()
    @objc var nonAsciiUnderlineDescriptor = iTermMetalUnderlineDescriptor()
    @objc var strikethroughDescriptor = iTermMetalUnderlineDescriptor()
    @objc var asciiOffset: CGSize = .zero  // from text renderer, for underline position adjustment
    @objc var verticalOffset: CGFloat = 0

    @objc enum DrawMode: Int {
        case underlines
        case strikethrough
    }

    // Controls which spans are drawn. Set before each draw call.
    @objc var drawMode: DrawMode = .underlines

    var isEmpty: Bool { underlineSpans.isEmpty && strikethroughSpans.isEmpty }

    @objc func setSpans(underlineData: NSData?, strikethroughData: NSData?) {
        underlineSpans = Self.decodeSpans(underlineData)
        strikethroughSpans = Self.decodeSpans(strikethroughData)
    }

    private static func decodeSpans(_ data: NSData?) -> [Span] {
        guard let data, data.length > 0 else { return [] }
        let count = data.length / MemoryLayout<iTermMetalUnderlineSpan>.size
        var spans = [Span]()
        spans.reserveCapacity(count)
        let base = data.bytes.bindMemory(to: iTermMetalUnderlineSpan.self, capacity: count)
        for i in 0..<count {
            let s = base[i]
            let baseStyle = s.style & ~Int32(iTermMetalUnderlineSpanASCIIFlag)
            let isStrike = baseStyle == Int32(iTermMetalGlyphAttributesUnderlineStrikethrough.rawValue)
            let isOverline = baseStyle == Int32(iTermMetalUnderlineSpanStyleOverline)
            let isASCII = (s.style & Int32(iTermMetalUnderlineSpanASCIIFlag)) != 0
            spans.append(Span(row: Int32(s.row),
                              startColumn: Int32(s.startColumn),
                              endColumn: Int32(s.endColumn),
                              left: s.left,
                              right: s.right,
                              style: baseStyle,
                              isStrikethrough: isStrike,
                              isOverline: isOverline,
                              isASCII: isASCII,
                              color: s.color,
                              lineAttribute: s.lineAttribute))
        }
        return spans
    }
}

// iTermUnderlineSpanInfo is defined in iTermShaderTypes.h and shared with Underline.metal.

@objc(iTermUnderlineRenderer)
class UnderlineRenderer: NSObject, iTermMetalCellRendererProtocol {
    private let renderer: iTermMetalCellRenderer
    private let spanInfoPool: iTermMetalBufferPool
    private let viewportPool: iTermMetalBufferPool
    private let cellBottomPool: iTermMetalBufferPool

    @objc(initWithDevice:)
    init(device: MTLDevice) {
        renderer = iTermMetalCellRenderer(
            device: device,
            vertexFunctionName: "iTermUnderlineVertexShader",
            fragmentFunctionName: "iTermUnderlineFragmentShader",
            blending: iTermMetalBlending.atop(),
            piuElementSize: 0,
            transientStateClass: UnderlineRendererTransientState.self)!
        spanInfoPool = iTermMetalBufferPool(device: device,
                                            bufferSize: MemoryLayout<iTermUnderlineSpanInfo>.size)
        viewportPool = iTermMetalBufferPool(device: device,
                                            bufferSize: MemoryLayout<vector_uint2>.size)
        cellBottomPool = iTermMetalBufferPool(device: device,
                                              bufferSize: MemoryLayout<Float>.size)
    }

    override init() {
        it_fatalError()
    }

    func createTransientStateStat() -> iTermMetalFrameDataStat {
        return .pqCreateUnderlineTS
    }

    var rendererDisabled: Bool { false }

    func createTransientState(forCellConfiguration configuration: iTermCellRenderConfiguration,
                              commandBuffer: MTLCommandBuffer) -> iTermMetalRendererTransientState? {
        return renderer.createTransientState(forCellConfiguration: configuration,
                                              commandBuffer: commandBuffer)
    }

    // The line offset and thickness to give the shader for a double (or hyperlink) underline, in
    // pixels. These are whole numbers so that the lines, which are purely horizontal, are never
    // antialiased.
    //
    // The upper line is centered two points above the bottom of the cell, like the legacy
    // renderer's. If that isn't possible on whole pixels then it goes half a pixel lower, which is
    // where the legacy renderer's rounding puts it. For example, with a scale of 2, counting pixels
    // up from the bottom of the cell:
    //
    //   Thickness   Lower line   Upper line
    //           1            1            3
    //           2        -1, 0         3, 4
    //
    // The shader adds one to a pixel's distance from the bottom of the cell (see VerticalCoverage)
    // and then draws the lower line one thickness below the offset, but no lower than zero, and the
    // upper line two thicknesses above the lower one.
    static func doubleUnderlineMetrics(thickness: Float, scale: Float) -> (offset: Float, thickness: Float) {
        let wholeThickness = max(1, thickness.rounded())
        let bottomOfUpperLine = (2 * scale - wholeThickness / 2).rounded(.down)
        return (offset: bottomOfUpperLine + 1 - wholeThickness, thickness: wholeThickness)
    }

    func draw(with frameData: iTermMetalFrameData, transientState: iTermMetalCellRendererTransientState) {
        guard let tState = transientState as? UnderlineRendererTransientState,
              !tState.isEmpty,
              let renderEncoder = frameData.renderEncoder else {
            return
        }

        let scale = Float(tState.configuration.scale)
        let cellHeight = Float(tState.cellConfiguration.cellSize.height)
        let cellHeightWithoutSpacing = Float(tState.cellConfiguration.cellSizeWithoutSpacing.height)
        let marginLeft = Float(tState.margins.left)
        // The text renderer's offset buffer uses margins.top for the y component.
        let marginTop = Float(tState.margins.top)
        let viewportSize = tState.configuration.viewportSize
        let gridHeight = Int(tState.cellConfiguration.gridSize.height)
        let verticalOffset = Float(tState.verticalOffset)

        // Match the text renderer's verticalShift (iTermTextRendererTransientState.mm:566).
        let verticalShift = Float(round(Double(cellHeight - cellHeightWithoutSpacing) / Double(2 * scale))) * scale

        let viewportBuffer = viewportPool.requestBuffer(
            from: tState.poolContext,
            withBytes: [viewportSize].withUnsafeBytes { Array($0) },
            checkIfChanged: true)

        let allSpans = tState.drawMode == .strikethrough ? tState.strikethroughSpans : tState.underlineSpans
        for span in allSpans {
            var descriptor: iTermMetalUnderlineDescriptor
            if span.isStrikethrough {
                descriptor = tState.strikethroughDescriptor
            } else if span.isOverline {
                // Only the thickness is used; overlines are as thick as underlines.
                descriptor = span.isASCII ? tState.asciiUnderlineDescriptor : tState.nonAsciiUnderlineDescriptor
            } else if span.isASCII {
                descriptor = tState.asciiUnderlineDescriptor
                // ASCII glyphs are shifted by asciiOffset.height relative to non-ASCII.
                // Adjust the underline offset to match (iTermTextRendererTransientState.mm:278).
                descriptor.offset -= Float(tState.asciiOffset.height) / scale
            } else {
                descriptor = tState.nonAsciiUnderlineDescriptor
            }

            var underlineThickness = descriptor.thickness * scale
            // Positive underline offset moves up visually.
            let underlineOffset: Float
            if span.isOverline {
                // At the top of the text area. cellOriginY below already includes verticalShift,
                // so the text area spans cellHeightWithoutSpacing from there. With line spacing
                // below 100% the text is taller than the quad, so clamp to the quad's top or the
                // line would be clipped away.
                underlineOffset = max(0, min(cellHeightWithoutSpacing, cellHeight) - underlineThickness)
            } else if span.isStrikethrough {
                if span.lineAttribute == .doubleHeightTop {
                    // Draw at the very bottom of the top-half cell.
                    underlineOffset = 0
                } else if span.lineAttribute == .doubleHeightBottom {
                    // Draw at the very top of the bottom-half cell.
                    underlineOffset = cellHeight - underlineThickness
                } else {
                    underlineOffset = cellHeight - descriptor.offset * scale
                }
            } else if span.style == Int32(iTermMetalGlyphAttributesUnderlineDouble.rawValue) ||
                      span.style == Int32(iTermMetalGlyphAttributesUnderlineHyperlink.rawValue) {
                (underlineOffset, underlineThickness) = Self.doubleUnderlineMetrics(thickness: underlineThickness,
                                                                                    scale: scale)
            } else {
                underlineOffset = max(underlineThickness, cellHeight - descriptor.offset * scale)
            }

            // Compute cell position matching the text renderer exactly.
            // Text renderer (iTermTextRendererTransientState.mm:567):
            //   yOffset = (gridHeight - row - 1) * cellHeight + verticalShift
            // Then the offset buffer adds margins.top:
            //   cellOffset.y = yOffset + margins.top
            let rowFromBottom = Float(gridHeight - 1 - Int(span.row))
            let cellOriginY = rowFromBottom * cellHeight + verticalShift + marginTop + verticalOffset

            // Quad covers the full cell height for this row in pixel space (y=0 at viewport bottom).
            // Extend below the cell by a few pixels so the lower line of double/curly/hyperlink
            // underlines isn't clipped (they can sit at offset 0 — the very bottom of the cell).
            let quadLeft = marginLeft + span.left
            let quadRight = marginLeft + span.right
            let quadBottom = cellOriginY - scale * 2
            let quadTop = cellOriginY + cellHeight

            if quadRight <= quadLeft || quadTop <= quadBottom {
                continue
            }

            // Build vertex buffer (6 vertices for two triangles).
            let vertices = [
                // Bottom-right, bottom-left, top-left
                iTermVertex(position: vector_float2(quadRight, quadBottom),
                            textureCoordinate: vector_float2(1, 1)),
                iTermVertex(position: vector_float2(quadLeft, quadBottom),
                            textureCoordinate: vector_float2(0, 1)),
                iTermVertex(position: vector_float2(quadLeft, quadTop),
                            textureCoordinate: vector_float2(0, 0)),
                // Bottom-right, top-left, top-right
                iTermVertex(position: vector_float2(quadRight, quadBottom),
                            textureCoordinate: vector_float2(1, 1)),
                iTermVertex(position: vector_float2(quadLeft, quadTop),
                            textureCoordinate: vector_float2(0, 0)),
                iTermVertex(position: vector_float2(quadRight, quadTop),
                            textureCoordinate: vector_float2(1, 0)),
            ]
            let vertexBuffer = vertices.withUnsafeBufferPointer { buf in
                renderer.verticesPool.requestBuffer(from: tState.poolContext,
                                                     withBytes: buf.baseAddress!,
                                                     checkIfChanged: true)
            }

            // Span info uniform.
            var spanInfo = iTermUnderlineSpanInfo(
                color: span.color,
                lineOffset: underlineOffset,
                lineThickness: underlineThickness,
                // The shader draws an overline as a solid line, like a strikethrough.
                style: span.isOverline ? Int32(iTermMetalGlyphAttributesUnderlineStrikethrough.rawValue) : span.style,
                scale: scale
            )
            let spanInfoBuffer = withUnsafePointer(to: &spanInfo) { ptr in
                spanInfoPool.requestBuffer(from: tState.poolContext,
                                            withBytes: UnsafeRawPointer(ptr),
                                            checkIfChanged: true)
            }

            // Cell bottom Y in the coordinate system used by VerticalCoverage.
            // This is the cell's y offset for the underline position computation.
            var cellBottomY = cellOriginY
            let cellBottomBuffer = withUnsafePointer(to: &cellBottomY) { ptr in
                cellBottomPool.requestBuffer(from: tState.poolContext,
                                              withBytes: UnsafeRawPointer(ptr),
                                              checkIfChanged: true)
            }

            renderer.draw(with: tState,
                          renderEncoder: renderEncoder,
                          numberOfVertices: 6,
                          numberOfPIUs: 0,
                          vertexBuffers: [
                              NSNumber(value: iTermVertexInputIndexVertices.rawValue): vertexBuffer
                          ],
                          fragmentBuffers: [
                              NSNumber(value: 0): spanInfoBuffer,
                              NSNumber(value: 1): viewportBuffer,
                              NSNumber(value: 2): cellBottomBuffer,
                          ],
                          textures: [:])
        }
    }
}
