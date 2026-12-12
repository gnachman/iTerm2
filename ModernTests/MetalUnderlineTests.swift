//
//  MetalUnderlineTests.swift
//  ModernTests
//
//  Underlines in the GPU renderer must be on whole pixels. They are purely horizontal, so
//  antialiasing only makes them blurry.
//

import XCTest
import Metal
@testable import iTerm2SharedARC

class MetalUnderlineTests: MetalCursorDrawingTestCase {
    // The pixels of an underline from the left edge of the second cell to the right edge of the
    // fourth, keyed by the distance from the bottom of the cell. Rows with nothing drawn are left
    // out. `offset` is the distance in points from the top of the cell to a straight underline.
    private func underline(_ style: iTermMetalGlyphAttributesUnderline,
                           thickness: CGFloat,
                           offset: CGFloat = 0,
                           scale: CGFloat) throws -> (firstX: Int, rows: [Int: [CGFloat]]) {
        let frame = try beginFrame(.block, options: Options(scale: scale))
        let renderer = UnderlineRenderer(device: device)
        let state = try XCTUnwrap(renderer.createTransientState(forCellConfiguration: frame.configuration,
                                                                commandBuffer: frame.commandBuffer) as? UnderlineRendererTransientState)
        var descriptor = iTermMetalUnderlineDescriptor()
        descriptor.thickness = Float(thickness / scale)
        descriptor.offset = Float(offset)
        state.asciiUnderlineDescriptor = descriptor
        state.nonAsciiUnderlineDescriptor = descriptor
        let row = 1
        // Columns 0 through 3, one cell each.
        let spanCellWidth = Float(frame.configuration.cellSize.width)
        state.underlineSpans = [.init(row: Int32(row),
                                      startColumn: 0,
                                      endColumn: 3,
                                      left: 0,
                                      right: 4 * spanCellWidth,
                                      style: Int32(style.rawValue),
                                      isStrikethrough: false,
                                      isOverline: false,
                                      isASCII: true,
                                      color: vector_float4(1, 1, 1, 1),
                                      lineAttribute: .singleWidth)]
        renderer.draw(with: frame.frameData, transientState: state)
        let rendered = endFrame(frame)
        // Rows are counted up from the bottom of the viewport, after the margin.
        let rowsBelow = Int(Self.gridSize.height) - 1 - row
        let cellHeight = Int(Self.cellPoints.height * scale)
        let bottomOfCell = rendered.height - Int(state.margins.top) - rowsBelow * cellHeight
        let cellWidth = Int(Self.cellPoints.width * scale)
        let left = Int(state.margins.left) + cellWidth
        var rows = [Int: [CGFloat]]()
        for y in 0..<rendered.height {
            let values = (left..<(left + 3 * cellWidth)).map { rendered.color($0, y).r }
            if values.contains(where: { $0 > 0.001 }) {
                rows[bottomOfCell - 1 - y] = values
            }
        }
        return (left, rows)
    }

    func testDoubleUnderlineIsOnWholePixels() throws {
        let cases: [(scale: CGFloat, thickness: CGFloat, rows: [Int])] = [
            (1, 0.5, [-1, 1]),
            (1, 1, [-1, 1]),
            (1, 2, [-1, 0, 3, 4]),
            (2, 1, [1, 3]),
            (2, 2, [-1, 0, 3, 4]),
            (2, 3, [-1, 0, 1, 5, 6, 7])
        ]
        for (scale, thickness, rows) in cases {
            let actual = try underline(iTermMetalGlyphAttributesUnderlineDouble, thickness: thickness, scale: scale).rows
            let name = "scale \(scale) thickness \(thickness)"
            XCTAssertEqual(actual.keys.sorted(), rows, name)
            for value in actual.values.joined() {
                XCTAssertEqual(value, 1, accuracy: 0.001, name)
            }
        }
    }

    // Two rows of dashes, each one point thick, that meet at the bottom edge of the pixel above a
    // one-pixel straight underline, as in the legacy renderer.
    func testCurlyUnderlineIsOnWholePixels() throws {
        for scale in [1, 2] {
            let pointsAboveBottom = 3
            let (firstX, rows) = try underline(iTermMetalGlyphAttributesUnderlineCurly,
                                               thickness: 1,
                                               offset: Self.cellPoints.height - CGFloat(pointsAboveBottom),
                                               scale: CGFloat(scale))
            let middle = pointsAboveBottom * scale
            XCTAssertEqual(rows.keys.sorted(), Array((middle - scale)..<(middle + scale)), "scale \(scale)")
            let wavelength = 6 * scale
            for (row, values) in rows {
                for (i, value) in values.enumerated() {
                    let firstHalf = (firstX + i) % wavelength < wavelength / 2
                    let expected: CGFloat = firstHalf == (row < middle) ? 1 : 0
                    XCTAssertEqual(value, expected, accuracy: 0.001, "scale \(scale) row \(row) x \(firstX + i)")
                }
            }
        }
    }

    // Both renderers get the thickness from the drawing helper. A line thinner than a pixel would be
    // drawn dimly by the GPU renderer.
    func testUnderlineIsAtLeastOnePixelThick() throws {
        let font = try XCTUnwrap(NSFont(name: "Menlo", size: 9))
        XCTAssertLessThan(font.underlineThickness, 0.5)
        let helper = iTermTextDrawingHelper()
        for (retina, expected) in [(false, 1), (true, 0.5)] {
            helper.isRetina = retina
            XCTAssertEqual(helper.underlineThickness(for: font), expected, "retina \(retina)")
            XCTAssertEqual(helper.strikethroughThickness(for: font), expected, "retina \(retina)")
        }
    }
}
