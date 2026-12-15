//
//  CoreTextGlyphAlignmentTests.swift
//  ModernTests
//
//  The legacy (CoreGraphics) renderer moves each glyph CoreText produced into
//  its grid column. A pre-base vowel sign, like Devanagari ि in “त्रि”, is
//  stored after its consonant but CoreText draws it first. Placing it at its
//  own column drew the word as त्र ि. QA finding F-081.
//

import XCTest
import CoreText
@testable import iTerm2SharedARC

class CoreTextGlyphAlignmentTests: XCTestCase {
    private func helper() -> iTermCoreTextLineRenderingHelper {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "x"))
        return iTermCoreTextLineRenderingHelper(line: line, string: "x", drawInCellIndex: Data())
    }

    private func align(glyphToChar: [CFIndex],
                       positions: [CGFloat],
                       advances: [CGFloat],
                       xOrigins: [CGFloat],
                       displayCells: [Int32]) -> [CGFloat] {
        return alignReportingAnchors(glyphToChar: glyphToChar,
                                     positions: positions,
                                     advances: advances,
                                     xOrigins: xOrigins,
                                     displayCells: displayCells,
                                     alignToZero: false).positions
    }

    private func alignReportingAnchors(glyphToChar: [CFIndex],
                                       positions: [CGFloat],
                                       advances: [CGFloat],
                                       xOrigins: [CGFloat],
                                       displayCells: [Int32],
                                       alignToZero: Bool) -> (positions: [CGFloat], anchors: [CFIndex], baselines: [CGFloat]) {
        var points = positions.map { CGPoint(x: $0, y: 0) }
        let sizes = advances.map { CGSize(width: $0, height: 0) }
        var anchors = [CFIndex](repeating: -1, count: glyphToChar.count)
        var baselines = [CGFloat](repeating: .nan, count: glyphToChar.count)
        var lastMaxExtent: CGFloat = 0
        glyphToChar.withUnsafeBufferPointer { g in
            xOrigins.withUnsafeBufferPointer { x in
                sizes.withUnsafeBufferPointer { a in
                    displayCells.withUnsafeBufferPointer { d in
                        points.withUnsafeMutableBufferPointer { p in
                            anchors.withUnsafeMutableBufferPointer { anchorBuffer in
                              baselines.withUnsafeMutableBufferPointer { baselineBuffer in
                                helper().alignGlyphsToGrid(glyphIndex: g.baseAddress!,
                                                           length: Int32(g.count),
                                                           xOriginsForCharacters: x.baseAddress!,
                                                           alignToZero: alignToZero,
                                                           positions: p.baseAddress!,
                                                           advances: a.baseAddress!,
                                                           lastMaxExtent: &lastMaxExtent,
                                                           characterIndexToDisplayCell: d.baseAddress!,
                                                           anchorCharacters: anchorBuffer.baseAddress!,
                                                           groupBaselines: baselineBuffer.baseAddress!)
                              }
                            }
                        }
                    }
                }
            }
        }
        return (points.map { $0.x }, anchors, baselines)
    }

    // CoreText's real output for a pre-base matra: the matra glyph comes first
    // and is positioned left of the conjunct even though its character is last.
    func testCoreTextDrawsPreBaseMatraBeforeConjunct() {
        let font = NSFont(name: "Menlo", size: 12)!
        let string = "त्रि"
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
        var matraX: CGFloat?
        var conjunctX: CGFloat?
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetStringIndices(run, CFRange(location: 0, length: count), &indices)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for i in 0..<count {
                if indices[i] == 3 { matraX = positions[i].x }
                if indices[i] == 0 { conjunctX = positions[i].x }
            }
        }
        guard let matraX, let conjunctX else {
            return XCTFail("expected separate glyphs for the matra and the conjunct")
        }
        XCTAssertLessThan(matraX, conjunctX)
    }

    // त ् र ि: त and its virama share cell 0; र is cell 1; the spacing mark ि
    // is drawn in its base's column (1). CoreText emits [ि at 0, त्र at 6].
    func testPreBaseMatraStaysLeftOfItsConjunct() {
        let cell: CGFloat = 7
        let result = align(glyphToChar: [3, 0],
                           positions: [0, 6],
                           advances: [6, 10],
                           xOrigins: [0, 0, cell, cell],
                           displayCells: [0, 0, 1, 1])
        let matra = result[0]
        let conjunct = result[1]
        XCTAssertLessThan(matra, conjunct, "the matra must be drawn before the conjunct")
        XCTAssertEqual(matra, 0, "the cluster starts at its first cell")
        XCTAssertEqual(conjunct, 6, "CoreText's spacing inside the cluster is kept")
    }

    // A left-to-right island inside a right-to-left line: CoreText lays out
    // “8)” as [8 at 0, ) at 7] but the line places ) in column 4 and 8 in
    // column 5. Each glyph must land in its own column.
    func testReversedIslandIsUnpiledByColumn() {
        let cell: CGFloat = 7
        let result = align(glyphToChar: [0, 1],
                           positions: [0, 7],
                           advances: [7, 7],
                           xOrigins: [5 * cell, 4 * cell],
                           displayCells: [5, 4])
        XCTAssertEqual(result[0], 5 * cell)
        XCTAssertEqual(result[1], 4 * cell)
    }

    // Plain left-to-right text with a combining mark keeps one glyph per column
    // and the mark on its base.
    func testLTRWithCombiningMark() {
        let cell: CGFloat = 7
        let result = align(glyphToChar: [0, 1, 2],
                           positions: [0, 1, 7],
                           advances: [7, 0, 7],
                           xOrigins: [0, 0, cell],
                           displayCells: [0, 0, 1])
        XCTAssertEqual(result, [0, 1, cell])
    }

    // The GPU renderer uses alignToZero and places each glyph at the display cell of the
    // character the helper reports as its anchor. स ा: स is cell 0 and the spacing mark ा is
    // cell 1 but drawn in its base's cell 0. CoreText emits [स at 0, ा at 7.5]. ा must be
    // measured from cell 0; measuring it from its own cell 1 drew it a cell too far right.
    func testZeroAlignedSpacingMarkIsAnchoredToItsBase() {
        let result = alignReportingAnchors(glyphToChar: [0, 1],
                                           positions: [0, 7.5],
                                           advances: [7.5, 3],
                                           xOrigins: [0, 0],
                                           displayCells: [0, 0],
                                           alignToZero: true)
        XCTAssertEqual(result.positions, [0, 7.5])
        XCTAssertEqual(result.anchors, [0, 0])
    }

    // त्रि with alignToZero: ि is drawn in र's cell (1) but joins the conjunct's group, whose
    // anchor is त in cell 0. Its offset is relative to cell 0, so its anchor must be त, not ि.
    func testZeroAlignedPreBaseMatraIsAnchoredToItsGroup() {
        let cell: CGFloat = 7
        let result = alignReportingAnchors(glyphToChar: [3, 0],
                                           positions: [0, 6],
                                           advances: [6, 10],
                                           xOrigins: [0, 0, cell, cell],
                                           displayCells: [0, 0, 1, 1],
                                           alignToZero: true)
        XCTAssertEqual(result.positions, [0, 6])
        XCTAssertEqual(result.anchors[0], result.anchors[1], "the matra and the conjunct share an anchor")
        XCTAssertEqual(result.anchors[0], 0, "त, in cell 0")
    }

    // Each glyph's group baseline is what alignment subtracted from its position, and glyphs in
    // one group share it. स ा followed by a separate cluster क at x 20.
    func testGroupBaselinesAreWhatAlignmentSubtracts() {
        let original: [CGFloat] = [3, 10.5, 20]
        let result = alignReportingAnchors(glyphToChar: [0, 1, 2],
                                           positions: original,
                                           advances: [7.5, 3, 7],
                                           xOrigins: [0, 0, 14],
                                           displayCells: [0, 0, 2],
                                           alignToZero: true)
        XCTAssertEqual(result.baselines, [3, 3, 20])
        for i in 0..<original.count {
            XCTAssertEqual(result.positions[i], original[i] - result.baselines[i])
        }
    }

    // क्या after the helper moves य's cell (Core Text folded य into the conjunct, so it has no
    // glyph) into the conjunct's: every character is in cell 0. Core Text placed ा after the
    // conjunct: [क्य at 0, ा at 12.8]. Pinning ा to the start of its own cell put it inside the
    // conjunct.
    func testVowelSignAfterConjunctStaysAfterIt() {
        let cell: CGFloat = 7
        let result = alignReportingAnchors(glyphToChar: [0, 3],
                                           positions: [0, 12.8],
                                           advances: [12.8, 3],
                                           xOrigins: [0, 0, cell, cell],
                                           displayCells: [0, 0, 0, 0],
                                           alignToZero: false)
        XCTAssertEqual(result.positions, [0, 12.8])
        XCTAssertEqual(result.anchors, [0, 0], "ा is measured from the conjunct's character")
        let zeroAligned = alignReportingAnchors(glyphToChar: [0, 3],
                                                positions: [0, 12.8],
                                                advances: [12.8, 3],
                                                xOrigins: [0, 0, cell, cell],
                                                displayCells: [0, 0, 0, 0],
                                                alignToZero: true)
        XCTAssertEqual(zeroAligned.positions, [0, 12.8], "the GPU gets the same layout")
        XCTAssertEqual(zeroAligned.anchors, [0, 0])
    }

    // दिल्ली with adjusted cells: द ि (cell 0), ल ् (cell 2), then the second ल and ी, moved from
    // cell 3 to the conjunct's cell 2. Core Text emits [ि at 0, द at 3, ल्ल at 8.75, ी at 22].
    func testVowelSignAfterConjunctInDilli() {
        let cell: CGFloat = 7
        let result = align(glyphToChar: [1, 0, 2, 5],
                           positions: [0, 3, 8.75, 22],
                           advances: [3, 5.75, 13.25, 3],
                           xOrigins: [0, 0, 2 * cell, 2 * cell, 3 * cell, 3 * cell],
                           displayCells: [0, 0, 2, 2, 2, 2])
        XCTAssertEqual(result[0], 0, "ि starts the word's first cell")
        XCTAssertEqual(result[1], 3, "द follows ि as Core Text placed it")
        XCTAssertEqual(result[2], 2 * cell, "the conjunct starts in its own cell")
        XCTAssertEqual(result[3], 2 * cell + 13.25, "ी follows the conjunct instead of overlapping it")
    }

    // The helper finds which letters Core Text folded into a conjunct from real shaping output.
    // क्या: क ् in cell 0, य ा in cell 1 (ा drawn in य's cell). य has no glyph of its own.
    func testAdjustedDisplayCellsMoveAFoldedLetterToItsConjunct() {
        XCTAssertEqual(adjustedCells(for: "क्या", drawInCells: [0, 0, 1, 1]), [0, 0, 0, 0])
    }

    // दिल्ली: द ि in cell 0, ल ् in cell 2, ल ी in cell 3. The second ल folds into ल्ल.
    func testAdjustedDisplayCellsInDilli() {
        XCTAssertEqual(adjustedCells(for: "दिल्ली", drawInCells: [0, 0, 2, 2, 3, 3]), [0, 0, 2, 2, 2, 2])
    }

    // Nothing folds in साकिनो, so its cells are unchanged.
    func testAdjustedDisplayCellsWithoutConjunctsAreUnchanged() {
        XCTAssertEqual(adjustedCells(for: "साकिनो", drawInCells: [0, 0, 2, 2, 4, 4]), [0, 0, 2, 2, 4, 4])
    }

    private func adjustedCells(for string: String, drawInCells: [Int32]) -> [Int32] {
        let font = NSFont(name: "Menlo", size: 12)!
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
        let data = drawInCells.withUnsafeBufferPointer { Data(buffer: $0) }
        let helper = iTermCoreTextLineRenderingHelper(line: line, string: string, drawInCellIndex: data)
        guard let adjusted = helper.adjustedDisplayCells else {
            XCTFail("no adjusted cells")
            return []
        }
        return adjusted.withUnsafeBytes { Array($0.bindMemory(to: Int32.self)) }
    }

    // दि: ि is drawn in द's cell and Core Text draws it first: [ि at 0, द at 3]. The cluster must
    // start at its cell, not hang ि into the cell before it (it was drawn at -3).
    func testPreBaseMatraInItsBasesCellStartsTheCell() {
        let cell: CGFloat = 7
        let result = alignReportingAnchors(glyphToChar: [1, 0],
                                           positions: [0, 3],
                                           advances: [3, 5.75],
                                           xOrigins: [cell, cell],
                                           displayCells: [1, 1],
                                           alignToZero: false)
        XCTAssertEqual(result.positions, [cell, cell + 3])
        let zeroAligned = alignReportingAnchors(glyphToChar: [1, 0],
                                                positions: [0, 3],
                                                advances: [3, 5.75],
                                                xOrigins: [cell, cell],
                                                displayCells: [1, 1],
                                                alignToZero: true)
        XCTAssertEqual(zeroAligned.positions, [0, 3], "the GPU gets the same layout")
    }

    // A zero-advance mark that Core Text places left of its base must not move the base.
    func testCombiningMarkLeftOfBaseDoesNotShiftBase() {
        let result = align(glyphToChar: [0, 1],
                           positions: [2, 1],
                           advances: [7, 0],
                           xOrigins: [0, 0],
                           displayCells: [0, 0])
        XCTAssertEqual(result, [0, -1])
    }
}
