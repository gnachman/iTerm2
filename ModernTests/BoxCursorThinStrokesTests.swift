//
//  BoxCursorThinStrokesTests.swift
//  ModernTests
//
//  With thin strokes for dark backgrounds only, the character under a light block cursor with
//  dark cursor text is dark text on a light background, so it gets normal strokes, as the legacy
//  renderer draws it. The GPU renderer chooses thin strokes when it builds a row's glyphs, from
//  the cells' own colors; the cursor changes the colors of its cells afterwards, so the glyphs in
//  those cells are decided again from the colors the cursor gives them.
//

import XCTest
import simd
@testable import iTerm2SharedARC

final class BoxCursorThinStrokesTests: XCTestCase {
    private let white = simd_make_float4(1, 1, 1, 1)
    private let black = simd_make_float4(0, 0, 0, 1)
    private let darkBackgroundsOnly = iTermThinStrokesSetting(rawValue: 2)!

    // Two glyphs, in columns 2 and 3, both built with thin strokes for white text on black.
    private func keys() -> [iTermMetalGlyphKey] {
        return [Int32(2), 3].map { column in
            var key = iTermMetalGlyphKey()
            key.type = iTermMetalGlyphType.regular
            key.payload.regular.code = 0x65
            key.payload.regular.drawable = true
            key.visualColumn = column
            key.logicalIndex = column
            key.thinStrokes = true
            return key
        }
    }

    // The cursor's row as the text color tweak leaves it with the cursor resting on column 2 at
    // `alpha`: white text on black cells, with column 2's text mixed toward black cursor text.
    // `neighbor`, when given, is column 3's own colors.
    private func rowAttributes(alpha: Float,
                               neighbor: (foreground: vector_float4, background: vector_float4)? = nil) -> [iTermMetalGlyphAttributes] {
        var row = (0..<6).map { _ -> iTermMetalGlyphAttributes in
            var attributes = iTermMetalGlyphAttributes()
            attributes.foregroundColor = white
            attributes.backgroundColor = black
            return attributes
        }
        row[2].foregroundColor = simd_mix(white, black, simd_make_float4(alpha, alpha, alpha, alpha))
        if let neighbor {
            row[3].foregroundColor = neighbor.foreground
            row[3].backgroundColor = neighbor.background
        }
        return row
    }

    // Runs the pass for a white cursor whose own cell, column 2, has a black background, over
    // `columns` with `coverages`, and returns the two keys' thin strokes.
    private func apply(alpha: Float,
                       setting: iTermThinStrokesSetting? = nil,
                       isRetina: Bool = false,
                       columns: [Int32] = [2],
                       coverages: [Float] = [1],
                       neighbor: (foreground: vector_float4, background: vector_float4)? = nil) -> [Bool] {
        var glyphKeys = keys()
        let attributes = rowAttributes(alpha: alpha, neighbor: neighbor)
        let count = glyphKeys.count
        glyphKeys.withUnsafeMutableBufferPointer { buffer in
            BoxCursorThinStrokes.apply(to: buffer.baseAddress!,
                                       count: count,
                                       columns: columns,
                                       coverages: coverages,
                                       columnCount: columns.count,
                                       fade: alpha,
                                       cursorColor: white,
                                       cursorColumn: 2,
                                       cursorCellBackground: black,
                                       attributes: attributes,
                                       setting: setting ?? darkBackgroundsOnly,
                                       isRetina: isRetina)
        }
        return glyphKeys.map { $0.thinStrokes.boolValue }
    }

    // While the cursor slides across columns 2 and 3, half over each, column 3's background is
    // mixed from its own background, white here, toward the white cursor, so its gray text is
    // darker than the background and gets normal strokes. Mixed from the cursor cell's black
    // background it would be gray 0.5, darker than the text, and get thin strokes.
    func testSlidingCursorMixesEachColumnFromItsOwnBackground() {
        let gray = simd_make_float4(0.6, 0.6, 0.6, 1)
        XCTAssertEqual(apply(alpha: 1, columns: [2, 3], coverages: [0.5, 0.5], neighbor: (gray, white)), [false, false])
    }

    func testSteadyLightCursorGivesNormalStrokes() {
        XCTAssertEqual(apply(alpha: 1), [false, true])
    }

    // While the cursor fades, the decision changes once, where the mixed background becomes
    // lighter than the mixed text, as in the legacy renderer.
    func testFadingCursorChangesOnceMidFade() {
        XCTAssertEqual(apply(alpha: 0.75), [false, true])
        XCTAssertEqual(apply(alpha: 0.25), [true, true])
    }

    // Settings that do not depend on the colors are left as the row decided them.
    func testSettingsThatIgnoreColors() {
        XCTAssertEqual(apply(alpha: 1, setting: iTermThinStrokesSetting(rawValue: 3)!), [true, true])
        XCTAssertEqual(apply(alpha: 1, setting: iTermThinStrokesSetting(rawValue: 1)!, isRetina: true), [false, true])
    }

    func testRule() {
        XCTAssertTrue(BoxCursorThinStrokes.useThinStrokes(setting: darkBackgroundsOnly, isRetina: false, background: black, foreground: white))
        XCTAssertFalse(BoxCursorThinStrokes.useThinStrokes(setting: darkBackgroundsOnly, isRetina: false, background: white, foreground: black))
        // Retina, dark backgrounds only.
        XCTAssertFalse(BoxCursorThinStrokes.useThinStrokes(setting: iTermThinStrokesSetting(rawValue: 1)!, isRetina: false, background: black, foreground: white))
        XCTAssertTrue(BoxCursorThinStrokes.useThinStrokes(setting: iTermThinStrokesSetting(rawValue: 1)!, isRetina: true, background: black, foreground: white))
        XCTAssertFalse(BoxCursorThinStrokes.useThinStrokes(setting: iTermThinStrokesSetting(rawValue: 0)!, isRetina: true, background: black, foreground: white))
        XCTAssertTrue(BoxCursorThinStrokes.useThinStrokes(setting: iTermThinStrokesSetting(rawValue: 4)!, isRetina: true, background: white, foreground: black))
    }
}
