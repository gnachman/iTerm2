//
//  CopyModeCursorWidthTests.swift
//  ModernTests
//
//  The copy-mode cursor is an arrowhead under an I-beam at the left edge of its cell. The
//  arrowhead is centered on the left edge of the cursor's cell and is two cells wide, or four
//  when the character in the cell is double width. On a
//  line with right-to-left text the cell is displayed at another column than it is stored at,
//  and the character that decides the width is the one stored in the cursor's own cell. Both
//  renderers are held to the same widths: two cells, or four on a double-width character.
//

import XCTest
import Metal
import AppKit
@testable import iTerm2SharedARC

// The arrowhead's two outer corners are sharp, so their last pixels are covered too little to
// count as changed. Two and four cells differ by far more than this.
private let widthTolerance = 7

final class LegacyCopyModeCursorWidthTests: LegacyCursorDrawingTestCase {
    static let tolerance = widthTolerance
    // The x extent of the pixels that differ between two drawings.
    private func changedWidth(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        var minX = Int.max
        var maxX = Int.min
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                let pixel = Pixel(x: x, y: y)
                if !Self.close(Self.components(a, pixel), Self.components(b, pixel), 0.05) {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        return maxX >= minX ? maxX - minX + 1 : 0
    }

    // “ש😀לב” from column 0 of the cursor's row: one right-to-left run, displayed reversed, so
    // logical columns 0, 1 (the emoji, two cells), 3 and 4 are displayed at visual columns 4, 2,
    // 1 and 0. The letter at logical column 3 is displayed where the emoji is stored.
    private func mixedScreen() -> VT100Screen {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + "\u{05E9}\u{1F600}\u{05DC}\u{05D1}")
        return screen
    }

    func testWidthComesFromTheCharacterInTheCursorsOwnCell() throws {
        let screen = mixedScreen()
        let info = try XCTUnwrap(BidiDisplayInfoObjc(screen.screenCharArray(forLine: Self.cursorCoord.y)))
        XCTAssertEqual(info.lut[3], 1, "the letter at logical column 3 is not displayed where the emoji is stored")
        var base = Options(cursorVisible: false)
        base.bidi = true
        let without = render(screen, cursor: .block, options: base)
        let cellWidth = Int(Self.cellSize.width)
        // Column 4 is displayed at visual column 0, where the arrowhead reaches into the margin.
        for (column, doubleWidth) in [(Int32(0), false), (1, true), (3, false)] {
            var options = base
            options.copyModeColumn = column
            let width = changedWidth(render(screen, cursor: .block, options: options), without)
            let expected = cellWidth * (doubleWidth ? 4 : 2)
            XCTAssertLessThanOrEqual(abs(width - expected), Self.tolerance, "logical column \(column): \(width) pixels wide, not \(expected)")

            // The GPU renderer is given this answer for its copy-mode cursor.
            let prepared = prepare(screen, cursor: .block, images: false, options: options)
            prepared.helper.configureForOffscreenRendering(withFrame: prepared.frame, visibleRect: prepared.visibleRect)
            XCTAssertEqual(prepared.helper.copyModeCursorIsDoubleWidth(), doubleWidth, "logical column \(column)")
            withExtendedLifetime(prepared.delegate) {}
        }
    }

    // Without right-to-left text the arrowhead is four cells wide on a double-width character.
    func testDoubleWidthCharacter() {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + "ab\u{4E2D}")
        let base = Options(cursorVisible: false)
        let without = render(screen, cursor: .block, options: base)
        let cellWidth = Int(Self.cellSize.width)
        for (column, doubleWidth) in [(Int32(1), false), (2, true)] {
            var options = base
            options.copyModeColumn = column
            let width = changedWidth(render(screen, cursor: .block, options: options), without)
            let expected = cellWidth * (doubleWidth ? 4 : 2)
            XCTAssertLessThanOrEqual(abs(width - expected), Self.tolerance, "column \(column): \(width) pixels wide, not \(expected)")
        }
    }
}

final class MetalCopyModeCursorWidthTests: MetalCursorDrawingTestCase {
    static let tolerance = widthTolerance
    private func render(doubleWidth: Bool, visible: Bool) throws -> Rendered {
        let renderer = iTermCursorRenderer.newCopyModeCursorRenderer(with: device)
        let frame = try beginFrame(.block, options: Options(), renderer: nil)
        let state = try XCTUnwrap(renderer.createTransientState(forCellConfiguration: frame.configuration,
                                                                commandBuffer: frame.commandBuffer) as? iTermCopyModeCursorRendererTransientState)
        state.coord = Self.cursorCoord
        // The order the driver sets them in: the width decides the texture made for `selecting`.
        state.doubleWidth = doubleWidth
        state.selecting = false
        if visible {
            renderer.draw(with: frame.frameData, transientState: state)
        }
        return endFrame(frame)
    }

    func testWidth() throws {
        let without = try render(doubleWidth: false, visible: false)
        let cellWidth = Int(Self.cellPoints.width)
        for doubleWidth in [false, true] {
            let pixels = changedPixels(try render(doubleWidth: doubleWidth, visible: true), without)
            let xs = pixels.map(\.0)
            let width = (xs.max() ?? 0) - (xs.min() ?? 0) + 1
            let expected = cellWidth * (doubleWidth ? 4 : 2)
            XCTAssertLessThanOrEqual(abs(width - expected), Self.tolerance, "doubleWidth=\(doubleWidth): \(width) pixels wide, not \(expected)")
        }
    }
}
