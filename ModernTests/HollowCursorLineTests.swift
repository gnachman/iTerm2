//
//  HollowCursorLineTests.swift
//  ModernTests
//
//  The hollow box cursor of an unfocused window has lines one point wide on all four sides in
//  both renderers, also around a double-width character and when the cell spacing makes the cell
//  larger than its glyphs. The box covers the glyphs' size, both cells for a double-width
//  character. Both renderers are held to the same values.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

// The cases both renderers are checked against, in points.
enum HollowCursorCase: CaseIterable {
    case doubleWidth
    case tallerCells
    case widerCells

    // The cell's size and the glyphs' size.
    var cellPoints: CGSize {
        switch self {
        case .doubleWidth: return CGSize(width: 10, height: 20)
        case .tallerCells: return CGSize(width: 10, height: 24)
        case .widerCells: return CGSize(width: 12, height: 20)
        }
    }

    var glyphPoints: CGSize {
        return CGSize(width: 10, height: 20)
    }

    var doubleWidth: Bool {
        return self == .doubleWidth
    }

    // The box's expected size.
    var boxPoints: CGSize {
        return CGSize(width: glyphPoints.width * (doubleWidth ? 2 : 1), height: glyphPoints.height)
    }
}

final class MetalHollowCursorLineTests: MetalCursorDrawingTestCase {
    func testLinesAreOnePointWideOnEverySide() throws {
        for scale: CGFloat in [1, 2] {
            for testCase in HollowCursorCase.allCases {
                let options = Options(doubleWidth: testCase.doubleWidth,
                                      scale: scale,
                                      cellPoints: testCase.cellPoints,
                                      cellPointsWithoutSpacing: testCase.glyphPoints)
                let with = try renderCursor(.hollow, options: options)
                var hidden = options
                hidden.cursorVisible = false
                let without = try renderCursor(.hollow, options: hidden)
                let measured = try XCTUnwrap(hollowBoxMeasurements(with, pixels: changedPixels(with, without)),
                                             "\(testCase) scale \(scale): nothing drawn")
                XCTAssertEqual(measured.lines, [Int](repeating: Int(scale), count: 4), "\(testCase) scale \(scale)")
                XCTAssertEqual(measured.width, Int(testCase.boxPoints.width * scale), "\(testCase) scale \(scale)")
                XCTAssertEqual(measured.height, Int(testCase.boxPoints.height * scale), "\(testCase) scale \(scale)")
            }
        }
    }
}

// The GPU renderer keeps a texture of the hollow box per size, so a cursor moving between
// single- and double-width cells does not make one on every move, and keeps only a few.
final class MetalHollowCursorTextureCacheTests: MetalCursorDrawingTestCase {
    func testTexturesAreReusedPerSize() throws {
        let renderer = try XCTUnwrap(iTermCursorRenderer.newFrameCursorRenderer(with: device) as? iTermFrameCursorRenderer)
        for doubleWidth in [false, true, false, true, false] {
            _ = try renderCursor(.hollow, options: Options(doubleWidth: doubleWidth), renderer: renderer)
        }
        XCTAssertEqual(renderer.numberOfTexturesMade, 2)
    }

    // Five sizes overflow the cache of four, which is then emptied, so the first size is made
    // again.
    func testTheCacheIsBounded() throws {
        let renderer = try XCTUnwrap(iTermCursorRenderer.newFrameCursorRenderer(with: device) as? iTermFrameCursorRenderer)
        let widths: [CGFloat] = [10, 11, 12, 13, 14, 10]
        for width in widths {
            let size = CGSize(width: width, height: 20)
            _ = try renderCursor(.hollow,
                                 options: Options(cellPoints: size, cellPointsWithoutSpacing: size),
                                 renderer: renderer)
        }
        XCTAssertEqual(renderer.numberOfTexturesMade, 6)
    }

    // The lines are one point wide, so a texture made at one scale does not fit another, even
    // for a quad of the same size in pixels: 20 by 40 points at 1x, then 10 by 20 at 2x.
    func testATextureIsNotReusedAtAnotherScale() throws {
        let renderer = try XCTUnwrap(iTermCursorRenderer.newFrameCursorRenderer(with: device) as? iTermFrameCursorRenderer)
        let large = CGSize(width: 20, height: 40)
        _ = try renderCursor(.hollow, options: Options(cellPoints: large, cellPointsWithoutSpacing: large), renderer: renderer)
        let options = Options(scale: 2)
        let with = try renderCursor(.hollow, options: options, renderer: renderer)
        var hidden = options
        hidden.cursorVisible = false
        let without = try renderCursor(.hollow, options: hidden)
        let measured = try XCTUnwrap(hollowBoxMeasurements(with, pixels: changedPixels(with, without)), "nothing drawn")
        XCTAssertEqual(measured.lines, [2, 2, 2, 2])
        XCTAssertEqual(renderer.numberOfTexturesMade, 2)
    }
}

final class LegacyHollowCursorLineTests: LegacyCursorDrawingTestCase {
    func testLinesAreOnePointWideOnEverySide() {
        for scale in [1, 2] {
            for testCase in HollowCursorCase.allCases {
                let screen = testCase.doubleWidth ? screen(withTextAtCursor: "\u{4E2D}") : screen(withTextAtCursor: "")
                let options = Options(cellSize: testCase.cellPoints, scale: scale, cellSizeWithoutSpacing: testCase.glyphPoints)
                let bitmap = render(screen, cursor: .hollow, options: options)
                let pixels = cursorColoredPixels(bitmap)
                let measured = Self.hollowBoxMeasurements(in: pixels) { x, y in
                    Self.isCursorColor(Self.components(bitmap, Pixel(x: x, y: y)))
                }
                XCTAssertEqual(measured?.lines, [Int](repeating: scale, count: 4), "\(testCase) scale \(scale)")
                XCTAssertEqual(measured?.width, Int(testCase.boxPoints.width) * scale, "\(testCase) scale \(scale)")
                XCTAssertEqual(measured?.height, Int(testCase.boxPoints.height) * scale, "\(testCase) scale \(scale)")
            }
        }
    }
}
